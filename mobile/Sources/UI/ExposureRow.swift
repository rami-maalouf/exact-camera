import SwiftUI

struct ExposureRow: View {
    let store: CameraStore
    let setting: Setting
    @Environment(\.dynamicTypeSize) private var size
    @State private var dragged: Stop?
    @State private var previousManual: UInt64?
    @State private var tick = 0

    var body: some View {
        let control = setting.control(in: store.snapshot)
        let selected = control.map { dragged ?? store.value($0) }
        let editable = control?.editable == true && store.snapshot.hasControl
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    title
                    if !editable { lock }
                    Spacer(minLength: 4)
                    if let control, let selected, editable { quick(control, selected) }
                    readout(selected)
                }
                .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        HStack { title; Spacer(); readout(selected) }
                        VStack(alignment: .leading) { title; readout(selected) }
                    }
                    if !editable { lock }
                    if let control, let selected, editable { quick(control, selected) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 18)
            .frame(minHeight: editable ? 30 : 50)

            if let control, let selected, editable {
                HStack(spacing: 2) {
                    stepButton(control, selected, by: -1)
                    dial(control, selected)
                    stepButton(control, selected, by: 1)
                }
                .frame(minHeight: 44)
                .padding(.horizontal, 7)
            }
        }
        .padding(.top, size.isAccessibilitySize ? 12 : (editable ? 6 : 0))
        .padding(.bottom, size.isAccessibilitySize ? 10 : (editable ? 2 : 0))
        .disabled(!store.interactive)
        .sensoryFeedback(.selection, trigger: tick)
        .onChange(of: control?.stops) { _, stops in
            if let dragged, stops?.contains(dragged) != true { self.dragged = nil }
        }
    }

    private var title: some View {
        let icon = switch setting {
        case .aperture: "camera.aperture"
        case .shutter: "timer"
        case .iso: "sensor"
        case .compensation: "sun.max"
        default: "slider.horizontal.3"
        }
        return Label(setting.title, systemImage: icon)
            .font(.subheadline.weight(.semibold)).foregroundStyle(.detail)
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder private var lock: some View {
        if store.snapshot.hasControl {
            Label(store.snapshot.lockMessage(for: setting), systemImage: "lock.fill")
                .font(.caption).foregroundStyle(.detail).labelStyle(.titleAndIcon)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Image(systemName: "lock.fill").font(.caption).foregroundStyle(.detail)
                .accessibilityLabel("Camera has control")
        }
    }

    private func readout(_ stop: Stop?) -> some View {
        Text(stop?.label ?? "N/A")
            .font(.system(.title3, design: .monospaced).weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .monospacedDigit().lineLimit(1)
            .foregroundStyle(store.pending[setting] != nil ? Color.deck : Color.primary)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(setting.title + " value")
            .accessibilityValue(stop?.label ?? "Unavailable")
    }

    @ViewBuilder private func quick(_ control: Control, _ selected: Stop) -> some View {
        if setting == .iso, control.stops.contains(where: { $0.value == Setting.autoISO }) {
            let auto = selected.value == Setting.autoISO
            Button(auto ? "Manual" : "Auto") {
                if auto {
                    let manual = control.stops.first { $0.value == previousManual }
                        ?? control.stops.first { $0.value == 100 }
                        ?? control.stops.first { $0.value != Setting.autoISO }
                    if let manual { adjust(manual) }
                } else {
                    previousManual = selected.value
                    store.adjust(.iso, to: Setting.autoISO)
                }
            }
            .buttonStyle(SmallActionStyle())
            .accessibilityLabel(auto ? "Use manual ISO" : "Use Auto ISO")
        } else if setting == .compensation && selected.value != 0 && control.stops.contains(where: { $0.value == 0 }) {
            Button("Reset") { store.adjust(.compensation, to: 0) }
                .buttonStyle(SmallActionStyle()).accessibilityLabel("Reset brightness")
        }
    }

    private func stepButton(_ control: Control, _ selected: Stop, by amount: Int) -> some View {
        let adjacent = control.adjacent(to: selected.value, by: amount)
        return Button { if let adjacent { adjust(adjacent) } } label: {
            Image(systemName: amount > 0 ? "plus" : "minus")
                .font(.body.weight(.semibold)).frame(width: 30, height: 30)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundStyle(.deck).background(.controlFill, in: .circle)
                .frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(adjacent == nil)
        .accessibilityLabel((amount > 0 ? "Increase " : "Decrease ") + setting.title.lowercased())
        .accessibilityValue(selected.label)
    }

    private func dial(_ control: Control, _ selected: Stop) -> some View {
        let index = control.stops.firstIndex(of: selected) ?? 0
        let position = Binding<Double>(
            get: { Double(index) },
            set: { value in
                let i = Int(value.rounded())
                guard control.stops.indices.contains(i) else { return }
                let next = control.stops[i]
                if dragged != nil { dragged = next }
                adjust(next)
            }
        )
        return Slider(value: position, in: 0...Double(control.stops.count - 1), step: 1) { editing in
            if editing {
                dragged = selected
            } else {
                if let dragged { adjust(dragged) }
                dragged = nil
            }
        }
        .accessibilityLabel(setting.title)
        .accessibilityValue(selected.label)
    }

    private func adjust(_ stop: Stop) {
        guard let control = setting.control(in: store.snapshot), store.value(control) != stop else { return }
        tick += 1
        if setting == .iso && stop.value != Setting.autoISO { previousManual = stop.value }
        store.adjust(setting, to: stop.value)
    }
}

private struct SmallActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.caption.weight(.semibold)).fixedSize()
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundStyle(.deck)
            .background(.deck.opacity(configuration.isPressed ? 0.25 : 0.1), in: .capsule)
            .contentShape(.rect.inset(by: -5))
    }
}
