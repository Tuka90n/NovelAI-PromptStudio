import SwiftUI

@main
struct PromptStudioApp: App {
    @StateObject private var store = Store()
    var body: some Scene {
        WindowGroup {
            TabView {
                GalleryView()
                    .tabItem { Label("タグ辞典", systemImage: "book") }
                BuilderView()
                    .tabItem { Label("ビルダー", systemImage: "hammer") }
                HistoryView()
                    .tabItem { Label("お気に入り", systemImage: "star") }
                SettingsView()
                    .tabItem { Label("設定", systemImage: "gearshape") }
            }
            .environmentObject(store)
            .preferredColorScheme(store.appearance == "dark" ? .dark
                                  : store.appearance == "light" ? .light : nil)
        }
    }
}
