import Foundation
import Observation
import UIKit

@MainActor @Observable final class CameraStore {
    enum Phase: Equatable {
        case welcome, connecting, connected, reconnecting, closing
    }

    private enum Action {
        case update(Setting, UInt64)
        case poll, claim, record(Bool), check(ApertureCheck), preset(CameraPreset)
        var exclusive: Bool {
            switch self {
            case .update, .poll: false
            default: true
            }
        }
    }

    private struct Resume {
        let target: Destination
        let identity: CameraIdentity
        let claimed: Bool
    }

    private let library: Library
    private let keychain = HomeKeychain()
    let route = WiFiRoute()
    let finder = Viewfinder()

    private(set) var phase: Phase = .welcome
    private(set) var snapshot: Snapshot = [:]
    private(set) var identity: CameraIdentity?
    private(set) var connection = ""
    private(set) var pending: [Setting: UInt64] = [:]
    private(set) var progress: String?
    private(set) var check: ApertureCheck?
    private(set) var presets: [CameraPreset]
    private(set) var verifiedThisSession = false
    private(set) var savedCamera: HomeCamera.Details?
    private(set) var homePreference: HomePreference
    private(set) var managingHome = false
    var homeSelected: Bool
    var message: String?

    @ObservationIgnored private var active: CameraSession?
    @ObservationIgnored private var destination: Destination?
    @ObservationIgnored private var resume: Resume?
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var current: Action?
    @ObservationIgnored private var queue: [Action] = []
    @ObservationIgnored private var backgrounded = false
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var firstActivation = true
    @ObservationIgnored private var automaticPaused = false

    init(library: Library = Library()) {
        self.library = library
        homePreference = library.homePreference
        homeSelected = library.homePreference != .once
        presets = library.presets
        check = library.lastCheck
    }

    var interactive: Bool { phase == .connected && progress == nil && pending[.mode] == nil }
    var ready: Bool { interactive && pending.isEmpty }
    var availablePresets: [CameraPreset] {
        presets.filter { $0.model == identity?.model && $0.movie == snapshot.movieMode }
    }

    var testStops: (Stop, Stop)? {
        guard ready else { return nil }
        return try? active?.apertureStops()
    }

    func value(_ control: Control) -> Stop {
        control.stops.first { $0.value == pending[control.setting] } ?? control.current
    }

    func connectDirect() {
        guard let host = route.gateway ?? WiFiRoute.suggestion() else {
            message = "Join the camera’s Wi-Fi in Settings first. If you’re already connected, enter its router address under Connection options."
            return
        }
        connect(Destination(address: host, login: nil, direct: true))
    }

    func connect(_ target: Destination, remember: HomePreference = .once) {
        guard phase == .welcome, !backgrounded, !managingHome else { return }
        pauseAutomatic()
        resume = nil
        homeSelected = !target.direct
        open(target, resuming: nil, remember: remember)
    }

    func pauseAutomatic() {
        automaticPaused = true
    }

    func setAutomatic(_ enabled: Bool) {
        guard savedCamera != nil else { return }
        setPreference(enabled ? .automatic : .manual)
    }

    private func setPreference(_ preference: HomePreference) {
        homePreference = preference
        library.homePreference = preference
    }

    func forgetCamera() {
        guard phase == .welcome, !managingHome else { return }
        pauseAutomatic()
        managingHome = true
        Task {
            defer { managingHome = false }
            do {
                try await keychain.forget()
                savedCamera = nil
                setPreference(.once)
                message = nil
            } catch { message = "Couldn’t remove the camera from Keychain. Unlock this iPhone and try again." }
        }
    }

    func connectSaved(at address: String? = nil) {
        pauseAutomatic()
        loadCamera(automatic: false, address: address)
    }

    private func loadCamera(automatic: Bool, address: String? = nil) {
        guard homePreference != .once, phase == .welcome, !managingHome, !backgrounded else { return }
        managingHome = true
        Task {
            defer { managingHome = false }
            do {
                guard let camera = try await keychain.load() else {
                    savedCamera = nil
                    setPreference(.once)
                    message = "Set up Home Wi-Fi again. This iPhone doesn’t have the saved sign-in."
                    return
                }
                savedCamera = camera.details
                guard !backgrounded, phase == .welcome else { return }
                if automatic {
                    guard !automaticPaused, homeSelected, homePreference == .automatic,
                          WiFiRoute.isNearby(camera.details.address) else { return }
                }
                let target = camera.destination(at: address)
                let moved = target.address != camera.details.address
                open(target, resuming: nil, remember: moved ? homePreference : .once,
                     expectedModel: camera.details.model)
            } catch {
                message = "Can’t read the saved camera. Unlock this iPhone and try again."
            }
        }
    }

    private func rememberCamera(_ camera: HomeCamera, preference: HomePreference) async {
        managingHome = true
        defer { managingHome = false }
        do {
            try await keychain.save(camera)
            savedCamera = camera.details
            setPreference(preference)
        } catch {
            message = "Couldn’t save this connection in Keychain. Set up Home Wi-Fi again to remember it."
        }
    }

