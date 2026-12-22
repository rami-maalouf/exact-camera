import SwiftUI

extension ShapeStyle where Self == Color {
    static var deck: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 1, green: 0.69, blue: 0.26, alpha: 1)
                : UIColor(red: 0.71, green: 0.29, blue: 0.035, alpha: 1)
        })
    }

    static var backdrop: Color { Color(uiColor: .systemGroupedBackground) }
    static var card: Color { Color(uiColor: .secondarySystemGroupedBackground) }
}

struct ConnectStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 56)
            .foregroundStyle(Color(red: 0.15, green: 0.09, blue: 0.02))
            .background(Color(red: 1, green: 0.68, blue: 0.24), in: .rect(cornerRadius: 18))
            .opacity(configuration.isPressed ? 0.72 : (enabled ? 1 : 0.52))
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
