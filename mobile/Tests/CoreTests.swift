import Foundation

private struct Change: Equatable, Sendable {
    let code: UInt16
    let value: UInt64
    init(_ code: UInt16, _ value: UInt64) {
        self.code = code
        self.value = value
    }
}

private actor TestBody: CameraLink {
    let identity = CameraIdentity(model: "Test body", firmware: "1.02", movie: true, separateMovieStop: true, peer: "private")
    var values: Snapshot = [:]
    var writes: [Change] = []
    var movieActions: [Bool] = []
    var closed = false
    var ignoreNext = false
    var changeThenThrow = false
    var delayed: Change?
    var delayNext = false
    var overrideValue: UInt64?
    var pollAfterMove = 0
    var modeChanged: ContinuousClock.Instant?

    init(priority: UInt64 = 0, aperture: UInt64 = 560) {
        let descriptors: [(UInt16, UInt64, Int, [UInt64])] = [
            (0xd25a, priority, 1, [0, 1]), (0x500e, 0x78053, 4, [0x78051, 0x78053, 1]),
            (0x5007, aperture, 2, [800, 560, 630]), (0xd20d, 0x1003c, 4, [0x10050, 0x1003c]),
            (0xd21e, 400, 4, [400, 0xffffff, 100]), (0x5010, 0, 2, [0, 300, 0xfed4]),
            (0xd21d, 0, 1, []), (0x5005, 2, 2, [2, 4]), (0xd218, 100, 1, [])
        ]
        for (code, value, width, choices) in descriptors {
            values[code] = SonyProperty(code: code, current: value, writable: !choices.isEmpty,
                                        choices: choices, width: width)
        }
    }

    func put(_ code: UInt16, _ value: UInt64, writable: Bool? = nil) {
        let old = values[code]!
        values[code] = SonyProperty(code: code, current: value, writable: writable ?? old.writable,
                                    choices: old.choices, width: old.width)
    }
    func ignore() { ignoreNext = true }
    func loseAck() { changeThenThrow = true }
    func delay() { delayNext = true }
    func interfere(_ value: UInt64) { overrideValue = value }

    func read() async throws -> Snapshot {
        if closed { throw CameraError.offline }
        if let delayed {
            self.delayed = nil
            put(delayed.code, delayed.value)
            throw CameraError.busy
        }
        if let overrideValue, writes.last == Change(0x5007, 630) {
            pollAfterMove += 1
            if pollAfterMove == 2 { put(0x5007, overrideValue) }
        }
        return values
    }

    func write(_ code: UInt16, bytes: Data) async throws {
        let value = bytes.reversed().reduce(0 as UInt64) { ($0 << 8) + UInt64($1) }
        let change = Change(code, value)
        writes.append(change)
        precondition(bytes.count == values[code]?.width)
        if code == Setting.mode.code {
            modeChanged = .now
        } else if let modeChanged, Setting.sliders.contains(where: { $0.code == code }),
                  modeChanged.duration(to: .now) < .milliseconds(500) {
            throw CameraError.busy
        }
        if ignoreNext { ignoreNext = false; return }
        if delayNext { delayNext = false; delayed = change; return }
        put(code, value)
        if changeThenThrow { changeThenThrow = false; throw CameraError.unconfirmed }
    }
    func movie(start: Bool) async throws {
        movieActions.append(start)
        put(0xd21d, start ? 1 : 0)
    }
    func frame() async throws -> Data { throw CameraError.preview }
    func close() async { closed = true }
}

@main @MainActor private enum CoreTests {
    static func expect(_ error: CameraError, operation: () async throws -> Void) async {
        do { try await operation(); fatalError("expected \(error)") }
        catch let actual as CameraError { precondition(actual == error) }
        catch { fatalError("unexpected error: \(error)") }
    }

    static func expectWrites(_ link: TestBody, _ expected: [Change]) async {
        let actual = await link.writes
        precondition(actual == expected, "wrong changes: \(actual)")
    }

