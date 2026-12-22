import SwiftUI

extension ShapeStyle where Self == Color {
    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static var deck: Color { adaptive(0x006b76, 0x78eff8) }
    static var backdrop: Color { adaptive(0xeff5f6, 0x080d0f) }
    static var card: Color { adaptive(0xffffff, 0x10181b) }
    static var detail: Color { adaptive(0x475e65, 0xa4b7bd) }
    static var hairline: Color { adaptive(0xd7e4e6, 0x243135) }
    static var controlFill: Color { adaptive(0xe8f2f3, 0x1e2c31) }
    static var accentStart: Color { adaptive(0x006975, 0x78eff8) }
    static var accentEnd: Color { adaptive(0x005561, 0x4fc6d1) }
    static var buttonInk: Color { adaptive(0xffffff, 0x041416) }
}

extension View {
    func deckPanel(radius: CGFloat = 20) -> some View {
        background(.card, in: .rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.hairline).allowsHitTesting(false) }
    }

    func deckList() -> some View {
        scrollContentBackground(.hidden).background(.backdrop)
    }
}

struct ConnectStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(enabled ? Color.buttonInk : .detail)
            .background {
                RoundedRectangle(cornerRadius: 16)
                    .fill(enabled ? AnyShapeStyle(LinearGradient(colors: [.accentStart, .accentEnd], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(Color.controlFill))
            }
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

struct DeckNotice: View {
    let text: String
    let symbol: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.deck)
            Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: dismiss) {
                Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.secondary)
                    .frame(minWidth: 38, minHeight: 44)
            }
            .accessibilityLabel("Dismiss message")
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 8)
        .background(.card, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.deck.opacity(0.4), lineWidth: 1))
        .onAppear { AccessibilityNotification.Announcement(text).post() }
    }
}

struct CheckDetails: View {
    let check: ApertureCheck

    var body: some View {
        Label(check.passed ? "Aperture verified" : "Check incomplete",
              systemImage: check.passed ? "checkmark.circle.fill" : "exclamationmark.triangle")
            .foregroundStyle(check.passed ? Color.green : .deck)
        Text(check.result).font(.subheadline)
        LabeledContent("Camera", value: check.model)
        LabeledContent("Connection", value: check.connection)
        LabeledContent("Tested", value: check.startedAt.formatted(date: .abbreviated, time: .shortened))
    }
}

struct AboutSection: View {
    var body: some View {
        Section("Camera Deck") {
            LabeledContent("Version", value: version)
            NavigationLink("Open source licenses") {
                ScrollView {
                    Text(licenses).textSelection(.enabled).font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .navigationTitle("Licenses").navigationBarTitleDisplayMode(.inline)
            }
        }
        .listRowBackground(Color.card)
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let release = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        guard let build = info?["CFBundleVersion"] as? String else { return release }
        return "\(release) (\(build))"
    }

    private var licenses: String {
        guard let url = Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "Camera Deck" }
        return text
    }
}
