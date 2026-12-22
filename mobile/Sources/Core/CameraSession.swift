import Foundation

struct ApertureCheck: Codable, Sendable, Equatable {
    enum Stage: String, Codable { case requested, started, moved, restored, failed }
    let startedAt: Date
    let model: String
    let firmware: String
    let connection: String
    let original: Stop
    let target: Stop
    var stage: Stage = .requested
    var movedTo: UInt64?
    var finishedAt: UInt64?

    init(identity: CameraIdentity, connection: String, stops: (Stop, Stop)) {
        startedAt = Date()
        model = identity.model
        firmware = identity.firmware
        self.connection = connection
        (original, target) = stops
    }

    var passed: Bool {
        stage == .restored && target.value != original.value &&
        movedTo == target.value && finishedAt == original.value
    }

    var result: String {
        if passed {
            return "The camera confirmed \(original.label) → \(target.label) → \(original.label)."
        }
        if stage == .requested { return "The check stopped before any aperture change was sent." }
        if stage == .moved {
            return "Return to \(original.label) wasn’t confirmed. Check the aperture on the camera."
        }
        return "Check the camera’s aperture. It started at \(original.label)."
    }
}

struct PresetFailure: LocalizedError {
    let applied: Int
    let setting: String
    let reason: String

    var errorDescription: String? {
        let prefix = switch applied {
        case 0: ""
        case 1: "1 change confirmed. "
        default: "\(applied) changes confirmed. "
        }
        return "\(prefix)Stopped at \(setting). \(reason)"
    }
}

// the store admits one command at a time. live frames use a separate channel.
@MainActor final class CameraSession {
    let link: any CameraLink
    private(set) var snapshot: Snapshot = [:]
    private(set) var claimed: Bool
    private let readbackLimit: Duration

    init(link: any CameraLink, claimed: Bool = false, readbackLimit: Duration = .milliseconds(1500)) {
        self.link = link
        self.claimed = claimed
        self.readbackLimit = readbackLimit
    }

    func refresh() async throws {
        let values = try await link.read()
        guard Setting.allCases.contains(where: { values[$0.code] != nil }) else {
            throw CameraError.unsupported
        }
        snapshot = values
    }

    func enableControls() async throws {
        try await refresh()
        if snapshot.hasControl { return }
        guard snapshot.canClaim, let p = snapshot[Snapshot.priorityCode] else {
            throw CameraError.missingPriority
        }
        let payload = try p.payload(1)
        try await link.write(p.code, bytes: payload)
        claimed = true
        try await confirm(p.code, value: 1)
    }

    func disconnect() async throws {
        do {
            if claimed {
                try await refresh()
                if let p = snapshot[Snapshot.priorityCode], p.current == 1 {
                    try await link.write(p.code, bytes: p.payload(0))
                    try await confirm(p.code, value: 0)
                } else if snapshot.priority != 0 {
                    throw CameraError.missingPriority
                }
                claimed = false
            }
        } catch {
            await link.close()
            throw error
        }
        await link.close()
    }

    func set(_ setting: Setting, value: UInt64) async throws {
        let presented = snapshot[setting.code]?.current
        try await refresh()
        if let presented, let actual = snapshot[setting.code]?.current,
           presented != actual, value != actual { throw CameraError.stale }
        try await send(setting, value: value)
    }

    private func send(_ setting: Setting, value: UInt64) async throws {
        guard snapshot.hasControl else { throw CameraError.missingPriority }
        guard let p = snapshot[setting.code], setting.allows(value, for: p) else {
            throw CameraError.stale
        }
        if p.current == value { return }
        try await link.write(p.code, bytes: p.payload(value))
        // sony can acknowledge a program change before the exposure controls
        // are ready. read the new choices only after the documented interval.
        if setting == .mode { try await Task.sleep(for: .milliseconds(500)) }
        try await confirm(p.code, value: value)
    }

    // retry reads only. a second command can reverse an action that already worked.
    private func confirm(_ code: UInt16, value: UInt64, limit: Duration? = nil) async throws {
        let deadline = ContinuousClock.now + (limit ?? readbackLimit)
        var delay = 30
        repeat {
            do {
                try await refresh()
                if snapshot[code]?.current == value { return }
            } catch CameraError.busy {}
            try await Task.sleep(until: min(.now + .milliseconds(delay), deadline), clock: .continuous)
            delay = min(150, delay * 2)
        } while ContinuousClock.now < deadline
        throw CameraError.unconfirmed
    }

    func record(start: Bool) async throws {
        try await refresh()
        guard link.identity.movie, snapshot.hasControl, snapshot.recording == (start ? 0 : 1) else {
            throw CameraError.recording
        }
        try await link.movie()
        try await confirm(Snapshot.recordingCode, value: start ? 1 : 0, limit: .seconds(3))
    }

    func apply(_ preset: CameraPreset) async throws {
        try await refresh()
        guard preset.model == link.identity.model, preset.movie == snapshot.movieMode, snapshot.isIdle else {
            throw CameraError.unsafeMode
        }
        var changed = 0
        for setting in CameraPreset.order {
            guard let item = preset.items.first(where: { $0.key == setting.rawValue }) else { continue }
            do {
                try await refresh()
                guard snapshot.isIdle, snapshot.movieMode == preset.movie else { throw CameraError.unsafeMode }
                if snapshot[setting.code]?.current != item.stop.value {
                    try await send(setting, value: item.stop.value)
                    changed += 1
                }
            } catch CameraError.offline {
                throw CameraError.offline
            } catch {
                throw PresetFailure(applied: changed, setting: setting.title, reason: error.localizedDescription)
            }
        }
        try await refresh()
        for item in preset.items {
            guard let setting = Setting(rawValue: item.key), snapshot[setting.code]?.current == item.stop.value else {
                throw CameraError.unconfirmed
            }
        }
    }

    func apertureStops() throws -> (Stop, Stop) {
        guard snapshot.isIdle else { throw CameraError.checkRecording }
        guard snapshot.hasControl, let control = Setting.aperture.control(in: snapshot), control.editable else {
            throw CameraError.lockAperture
        }
        let start = control.current
        guard let next = control.adjacent(to: start.value, by: 1) ?? control.adjacent(to: start.value, by: -1) else {
            throw CameraError.noAperture
        }
        return (start, next)
    }

    func checkAperture(_ request: ApertureCheck, progress: (ApertureCheck) -> Void) async throws {
        try await refresh()
        let (start, next) = try apertureStops()
        guard request.stage == .requested, request.model == link.identity.model,
              (start, next) == (request.original, request.target) else { throw CameraError.stale }
        var check = request
        check.stage = .started
        progress(check)
        var restoring = false
        do {
            try await send(.aperture, value: next.value)
            check.movedTo = snapshot[Setting.aperture.code]?.current
            check.stage = .moved
            progress(check)
            try await Task.sleep(for: .milliseconds(450))
            try await refresh()
            guard snapshot.isIdle, snapshot[Setting.aperture.code]?.current == next.value else {
                throw CameraError.interrupted
            }
            restoring = true
            try await send(.aperture, value: start.value)
            check.finishedAt = snapshot[Setting.aperture.code]?.current
            check.stage = .restored
            progress(check)
        } catch {
            // a failed acknowledgement can still mean the first write landed.
            // restore only a confirmed test value, never a later dial change.
            if !restoring, error as? CameraError != .interrupted, (try? await refresh()) != nil, snapshot.isIdle,
               snapshot[Setting.aperture.code]?.current == next.value {
                try? await send(.aperture, value: start.value)
            }
            check.stage = .failed
            progress(check)
            throw error
        }
    }
}
