import Foundation

private extension DeckReply {
    func unpack() throws -> Data {
        guard status == 0 else {
            free(bytes)
            throw CameraError(rawValue: status) ?? .offline
        }
        guard let bytes else { return Data() }
        return Data(bytesNoCopy: bytes, count: Int(count), deallocator: .free)
    }
}

private extension String {
    func wireString<T>(_ body: (UnsafeMutablePointer<CChar>) -> T) -> T {
        withCString { body(UnsafeMutablePointer(mutating: $0)) }
    }
}

// isolate blocking network calls from both the main actor and swift's cooperative pool.
private extension DispatchQueue {
    func run<T: Sendable>(_ call: @Sendable @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            async { continuation.resume(with: Result(catching: call)) }
        }
    }
}

struct WireLink: CameraLink {
    let identity: CameraIdentity
    private let handle: UInt64
    private static let commands = DispatchQueue(label: "camera.commands", qos: .userInitiated)
    private static let stream = DispatchQueue(label: "camera.live", qos: .userInitiated)

    static func key(for host: String) async throws -> String {
        try await commands.run {
            let data = try host.wireString(deck_fingerprint).unpack()
            guard let value = String(data: data, encoding: .utf8), value.hasPrefix("SHA256:") else {
                throw CameraError.fingerprint
            }
            return value
        }
    }

    static func open(_ target: Destination, guid: UUID) async throws -> WireLink {
        try await commands.run {
            let response = target.address.wireString { host in
                guid.uuidString.wireString { id in
                    guard let login = target.login else { return deck_open(host, id, nil, nil, nil) }
                    return login.user.wireString { user in
                        login.password.wireString { password in
                            login.fingerprint.wireString { key in deck_open(host, id, user, password, key) }
                        }
                    }
                }
            }
            do {
                let info = try JSONDecoder().decode(CameraIdentity.self, from: response.unpack())
                return WireLink(identity: info, handle: response.handle)
            } catch {
                if response.handle != 0 { deck_close(response.handle) }
                throw error
            }
        }
    }

    func read() async throws -> Snapshot {
        try await Self.commands.run { try SonyProperty.decode(deck_read(handle).unpack()) }
    }

    func write(_ code: UInt16, bytes: Data) async throws {
        try await Self.commands.run {
            let response = bytes.withUnsafeBytes { buffer in
                deck_write(handle, code, UnsafeMutableRawPointer(mutating: buffer.baseAddress), Int32(buffer.count))
            }
            _ = try response.unpack()
        }
    }

    func movie(start: Bool) async throws {
        try await Self.commands.run { _ = try deck_movie(handle, start ? 1 : 0).unpack() }
    }

    func frame() async throws -> Data {
        try await Self.stream.run { try deck_frame(handle).unpack() }
    }

    func close() async {
        _ = try? await Self.commands.run { deck_close(handle) }
    }
}