    static func main() async throws {
        precondition(CameraMenu.allCases.allSatisfy { $0.path.hasPrefix("MENU → Network → ") })
        precondition(CameraMenu.address.path == "MENU → Network → Wi-Fi → Display Wi-Fi Info.")
        precondition(CameraMenu.credentials.path == "MENU → Network → Network Option → Access Authen. Info")
        precondition(CameraError.login.localizedDescription.contains(CameraMenu.credentials.path))

        let packet = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
        let real = try SonyProperty.decode(packet)
        precondition(real.count == 242 && real.canClaim && real.battery == 57)
        precondition(Setting.mode.control(in: real)?.current.label == "Auto")
        precondition(Setting.aperture.control(in: real)?.current.label == "f/3.5")
        precondition(Setting.aperture.control(in: real)?.editable == false)
        precondition(real[Setting.stabilization.code] == nil)
        print("pass: public 352-property a6700 wireless snapshot, including locked controls")
        try homeConnection()
        try await control()
        try await check()
        try await failures()
        try await presets()
        try await modeChange()
        try await recording()
    }

    static func homeConnection() throws {
        precondition(Destination.ipv4(" 192.168.001.040\n") == "192.168.1.40")
        for malformed in ["", "0.1.2", ".0.1.2", "0.1.2.256", "0.1.+2.3", "0.1.2.0003", "0.1.2.3:22", "0.1.2.3\0"] {
            precondition(Destination.ipv4(malformed) == nil)
        }
        let network = WiFiSubnet(ip: 0xc0a80129, mask: 0xffffff00)
        precondition(network.suggestedGateway == "192.168.1.1")
        precondition(network.containsCamera(0xc0a80128))
        for ip: UInt32 in [network.ip, 0xc0a80100, 0xc0a801ff, 0xc0a80028, 0x0a000005] {
            precondition(!network.containsCamera(ip))
        }
        let wide = WiFiSubnet(ip: 0x0a000203, mask: 0xffff0000)
        precondition(wide.suggestedGateway == nil && wide.containsCamera(0x0a000a01))
        precondition(!WiFiSubnet(ip: 1, mask: 0).containsCamera(2))
        let pin = "SHA256:test-fixture"
        let login = CameraLogin(user: "fixture", password: "example", fingerprint: pin)
        let ip = "192.168.1.40"
        let model = "ZV-E10M2"
        let target = Destination(address: ip, login: login, direct: false)
        let direct = Destination(address: ip, login: login, direct: true)
        precondition(HomeCamera(confirmed: direct, model: model) == nil)
        precondition(HomeCamera(confirmed: Destination(address: ip, login: nil, direct: false), model: model) == nil)
        precondition(HomeCamera(confirmed: target, model: "") == nil)
        guard let camera = HomeCamera(confirmed: target, model: model) else { fatalError("missing verified camera") }
        let saved = try JSONEncoder().encode(camera)
        let original = try JSONDecoder().decode(HomeCamera.self, from: saved)
        precondition(original.details == camera.details && original.destination().address == ip)
        let moved = original.destination(at: "192.168.1.42")
        precondition(!moved.direct && moved.address != ip && moved.login?.fingerprint == pin)
        precondition(moved.login?.password == login.password && moved.login?.user == login.user)
        let suite = "camera-deck-tests-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let library = Library(defaults: defaults)
        precondition(library.homePreference == .once)
        for option in [HomePreference.manual, .automatic, .once] {
            library.homePreference = option
            precondition(Library(defaults: defaults).homePreference == option)
        }
        print("pass: saved camera opt-in, same-subnet selection and pinned address changes")
    }

