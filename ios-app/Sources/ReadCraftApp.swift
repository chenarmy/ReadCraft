import SwiftUI

@main
struct ReadCraftApp: App {
    @StateObject private var store = LocalStore()
    private let aiClient = AiClient()

    var body: some Scene {
        WindowGroup {
            MainTabView(aiClient: aiClient)
                .environmentObject(store)
                .tint(Arco.primary)
        }
    }
}

struct MainTabView: View {
    @EnvironmentObject var store: LocalStore
    let aiClient: AiClient

    private var reviewBadgeCount: Int {
        let r = store.snapshot.articles.reduce(0) { $0 + $1.pendingErrors.filter { !$0.resolved }.count }
        let h = store.snapshot.homeworks.reduce(0) { $0 + $1.items.filter { $0.inMistakeBook && !$0.mastered }.count }
        return r + h
    }

    var body: some View {
        TabView {
            ReadingHomeView(aiClient: aiClient)
                .tabItem {
                    Label("阅读训练", systemImage: "book.closed")
                }

            HomeworkHomeView(aiClient: aiClient)
                .tabItem {
                    Label("作业检查", systemImage: "checkmark.square")
                }

            ReviewBookView(aiClient: aiClient)
                .tabItem {
                    Label("复习本", systemImage: "bookmark")
                }
                .badge(reviewBadgeCount)

            SettingsView(aiClient: aiClient)
                .tabItem {
                    Label("模型设置", systemImage: "gearshape")
                }
        }
    }
}
