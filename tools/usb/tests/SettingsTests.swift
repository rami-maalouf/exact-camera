import Foundation

@main enum SettingsTests {
    static func main() {
        let cases: [(Setting, Int, UInt64, String, UInt64, String)] = [
            (.mode, 4, 0x78051, "A", 0x78053, "M"),
            (.aperture, 2, 560, "f/5.6", 800, "f/8"),
            (.shutter, 4, 0x1003c, "1/60", 0x0f000a, "1.5 s"),
            (.iso, 4, 0xffffff, "Auto", 0x10000040, "64 (ext.)"),
            (.compensation, 2, 0xfed4, "-0.3 EV", 700, "+0.7 EV"),
            (.whiteBalance, 2, 2, "Auto", 0x8011, "Shade"),
            (.focus, 2, 0x8004, "AF-C", 1, "MF"),
            (.rate, 1, 5, "30p", 3, "60p"),
            (.stabilization, 1, 1, "Off", 3, "Active")
        ]
        for (setting, width, current, label, next, expected) in cases {
            let p = SonyProperty(code: setting.code, current: current, writable: true, choices: [current, next], width: width)
            let row = setting.describe(p)!
            precondition(row["current_formatted"] as? String == label)
            let options = row["available_values"] as! [[String: String]]
            precondition(options.contains(["hex_value": "0x" + String(next, radix: 16), "formatted": expected]))
            precondition(setting.allows(next, for: p))
            precondition(!setting.allows(UInt64.max, for: p))
        }
        let mode = SonyProperty(code: 0x500e, current: 0x78051, writable: true, choices: [0x78051, 1, 0x78053], width: 4)
        precondition(!Setting.mode.allows(1, for: mode))
        let lock = SonyProperty(code: 0x5007, current: 560, writable: false, choices: [560, 800], width: 2)
        precondition(!Setting.aperture.allows(800, for: lock))
        let battery = SonyProperty(code: 0xd218, current: 255, writable: false, choices: [], width: 1)
        precondition(Setting.snapshot([0xd218: battery])["battery-remain"] == nil)
        print("Sony USB setting labels and allowed values passed")
    }
}