    private func open(_ target: Destination, resuming previous: Resume?,
                      remember: HomePreference = .once, expectedModel: String? = nil) {
        generation += 1
        let token = generation
        let reconnect = previous != nil
        phase = reconnect ? .reconnecting : .connecting
        message = nil
        verifiedThisSession = false
        opening = Task { [weak self] in
            guard let self else { return }
            var failure: Error = CameraError.offline
            for attempt in 0..<(reconnect ? 3 : 1) {
                if attempt > 0 {
                    try? await Task.sleep(for: .seconds(attempt))
                }
                guard token == self.generation, !Task.isCancelled else { return }
                var candidate: CameraSession?
                do {
                    let wire = try await WireLink.open(target, guid: self.library.initiator)
                    let session = CameraSession(link: wire, claimed: previous?.claimed ?? false)
                    if previous.map({ $0.identity.peer != wire.identity.peer }) == true ||
                        expectedModel.map({ $0 != wire.identity.model }) == true {
                        await wire.close()
                        throw CameraError.otherBody
                    }
                    candidate = session
                    try await session.refresh()
                    guard token == self.generation, !Task.isCancelled else {
                        _ = try? await session.disconnect()
                        return
                    }
                    // only take dial priority in standby, and remember who owned it.
                    if session.snapshot.canClaim {
                        do { try await session.enableControls() }
                        catch CameraError.offline { throw CameraError.offline }
                        catch { self.message = "The camera kept control of its dials. You can retry below." }
                    }
                    guard token == self.generation, !Task.isCancelled else {
                        _ = try? await session.disconnect()
                        return
                    }
                    self.active = session
                    self.destination = target
                    self.identity = wire.identity
                    self.connection = target.connection
                    self.snapshot = session.snapshot
                    self.phase = .connected
                    self.resume = nil
                    self.opening = nil
                    UIApplication.shared.isIdleTimerDisabled = true
                    self.finder.start(wire)
                    self.startPolling()
                    if remember != .once, let camera = HomeCamera(confirmed: target, model: wire.identity.model) {
                        await self.rememberCamera(camera, preference: remember)
                    }
                    return
                } catch {
                    if let candidate { _ = try? await candidate.disconnect() }
                    failure = error
                    if error as? CameraError != .offline { break }
                }
            }
            guard token == self.generation else { return }
            self.reset()
            if failure as? CameraError != .offline { self.pauseAutomatic() }
            let detail = !target.direct && failure as? CameraError == .offline
                ? "Camera not found. Check that it’s awake on the same Wi-Fi and its IP address hasn’t changed."
                : failure.localizedDescription
            self.message = detail + (previous?.claimed == true ? " Check dial priority on the camera." : "")
        }
    }

    func cancelConnection() {
        guard phase == .connecting || phase == .reconnecting else { return }
        if !backgrounded { pauseAutomatic() }
        generation += 1
        opening?.cancel()
        reset()
    }

