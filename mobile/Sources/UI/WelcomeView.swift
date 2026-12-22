import SwiftUI

struct WelcomeView: View {
    let store: CameraStore
    @State private var sheet: Sheet?
    private enum Sheet: Int, Identifiable {
        case help, options
        var id: Int { rawValue }
    }

    private var connecting: Bool { store.phase != .welcome }

    var body: some View {
        GeometryReader { area in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(alignment: .center) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 18)
                                .fill(LinearGradient(colors: [.init(white: 0.19), .init(white: 0.065)], startPoint: .top, endPoint: .bottom))
                            Image(systemName: "viewfinder").font(.system(size: 42, weight: .light)).foregroundStyle(.white)
                            Image(systemName: "camera.aperture").font(.system(size: 26, weight: .medium)).foregroundStyle(.orange)
                        }
                        .frame(width: 66, height: 66).accessibilityHidden(true)
                        Spacer()
                        Button { sheet = .help } label: {
                            Image(systemName: "questionmark.circle").font(.title2)
                                .foregroundStyle(.deck).fontWeight(.medium).frame(width: 44, height: 44)
                                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        }
                        .accessibilityLabel("Connection help")
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Camera Deck").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                        Text("Control your Sony ZV-E10 II over Wi-Fi.").font(.body).foregroundStyle(.secondary)
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        step("1", "Prepare the Sony", "MENU → Network → Wi-Fi → Wi-Fi Connect → Off. This lets the camera host its own network.")
                        Divider().padding(.leading, 44)
                        step("2", "Turn on Remote Shooting", "Find it in Network → Cnct./Remote Sht. → Remote Shoot Function. Then select Wi-Fi Direct Info. → OK.")
                        Divider().padding(.leading, 44)
                        step("3", "Join on your iPhone", "Keep the password visible. In Settings → Wi-Fi, join the Sony network. Return here and allow Local Network.")
                    }
                    .padding(.horizontal, 18)
                    .background(.card, in: .rect(cornerRadius: 22))

                    if let message = store.message {
                        DeckNotice(text: message, symbol: "wifi.exclamationmark") { store.message = nil }
                    }
                    if let check = store.check, !check.passed && !connecting {
                        Label(check.result, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.deck).font(.subheadline)
                    }

                    VStack(spacing: 8) {
                        if connecting {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text(store.phase == .reconnecting ? "Reconnecting…" : "Connecting to camera…")
                                    .font(.headline)
                            }
                            .frame(maxWidth: .infinity, minHeight: 56)
                            Button("Cancel") { store.cancelConnection() }.frame(minHeight: 44)
                        } else {
                            Button { store.connectDirect() } label: {
                                Label("Connect Camera", systemImage: "wifi")
                            }
                            .buttonStyle(ConnectStyle())
                            Button { sheet = .options } label: {
                                Label("Connection options", systemImage: "slider.horizontal.3")
                                    .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                            }
                        }
                    }
                }
                .frame(maxWidth: 480, minHeight: max(0, area.size.height - 48), alignment: .center)
                .padding(.horizontal, 22).padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(.backdrop)
        .sheet(item: $sheet) { selected in
            switch selected {
            case .help: HelpView(store: store)
            case .options: OptionsView(store: store)
            }
        }
    }

    private func step(_ number: String, _ title: String, _ caption: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Text(number).font(.subheadline.bold()).frame(width: 31, height: 31)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(.deck).background(.deck.opacity(0.12), in: .circle)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.headline)
                Text(caption).font(.subheadline).foregroundStyle(.primary.opacity(0.68)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 4)
        }
        .accessibilityElement(children: .combine)
        .padding(.vertical, 17)
    }
}

private struct HelpView: View {
    let store: CameraStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                Section("On the Sony") {
                    Text("Close Creators’ App, Monitor & Control and other remote sessions. The camera accepts one Wi-Fi Direct controller at a time.")
                    Text("For a direct connection, turn off Wi-Fi Connect under Network → Wi-Fi. Leave Remote Shooting on, then open Wi-Fi Direct Info.")
                    Text("Keep Access Authen. enabled. If the camera requests authentication, use Connection options.")
                }
                Section("On the iPhone") {
                    Text("Keep the camera’s Wi-Fi selected even if iOS reports no internet. Turn off Personal Hotspot while connecting.")
                    Button("Open Camera Deck Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    Text("If automatic detection fails, find Router under Settings → Wi-Fi → ⓘ beside the Sony network. Enter that address in Connection options.")
                }
                Section("During a shoot") {
                    Text("To verify control, select A or M with the camera idle. Tap Check aperture control, then Run Check. The phone reads back one change and the return to your starting aperture.")
                    Text("In standby, Camera Deck requests control of the dials. Disconnect before changing networks so it can return control. Disconnecting never sends Stop. Always check recording on the Sony.")
                    Text("HDMI can stay connected to a capture card. Camera Deck sends commands directly over Wi-Fi.")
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
