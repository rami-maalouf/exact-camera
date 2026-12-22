import SwiftUI

struct OptionsView: View {
    let store: CameraStore
    @Environment(\.dismiss) private var dismiss
    @State private var direct = true
    @State private var authenticated = false
    @State private var host = ""
    @State private var user = ""
    @State private var password = ""
    @State private var pin: String?
    @State private var verified = false
    @State private var checking = false
    @State private var failure: String?

    private var needsLogin: Bool { !direct || authenticated }
    private var address: String { host.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var complete: Bool {
        !address.isEmpty && !checking && (!needsLogin || (pin != nil && verified && !user.isEmpty && !password.isEmpty))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Network", selection: $direct) {
                        Text("Camera Wi-Fi").tag(true)
                        Text("Shared Wi-Fi").tag(false)
                    }
                    .pickerStyle(.segmented)
                    TextField("Camera IP address", text: $host)
                        .keyboardType(.decimalPad).autocorrectionDisabled()
                        .accessibilityLabel("Camera IP address")
                    if direct { Toggle("Use access authentication", isOn: $authenticated) }
                } header: {
                    Text("Connection")
                } footer: {
                    Text(direct
                         ? "Join the camera’s network in Settings. Use the Router address shown under Wi-Fi network details."
                         : "Connect both devices to the same Wi-Fi. Find the camera’s IP in Network → Wi-Fi → Display Wi-Fi Info.")
                }
                .disabled(checking)
                if needsLogin { login }
                if let failure {
                    Section { Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.deck) }
                }
                Section {
                    Button("Connect Camera") { connect() }
                        .disabled(!complete)
                } footer: {
                    if needsLogin { Text("Only this session uses your sign-in details. They aren’t saved on this iPhone.") }
                }
            }
            .navigationTitle("Connection options").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { host = store.route.gateway ?? WiFiRoute.suggestion() ?? "" }
            .onChange(of: direct) { _, value in
                host = value ? store.route.gateway ?? WiFiRoute.suggestion() ?? "" : ""
                reset()
            }
            .onChange(of: host) { _, _ in reset() }
            .onChange(of: authenticated) { _, _ in reset() }
        }
    }

    @ViewBuilder private var login: some View {
        Section {
            if let pin {
                Text(pin).font(.system(.footnote, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Matches my camera", isOn: $verified)
            } else if checking {
                HStack { ProgressView(); Text("Reading fingerprint…") }
            } else {
                Button("Read camera fingerprint") { readKey() }.disabled(address.isEmpty)
            }
        } header: {
            Text("Verify camera")
        } footer: {
            Text("On your Sony, open Network → Network Option → Access Authen. Info. Compare the entire fingerprint before signing in.")
        }

        if verified && pin != nil {
            Section("Camera sign-in") {
                TextField("User", text: $user).textContentType(.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password", text: $password).textContentType(.password)
            }
        }
    }

    private func reset() {
        pin = nil
        verified = false
        user = ""
        password = ""
        failure = nil
    }

    private func readKey() {
        checking = true
        failure = nil
        Task {
            defer { checking = false }
            do { pin = try await WireLink.key(for: address) }
            catch { failure = error.localizedDescription }
        }
    }

    private func connect() {
        guard complete else { return }
        var login: CameraLogin?
        if needsLogin {
            guard let pin, verified else { return }
            login = CameraLogin(user: user, password: password, fingerprint: pin)
        }
        store.connect(Destination(address: address, login: login, direct: direct))
        reset()
        dismiss()
    }
}
