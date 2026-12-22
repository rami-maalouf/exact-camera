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
        NavigationStack {
            Form {
                Picker("Connection", selection: Binding(get: { store.homeSelected }, set: { home in
                    store.pauseAutomatic()
                    store.message = nil
                    store.homeSelected = home
                })) {
                    Text("Camera Wi-Fi").tag(false)
                    Text("Home Wi-Fi").tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(connecting || store.managingHome)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                if let message = store.message {
                    DeckNotice(text: message, symbol: "wifi.exclamationmark") { store.message = nil }
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                if let check = store.check, !check.passed && !connecting {
                    Label(check.result, systemImage: "exclamationmark.triangle").font(.subheadline)
                }

                if !store.homeSelected || needsSetup {
                    Section {
                        CameraSteps(home: store.homeSelected).id(store.homeSelected)
                    }
                } else if let camera = store.savedCamera {
                    Section {
                        Button { present(.manage) } label: {
                            HStack {
                                Label(camera.model, systemImage: "camera")
                                Spacer()
                                Image(systemName: "info.circle")
                            }
                        }
                        .accessibilityLabel("Manage Camera")
                        .accessibilityValue(camera.model)
                        .disabled(connecting || store.managingHome)
                    }
                } else if !store.managingHome {
                    Text("Unlock your iPhone to use the saved camera.")
                }
            }
            .navigationTitle("Camera Deck")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Connection help", systemImage: "questionmark") { present(.help) }
                        .disabled(connecting || store.managingHome)
                }
            }
            .safeAreaInset(edge: .bottom) { actions }
        }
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

    @ViewBuilder private var actions: some View {
        if store.managingHome {
            ProgressView().accessibilityLabel("Checking Keychain")
        } else if connecting {
            HStack(spacing: 16) {
                ProgressView(store.phase == .reconnecting ? "Reconnecting…" : "Connecting…")
                Button("Cancel") { store.cancelConnection() }.cameraButton()
            }
            .padding(.vertical, 8)
        } else {
            VStack(spacing: 0) {
                ConnectButton(title: needsSetup ? "Set Up Home Wi-Fi" : "Connect Camera") {
                    if needsSetup { present(.options) }
                    else if store.homeSelected { store.connectSaved() }
                    else { store.connectDirect() }
                }
                if !store.homeSelected {
                    Button("Connection options") { present(.options) }.frame(minHeight: 44)
                } else if !needsSetup && store.savedCamera == nil {
                    Button("Manage Camera") { present(.manage) }.frame(minHeight: 44)
                }
            }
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
                Section {
                    DisclosureGroup("Home Wi-Fi setup") { CameraSteps(home: true) }
                    DisclosureGroup("Camera Wi-Fi setup") { CameraSteps(home: false) }
                    DisclosureGroup("Can’t connect?") {
                        Text("Wake the camera and close other camera remotes.")
                        Text("Home Wi-Fi requires both devices on the same network. If the IP changed, tap the saved camera to update it.")
                        Text("For Camera Wi-Fi, check Settings → Wi-Fi → ⓘ beside the Sony network → Router. Enter that address in Connection options.")
                        Button("Open Camera Deck Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                    }
                    DisclosureGroup("During a shoot") {
                        Text("To test aperture control, choose A or M while the camera is idle.")
                        Text("Disconnect before switching networks to release the dials. Recording continues until you stop it.")
                    }
                }
                if let check = store.check { Section("Latest check") { CheckDetails(check: check) } }
                AboutSection()
            }
            .navigationTitle("Connection help")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
