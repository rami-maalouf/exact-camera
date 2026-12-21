import Foundation

@MainActor protocol USBTransport: AnyObject {
    func list() async throws -> [(id: String, model: String)]
    func open(id: String) async throws
    func perform(_ opcode: UInt16, _ params: [UInt32], _ payload: Data?) async throws -> Data
    func close() async throws
    func shutdown()
}

@MainActor final class USBSession {
    private typealias Camera = (id: String, model: String)
    private typealias Properties = [UInt16: SonyProperty]
    private static let priorityCode: UInt16 = 0xd25a

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private let usb: USBTransport
    private var discovered: [Camera] = []
    private var active: Camera?
    private var claimed = false
    private var busy = false

    init(_ usb: USBTransport) { self.usb = usb }

    func reply(_ command: [String: String]) async -> [String: Any] {
        guard !busy else { return ["success": false, "message": "Wait for the current camera operation."] }
        busy = true
        defer { busy = false }
        do {
            var result = try await run(command)
            result["success"] = true
            return result
        } catch {
            return ["success": false, "message": error.localizedDescription]
        }
    }

    func shutdown() async {
        if active != nil { try? await disconnect() }
        usb.shutdown()
        discovered.removeAll()
    }

    private func describe(_ camera: Camera) -> [String: Any] {
        ["id": camera.id, "model": camera.model, "connectionType": "USB", "connected": active?.id == camera.id]
    }

    private func run(_ command: [String: String]) async throws -> [String: Any] {
        guard let op = command["op"], command.keys.allSatisfy({ ["op", "id", "name", "value"].contains($0) }) else {
            throw Failure("Invalid camera request.")
        }
        if op == "list" {
            discovered.removeAll()
            discovered = try await usb.list().filter { !$0.id.isEmpty && !$0.model.isEmpty }
            return ["cameras": discovered.map(describe)]
        }

        guard let id = command["id"], !id.isEmpty else { throw Failure("Select a USB camera first.") }
        if op == "connect" {
            guard active == nil else { throw Failure("Disconnect the current camera first.") }
            guard let camera = discovered.first(where: { $0.id == id }) else {
                throw Failure("Select a camera from the latest USB scan.")
            }
            try await connect(camera)
            return ["camera": describe(camera)]
        }

        guard let camera = active, camera.id == id else { throw Failure("Camera not connected.") }
        let data: [String: Any]
        switch op {
        case "disconnect":
            try await disconnect()
            return ["camera": describe(camera)]
        case "priority", "claim":
            let priority = try await controlPriority()
            if op == "claim", priority.current == 0 {
                try await write(priority, value: 1)
                data = ["setting": "pc-remote"]
            } else {
                data = ["setting": priority.current == 1 ? "pc-remote" : "camera-position"]
            }
        case "snapshot":
            data = ["properties": Setting.snapshot(try await read())]
        case "get", "set":
            guard let setting = Setting(rawValue: command["name"] ?? "") else {
                throw Failure("This setting is unavailable in Camera Deck.")
            }
            let value = op == "set" ? try hex(command["value"] ?? "") : nil
            let properties = try await read()
            guard let property = properties[setting.code], let row = setting.describe(property) else {
                throw Failure("This setting is unavailable in the current camera mode.")
            }
            if let value {
                guard try priority(in: properties).current == 1 else {
                    throw Failure("The camera has control. Reconnect to enable PC Remote.")
                }
                guard setting.allows(value, for: property) else {
                    throw Failure("That value is no longer available. Refresh the camera settings.")
                }
                if property.current != value { try await write(property, value: value) }
                data = [:]
            } else {
                data = row
            }
        default:
            throw Failure("Unknown camera operation.")
        }
        return ["camera": describe(camera), "data": data]
    }

    private func connect(_ camera: Camera) async throws {
        try await usb.open(id: camera.id)
        do {
            _ = try await usb.perform(0x9201, [1, 0, 0], nil)
            _ = try await usb.perform(0x9201, [2, 0, 0], nil)
            var info = Data()
            for attempt in 0..<5 {
                if attempt > 0 { try await Task.sleep(for: .milliseconds(20)) }
                info = try await usb.perform(0x9202, [300], nil)
                if !info.isEmpty { break }
            }
            guard info.starts(with: [0x2c, 0x01]) else {
                throw Failure("The camera did not confirm Sony remote protocol 3. Select Remote Shoot (PC Remote).")
            }
            _ = try await usb.perform(0x9201, [3, 0, 0], nil)
            active = camera
        } catch {
            try? await usb.close()
            throw error
        }
    }

    private func disconnect() async throws {
        defer {
            active = nil
            claimed = false
        }
        // always release the usb session, even if the camera stopped reporting priority.
        if claimed {
            do {
                let priority = try await controlPriority()
                if priority.current == 1 { try await write(priority, value: 0) }
            } catch {
                try? await usb.close()
                throw Failure("Check the camera’s control priority before continuing.")
            }
        }
        try await usb.close()
    }

    private func read() async throws -> Properties {
        try SonyProperty.decode(await usb.perform(0x9209, [], nil))
    }

    private func controlPriority() async throws -> SonyProperty {
        try priority(in: await read())
    }

    private func priority(in properties: Properties) throws -> SonyProperty {
        guard let property = properties[Self.priorityCode], property.current <= 1 else {
            throw Failure("Unknown camera control priority. Check PC Remote and reconnect.")
        }
        return property
    }

    private func hex(_ text: String) throws -> UInt64 {
        let digits = text.dropFirst(2)
        guard (1...16).contains(digits.utf8.count), text.prefix(2).lowercased() == "0x",
              digits.allSatisfy({ $0.isHexDigit }), let value = UInt64(digits, radix: 16) else {
            throw Failure("Use a hexadecimal value offered by the camera.")
        }
        return value
    }

    private func write(_ property: SonyProperty, value: UInt64) async throws {
        let payload = try property.payload(value)
        _ = try await usb.perform(0x9205, [UInt32(property.code)], payload)
        // a successful submission can still time out on readback. remember the claim for cleanup.
        if property.code == Self.priorityCode, value == 1 { claimed = true }
        let deadline = ContinuousClock.now + .seconds(1)
        var delay = 20
        while ContinuousClock.now < deadline {
            if try await read()[property.code]?.current == value { return }
            try await Task.sleep(until: min(deadline, .now + .milliseconds(delay)), clock: .continuous)
            delay = min(150, delay * 2)
        }
        throw Failure("The camera did not confirm the change. Refresh to check the current value.")
    }
}