    private func startPolling() {
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(900))
                guard !Task.isCancelled, let self, self.phase == .connected else { return }
                if self.current == nil && self.queue.isEmpty { self.enqueue(.poll) }
            }
        }
    }

    func adjust(_ setting: Setting, to value: UInt64) {
        guard interactive, snapshot.hasControl, let p = snapshot[setting.code],
              setting.allows(value, for: p), pending[setting] != value else { return }
        if pending[setting] == nil && p.current == value { return }
        pending[setting] = value
        // keep just the newest stop for each dial, including the final drag stop.
        queue.removeAll { if case .update(let other, _) = $0 { return other == setting }; return false }
        enqueue(.update(setting, value))
    }

    func claim() { if ready && snapshot.canClaim { enqueue(.claim) } }
    func record(start: Bool) { if ready { enqueue(.record(start)) } }
    func apply(_ preset: CameraPreset) { if ready { enqueue(.preset(preset)) } }
    func verify(_ stops: (Stop, Stop)) {
        guard ready, let identity else { return }
        // replace the previous result before any network call, even if the
        // connection drops on the first read or a pending poll.
        let request = ApertureCheck(identity: identity, connection: connection, stops: stops)
        verifiedThisSession = false
        message = nil
        saveCheck(request)
        enqueue(.check(request))
    }

    private func saveCheck(_ receipt: ApertureCheck) {
        check = receipt
        do { try library.store(receipt) }
        catch { message = "Couldn’t save the check on this iPhone." }
    }
    func retryPreview() { if let active, phase == .connected { finder.start(active.link) } }

    private func enqueue(_ action: Action) {
        guard phase == .connected else { return }
        if action.exclusive {
            switch action {
            case .check: progress = "Checking aperture…"
            case .claim: progress = "Enabling controls…"
            case .record(let start): progress = start ? "Starting recording…" : "Stopping recording…"
            case .preset: progress = "Applying preset…"
            default: break
            }
        }
        queue.append(action)
        runNext()
    }

    private func runNext() {
        guard current == nil, let session = active else { return }
        if phase == .closing {
            finishDisconnect(session)
            return
        }
        guard phase == .connected, !queue.isEmpty else { return }
        let action = queue.removeFirst()
        current = action
        Task {
            do {
                try await execute(action, on: session)
                if case .update(let setting, let value) = action, pending[setting] == value {
                    pending[setting] = nil
                }
            } catch {
                if error as? CameraError == .offline && phase == .connected {
                    handleDrop(session)
                    return
                }
                if case .poll = action, error as? CameraError == .busy {
                    // a recording format change may temporarily block a read.
                } else {
                    clearPending()
                    let recovery: String
                    if case .check = action, let check, !check.passed {
                        recovery = " " + check.result
                    } else if case .record(false) = action {
                        recovery = " Check the Sony’s recording indicator. Use its REC button if needed."
                    } else { recovery = "" }
                    message = error.localizedDescription + recovery
                    if phase == .connected { try? await session.refresh() }
                }
            }
            if action.exclusive { progress = nil }
            snapshot = session.snapshot
            current = nil
            runNext()
        }
    }

    private func execute(_ action: Action, on session: CameraSession) async throws {
        switch action {
        case .poll:
            try await session.refresh()
        case .update(let setting, let value):
            try await session.set(setting, value: value)
        case .claim:
            try await session.enableControls()
        case .record(let start):
            try await session.record(start: start)
        case .preset(let preset):
            try await session.apply(preset)
            message = "Applied “\(preset.name)”. All saved values confirmed."
        case .check(let request):
            try await session.checkAperture(request) { receipt in
                saveCheck(receipt)
                if receipt.stage == .moved {
                    progress = "Confirmed \(receipt.target.label). Restoring \(receipt.original.label)…"
                }
            }
            verifiedThisSession = check?.passed == true
            if verifiedThisSession, let check {
                UIAccessibility.post(notification: .announcement, argument: check.result)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }

    private func clearPending() {
        pending = [:]
        queue.removeAll()
        progress = nil
    }

    private func handleDrop(_ session: CameraSession) {
        guard let destination else { return }
        let previous = Resume(target: destination, identity: session.link.identity, claimed: session.claimed)
        let warning = current.map { action -> String? in
            switch action {
            case .check: return check?.result
            case .poll:
                if case .check(let request) = queue.first { return request.result }
                return nil
            case .record: return "Connection interrupted. Confirm the recording state on the camera."
            case .update, .preset: return "Connection interrupted. Check the latest values before continuing."
            default: return nil
            }
        } ?? nil
        reset()
        Task { await session.link.close() }
        open(previous.target, resuming: previous)
        message = warning
    }

    func disconnect() {
        guard phase == .connected else { return }
        if !backgrounded { pauseAutomatic() }
        phase = .closing
        clearPending()
        finder.stop()
        polling?.cancel()
        runNext()
    }

    private func finishDisconnect(_ session: CameraSession) {
        active = nil
        Task {
            do {
                try await session.disconnect()
                reset(keepResume: true)
                resumeIfReady()
            } catch {
                reset()
                message = "Wi-Fi disconnected. Check the camera’s dial priority before continuing."
            }
            endBackgroundTask()
        }
    }

    private func reset(keepResume: Bool = false) {
        UIApplication.shared.isIdleTimerDisabled = false
        if !keepResume { resume = nil }
        message = nil
        opening = nil
        active = nil
        current = nil
        destination = nil
        identity = nil
        snapshot = [:]
        connection = ""
        clearPending()
        polling?.cancel()
        finder.stop()
        phase = .welcome
    }

    func suspend() {
        backgrounded = true
        if phase == .connecting || phase == .reconnecting {
            cancelConnection()
        } else if phase == .connected || phase == .closing {
            // remember why we are disconnecting now. the phone can return
            // before the body releases the dials, or leave during a manual close.
            if phase == .connected, let destination, let identity {
                resume = Resume(target: destination, identity: identity, claimed: false)
            }
            if backgroundTask == .invalid {
                backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Release camera") { [weak self] in
                    Task { @MainActor in self?.endBackgroundTask() }
                }
            }
            disconnect()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    func foreground() {
        let openingApp = firstActivation || backgrounded
        firstActivation = false
        backgrounded = false
        if resume != nil {
            resumeIfReady()
        } else if openingApp && (savedCamera == nil || (!automaticPaused && homePreference == .automatic)) {
            loadCamera(automatic: true)
        }
    }

    private func resumeIfReady() {
        if !backgrounded, phase == .welcome, let resume {
            open(resume.target, resuming: resume)
        }
    }

    func savePreset(name: String) {
        guard ready, let identity else { return }
        do {
            let preset = try CameraPreset(name: name, model: identity.model, snapshot: snapshot)
            presets.insert(preset, at: 0)
            library.presets = presets
        } catch { message = error.localizedDescription }
    }

    func deletePreset(_ id: UUID) {
        presets.removeAll { $0.id == id }
        library.presets = presets
    }
}