    static func control() async throws {
        let link = TestBody()
        let s = CameraSession(link: link)
        try await s.refresh()
        precondition(s.snapshot.battery == 100 && s.snapshot.movieMode)
        precondition(Setting.aperture.control(in: s.snapshot)?.stops.map(\.value) == [560, 630, 800])
        precondition(Setting.shutter.control(in: s.snapshot)?.stops.map(\.label) == ["1/60", "1/80"])
        precondition(Setting.compensation.control(in: s.snapshot)?.stops.map(\.label) == ["-0.3 EV", "0.0 EV", "+0.3 EV"])
        precondition(Setting.iso.control(in: s.snapshot)?.stops.map(\.label) == ["Auto", "100", "400"])
        precondition(Setting.mode.control(in: s.snapshot)?.stops.map(\.label) == ["A", "M"])
        await expect(.missingPriority) { try await s.set(.aperture, value: 630) }
        try await s.enableControls()
        await expect(.stale) { try await s.set(.aperture, value: 640) }
        await expect(.stale) { try await s.set(.mode, value: 1) }
        await link.put(0x5007, 800)
        await expect(.stale) { try await s.set(.aperture, value: 630) }
        await link.put(0x5007, 560)
        try await s.set(.aperture, value: 560)
        await link.delay()
        try await s.set(.compensation, value: 0xfed4)
        try await s.disconnect()
        await expectWrites(link, [Change(0xd25a, 1), Change(0x5010, 0xfed4), Change(0xd25a, 0)])
        let closed = await link.closed
        precondition(closed)
        print("pass: control priority, stale settings, signed stops, delayed response and release")
    }

    static func check() async throws {
        let workspace = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let dir = workspace.appending(path: UUID().uuidString)
        let suite = "test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
        let lib = Library(defaults: defaults, directory: dir)
        for initial in [UInt64(560), 800] {
            let link = TestBody(priority: 1, aperture: initial)
            let s = CameraSession(link: link)
            try await s.refresh()
            var stages: [ApertureCheck.Stage] = []
            let request = try ApertureCheck(identity: link.identity, connection: "Fixture", stops: s.apertureStops())
            try lib.store(request)
            precondition(lib.lastCheck?.stage == .requested && lib.lastCheck?.passed == false)
            try await s.checkAperture(request) { check in
                stages.append(check.stage)
                try! lib.store(check)
                if check.stage == .moved {
                    let reloaded = Library(defaults: defaults, directory: dir).lastCheck!
                    precondition(!reloaded.passed && !reloaded.result.contains("Restoring"))
                    precondition(reloaded.result.contains(request.original.label))
                }
            }
            precondition(stages == [.started, .moved, .restored])
            let fresh = Library(defaults: defaults, directory: dir)
            precondition(lib.initiator == fresh.initiator && fresh.lastCheck?.passed == true)
            let text = try String(contentsOf: dir.appending(path: "CameraCheck.json"), encoding: .utf8)
            precondition(!text.contains(link.identity.peer))
            try await s.disconnect()
            await expectWrites(link, [Change(0x5007, 630), Change(0x5007, initial)])
        }
        print("pass: one stop in both directions, confirmed restore, local receipt and existing control preserved")
    }

    static func failures() async throws {
        let link = TestBody(priority: 1)
        let s = CameraSession(link: link, readbackLimit: .milliseconds(65))
        try await s.refresh()
        let stops = try s.apertureStops()
        var receipt: ApertureCheck?
        func run() async throws {
            let request = ApertureCheck(identity: link.identity, connection: "Fixture", stops: stops)
            receipt = request
            try await s.checkAperture(request) { receipt = $0 }
        }
        await link.put(0xd21d, 1)
        await expect(.checkRecording, operation: run)
        precondition(receipt?.stage == .requested && receipt?.passed == false)
        await link.put(0xd21d, 0)
        await link.put(0x5007, 800)
        await expect(.stale, operation: run)
        await link.put(0x5007, 560, writable: false)
        await expect(.lockAperture, operation: run)
        await expectWrites(link, [])
        await link.put(0x5007, 560, writable: true)
        await link.ignore()
        await expect(.unconfirmed, operation: run)
        precondition(receipt?.passed == false)
        await expectWrites(link, [Change(0x5007, 630)])
        await link.loseAck()
        await expect(.unconfirmed, operation: run)
        precondition(receipt?.passed == false)
        await expectWrites(link, [Change(0x5007, 630), Change(0x5007, 630), Change(0x5007, 560)])
        await link.interfere(800)
        await expect(.interrupted, operation: run)
        precondition(receipt?.stage == .failed && s.snapshot[0x5007]?.current == 800)
        await expectWrites(link, [Change(0x5007, 630), Change(0x5007, 630), Change(0x5007, 560), Change(0x5007, 630)])
        print("pass: recording and stale check refusal, ignored writes, lost acknowledgement and body changes")
    }

