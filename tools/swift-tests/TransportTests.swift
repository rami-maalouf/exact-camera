import Darwin
import Foundation

// the child speaks the same line protocol as the bundled helper without touching a camera.
private func helper() throws {
    var sequence = 0
    while let line = readLine() {
        let command = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: String]
        sequence += 1
        let name = command["name"]
        switch name {
        case "eof": return
        case "invalid":
            FileHandle.standardOutput.write(Data("noise\n".utf8))
            continue
        case "closed-input": close(STDIN_FILENO)
        case "hang": sleep(30)
        default: break
        }
        var result: [String: Any] = ["sequence": sequence, "pid": getpid(), "command": command,
                                     "success": name != "refusal"]
        if command["op"] == "snapshot" { result["data"] = String(repeating: "x", count: 512 * 1024) }
        if name == "oversize" { result["data"] = String(repeating: "x", count: 9 * 1024 * 1024) }
        var output = try JSONSerialization.data(withJSONObject: result)
        output.append(10)
        FileHandle.standardOutput.write(output)
        if name == "closed-input" || name == "ignore-eof" { sleep(30) }
    }
    try "closed".write(toFile: "quit", atomically: true, encoding: .utf8)
}

private final class Response {
    let ready = DispatchSemaphore(value: 0)
    var status: UInt32 = 0
    var data = Data()

    init(_ module: SonyCamera, _ command: [String: String]) {
        let reply = ExactReply(ctx: Unmanaged.passRetained(self).toOpaque()) { ctx, status, bytes, length in
            let response = Unmanaged<Response>.fromOpaque(ctx!).takeRetainedValue()
            response.status = status
            response.data = Data(bytes: bytes!, count: length)
            response.ready.signal()
        }
        module.later(command, reply: reply)
    }

    func wait(_ expected: UInt32 = 200, line: UInt = #line) {
        precondition(ready.wait(timeout: .now() + 15) == .success, "missing reply", line: line)
        precondition(status == expected, String(decoding: data.prefix(256), as: UTF8.self), line: line)
    }

    func value(line: UInt = #line) throws -> [String: Any] {
        wait(line: line)
        return try JSONSerialization.jsonObject(with: data) as! [String: Any]
    }
}

