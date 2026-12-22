import SwiftUI

struct DeckView: View {
    let store: CameraStore
    @Environment(\.dynamicTypeSize) private var size
    @State private var sheet: Sheet?
    @State private var fullScreen = false
    @State private var verification: CheckRequest?

    private enum Sheet: Int, Identifiable {
        case settings, presets
        var id: Int { rawValue }
    }

    private struct CheckRequest: Identifiable {
        let id = UUID()
        let start: Stop
        let next: Stop
    }

    var body: some View {
        NavigationStack {
            GeometryReader { area in
                if area.size.width > area.size.height && area.size.width >= 630 && !size.isAccessibilitySize {
                    HStack(spacing: 16) {
                        VStack(spacing: 6) {
                            picture
                            commandBar
                        }
                        ScrollView { settings }
                            .frame(width: min(350, area.size.width * 0.45))
                    }
                    .padding(.horizontal, 12)
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            picture.frame(height: min((area.size.width - 28) * 0.65, area.size.height * 0.32))
                            commandBar
                            settings
                        }
                        .padding(.horizontal, 14).padding(.bottom, 16)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .navigationTitle(store.phase == .closing ? "Disconnecting…" : store.identity?.model ?? "Camera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let battery = store.snapshot.battery {
                    if #available(iOS 26, *) {
                        ToolbarItem(placement: .topBarLeading) { batteryLevel(battery) }
                            .sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .topBarLeading) { batteryLevel(battery) }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Camera settings", systemImage: "slider.horizontal.3") { sheet = .settings }
                        .disabled(!store.interactive)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let message = store.message {
                DeckNotice(text: message, symbol: "info.circle") { store.message = nil }
                    .padding(.horizontal, 14).padding(.vertical, 8)
            }
        }
        .overlay {
            if let progress = store.progress {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(progress).font(.subheadline.weight(.medium))
                }
                .padding().background(.regularMaterial, in: .rect(cornerRadius: 16)).padding()
            }
        }
        .sheet(item: $sheet) { item in
            switch item {
            case .presets: PresetsView(store: store)
            case .settings: MoreView(store: store).modifier(DeckTheme())
            }
        }
        .alert(item: $verification) { request in
            Alert(
                title: Text("Check aperture control?"),
                message: Text("The lens will move from \(request.start.label) to \(request.next.label) and back. Keep the camera idle and connected."),
                primaryButton: .default(Text("Run Check")) { store.verify((request.start, request.next)) },
                secondaryButton: .cancel())
        }
        .fullScreenCover(isPresented: $fullScreen) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                LivePicture(finder: store.finder, retry: store.retryPreview)
                HStack {
                    recordingBadge
                    Spacer()
                    Button { fullScreen = false } label: {
                        Image(systemName: "xmark").font(.headline)
                    }
                    .buttonBorderShape(.circle).controlSize(.large).cameraButton()
                    .tint(.white).environment(\.colorScheme, .dark).accessibilityLabel("Exit full screen")
                }
                .padding()
            }
        }
    }

    private func batteryLevel(_ percent: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "battery.\(min(4, (percent + 12) / 25) * 25)percent")
            Text("\(percent)%").monospacedDigit()
        }
        .font(.footnote.weight(.medium)).foregroundStyle(percent < 15 ? Color.red : .primary)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge).fixedSize()
        .accessibilityElement(children: .ignore).accessibilityLabel("Camera battery \(percent) percent")
    }

    @ViewBuilder private var recordingBadge: some View {
        if store.snapshot.recording == 1 {
            Label("REC", systemImage: "record.circle.fill").font(.caption.bold())
                .padding(.horizontal, 10).padding(.vertical, 6)
                .foregroundStyle(.white).background(.red, in: .capsule)
                .accessibilityLabel("Recording")
        }
    }

    private var picture: some View {
        LivePicture(finder: store.finder, retry: store.retryPreview)
            .overlay(alignment: .topLeading) { recordingBadge.padding(12) }
            .overlay(alignment: .bottomTrailing) {
                Button { fullScreen = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.subheadline.bold())
                }
                .buttonBorderShape(.circle).controlSize(.large).cameraButton().padding(8)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .tint(.white).environment(\.colorScheme, .dark).accessibilityLabel("Full screen preview")
            }
            .clipShape(.rect(cornerRadius: 20))
    }

    private var commandBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                modeMenu.fixedSize()
                presets.fixedSize()
                Spacer(minLength: 0)
                record.fixedSize()
            }
            HStack(spacing: 6) {
                modeMenu.fixedSize()
                presets.labelStyle(.iconOnly).fixedSize()
                Spacer(minLength: 0)
                record.fixedSize()
            }
            VStack(spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack { modeMenu; Spacer(); presets }
                    VStack { modeMenu; presets }
                }
                record
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .controlSize(.large)
        .cameraButton()
    }

    @ViewBuilder private var modeMenu: some View {
        if let mode = Setting.mode.control(in: store.snapshot) {
            Menu {
                ForEach(mode.stops) { stop in
                    Button { store.adjust(.mode, to: stop.value) } label: {
                        if stop == mode.current {
                            Label(modeName(stop.label), systemImage: "checkmark")
                        } else {
                            Text(modeName(stop.label))
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(store.value(mode).label).font(.headline.bold())
                    Image(systemName: mode.editable ? "chevron.down" : "lock.fill").font(.caption.weight(.bold))
                }
                .foregroundStyle(.deck)
            }
            .disabled(!store.ready || !mode.editable || !store.snapshot.hasControl)
            .accessibilityLabel("Exposure mode")
            .accessibilityValue(modeName(mode.current.label))
        }
    }

    private func modeName(_ value: String) -> String {
        ["P": "P · Program", "A": "A · Aperture priority", "S": "S · Shutter priority",
         "M": "M · Manual", "Auto": "Auto"][value] ?? value
    }

    private var presets: some View {
        Button { sheet = .presets } label: {
            Label("Presets", systemImage: "square.stack")
                .font(.subheadline.weight(.medium))
        }
        .disabled(!store.ready || !store.snapshot.hasControl)
    }

    @ViewBuilder private var record: some View {
        let recording = store.snapshot.recording == 1
        if let identity = store.identity, identity.movie {
            Button { store.record(start: !recording) } label: {
                HStack(spacing: 8) {
                    ZStack {
                        Circle().strokeBorder(.red, lineWidth: 2).frame(width: 24, height: 24)
                        RoundedRectangle(cornerRadius: recording ? 3 : 9).fill(.red)
                            .frame(width: recording ? 10 : 16, height: recording ? 10 : 16)
                    }
                    Text(recording ? "Stop" : "Record").font(.subheadline.bold())
                }
            }
            .disabled(!store.ready || !identity.canRecord(start: !recording, in: store.snapshot))
            .accessibilityLabel(recording ? "Stop recording" : "Start recording")
        } else if recording {
            Label("Recording", systemImage: "record.circle").foregroundStyle(.red)
        }
    }

    private var settings: some View {
        VStack(spacing: 12) {
            if !store.snapshot.hasControl {
                VStack(alignment: .leading, spacing: 6) {
                    if store.snapshot.canClaim {
                        Button { store.claim() } label: {
                            Text("Enable remote controls").frame(minHeight: 44).contentShape(.rect)
                        }
                        .disabled(!store.ready)
                    } else if store.snapshot.recording == 1 {
                        Text("Dials locked while recording.").font(.subheadline)
                    } else {
                        Text("Check Remote Shooting and the camera’s standby state.").font(.subheadline)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            VStack(spacing: 0) {
                ForEach(Setting.sliders, id: \.self) { setting in
                    if setting != .aperture { Divider().padding(.horizontal, 16) }
                    ExposureRow(store: store, setting: setting)
                }
            }
            .padding(.vertical, 6)
            if store.snapshot.hasControl { testButton }
        }
        .padding(.vertical, 2)
    }

    private var testButton: some View {
        Button {
            if let stops = store.testStops {
                verification = CheckRequest(start: stops.0, next: stops.1)
            } else {
                store.message = store.snapshot.isIdle ? CameraError.lockAperture.localizedDescription
                    : CameraError.checkRecording.localizedDescription
            }
        } label: {
            Label(store.verifiedThisSession ? "Aperture verified" : "Check aperture control",
                  systemImage: store.verifiedThisSession ? "checkmark.circle.fill" : "camera.aperture")
                .font(.subheadline)
        }
        .disabled(!store.ready)
    }
}

private struct LivePicture: View {
    let finder: Viewfinder
    let retry: () -> Void

    var body: some View {
        ZStack {
            Color.black
            if let image = finder.image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                    .accessibilityLabel("Live camera preview")
            } else if finder.unavailable {
                VStack(spacing: 10) {
                    Label("Preview unavailable", systemImage: "video.slash")
                        .font(.subheadline.weight(.medium))
                    Button("Retry preview", action: retry).buttonStyle(.bordered)
                }
                .foregroundStyle(.white).tint(.white)
            } else {
                ProgressView("Opening live view…").tint(.white).foregroundStyle(.white)
            }
        }
    }
}
