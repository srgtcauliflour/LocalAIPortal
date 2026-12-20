import SwiftUI

@main
struct LocalAIPortalApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var store = ModelStore()
    @StateObject private var chats = ChatStore()
    @StateObject private var chatEngine = ChatEngine()
    @StateObject private var imageEngine = ImageEngine()
    @StateObject private var gallery = GalleryStore()

    var body: some Scene {
        WindowGroup {
            TabView {
                CreateView()
                    .tabItem { Label("Studio", systemImage: "photo.artframe") }
                ChatView()
                    .tabItem { Label("Chat", systemImage: "bubble.left.and.bubble.right") }
                ModelsView()
                    .tabItem { Label("Models", systemImage: "square.and.arrow.down") }
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
            }
            .studioShield()
            .environmentObject(settings)
            .environmentObject(store)
            .environmentObject(chats)
            .environmentObject(chatEngine)
            .environmentObject(imageEngine)
            .environmentObject(gallery)
        }
    }
}

private struct StudioShield: ViewModifier {
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.overlay {
            if phase != .active {
                ZStack {
                    Color(uiColor: .systemBackground).ignoresSafeArea()
                    Label("LocalAIPortal", systemImage: "lock.fill").font(.headline)
                }
                .transition(.identity)
            }
        }
    }
}

extension View {
    func studioShield() -> some View { modifier(StudioShield()) }
}
