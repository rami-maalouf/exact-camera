import Foundation

struct CameraIdentity: Codable, Sendable, Equatable {
    let model: String
    let firmware: String
    let movie: Bool
    let separateMovieStop: Bool
    let peer: String

    func canRecord(start: Bool, in snapshot: Snapshot) -> Bool {
        guard movie, snapshot.recording == (start ? 0 : 1) else { return false }
        // a dedicated stop can be sent after reconnecting during a take
        // without taking over the dials or risking a new recording.
        return snapshot.hasControl || (!start && separateMovieStop)
    }
}

struct CameraLogin: Sendable, Codable {
    let user: String
    let password: String
    let fingerprint: String
}

struct Destination: Sendable {
    let address: String
    let login: CameraLogin?
    let direct: Bool

    var connection: String {
        if direct { return "Camera Wi-Fi" }
        return "Home Wi-Fi"
    }

    // accept zero-padded camera displays as decimal. the wire still enforces local addresses.
    static func ipv4(_ input: String) -> String? {
        let parts = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [String] = []
        for part in parts {
            guard (1...3).contains(part.utf8.count), part.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = UInt8(part) else { return nil }
            octets.append(String(value))
        }
        return octets.joined(separator: ".")
    }
}

typealias Snapshot = [UInt16: SonyProperty]

protocol CameraLink: Sendable {
    var identity: CameraIdentity { get }
    func read() async throws -> Snapshot
    func write(_ code: UInt16, bytes: Data) async throws
    func movie(start: Bool) async throws
    func frame() async throws -> Data
    func close() async
}

enum CameraError: Int32, Error, LocalizedError {
    case address = 1, unsupported, remote, fingerprint, login, permission, busy, rejected, preview, oversized, offline
    case missingPriority, stale, unconfirmed, recording, lockAperture, interrupted, invalidPreview, otherBody
    case noAperture, checkRecording, unsafeMode, noPresets

    var errorDescription: String? {
        switch self {
        case .address: "Enter the camera’s local IPv4 address, or join its Wi-Fi first."
        case .unsupported: "The device that answered isn’t a supported Sony camera. Check the network."
        case .remote: "Turn on Remote Shooting and close any other remote app. Check the camera for a prompt."
        case .fingerprint: "The camera’s fingerprint changed. No password was sent. Verify this camera again."
        case .login: "Check the user and password on the camera’s Access Authen. Info screen."
        case .permission: "Allow Local Network for Camera Deck in iPhone Settings, then try again."
        case .busy: "The camera is busy. Close its menu or wait a moment, then try again."
        case .rejected: "The camera declined that change. Check its mode and try another setting."
        case .preview: "Live view is unavailable. You can still use the controls."
        case .oversized: "The camera sent an unsupported settings list."
        case .offline: "Camera not found. Check the Wi-Fi network and allow Local Network in Settings."
        case .missingPriority: "The camera has control. Enable remote controls when it’s idle."
        case .stale: "That setting changed on the camera. Check the new value and try again."
        case .unconfirmed: "The camera didn’t confirm the change. Check its display before trying again."
        case .recording: "Recording state changed. Check the camera before pressing record again."
        case .lockAperture: "Choose A or M on the camera and use a lens with an adjustable aperture."
        case .interrupted: "The camera changed during the check. Verify the aperture on its display."
        case .invalidPreview: "This preview frame could not be displayed."
        case .otherBody: "A different camera answered. Connect again to select it."
        case .noAperture: "No adjacent aperture stop is available on this lens."
        case .checkRecording: "The camera must report standby before you run this check."
        case .unsafeMode: "This preset requires a different shooting mode. Check the Still/Movie switch."
        case .noPresets: "There are no adjustable exposure settings to save right now."
        }
    }
}
