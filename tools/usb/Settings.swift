import Foundation

// the only user-editable properties. ids and labels are independent of the demo.
enum Setting: String, CaseIterable {
    case mode = "exposure-program-mode"
    case aperture
    case shutter = "shutter-speed"
    case iso
    case compensation = "exposure-compensation"
    case whiteBalance = "white-balance"
    case focus = "focus-mode"
    case rate = "movie-recording-frame-rate"
    case stabilization = "movie-stabilization"

    var code: UInt16 {
        switch self {
        case .mode: return 0x500e
        case .aperture: return 0x5007
        case .shutter: return 0xd20d
        case .iso: return 0xd21e
        case .compensation: return 0x5010
        case .whiteBalance: return 0x5005
        case .focus: return 0x500a
        case .rate: return 0xd286
        case .stabilization: return 0xd0da
        }
    }

    private static let movies: [UInt64: String] = [
        0x78050: "P", 0x78051: "A", 0x78052: "S", 0x78053: "M", 0x78054: "Auto"
    ]
    private static let stills: [UInt64: String] = [
        1: "M", 0x10002: "P", 0x20003: "A", 0x30004: "S", 0x48000: "Auto"
    ]

    private func label(_ value: UInt64, current: UInt64) -> String? {
        switch self {
        case .mode:
            // do not move the body between movie and still capture.
            return (Self.movies[current] == nil ? Self.stills : Self.movies)[value]
        case .aperture:
            guard value > 0, value < 0xfffd else { return nil }
            return "f/" + String(format: "%g", Double(value) / 100)
        case .shutter:
            let n = value >> 16, d = value & 0xffff
            guard n > 0, d > 0, value < 0xffffffff else { return nil }
            if n == 1 && d > 1 { return "1/\(d)" }
            if d == 10 || d == 1 { return String(format: "%g s", Double(n) / Double(d)) }
            return "\(n)/\(d)"
        case .iso:
            let sensitivity = value & 0xffffff
            guard sensitivity > 0, value & 0x0f000000 == 0 else { return nil }
            if value == 0xffffff { return "Auto" }
            guard sensitivity < 0xffffff else { return nil }
            return String(sensitivity) + (value >> 28 == 0 ? "" : " (ext.)")
        case .compensation:
            guard let bits = UInt16(exactly: value) else { return nil }
            let ev = Int16(bitPattern: bits)
            guard (-5000...5000).contains(ev) else { return nil }
            return (ev > 0 ? "+" : "") + String(format: "%.1f EV", Double(ev) / 1000)
        case .whiteBalance:
            return [2: "Auto", 4: "Daylight", 5: "Fluorescent", 6: "Tungsten", 7: "Flash",
                    0x8001: "Warm white", 0x8002: "Cool white", 0x8003: "Day white",
                    0x8004: "Daylight tube", 0x8010: "Cloudy", 0x8011: "Shade", 0x8012: "Color temp.",
                    0x8020: "Custom 1", 0x8021: "Custom 2", 0x8022: "Custom 3", 0x8030: "Underwater"][value]
        case .focus:
            return [1: "MF", 2: "AF-S", 0x8004: "AF-C", 0x8005: "AF-A", 0x8006: "DMF"][value]
        case .rate:
            return [1: "120p", 2: "100p", 3: "60p", 4: "50p", 5: "30p", 6: "25p", 7: "24p",
                    8: "23.98p", 9: "29.97p", 10: "59.94p", 0x16: "24.00p", 0x17: "119.88p"][value]
        case .stabilization:
            return [1: "Off", 2: "Standard", 3: "Active", 4: "Dynamic Active"][value]
        }
    }

    func describe(_ property: SonyProperty) -> [String: Any]? {
        let current = property.current
        guard let display = label(current, current: current) else { return nil }
        var choices: [(value: UInt64, label: String)] = []
        if property.writable && property.choices.contains(current) {
            for value in property.choices {
                if let text = label(value, current: current) { choices.append((value, text)) }
            }
        }
        return ["current_hex_value": hex(current), "current_formatted": display,
                "writable": property.writable, "available_values": choices.map {
                    ["hex_value": hex($0.value), "formatted": $0.label]
                }]
    }

    func allows(_ value: UInt64, for property: SonyProperty) -> Bool {
        property.code == code && property.writable && property.choices.contains(property.current) &&
        property.choices.contains(value) && label(property.current, current: property.current) != nil &&
        label(value, current: property.current) != nil
    }

    static func snapshot(_ properties: [UInt16: SonyProperty]) -> [String: Any] {
        var rows = [String: Any]()
        for setting in allCases {
            if let p = properties[setting.code] { rows[setting.rawValue] = setting.describe(p) }
        }
        if let battery = properties[0xd218]?.current, battery <= 100 {
            rows["battery-remain"] = ["current_formatted": "\(battery)%"]
        }
        if let seconds = properties[0xd24a]?.current, seconds < UInt32.max {
            rows["media-slot1-remaining-time"] = ["current_formatted": String(seconds)]
        }
        if let state = properties[0xd21d]?.current,
           let status = [0: "Not Recording", 1: "Recording", 2: "Recording failed", 3: "Waiting to record"][state] {
            rows["recording-state"] = ["current_formatted": status]
        }
        return rows
    }

    private func hex(_ value: UInt64) -> String { "0x" + String(value, radix: 16) }
}
