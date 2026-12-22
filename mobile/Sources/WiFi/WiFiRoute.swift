import Foundation
import Network
import Observation

@Observable @MainActor final class WiFiRoute {
    private(set) var gateway: String?
    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let gateway = path.gateways.compactMap { endpoint -> String? in
                guard case .hostPort(let host, _) = endpoint, case .ipv4(let ip) = host else { return nil }
                return ip.rawValue.map(String.init).joined(separator: ".")
            }.first
            Task { @MainActor in self?.gateway = gateway }
        }
        monitor.start(queue: DispatchQueue(label: "camera.wifi"))
    }

    deinit { monitor.cancel() }

    // some camera hotspots provide dhcp without advertising a default route.
    // only suggest the first host on an actual wi-fi /24. never walk the subnet.
    static func suggestion() -> String? {
        subnet()?.suggestedGateway
    }

    static func isNearby(_ address: String) -> Bool {
        #if targetEnvironment(simulator)
        if address == "127.0.0.1" { return true }
        #endif
        var camera = in_addr()
        guard inet_pton(AF_INET, address, &camera) == 1 else { return false }
        return subnet()?.containsCamera(camera.s_addr.bigEndian) == true
    }

    private static func subnet() -> WiFiSubnet? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return nil }
        defer { freeifaddrs(first) }
        for node in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let adapter = node.pointee
            guard String(cString: adapter.ifa_name) == "en0",
                  let address = adapter.ifa_addr, address.pointee.sa_family == AF_INET,
                  let mask = adapter.ifa_netmask else { continue }
            let subnet = UnsafeRawPointer(mask).load(as: sockaddr_in.self).sin_addr.s_addr.bigEndian
            let ip = UnsafeRawPointer(address).load(as: sockaddr_in.self).sin_addr.s_addr.bigEndian
            return WiFiSubnet(ip: ip, mask: subnet)
        }
        return nil
    }
}
