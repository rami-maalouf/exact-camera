import Darwin
import Foundation

extension ImageCapture: USBTransport {}

@main
enum Helper {
    static func main() {
        // reserve the reply pipe so framework logs cannot corrupt the protocol.
        let descriptor = dup(STDOUT_FILENO)
        guard descriptor >= 0, dup2(STDERR_FILENO, STDOUT_FILENO) >= 0 else { exit(1) }
        signal(SIGPIPE, SIG_IGN)
        Task { @MainActor in
            let replies = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            await service(replies)
            exit(0)
        }
        RunLoop.main.run()
    }

    private static func nextLine() async -> String? {
        // image capture needs the main run loop even while the client is idle.
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: readLine())
            }
        }
    }

    @MainActor private static func service(_ replies: FileHandle) async {
        let session = USBSession(ImageCapture())
        while let line = await nextLine() {
            let result: [String: Any]
            // only operation names, opaque ids, setting keys and hex values cross this pipe.
            // none contain colons, so extra separators indicate duplicate or nested fields.
            if line.utf8.count <= 4096,
               let command = try? JSONDecoder().decode([String: String].self, from: Data(line.utf8)),
               line.lazy.filter({ $0 == ":" }).count == command.count {
                result = await session.reply(command)
            } else {
                result = ["success": false, "message": "Invalid camera request."]
            }
            var bytes = (try? JSONSerialization.data(withJSONObject: result))
                ?? Data(#"{"success":false,"message":"Invalid camera response."}"#.utf8)
            bytes.append(10)
            do { try replies.write(contentsOf: bytes) }
            catch { break }
        }
        await session.shutdown()
        try? replies.close()
    }
}
