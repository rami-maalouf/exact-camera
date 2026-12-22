import SwiftUI

struct OptionsView: View {
    let store: CameraStore
    let direct: Bool
    @Environment(\.dismiss) private var dismiss
    private enum Field { case host, user, password }
    @FocusState private var focused: Field?
    @State private var authenticated = false
    @State private var host = ""
    @State private var user = ""
    @State private var password = ""
    @State private var pin: String?
    @State private var verified = false
    @State private var checking = false
    @State private var failure: String?
    @State private var remember = false
    @State private var automatic = true

    private var needsLogin: Bool { !direct || authenticated }
    private var address: String? { Destination.ipv4(host) }
    private var complete: Bool {
        address != nil && !checking && (!needsLogin || (pin != nil && verified && !user.isEmpty && !password.isEmpty))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if !direct {
                        CameraLocation(menu: .address, caption: "Enter the IP address shown here. Keep your iPhone on the same Wi-Fi.")
                    }
                    TextField("Camera IP address", text: $host)
                        .keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
                        .accessibilityLabel("Camera IP address")
                        .focused($focused, equals: .host).submitLabel(.done)
                        .onSubmit { focused = nil }
                    if direct { Toggle("Use access authentication", isOn: $authenticated) }
                } header: {
                    Text(direct ? "Camera Wi-Fi" : "Camera IP address")
                } footer: {
                    if !host.isEmpty && address == nil && focused != .host {
                        Text("Use four numbers separated by dots, such as 192.168.1.40.").foregroundStyle(.deck)
                    } else if direct {
                        Text("On your iPhone, open Settings → Wi-Fi → ⓘ beside the Sony network → Router. Enter that address above.")
                    }
                }
                .listRowBackground(Color.card)
                .disabled(checking)
                if needsLogin { fingerprint }
                if let failure {
                    Section { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.deck) }
                }
            }
            .deckList()
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { if !needsLogin { connectButton } }
            .navigationTitle(direct ? "Connection options" : "Set Up Home Wi-Fi").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .navigationDestination(isPresented: $verified) { signIn }
            .onAppear { if direct && host.isEmpty { host = store.route.gateway ?? WiFiRoute.suggestion() ?? "" } }
            .onChange(of: host) { _, _ in reset() }
            .onChange(of: authenticated) { _, _ in reset() }
        }
    }

    private var connectButton: some View {
        Button { connect() } label: { Label("Connect Camera", systemImage: "wifi") }
            .buttonStyle(ConnectStyle())
            .disabled(!complete)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.backdrop)
    }

    private var fingerprint: some View {
        Section {
            CameraLocation(menu: .credentials, caption: "Compare the entire fingerprint. Continue only if it matches the one on your Sony.")
            if let pin {
                // allow line breaks without inserting hyphens into the fingerprint.
                Text(verbatim: pin.map(String.init).joined(separator: "\u{200B}"))
                    .font(.system(.subheadline, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(verbatim: pin))
                Button { verified = true } label: {
                    HStack {
                        Text("Matches my camera")
                        Spacer()
                        Image(systemName: "chevron.forward").font(.footnote.bold())
                    }
                }
            } else if checking {
                HStack { ProgressView(); Text("Reading fingerprint…") }
            } else {
                Button("Read camera fingerprint") { readKey() }.disabled(address == nil)
            }
        } header: {
            Text("Verify camera")
        }
        .listRowBackground(Color.card)
    }

    private var signIn: some View {
        Form {
            Section {
                CameraLocation(menu: .credentials, caption: "Use the camera user and password shown here. Your Wi-Fi password is separate.")
                TextField("User", text: $user).textContentType(.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused, equals: .user).submitLabel(.next)
                    .onSubmit { focused = .password }
                SecureField("Password", text: $password).textContentType(.password)
                    .focused($focused, equals: .password).submitLabel(.done)
                    .onSubmit { focused = nil }
            } footer: {
                if direct { Text("Your sign-in is used for this session only.") }
            }
            .listRowBackground(Color.card)
            if !direct {
                Section {
                    Toggle("Remember this camera", isOn: $remember)
                    if remember { Toggle("Connect on open", isOn: $automatic) }
                } footer: {
                    Text(remember
                         ? "Camera Deck saves the verified sign-in in this iPhone’s Keychain. It only connects while open."
                         : "Your sign-in is used for this session only.")
                }
                .listRowBackground(Color.card)
            }
        }
        .deckList()
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { connectButton }
        .navigationTitle("Camera Sign-In")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Cancel") { dismiss() } } }
    }

    private func reset() {
        pin = nil
        verified = false
        user = ""
        password = ""
        remember = false
        automatic = true
        failure = nil
    }

    private func readKey() {
        guard let address else { return }
        focused = nil
        checking = true
        failure = nil
        Task {
            defer { checking = false }
            do { pin = try await WireLink.key(for: address) }
            catch { failure = error.localizedDescription }
        }
    }

    private func connect() {
        guard complete, let address else { return }
        var login: CameraLogin?
        if needsLogin {
            guard let pin, verified else { return }
            login = CameraLogin(user: user, password: password, fingerprint: pin)
        }
        let preference: HomePreference = !remember || direct ? .once : (automatic ? .automatic : .manual)
        store.connect(Destination(address: address, login: login, direct: direct), remember: preference)
        user = ""
        password = ""
        dismiss()
    }
}

struct SavedCameraView: View {
    let store: CameraStore
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var confirming = false
    private var address: String? { Destination.ipv4(host) }

    var body: some View {
        NavigationStack {
            Form {
                if let camera = store.savedCamera {
                    Section {
                        LabeledContent("Camera", value: camera.model)
                        LabeledContent("Saved address", value: camera.address)
                        Toggle("Connect on open", isOn: Binding(
                            get: { store.homePreference == .automatic },
                            set: { store.setAutomatic($0) }
                        ))
                    } footer: {
                        Text("When you launch Camera Deck on the same network, it tries the saved camera once. Disconnect or Cancel keeps it idle until you connect or relaunch.")
                    }
                    .listRowBackground(Color.card)
                    Section {
                        CameraLocation(menu: .address, caption: "If your router assigned a new IP address, enter it below.")
                        TextField("New IP address", text: $host)
                            .keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
                            .submitLabel(.done)
                        Button("Connect at New Address") {
                            guard let address else { return }
                            store.connectSaved(at: address)
                            dismiss()
                        }
                        .disabled(address == nil || address == camera.address)
                    } header: {
                        Text("Update address")
                    } footer: {
                        Text("Camera Deck saves the new address only after verifying the same camera.")
                    }
                    .listRowBackground(Color.card)
                }
                Section {
                    Button("Forget Camera", role: .destructive) { confirming = true }
                } footer: {
                    Text("Use this if you changed the camera’s sign-in or want to set up another camera.")
                }
                .listRowBackground(Color.card)
            }
            .deckList()
            .navigationTitle("Manage Camera").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Remove this camera’s address and sign-in from this iPhone? Your presets and latest check will stay.",
                                isPresented: $confirming, titleVisibility: .visible) {
                Button("Forget Camera", role: .destructive) {
                    store.forgetCamera()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}
