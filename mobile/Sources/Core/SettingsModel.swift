import Foundation

struct Stop: Identifiable, Equatable, Sendable, Codable {
    let value: UInt64
    let label: String
    var id: UInt64 { value }
}

struct Control: Equatable, Sendable, Identifiable {
    let setting: Setting
    let current: Stop
    let stops: [Stop]

    var id: Setting { setting }
    var editable: Bool { stops.count > 1 && stops.contains(current) }

    func adjacent(to value: UInt64, by step: Int) -> Stop? {
        guard let index = stops.firstIndex(where: { $0.value == value }),
              stops.indices.contains(index + step) else { return nil }
        return stops[index + step]
    }
}

extension Setting {
    static let sliders: [Self] = [.aperture, .shutter, .iso, .compensation]
    static let secondary: [Self] = [.whiteBalance, .focus, .rate, .stabilization]
    static let autoISO: UInt64 = 0xffffff

    var title: String {
        switch self {
        case .mode: "Mode"
        case .aperture: "Aperture"
        case .shutter: "Shutter"
        case .iso: "ISO"
        case .compensation: "Brightness"
        case .whiteBalance: "White balance"
        case .focus: "Focus mode"
        case .rate: "Frame rate"
        case .stabilization: "Stabilization"
        }
    }

    func control(in snapshot: Snapshot) -> Control? {
        guard let p = snapshot[code], let text = label(p.current, current: p.current) else { return nil }
        var stops: [Stop] = []
        if p.writable, p.choices.contains(p.current) {
            stops = p.choices.compactMap { raw in
                label(raw, current: p.current).map { Stop(value: raw, label: $0) }
            }
            switch self {
            case .aperture: stops.sort { $0.value < $1.value }
            case .shutter: stops.sort {
                // short exposures are at the right end, like the faster dial speeds.
                ($0.value >> 16) * ($1.value & 0xffff) > ($1.value >> 16) * ($0.value & 0xffff)
            }
            case .compensation: stops.sort { Int16(truncatingIfNeeded: $0.value) < Int16(truncatingIfNeeded: $1.value) }
            case .iso: stops.sort { isoOrder($0.value) < isoOrder($1.value) }
            default: break
            }
        }
        return Control(setting: self, current: Stop(value: p.current, label: text), stops: stops)
    }

    private func isoOrder(_ value: UInt64) -> UInt64 {
        value == Self.autoISO ? 0 : value & 0xffffff
    }
}

extension Dictionary where Key == UInt16, Value == SonyProperty {
    static var priorityCode: UInt16 { 0xd25a }
    static var recordingCode: UInt16 { 0xd21d }
    var priority: UInt64? { self[Self.priorityCode]?.current }
    var recording: UInt64? { self[Self.recordingCode]?.current }
    var hasControl: Bool { priority == 1 }
    var isIdle: Bool { recording == 0 }
    var battery: Int? {
        guard let value = self[0xd218]?.current, value <= 100 else { return nil }
        return Int(value)
    }
    var canClaim: Bool {
        guard let p = self[Self.priorityCode] else { return false }
        return p.current == 0 && p.writable && p.choices.contains(1) && p.choices.contains(0) && isIdle
    }
    var movieMode: Bool {
        guard let mode = self[Setting.mode.code]?.current else { return false }
        return (0x78050...0x78054).contains(mode)
    }
    func lockMessage(for setting: Setting) -> String {
        guard hasControl else { return "Camera has control" }
        let mode = Setting.mode.control(in: self)?.current.label
        switch setting {
        case .aperture where mode != "A" && mode != "M": return "Use A or M"
        case .shutter where mode != "S" && mode != "M": return "Use S or M"
        case .compensation where mode == "M" && self[Setting.iso.code]?.current != Setting.autoISO: return "Use Auto ISO"
        case .iso where mode == "Auto": return "Choose P, A, S or M"
        default: return "Locked by camera"
        }
    }
}

struct CameraPreset: Identifiable, Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        let key: String
        let stop: Stop
    }

    let id: UUID
    let name: String
    let model: String
    let movie: Bool
    let items: [Item]

    static let order: [Setting] = [.mode, .iso, .shutter, .aperture, .compensation, .whiteBalance]

    init(name: String, model: String, snapshot: Snapshot) throws {
        let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !trimmed.isEmpty, snapshot.hasControl, Setting.mode.control(in: snapshot) != nil else {
            throw CameraError.noPresets
        }
        let entries = Self.order.compactMap { setting -> Item? in
            guard let control = setting.control(in: snapshot), setting == .mode || control.editable else { return nil }
            return Item(key: setting.rawValue, stop: control.current)
        }
        guard entries.count > 1 else { throw CameraError.noPresets }
        self.id = UUID()
        self.name = trimmed
        self.model = model
        self.movie = snapshot.movieMode
        self.items = entries
    }

    var detail: String {
        items.compactMap { item -> String? in
            guard let setting = Setting(rawValue: item.key) else { return nil }
            switch setting {
            case .iso: return "ISO " + item.stop.label
            case .whiteBalance: return "WB " + item.stop.label
            default: return item.stop.label
            }
        }.joined(separator: "  ·  ")
    }
}
