import Foundation

private typealias JSON = [String: Any]

private struct Write: Equatable {
    let code: UInt32
    let bytes: [UInt8]
}

@MainActor
private final class TestCamera: USBTransport {
    var extendedInfo = Data([0x2c, 1, 4, 0, 0, 0, 0x5a, 0xd2, 7, 0x50, 0x10, 0x50, 0x0e, 0x50, 0, 0, 0, 0])
    var waitingForInfo = false
    var priority: UInt8 = 0
    var priorityEnabled: UInt8 = 1
    var apertureEnabled: UInt8 = 1
    var aperture: [UInt8] = [0x30, 2]
    var compensation: [UInt8] = [0, 0]
    var malformed = false
    var ignoreWrites = false
    var reads = 0
    var writes: [Write] = []
    var handshake: [[UInt32]] = []
    var closes = 0
    var opened = false
    var stopped = false
    private var pending: (code: UInt32, value: [UInt8], after: Int)?

    func list() async throws -> [(id: String, model: String)] { [("usb", "ZV-E10M2")] }

    func open(id: String) async throws {
        precondition(id == "usb" && !opened && !stopped)
        opened = true
        handshake = []
    }

    func perform(_ opcode: UInt16, _ params: [UInt32], _ payload: Data?) async throws -> Data {
        precondition(opened && !stopped && (payload != nil) == (opcode == 0x9205))
        switch opcode {
        case 0x9201, 0x9202:
            handshake.append([UInt32(opcode)] + params)
            if opcode == 0x9202 && waitingForInfo {
                waitingForInfo = false
                return Data()
            }
            return opcode == 0x9202 ? extendedInfo : Data()
        case 0x9209:
            precondition(params.isEmpty)
            reads += 1
            // the camera acknowledges the write before reporting the updated value.
            if let change = pending, reads >= change.after {
                switch change.code {
                case 0xd25a: priority = change.value[0]
                case 0x5007: aperture = change.value
                case 0x5010: compensation = change.value
                default: preconditionFailure("unexpected property write")
                }
                pending = nil
            }
            var packet = Data([4, 0, 0, 0, 0, 0, 0, 0])
            packet += Data([0x5a, 0xd2, 2, 0, 1, priorityEnabled, 0, priority, 2, 2, 0, 0, 1, 2, 0, 0, 1])
            packet += Data([7, 0x50, 4, 0, 1, apertureEnabled, 0x30, 2] + aperture)
            packet += Data([2, 3, 0, 0x30, 2, 0x76, 2, 0x20, 3, 2, 0, 0x30, 2, 0x76, 2])
            packet += Data([0x10, 0x50, 3, 0, 1, 1, 0, 0] + compensation)
            packet += Data([1, 0xd4, 0xfe, 0x2c, 1, 0x2c, 1])
            // two movie modes plus a still mode that should never be offered in movie mode.
            packet += Data([0x0e, 0x50, 6, 0, 1, 1, 0x51, 0x80, 7, 0, 0x51, 0x80, 7, 0, 2])
            let modes = Data([3, 0, 0x51, 0x80, 7, 0, 0x53, 0x80, 7, 0, 1, 0, 0, 0])
            packet += modes + modes
            if malformed { packet.removeLast() }
            return packet
        case 0x9205:
            precondition(pending == nil && params.count == 1)
            let code = params[0], value = Array(payload!)
            precondition(code <= 0xffff && value.count == (code == 0xd25a ? 1 : 2))
            writes.append(Write(code: code, bytes: value))
            if !ignoreWrites { pending = (code, value, reads + 2) }
            return Data()
        default: preconditionFailure("unexpected camera command")
        }
    }

    func close() async throws {
        precondition(opened && !stopped)
        opened = false
        closes += 1
    }

    func shutdown() {
        precondition(!opened)
        stopped = true
    }
}

@MainActor
private final class Fixture {
    let camera = TestCamera()
    lazy var session = USBSession(camera)

    @discardableResult
    func send(_ op: String, _ name: String = "", _ value: String = "", id: String = "usb",
              success: Bool = true, line: UInt = #line) async -> JSON {
        let reply = await session.reply(["op": op, "id": op == "list" ? "" : id, "name": name, "value": value])
        precondition(JSONSerialization.isValidJSONObject(reply))
        precondition(reply["success"] as? Bool == success, "\(op) returned \(reply)", line: line)
        if !success { precondition(!(reply["message"] as? String ?? "").isEmpty, line: line) }
        return reply
    }

    func connect(slow: Bool = false) async {
        let list = await send("list")
        let cameras = list["cameras"] as! [JSON]
        precondition(cameras.count == 1 && cameras[0]["id"] as? String == "usb")
        precondition(cameras[0]["connectionType"] as? String == "USB" && cameras[0]["connected"] as? Bool == false)
        await send("connect", id: "stale", success: false)
        camera.waitingForInfo = slow
        await send("connect")
        var expected: [[UInt32]] = [[0x9201, 1, 0, 0], [0x9201, 2, 0, 0], [0x9202, 300]]
        if slow { expected.append([0x9202, 300]) }
        expected.append([0x9201, 3, 0, 0])
        precondition(camera.handshake == expected)
    }
}

