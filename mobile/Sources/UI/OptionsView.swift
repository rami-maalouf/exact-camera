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
                    } else {
                        Text(direct
                             ? "Join the camera’s network in Settings. Use the Router address shown under Wi-Fi network details."
                             : "On your Sony, open Network → Wi-Fi → Display Wi-Fi Info.")
                    }
                }
                .disabled(checking)
                if needsLogin { fingerprint }
                if let failure {
                    Section { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.deck) }
                }
            }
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
            .background(.bar)
    }

    private var fingerprint: some View {
        Section {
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
        } footer: {
            Text("On the Sony, open Network → Network Option → Access Authen. Info. Compare the full fingerprint.")
        }
    }

    private var signIn: some View {
        Form {
            Section {
                TextField("User", text: $user).textContentType(.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .focused($focused, equals: .user).submitLabel(.next)
                    .onSubmit { focused = .password }
                SecureField("Password", text: $password).textContentType(.password)
                    .focused($focused, equals: .password).submitLabel(.done)
                    .onSubmit { focused = nil }
            } header: {
                Text("Camera credentials")
            } footer: {
                Text("Enter the user and password shown in Access Authen. Info.")
                if direct { Text("Your sign-in is used for this session only.") }
            }
            if !direct {
                Section {
                    Toggle("Remember this camera", isOn: $remember)
                    if remember { Toggle("Connect on open", isOn: $automatic) }
                } footer: {
                    Text(remember
                         ? "Camera Deck saves the verified sign-in in this iPhone’s Keychain. It only connects while open."
                         : "Your sign-in is used for this session only.")
                }
            }
        }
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
                    Section {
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
                        Text("If the address changed, enter the new one from Display Wi-Fi Info. Camera Deck only updates it after verifying the same camera.")
                    }
                }
                Section {
                    Button("Forget Camera", role: .destructive) { confirming = true }
                } footer: {
                    Text("Use this if you changed the camera’s sign-in or want to set up another camera.")
                }
            }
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
