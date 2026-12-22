// sony zv-e10 ii menu labels are abbreviated on the camera.
enum CameraMenu: CaseIterable {
    case wifiOn, wifiOff, accessPoint, remote, directInfo, address, credentials, authentication

    var path: String {
        let wifi = "MENU → Network → Wi-Fi → "
        let remote = "MENU → Network → Cnct./Remote Sht. → Remote Shoot Function → "
        let options = "MENU → Network → Network Option → "
        return switch self {
        case .wifiOn: wifi + "Wi-Fi Connect → On"
        case .wifiOff: wifi + "Wi-Fi Connect → Off"
        case .accessPoint: wifi + "Access Point Set."
        case .remote: remote + "Remote Shooting → On"
        case .directInfo: remote + "Wi-Fi Direct Info. → OK"
        case .address: wifi + "Display Wi-Fi Info."
        case .credentials: options + "Access Authen. Info"
        case .authentication: options + "Access Authen. Settings → Access Authen. → On"
        }
    }
}
