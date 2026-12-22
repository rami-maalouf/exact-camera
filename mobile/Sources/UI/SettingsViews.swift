import SwiftUI

struct MoreView: View {
    let store: CameraStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Shooting") {
                    ForEach(Setting.secondary, id: \.self) { setting in
                        if let control = setting.control(in: store.snapshot), control.editable {
                            Picker(setting.title, selection: Binding(
                                get: { store.value(control).value },
                                set: { store.adjust(setting, to: $0) }
                            )) {
                                ForEach(control.stops) { stop in Text(stop.label).tag(stop.value) }
                            }
                            .disabled(!store.ready || !store.snapshot.hasControl)
                        } else {
                            LabeledContent(setting.title, value: setting.control(in: store.snapshot)?.current.label ?? "Unavailable")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .listRowBackground(Color.card)
                Section("Camera") {
                    LabeledContent("Model", value: store.identity?.model ?? "")
                    if let firmware = store.identity?.firmware, !firmware.isEmpty {
                        LabeledContent("Firmware", value: firmware)
                    }
                    LabeledContent("Connection", value: store.connection)
                    LabeledContent("Dial control", value: store.snapshot.hasControl ? "iPhone" : "Camera")
                    if store.snapshot.recording == 1 {
                        Label("Recording is active. Disconnecting won’t send Stop. Check the camera before leaving.", systemImage: "record.circle")
                            .font(.subheadline).foregroundStyle(.deck)
                    }
                    Button("Disconnect Camera", role: .destructive) {
                        dismiss()
                        store.disconnect()
                    }
                    .disabled(!store.ready)
                }
                .listRowBackground(Color.card)
                if let check = store.check {
                    Section("Latest check") { CheckDetails(check: check) }.listRowBackground(Color.card)
                }
                AppearanceSection()
                AboutSection()
            }
            .deckList()
            .navigationTitle("Camera settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct PresetsView: View {
    let store: CameraStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var selected: CameraPreset?
    @State private var removing: CameraPreset?
    @FocusState private var editing: Bool

    private var canSave: Bool {
        store.ready && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func save() {
        guard canSave else { return }
        store.savePreset(name: name)
        name = ""
        editing = false
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(CameraPreset.order, id: \.self) { setting in
                        if let control = setting.control(in: store.snapshot), control.editable || setting == .mode {
                            LabeledContent(setting.title, value: control.current.label).monospacedDigit()
                        }
                    }
                } header: {
                    Text("Current settings")
                }
                .listRowBackground(Color.card)
                Section {
                    TextField("Name, e.g. Livestream", text: $name)
                        .focused($editing).submitLabel(.done).onSubmit(save)
                        .onChange(of: name) { _, value in name = String(value.prefix(40)) }
                    Button("Save current settings", action: save).disabled(!canSave)
                } header: {
                    Text("New preset")
                } footer: {
                    Text("Presets stay on this iPhone. Focus, frame rate and stabilization stay unchanged.")
                }
                .listRowBackground(Color.card)
                if !store.availablePresets.isEmpty {
                    Section(store.snapshot.movieMode ? "Movie presets" : "Photo presets") {
                        ForEach(store.availablePresets) { preset in
                            Button { selected = preset } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(preset.name).font(.headline).foregroundStyle(Color.primary)
                                        Text(preset.detail).font(.subheadline).foregroundStyle(Color.secondary)
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(.secondary)
                                }
                            }
                            .disabled(!store.ready || !store.snapshot.isIdle)
                            .swipeActions(allowsFullSwipe: false) {
                                Button("Delete", role: .destructive) { removing = preset }
                            }
                        }
                    }
                    .listRowBackground(Color.card)
                }
                if !store.snapshot.isIdle { Text("You can apply presets in standby.").font(.footnote) }
                if let message = store.message { Text(message).font(.subheadline).foregroundStyle(.deck) }
            }
            .deckList()
            .navigationTitle("Presets").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .alert(item: $selected) { preset in
                Alert(title: Text("Apply “\(preset.name)”?"),
                      message: Text(preset.detail + "\n\nIf a setting is unavailable, earlier changes will remain on the camera."),
                      primaryButton: .default(Text("Apply")) { dismiss(); store.apply(preset) },
                      secondaryButton: .cancel())
            }
            .confirmationDialog("Delete this preset?", isPresented: Binding(get: { removing != nil }, set: {
                if !$0 { removing = nil }
            }), titleVisibility: .visible, presenting: removing) { preset in
                Button("Delete “\(preset.name)”", role: .destructive) { store.deletePreset(preset.id) }
            }
        }
    }
}
