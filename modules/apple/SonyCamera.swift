#if os(macOS)
import Darwin
import Foundation

final class SonyCamera: ExactModule {
    private let executable: URL
    private let captures: URL
    private let queue = DispatchQueue(label: "com.ramimaalouf.cameradeck.sony", qos: .userInitiated)
    private var child: Process?
    private var exited = DispatchGroup()
    private var writer: FileHandle?
    private var reader: DispatchSourceRead?
    private var waiting: [([String: String], ExactReply)] = []
    private var active: ExactReply?
    private var buffer = Data()
    private var closing = false

    required convenience init(context: ExactModuleContext) {
        self.init(context: context,
                  executable: Bundle.main.bundleURL.appending(path: "Contents/Resources/Sony/CameraDeckSony"),
                  captures: URL.applicationSupportDirectory.appending(path: "Camera Deck/Captures"))
    }

    init(context: ExactModuleContext, executable: URL, captures: URL) {
        self.executable = executable
        self.captures = captures
        super.init(context: context)
    }

    private var installed: Bool {
        FileManager.default.isExecutableFile(atPath: executable.path)
    }

    private var alternate: URL {
        executable.deletingLastPathComponent().appending(path: "CameraDeckUSB")
    }

    override func call(_ request: [String: Any]) throws -> [String: Any] {
        guard request["op"] as? String == "environment" else {
            throw ExactNativeRefusal("Unknown camera query.")
        }
        return ["agent": context.agent, "installed": installed,
                "appleUSB": FileManager.default.isExecutableFile(atPath: alternate.path)]
    }

    override func later(_ request: [String: Any], reply: ExactReply) {
        guard !context.agent else { return reply.fail("Camera access is disabled in tests.") }
        guard let command = request as? [String: String], let op = command["op"],
              ["list", "connect", "disconnect", "priority", "claim", "snapshot", "get", "set"].contains(op),
              command.keys.allSatisfy({ ["op", "id", "name", "value"].contains($0) ||
                  ($0 == "driver" && op == "list" && command["driver"] == "apple") }) else {
            return reply.fail("Invalid camera command.")
        }
        queue.async {
            guard !self.closing else { return reply.fail("Camera Deck is closing.") }
            self.waiting.append((command, reply))
            self.sendNext()
        }
    }

    // only discovery may launch the helper. never replay operations from an earlier session.
    private func sendNext() {
        guard active == nil, !waiting.isEmpty else { return }
        let (request, reply) = waiting.removeFirst()
        var command = request
        active = reply
        if command["op"] == "list" {
            let helper = command.removeValue(forKey: "driver") == "apple" ? alternate : executable
            // switching drivers is an explicit new discovery. release the usb interface first.
            if let child, child.executableURL != helper {
                try? writer?.close()
                writer = nil
                reader?.cancel()
                reader = nil
                guard exited.wait(timeout: .now() + 3) == .success else {
                    return stop("The camera is still busy. Reconnect the USB cable.")
                }
                self.child = nil
            }
            if child == nil {
                do { try start(helper) }
                catch { return stop("Could not start Sony camera support on this Mac.") }
            }
        }
        guard let writer, child?.isRunning == true else {
            return stop("The Sony camera session ended. Reconnect the camera.")
        }
        guard var line = try? JSONSerialization.data(withJSONObject: command) else {
            return stop("Could not prepare the camera command.")
        }
        line.append(10)
        let count = line.withUnsafeBytes { Darwin.write(writer.fileDescriptor, $0.baseAddress, $0.count) }
        guard count == line.count else { return stop("Lost contact with the Sony camera helper.") }

        let seconds = command["op"] == "connect" ? 25 : 10
        queue.asyncAfter(deadline: .now() + .seconds(seconds)) { [weak self, weak reply] in
            guard let self, let reply, self.active === reply else { return }
            self.stop("The camera took too long to respond. Reconnect and check its settings.")
        }
    }

    private func start(_ helper: URL) throws {
        guard installed, FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw ExactNativeRefusal("Sony camera support is missing.")
        }
        try FileManager.default.createDirectory(at: captures, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = helper
        process.currentDirectoryURL = captures
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        // never let a blocked or crashed child stall this queue, or signal the app.
        let writeFD = input.fileHandleForWriting.fileDescriptor
        let handle = output.fileHandleForReading
        let readFD = handle.fileDescriptor
        guard fcntl(writeFD, F_SETNOSIGPIPE, 1) == 0,
              fcntl(writeFD, F_SETFL, O_NONBLOCK) == 0,
              fcntl(readFD, F_SETFL, O_NONBLOCK) == 0 else {
            throw ExactNativeRefusal("Could not open the camera pipes.")
        }
        let termination = DispatchGroup()
        termination.enter()
        process.terminationHandler = { _ in termination.leave() }
        do { try process.run() }
        catch {
            termination.leave()
            throw error
        }
        exited = termination
        child = process
        writer = input.fileHandleForWriting
        let source = DispatchSource.makeReadSource(fileDescriptor: readFD, queue: queue)
        source.setEventHandler { [weak self] in self?.receive(readFD) }
        source.setCancelHandler { try? handle.close() }
        reader = source
        source.resume()
    }

    private func receive(_ fd: Int32) {
        var bytes = [UInt8](repeating: 0, count: 64 * 1024)
        let n = Darwin.read(fd, &bytes, bytes.count)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
        if closing {
            // drain any outstanding response so the helper can finish its cleanup on eof.
            if n <= 0 { reader?.cancel() }
            return
        }
        guard n > 0 else { return stop("The Sony camera helper stopped. Reconnect the camera.") }
        guard let reply = active, buffer.count + n <= 8 * 1024 * 1024 else {
            return stop("Unexpected response from the Sony camera helper.")
        }
        let chunk = bytes.prefix(n)
        buffer.append(contentsOf: chunk)
        guard let newline = chunk.firstIndex(of: 10) else { return }
        guard newline == n - 1,
              let result = try? JSONSerialization.jsonObject(with: buffer) as? [String: Any] else {
            return stop("The Sony camera helper sent an invalid response.")
        }
        buffer = Data()
        active = nil
        reply.send(result)
        sendNext()
    }

    private func endRequests(_ message: String) {
        try? writer?.close()
        writer = nil
        active?.fail(message)
        active = nil
        for (_, reply) in waiting { reply.fail(message) }
        waiting.removeAll()
        buffer = Data()
    }

    private func stop(_ message: String) {
        endRequests(message)
        reader?.cancel()
        reader = nil
        if let child, child.isRunning { Darwin.kill(child.processIdentifier, SIGKILL) }
        child = nil
    }

    // give the helper eof so it can release the camera before exact's five-second quit deadline.
    override func willQuit(done: @escaping () -> Void) {
        queue.async { [self] in
            self.closing = true
            self.endRequests("Camera Deck is closing.")
            guard self.child != nil else { return done() }
            self.exited.notify(queue: .global(), execute: done)
            self.queue.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.stop("Camera Deck is closing.")
            }
        }
    }

    override func destroy() {
        queue.sync {
            closing = true
            stop("The camera session ended.")
        }
    }
}

let exactModule: ExactModule.Type = SonyCamera.self
#else
let exactModule: ExactModule.Type = ExactModule.self
#endif
