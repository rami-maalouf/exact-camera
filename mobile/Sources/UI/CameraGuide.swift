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
        .listRowBackground(Color.card)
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
            .foregroundStyle(.deck)
            .fixedSize(horizontal: false, vertical: true)
            .lineSpacing(2)
            .accessibilityLabel(menu.path.replacingOccurrences(of: " → ", with: ", "))
    }
}

struct CameraLocation: View {
    let menu: CameraMenu
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("ON YOUR SONY", systemImage: "camera")
                .font(.system(.caption, design: .monospaced, weight: .semibold))
                .foregroundStyle(.detail)
            CameraPath(menu)
            Text(caption).font(.subheadline).foregroundStyle(.detail)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct CameraSteps: View {
    let home: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            step(1, home ? "Turn on Wi-Fi" : "Use the camera’s network", home ? .wifiOn : .wifiOff)
            if home {
                step(2, "Choose your home Wi-Fi", .accessPoint, "Choose the same network as your iPhone. Enter its password on the Sony and select OK twice.")
                step(3, "Enable remote control", .remote)
                step(4, "Find the camera IP address", .address)
            } else {
                step(2, "Enable remote control", .remote)
                step(3, "Show the network password", .directInfo)
                step(4, "Join on your iPhone", nil, "Settings → Wi-Fi → Select the Sony network. Stay connected even if iOS reports no internet.")
            }
        }
    }

    @ViewBuilder private func step(_ index: Int, _ title: String, _ menu: CameraMenu?, _ caption: String? = nil) -> some View {
        if index != 1 { Divider().padding(.leading, 39) }
        HStack(alignment: .top, spacing: 11) {
            Text("\(index)").font(.system(.subheadline, design: .monospaced, weight: .bold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 28, height: 28).foregroundStyle(.deck)
                .background(.deck.opacity(0.11), in: .circle)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                if let menu { CameraPath(menu) }
                if let caption {
                    Text(caption).font(.subheadline).foregroundStyle(.detail)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 2)
        }
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }
}
