import SwiftUI

struct IntroductionView: View {
    let actionTitle: String
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { area in
                let horizontal = area.size.width >= 640 && area.size.width > area.size.height && !textSize.isAccessibilitySize
                ScrollView {
                    Group {
                        if horizontal {
                            HStack(spacing: 36) {
                                introduction(compact: true)
                                features
                            }
                        } else {
                            VStack(spacing: 40) {
                                introduction(compact: false)
                                features
                            }
                            .frame(maxWidth: 370)
                        }
                    }
                    .padding(.horizontal, 28).padding(.vertical, 24)
                    .frame(maxWidth: .infinity, minHeight: area.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            ConnectButton(title: actionTitle, action: action)
                .frame(maxWidth: 480)
        }
    }

    private func introduction(compact: Bool) -> some View {
        VStack(spacing: 14) {
            ZStack {
                Image(systemName: "viewfinder")
                    .font(.system(size: compact ? 65 : 92, weight: .light))
                Image(systemName: "camera.aperture")
                    .font(.system(size: compact ? 42 : 60, weight: .medium))
                    .foregroundStyle(.deck)
            }
            .accessibilityHidden(true)
            .padding(.bottom, compact ? 0 : 12)

            Text("Camera Deck")
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
            Text("Use your iPhone as a Wi‑Fi remote for the **Sony ZV‑E10 II** (ZV‑E10M2).")
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 24) {
            feature("viewfinder", "Preview your shot live")
            feature("slider.horizontal.3", "Set aperture, shutter speed and ISO")
            feature("record.circle", "Start and stop recording")
        }
    }

    private func feature(_ symbol: String, _ title: LocalizedStringKey) -> some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.title2).foregroundStyle(.deck)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 32).accessibilityHidden(true)
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
    }
}
