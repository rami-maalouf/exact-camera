import SwiftUI

enum DeckAppearance: String, CaseIterable {
    static let key = "deckAppearance"
    case night = "Night", light = "Light", system = "System"

    var scheme: ColorScheme? {
        switch self {
        case .night: .dark
        case .light: .light
        case .system: nil
        }
    }
}

struct DeckTheme: ViewModifier {
    @AppStorage(DeckAppearance.key) private var appearance = DeckAppearance.night

    func body(content: Content) -> some View {
        content.preferredColorScheme(appearance.scheme)
    }
}

struct AppearanceSection: View {
    @AppStorage(DeckAppearance.key) private var appearance = DeckAppearance.night

    var body: some View {
        Section("Appearance") {
            Picker("Appearance", selection: $appearance) {
                ForEach(DeckAppearance.allCases, id: \.self) { choice in
                    Text(choice.rawValue).tag(choice)
                }
            }
            .pickerStyle(.segmented)
        }
    }
}

struct CameraPath: View {
    let menu: CameraMenu
    @Environment(\.dynamicTypeSize) private var size
    init(_ menu: CameraMenu) { self.menu = menu }

    private var displayPath: String {
        // keep abbreviated menu names together when there is room for them.
        guard size <= .xLarge else { return menu.path }
        return menu.path.components(separatedBy: " → ").map {
            $0.replacingOccurrences(of: " ", with: "\u{00a0}")
                .replacingOccurrences(of: "-", with: "\u{2011}")
        }.joined(separator: "\u{00a0}→ ")
    }

    var body: some View {
        Text(verbatim: displayPath)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(2)
            .accessibilityLabel(menu.path.replacingOccurrences(of: " → ", with: ", "))
    }
}

struct CameraSteps: View {
    let home: Bool

    var body: some View {
        step(1, home ? "Turn on Wi-Fi Connect" : "Turn off Wi-Fi Connect") {
            CameraPath(home ? .wifiOn : .wifiOff)
        }
        if home {
            step(2, "Join your home Wi-Fi") {
                CameraPath(.accessPoint)
                Text("Choose your iPhone’s network on the Sony. Enter the Wi-Fi password and select OK twice.")
            }
            step(3, "Turn on Remote Shooting") { CameraPath(.remote) }
            step(4, "Find the camera IP address") { CameraPath(.address) }
        } else {
            step(2, "Turn on Remote Shooting") { CameraPath(.remote) }
            step(3, "Show the Wi-Fi password") { CameraPath(.directInfo) }
            step(4, "Join the Sony’s Wi-Fi on iPhone") {
                Text("Settings → Wi-Fi → Sony network")
                Text("Stay connected even if iOS reports no internet.")
            }
        }
    }

    private func step<Content: View>(_ index: Int, _ title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6, content: content)
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } label: {
            Label(title, systemImage: "\(index).circle")
        }
    }
}
