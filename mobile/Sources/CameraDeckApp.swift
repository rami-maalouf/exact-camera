import SwiftUI

@main
struct CameraDeckApp: App {
    @State private var store = CameraStore()
    @Environment(\.scenePhase) private var scene

    var body: some Scene {
        WindowGroup {
            Group {
                if store.identity != nil {
                    DeckView(store: store)
                } else {
                    WelcomeView(store: store)
                }
            }
            .tint(.deck)
            .modifier(DeckTheme())
            .onChange(of: scene, initial: true) { _, phase in
                switch phase {
                case .background: store.suspend()
                case .active: store.foreground()
                default: break
                }
            }
            .overlay {
                if scene == .background {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                        .overlay { Image(systemName: "camera.aperture").font(.largeTitle).foregroundStyle(.deck) }
                }
            }
        }
    }
}
