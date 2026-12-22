import Foundation

enum HomePreference: String, Sendable {
    case once, manual, automatic
}

struct HomeCamera: Codable, Sendable {
    struct Details: Codable, Sendable, Equatable {
        let model: String
        let address: String
    }

    let details: Details
    private let login: CameraLogin

    init?(confirmed target: Destination, model: String) {
        guard !target.direct, !model.isEmpty, !target.address.isEmpty, let auth = target.login,
              !auth.user.isEmpty, !auth.password.isEmpty, auth.fingerprint.hasPrefix("SHA256:"),
              auth.fingerprint.count > 7 else { return nil }
        details = Details(model: model, address: target.address)
        login = auth
    }

    // changing the address never changes which fingerprint is trusted.
    func destination(at address: String? = nil) -> Destination {
        Destination(address: address ?? details.address, login: login, direct: false)
    }
}

// use a single known address on the local wi-fi subnet, never a scan.
struct WiFiSubnet {
    let ip: UInt32
    let mask: UInt32

    func containsCamera(_ camera: UInt32) -> Bool {
        guard mask != 0, camera != ip, camera & mask == ip & mask else { return false }
        let host = camera & ~mask
        return host != 0 && host != ~mask
    }

    var suggestedGateway: String? {
        guard mask == 0xffffff00, ip & 255 > 1 else { return nil }
        return "\(ip >> 24).\((ip >> 16) & 255).\((ip >> 8) & 255).1"
    }
}