@main
@MainActor
enum SessionTests {
    static func main() async {
        let f = Fixture(), ev = "exposure-compensation"
        let camera = f.camera
        let claim = Write(code: 0xd25a, bytes: [1]), release = Write(code: 0xd25a, bytes: [0])
        await f.send("set", "aperture", "0x276", success: false)
        await f.connect()
        let initial = await f.send("priority")
        precondition((initial["data"] as? JSON)?["setting"] as? String == "camera-position")
        await f.send("get", "aperture")
        await f.send("snapshot")
        await f.send("claim", id: "stale", success: false)
        await f.send("set", "aperture", "0x276", success: false)
        precondition(camera.writes.isEmpty)
        let claimed = await f.send("claim")
        precondition((claimed["data"] as? JSON)?["setting"] as? String == "pc-remote")
        precondition(camera.priority == 1 && camera.writes == [claim])

        let snapshot = await f.send("snapshot")
        let device = snapshot["camera"] as! JSON
        precondition(device["connected"] as? Bool == true && device["id"] as? String == "usb")
        let properties = (snapshot["data"] as! JSON)["properties"] as! [String: JSON]
        let aperture = properties["aperture"]!
        precondition(aperture["current_formatted"] as? String == "f/5.6")
        precondition(aperture["current_hex_value"] as? String == "0x230")
        precondition((aperture["available_values"] as! [JSON]).count == 2)
        let mode = properties["exposure-program-mode"]!
        let choices = mode["available_values"] as! [JSON]
        precondition(choices.compactMap { $0["hex_value"] as? String } == ["0x78051", "0x78053"])
        await f.send("set", "exposure-program-mode", "0x1", success: false)
        await f.send("set", "aperture", "0x276", id: "stale", success: false)
        await f.send("disconnect", id: "stale", success: false)
        await f.send("set", "battery-remain", "0x1", success: false)
        for invalid in ["", "0x", "0x276x", "0x10000000000000000", "0x320"] {
            await f.send("set", "aperture", invalid, success: false)
        }
        camera.apertureEnabled = 0
        await f.send("set", "aperture", "0x276", success: false)
        camera.apertureEnabled = 1
        precondition(camera.writes.count == 1)
        await f.send("set", "aperture", "0x276")
        precondition(camera.aperture == [0x76, 2])
        await f.send("set", "aperture", "0x276")
        await f.send("set", ev, "0xfed4")
        precondition(camera.compensation == [0xd4, 0xfe])
        precondition(camera.writes.dropFirst() == [
            Write(code: 0x5007, bytes: [0x76, 2]), Write(code: 0x5010, bytes: [0xd4, 0xfe])
        ])
        let read = await f.send("get", ev)
        let data = read["data"] as! JSON
        precondition(data["current_formatted"] as? String == "-0.3 EV")

        camera.ignoreWrites = true
        let before = camera.reads
        let start = ContinuousClock.now
        await f.send("set", ev, "0x0", success: false)
        precondition(start.duration(to: .now) >= .milliseconds(900))
        precondition((2...20).contains(camera.reads - before) && camera.writes.count == 4)
        precondition(camera.writes.last == Write(code: 0x5010, bytes: [0, 0]))
        camera.ignoreWrites = false
        await f.send("disconnect")
        precondition(camera.closes == 1 && camera.priority == 0 && camera.writes.last == release)
        await f.send("get", "aperture", success: false)
        await f.connect()
        await f.send("claim")
        await f.session.shutdown()
        precondition(camera.closes == 2 && camera.stopped && camera.priority == 0)
        precondition(camera.writes.suffix(2) == [claim, release])

        let owned = Fixture()
        owned.camera.priority = 1
        await owned.connect(slow: true)
        await owned.send("priority")
        await owned.send("claim")
        await owned.session.shutdown()
        precondition(owned.camera.writes.isEmpty && owned.camera.priority == 1)

        let locked = Fixture()
        locked.camera.priorityEnabled = 0
        await locked.connect()
        await locked.send("claim", success: false)
        locked.camera.priorityEnabled = 1
        locked.camera.priority = 2
        await locked.send("claim", success: false)
        await locked.session.shutdown()
        precondition(locked.camera.writes.isEmpty)

        // losing readback during release must still close the session and surface the failure.
        let broken = Fixture()
        await broken.connect()
        await broken.send("claim")
        broken.camera.malformed = true
        await broken.send("snapshot", success: false)
        await broken.send("disconnect", success: false)
        await broken.send("priority", success: false)
        await broken.session.shutdown()
        precondition(broken.camera.writes == [claim] && broken.camera.closes == 1)

        let ignored = Fixture()
        ignored.camera.ignoreWrites = true
        await ignored.connect()
        await ignored.send("claim", success: false)
        await ignored.send("set", "aperture", "0x276", success: false)
        await ignored.session.shutdown()
        precondition(ignored.camera.writes == [claim] && ignored.camera.closes == 1)

        for version: UInt16 in [200, 999] {
            let unknown = Fixture()
            unknown.camera.extendedInfo[0] = UInt8(truncatingIfNeeded: version)
            unknown.camera.extendedInfo[1] = UInt8(version >> 8)
            await unknown.send("list")
            await unknown.send("connect", success: false)
            precondition(unknown.camera.closes == 1 && unknown.camera.writes.isEmpty)
            await unknown.session.shutdown()
        }
        print("Sony USB session tests passed")
    }
}
