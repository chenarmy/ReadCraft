import SwiftUI
import UIKit

@main
struct ReadCraftApp: App {
    @StateObject private var store = LocalStore()
    private let aiClient = AiClient()

    init() {
        // 统一配置 Arco Design 浅色导航栏与底部标签栏，彻底避免系统深色模式造成白字或黑底冲突
        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = UIColor.white
        navAppearance.shadowColor = UIColor(red: 229/255, green: 230/255, blue: 235/255, alpha: 1)
        navAppearance.titleTextAttributes = [
            .foregroundColor: UIColor(red: 29/255, green: 33/255, blue: 41/255, alpha: 1)
        ]
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance
        UINavigationBar.appearance().compactAppearance = navAppearance

        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = UIColor.white
        tabAppearance.shadowColor = UIColor(red: 229/255, green: 230/255, blue: 235/255, alpha: 1)
        let normalColor = UIColor(red: 134/255, green: 144/255, blue: 156/255, alpha: 1)
        let selectedColor = UIColor(red: 22/255, green: 93/255, blue: 255/255, alpha: 1)
        tabAppearance.stackedLayoutAppearance.normal.iconColor = normalColor
        tabAppearance.stackedLayoutAppearance.normal.titleTextAttributes = [.foregroundColor: normalColor]
        tabAppearance.stackedLayoutAppearance.selected.iconColor = selectedColor
        tabAppearance.stackedLayoutAppearance.selected.titleTextAttributes = [.foregroundColor: selectedColor]
        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance
    }

    var body: some Scene {
        WindowGroup {
            MainTabView(aiClient: aiClient)
                .environmentObject(store)
                .tint(Arco.primary)
                .preferredColorScheme(.light)
                .foregroundColor(Arco.textPrimary)
        }
    }
}

struct MainTabView: View {
    @EnvironmentObject var store: LocalStore
    let aiClient: AiClient

    private var reviewBadgeCount: Int {
        let r = store.snapshot.articles.filter { !$0.archived }.reduce(0) { $0 + $1.pendingErrors.filter { !$0.resolved }.count }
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