@main
enum TransportTests {
    static func main() throws {
        guard CommandLine.arguments.count > 1 else { return try helper() }
        let work = URL(fileURLWithPath: CommandLine.arguments[1])
        let binary = URL(fileURLWithPath: CommandLine.arguments[0])
        let captures = work.appending(path: "Camera Deck/Captures")
        func context(_ agent: Bool = false) -> ExactModuleContext {
            ExactModuleContext(json: ["agent": agent], host: nil, changed: { _, _, _ in }, now: { _ in 0 })
        }
        func makeCamera(agent: Bool = false, missing: Bool = false) -> SonyCamera {
            return SonyCamera(context: context(agent), executable: missing ? work.appending(path: "absent") : binary,
                              captures: captures)
        }

        let list = ["op": "list"]
        let set = ["op": "set", "id": "usb-1", "name": "iso", "value": "0x100"]
        for (agent, missing) in [(true, false), (false, true)] {
            let camera = makeCamera(agent: agent, missing: missing)
            let environment = try camera.call(["op": "environment"])
            precondition(environment["agent"] as? Bool == agent && environment["installed"] as? Bool == !missing)
            Response(camera, list).wait(500)
            camera.destroy()
        }
        precondition(!FileManager.default.fileExists(atPath: captures.path))
        print("passed agent isolation and missing helper")

        let withHelper = CommandLine.arguments.contains("--with-test-helper")
        let probe = exactModule.init(context: context(true))
        let environment = try probe.call(["op": "environment"])
        precondition(environment["installed"] as? Bool == withHelper)
        probe.destroy()
        if withHelper {
            let executable = Bundle.main.bundleURL.appending(path: "Contents/Resources/Sony/CameraDeckSony")
            let module = SonyCamera(context: context(), executable: executable, captures: captures)
            let operations = ["list", "connect", "priority", "claim", "snapshot", "get", "set", "disconnect"]
            let responses = operations.map {
                Response(module, ["op": $0, "id": "usb", "name": "aperture", "value": "0x250"])
            }
            for response in responses {
                let object = try response.value()
                precondition(object["success"] as? Bool == true)
            }
            precondition(responses[4].data.count > 70000)
            module.destroy()
            print("passed bundled c++ protocol helper with simulated sdk")
        }

        let camera = makeCamera()
        Response(camera, ["op": "unknown"]).wait(500)
        Response(camera, ["op": "set", "driver": "apple"]).wait(500)
        Response(camera, ["op": "list", "driver": "unknown"]).wait(500)
        Response(camera, set).wait(500)
        let commands = [list, ["op": "connect", "id": "usb-1"], ["op": "snapshot"], set,
                        ["op": "get", "name": "refusal"], ["op": "priority"], ["op": "claim"], ["op": "disconnect"]]
        let replies = try commands.map { Response(camera, $0) }.map { try $0.value() }
        for (i, response) in replies.enumerated() {
            precondition(response["sequence"] as? Int == i + 1)
            precondition(response["pid"] as? Int == replies[0]["pid"] as? Int)
            precondition(response["command"] as? [String: String] == commands[i])
        }
        precondition((replies[2]["data"] as? String)?.count == 512 * 1024)
        precondition(replies[4]["success"] as? Bool == false)
        print("passed ordered requests, shared process, large snapshot and camera refusal")

        let other = binary.deletingLastPathComponent().appending(path: "CameraDeckUSB")
        try FileManager.default.copyItem(at: binary, to: other)
        let alternate = try Response(camera, ["op": "list", "driver": "apple"]).value()
        precondition(alternate["pid"] as? Int != replies[0]["pid"] as? Int)
        precondition(alternate["command"] as? [String: String] == list)
        let same = try Response(camera, ["op": "connect"]).value()
        precondition(same["pid"] as? Int == alternate["pid"] as? Int)
        _ = try Response(camera, ["op": "disconnect"]).value()
        let original = try Response(camera, list).value()
        precondition(original["pid"] as? Int != alternate["pid"] as? Int)
        precondition(original["sequence"] as? Int == 1)
        try FileManager.default.removeItem(at: captures.appending(path: "quit"))
        print("passed explicit driver switches and clean session boundaries")

        for name in ["eof", "invalid", "oversize", "hang"] {
            let fault = Response(camera, ["op": "get", "name": name])
            let pending = Response(camera, set)
            fault.wait(500)
            pending.wait(500)
            Response(camera, set).wait(500)
            let next = try Response(camera, list).value()
            precondition(next["sequence"] as? Int == 1)
            print("passed \(name), rejected pending writes and restarted on discovery")
        }
        Response(camera, ["op": "get", "name": "closed-input"]).wait()
        Response(camera, set).wait(500)
        Response(camera, list).wait()
        let quit = DispatchSemaphore(value: 0)
        camera.willQuit { quit.signal() }
        precondition(quit.wait(timeout: .now() + 4) == .success)
        precondition(FileManager.default.fileExists(atPath: captures.appending(path: "quit").path))
        Response(camera, list).wait(500)
        camera.destroy()
        print("passed broken pipe, working directory and graceful quit")

        let hung = makeCamera()
        Response(hung, list).wait()
        let info = try Response(hung, ["op": "get", "name": "ignore-eof"]).value()
        let pid = info["pid"] as! Int32
        let forced = DispatchSemaphore(value: 0)
        hung.willQuit { forced.signal() }
        precondition(forced.wait(timeout: .now() + 4.5) == .success)
        precondition(kill(pid, 0) == -1 && errno == ESRCH)
        hung.destroy()
        print("passed forced termination of unresponsive child")
    }
}