    static func presets() async throws {
        let link = TestBody(priority: 1)
        let s = CameraSession(link: link)
        try await s.refresh()
        let preset = try CameraPreset(name: "  Studio  ", model: link.identity.model, snapshot: s.snapshot)
        let copy = try JSONDecoder().decode(CameraPreset.self, from: JSONEncoder().encode(preset))
        precondition(copy == preset && copy.name == "Studio" && copy.items.count == 6)
        await link.put(0xd21e, 100)
        await link.put(0x5007, 630)
        try await s.apply(copy)
        await expectWrites(link, [Change(0xd21e, 400), Change(0x5007, 560)])
        await link.put(0xd21e, 100)
        await link.put(0x5007, 800, writable: false)
        do {
            try await s.apply(copy)
            fatalError("preset accepted locked aperture")
        } catch let failure as PresetFailure {
            precondition(failure.applied == 1 && failure.setting == "Aperture")
            precondition(failure.localizedDescription.hasPrefix("1 change confirmed."))
        }
        await link.put(0x500e, 1)
        await expect(.unsafeMode) { try await s.apply(copy) }
        await expectWrites(link, [Change(0xd21e, 400), Change(0x5007, 560), Change(0xd21e, 400)])
        print("pass: preset persistence, revalidation, partial changes and movie/photo separation")
    }

    static func modeChange() async throws {
        let link = TestBody(priority: 1)
        let session = CameraSession(link: link)
        try await session.refresh()
        let preset = try CameraPreset(name: "Manual", model: link.identity.model, snapshot: session.snapshot)
        await link.put(0x500e, 0x78051)
        await link.put(0xd21e, 100)
        try await session.apply(preset)
        try await session.set(.mode, value: 0x78051)
        try await session.set(.aperture, value: 630)
        await expectWrites(link, [Change(0x500e, 0x78053), Change(0xd21e, 400),
                                  Change(0x500e, 0x78051), Change(0x5007, 630)])
        print("pass: presets and manual changes respect the camera's 500 ms mode transition")
    }

    static func recording() async throws {
        let link = TestBody(priority: 1)
        let s = CameraSession(link: link)
        try await s.record(start: true)
        await expect(.recording) { try await s.record(start: true) }
        try await s.record(start: false)
        await expect(.recording) { try await s.record(start: false) }
        let actions = await link.movieActions
        precondition(actions == [true, false] && s.snapshot.isIdle)
        let rejoined = TestBody(priority: 0)
        await rejoined.put(0xd21d, 1)
        let resumed = CameraSession(link: rejoined)
        try await resumed.refresh()
        let toggle = CameraIdentity(model: "Other", firmware: "1.0", movie: true, separateMovieStop: false, peer: "private")
        precondition(!toggle.canRecord(start: false, in: resumed.snapshot))
        try await resumed.record(start: false)
        await expect(.recording) { try await resumed.record(start: false) }
        await expect(.recording) { try await resumed.record(start: true) }
        let rejoinActions = await rejoined.movieActions
        precondition(rejoinActions == [false] && resumed.snapshot.isIdle)
        await expectWrites(rejoined, [])
        print("pass: confirmed movie start and stop, no duplicate commands, dedicated stop after reconnect")
    }
}
