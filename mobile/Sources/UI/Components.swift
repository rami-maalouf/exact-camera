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
}

extension View {
    @ViewBuilder func cameraButton() -> some View {
        if #available(iOS 26, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
    }

    @ViewBuilder func connectStyle() -> some View {
        if #available(iOS 26, *) {
            buttonStyle(.glassProminent).controlSize(.large)
        } else {
            buttonStyle(.borderedProminent).controlSize(.large)
        }
    }
}

struct ConnectButton: View {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    var title = "Connect Camera"
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.headline).frame(maxWidth: .infinity)
                .foregroundStyle(enabled ? (scheme == .dark ? Color.black : .white) : .secondary)
        }
        .connectStyle()
        .padding(.horizontal, 20).padding(.vertical, 8)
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
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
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
    @State private var showingIntroduction = false

    var body: some View {
        Section("Camera Deck") {
            Button("About Camera Deck") { showingIntroduction = true }
                .sheet(isPresented: $showingIntroduction) {
                    IntroductionView(actionTitle: "Done") { showingIntroduction = false }
                        .modifier(DeckTheme())
                }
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
