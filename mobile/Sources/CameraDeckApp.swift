import SwiftUI

@main
struct CameraDeckApp: App {
    @AppStorage("completedIntroduction") private var completedIntroduction = false
    @Environment(\.scenePhase) private var scene

    var body: some Scene {
        WindowGroup {
            Group {
                if completedIntroduction {
                    CameraWorkspace()
                } else {
                    IntroductionView(actionTitle: "Continue") { completedIntroduction = true }
                }
            }
            .tint(.deck)
            .modifier(DeckTheme())
            .overlay {
                if scene == .background {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                        .overlay { Image(systemName: "camera.aperture").font(.largeTitle).foregroundStyle(.deck) }
                }
            }
        }
    }
}

private struct CameraWorkspace: View {
    @State private var store = CameraStore()
    @Environment(\.scenePhase) private var scene

    var body: some View {
        Group {
            if store.identity != nil {
                DeckView(store: store)
            } else {
                WelcomeView(store: store)
            }
        }
        .onChange(of: scene, initial: true) { _, phase in
            switch phase {
            case .background: store.suspend()
            case .active: store.foreground()
            default: break
            }
        }
    }
}
