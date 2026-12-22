import Foundation

@MainActor final class Library {
    private let defaults: UserDefaults
    private let checkFile: URL
    private let presetsKey = "camera.presets"
    private let homeKey = "camera.homePreference"
    let initiator: UUID

    init(defaults: UserDefaults = .standard, directory: URL = URL.applicationSupportDirectory) {
        self.defaults = defaults
        self.checkFile = directory.appending(path: "CameraCheck.json")
        let id = defaults.string(forKey: "camera.initiator").flatMap(UUID.init(uuidString:)) ?? UUID()
        self.initiator = id
        defaults.set(id.uuidString, forKey: "camera.initiator")
    }

    var presets: [CameraPreset] {
        get {
            guard let bytes = defaults.data(forKey: presetsKey),
                  let items = try? JSONDecoder().decode([CameraPreset].self, from: bytes) else { return [] }
            return items
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: presetsKey) }
        }
    }

    // the preference is the only part of a saved connection in defaults.
    var homePreference: HomePreference {
        get { defaults.string(forKey: homeKey).flatMap(HomePreference.init) ?? .once }
        set { defaults.set(newValue.rawValue, forKey: homeKey) }
    }

    var lastCheck: ApertureCheck? {
        guard let data = try? Data(contentsOf: checkFile) else { return nil }
        return try? JSONDecoder().decode(ApertureCheck.self, from: data)
    }

    func store(_ check: ApertureCheck) throws {
        // the receipt contains only the camera model, firmware, route and test
        // stops. never include a serial number, a credential, an ip or a frame.
        let directory = checkFile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var file = checkFile
        let data = try JSONEncoder().encode(check)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try file.setResourceValues(options)
    }
}
