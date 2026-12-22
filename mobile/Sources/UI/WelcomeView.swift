import SwiftUI

struct WelcomeView: View {
    let store: CameraStore
    @State private var sheet: Sheet?
    private enum Sheet: Int, Identifiable {
        case help, options, manage
        var id: Int { rawValue }
    }

    private var connecting: Bool { store.phase != .welcome }
    private var needsSetup: Bool { store.homeSelected && store.homePreference == .once }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image("DeckMark").resizable().frame(width: 54, height: 54)
                        .clipShape(.rect(cornerRadius: 14)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Camera Deck").font(.system(.title, design: .rounded, weight: .bold))
                            .accessibilityAddTraits(.isHeader)
                        Text("SONY ZV-E10 II").font(.system(.caption, design: .monospaced, weight: .semibold))
                            .tracking(1.2).foregroundStyle(.detail)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    Spacer(minLength: 0)
                    Button { present(.help) } label: {
                        Image(systemName: "questionmark.circle").font(.title2)
                            .frame(width: 44, height: 44).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    }
                    .accessibilityLabel("Connection help")
                    .disabled(connecting || store.managingHome)
                }
                VStack(alignment: .leading, spacing: 10) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { route(home: false); route(home: true) }
                        VStack(spacing: 8) { route(home: false); route(home: true) }
                    }
                    .disabled(connecting || store.managingHome)
                    Text(store.homeSelected ? "Stay on your usual Wi-Fi and keep internet access."
                         : "Join the Sony’s Wi-Fi when you’re away from home.")
                        .font(.subheadline).foregroundStyle(.detail)
                }
                if let message = store.message {
                    DeckNotice(text: message, symbol: "wifi.exclamationmark") { store.message = nil }
                }
                if let check = store.check, !check.passed && !connecting {
                    Label(check.result, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.deck).font(.subheadline)
                }
                instructions
                    .padding(.horizontal, 15)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .deckPanel()
                actions
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, 18).padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(.backdrop)
        .sheet(item: $sheet) { selected in
            switch selected {
            case .help: HelpView(store: store).modifier(DeckTheme())
            case .options: OptionsView(store: store, direct: !store.homeSelected)
            case .manage: SavedCameraView(store: store)
            }
        }
    }

    private func present(_ page: Sheet) {
        store.pauseAutomatic()
        sheet = page
    }

    private func route(home: Bool) -> some View {
        let selected = store.homeSelected == home
        return Button {
            guard !selected else { return }
            store.pauseAutomatic()
            store.message = nil
            store.homeSelected = home
        } label: {
            Label(home ? "Home Wi-Fi" : "Camera Wi-Fi", systemImage: home ? "house" : "camera")
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(selected ? Color.deck : .detail)
                .background(selected ? Color.deck.opacity(0.1) : .card, in: .rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Color.deck : .hairline) }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var actions: some View {
        VStack(spacing: 8) {
            if store.managingHome {
                ProgressView("Checking Keychain…").frame(maxWidth: .infinity, minHeight: 56)
            } else if connecting {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(store.phase == .reconnecting ? "Reconnecting…" : "Connecting to camera…")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 56)
                Button("Cancel") { store.cancelConnection() }.frame(minHeight: 44)
            } else {
                Button {
                    if needsSetup { present(.options) }
                    else if store.homeSelected { store.connectSaved() }
                    else { store.connectDirect() }
                } label: {
                    Label(needsSetup ? "Set Up Home Wi-Fi" : "Connect Camera", systemImage: "wifi")
                }
                .buttonStyle(ConnectStyle())
                if !needsSetup {
                    Button { present(store.homeSelected ? .manage : .options) } label: {
                        Label(store.homeSelected ? "Manage Camera" : "Connection options", systemImage: "slider.horizontal.3")
                            .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
            }
        }
    }

    @ViewBuilder private var instructions: some View {
        if !store.homeSelected || needsSetup {
            CameraSteps(home: store.homeSelected)
        } else if let camera = store.savedCamera {
            VStack(alignment: .leading, spacing: 10) {
                Label(camera.model, systemImage: "camera.fill").font(.title3.bold())
                Text(camera.address).font(.system(.body, design: .monospaced)).foregroundStyle(.detail)
                Divider().padding(.vertical, 4)
                Label(store.homePreference == .automatic ? "Connects on launch" : "Tap to connect", systemImage: "key.fill")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.deck)
                Text("Keep the Sony awake on your home Wi-Fi. Camera Deck can’t switch it on.")
                    .foregroundStyle(.detail).font(.subheadline)
            }
            .padding(.vertical, 22)
        } else {
            Text("Unlock this iPhone to use your saved camera.").padding(.vertical, 18)
        }
    }
}

private struct HelpView: View {
    let store: CameraStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private func location(_ title: String, _ menu: CameraMenu) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            CameraPath(menu)
        }
        .padding(.vertical, 4).accessibilityElement(children: .combine)
    }

    var body: some View {
        NavigationStack {
            List {
                AppearanceSection()
                Section("Find it on your Sony") {
                    location("Camera IP address", .address)
                    location("Fingerprint, user and password", .credentials)
                    DisclosureGroup("Enable access authentication") { CameraPath(.authentication) }
                }
                .listRowBackground(Color.card)
                Section("Home Wi-Fi") {
                    DisclosureGroup("Home Wi-Fi setup") { CameraSteps(home: true) }
                    Text("Remember the camera to sign in faster. If the router changes its address, use Manage Camera. You can reserve the camera’s address in your router settings.")
                    Text("The camera must be awake. If you use USB power, the Sony’s power save timer is disabled. Disconnecting ends the session and leaves the camera powered on.")
                }
                .listRowBackground(Color.card)
                Section("On the Sony") {
                    Text("Close Creators’ App, Monitor & Control and other remote sessions. The camera accepts one Wi-Fi Direct controller at a time.")
                    DisclosureGroup("Camera Wi-Fi setup") { CameraSteps(home: false) }
                    Text("Keep Access Authen. enabled. If the camera requests authentication, use Connection options.")
                }
                .listRowBackground(Color.card)
                Section("On the iPhone") {
                    Text("Keep the camera’s Wi-Fi selected even if iOS reports no internet. Turn off Personal Hotspot while connecting.")
                    Button("Open Camera Deck Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    Text("If automatic detection fails, find Router under Settings → Wi-Fi → ⓘ beside the Sony network. Enter that address in Connection options.")
                }
                .listRowBackground(Color.card)
                Section("During a shoot") {
                    Text("To verify control, select A or M with the camera idle. Tap Check aperture control, then Run Check. The phone reads back one change and the return to your starting aperture.")
                    Text("In standby, Camera Deck requests control of the dials. Disconnect before changing networks so it can return control. Disconnecting never sends Stop. Always check recording on the Sony.")
                    Text("HDMI can stay connected to a capture card. Camera Deck sends commands directly over Wi-Fi.")
                }
                .listRowBackground(Color.card)
                if let check = store.check { Section("Latest check") { CheckDetails(check: check) }.listRowBackground(Color.card) }
                AboutSection()
            }
            .deckList()
            .navigationTitle("Connection help")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
