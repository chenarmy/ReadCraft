import SwiftUI
import UIKit

/// 后台下载（URLSession background）需要一个 UIApplicationDelegate：
/// 系统因为下载事件唤醒 App 时先调这里——记下系统给的 completionHandler、确保下载会话已经建好，系统才会把事件送过来。
/// 事件都送完后在 RemotePdfDownloader 的 urlSessionDidFinishEvents 里回到主线程调用那个 completionHandler
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        RemotePdfDownloader.shared.handleBackgroundEvents(identifier: identifier, completionHandler: completionHandler)
    }
}

@main
struct ReadCraftApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = LocalStore()
    private let aiClient = AiClient()
    private let appUpdater = AppUpdater()

    init() {
        // 统一配置暖纸底的导航栏与底部标签栏，彻底避免系统深色模式造成白字或黑底冲突
        let navAppearance = UINavigationBarAppearance()
        navAppearance.configureWithOpaqueBackground()
        navAppearance.backgroundColor = UIColor(Arco.pageBg)
        navAppearance.shadowColor = UIColor(Arco.border)
        navAppearance.titleTextAttributes = [
            .foregroundColor: UIColor(Arco.textPrimary),
            .font: UIFont.systemFont(ofSize: 17, weight: .semibold)
        ]
        navAppearance.largeTitleTextAttributes = [
            .foregroundColor: UIColor(Arco.textPrimary),
            .font: UIFont.systemFont(ofSize: 28, weight: .bold)
        ]
        UINavigationBar.appearance().standardAppearance = navAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navAppearance
        UINavigationBar.appearance().compactAppearance = navAppearance

        let tabAppearance = UITabBarAppearance()
        tabAppearance.configureWithOpaqueBackground()
        tabAppearance.backgroundColor = UIColor(Arco.cardBg)
        tabAppearance.shadowColor = UIColor(Arco.border)
        let normalColor = UIColor(Arco.textMuted)
        let selectedColor = UIColor(Arco.primary)
        tabAppearance.stackedLayoutAppearance.normal.iconColor = normalColor
        tabAppearance.stackedLayoutAppearance.normal.titleTextAttributes = [.foregroundColor: normalColor]
        tabAppearance.stackedLayoutAppearance.selected.iconColor = selectedColor
        tabAppearance.stackedLayoutAppearance.selected.titleTextAttributes = [.foregroundColor: selectedColor]
        UITabBar.appearance().standardAppearance = tabAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabAppearance
    }

    var body: some Scene {
        WindowGroup {
            MainTabView(aiClient: aiClient, appUpdater: appUpdater)
                .environmentObject(store)
                .tint(Arco.primary)
                .preferredColorScheme(.light)
                .foregroundColor(Arco.textPrimary)
        }
    }
}

/// 添加篇目页的打开方式：是否直接进入背诵库
struct AddArticleRequest: Identifiable, Equatable {
    let openLibrary: Bool
    let id = UUID()
}

/// 主界面：底部只留孩子用的三个 Tab（今日、作业检查、复习本），家长中心在「今日」右上角。
/// 首次安装先走引导；引导结束或跳过后不再出现。
struct MainTabView: View {
    @EnvironmentObject var store: LocalStore
    @Environment(\.scenePhase) private var scenePhase
    let aiClient: AiClient
    let appUpdater: AppUpdater

    /// 启动时先判断要不要引导：undecided 时不显示主界面，避免闪一下
    private enum LaunchPhase: Equatable {
        case undecided
        case onboarding(step: Int)
        case main
    }

    @State private var phase: LaunchPhase = .undecided
    @State private var startupUpdate: AppUpdateInfo? = nil
    @State private var addRequest: AddArticleRequest? = nil
    /// 底部 Tab：每次启动都从「今日」开始，不记住上次停在哪个 Tab
    @State private var selectedTab: Int = 0
    /// 每次切回「今日」时加一：让首页退出批量选择模式（筛选条件和滚动位置一直保留，v1.12 起不再复位）
    @State private var homeResetToken: Int = 0

    private var reviewBadgeCount: Int {
        let r = store.snapshot.articles.filter { !$0.archived }.reduce(0) { $0 + $1.pendingErrors.filter { !$0.resolved }.count }
        let h = store.snapshot.homeworks.reduce(0) { $0 + $1.items.filter { $0.inMistakeBook && !$0.mastered }.count }
        return r + h
    }

    var body: some View {
        ZStack {
            Arco.pageBg.ignoresSafeArea()
            switch phase {
            case .undecided:
                ProgressView()
            case .onboarding(let step):
                OnboardingView(
                    initialStep: step,
                    aiClient: aiClient,
                    appUpdater: appUpdater,
                    onOpenLibrary: { finishOnboarding(openLibrary: true) },
                    onFinished: { finishOnboarding(openLibrary: false) }
                )
                .transition(.opacity)
                .zIndex(1)
            case .main:
                tabs
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: phase)
        .onAppear(perform: decideLaunchPhase)
        .onAppear(perform: installPdfImportQueue)
        .task {
            // 启动静默检查一次新版本（不阻塞主流程，无网络或已是最新不打扰）
            let proxy = store.snapshot.settings.updateProxyUrl
            if let info = try? await appUpdater.checkForUpdate(proxyPrefix: proxy), info.hasUpdate {
                await MainActor.run {
                    startupUpdate = info
                }
            }
        }
        // 退到后台时同步落盘一次：平时的写入排在后台队列里，系统可能随时结束后台中的 App；
        // 同时暂停 PDF 识别队列（iOS 没有系统级后台），回到前台后接着跑。教材 PDF 的下载不受影响，由系统在后台接着下
        .onChange(of: scenePhase) { newPhase in
            PdfImportQueue.shared.setPaused(newPhase == .background)
            if newPhase == .background {
                store.flushToDiskNow()
            } else if newPhase == .active {
                // App 在后台被系统唤醒去处理下载事件时，界面可能还没出现、识别队列和下载器都还没接入本地数据：
                // 回到前台再接入一次（已经接入过的什么都不做），并把排队的任务跑起来
                installPdfImportQueue()
                PdfImportQueue.shared.kick()
            }
        }
        .alert("发现新版本 \(startupUpdate?.tag ?? "")", isPresented: Binding(
            get: { startupUpdate != nil },
            set: { if !$0 { startupUpdate = nil } }
        )) {
            Button("下载 IPA / 发布页") {
                if let info = startupUpdate {
                    let target = VersionUtils.applyProxyPrefix(info.ipaUrl, proxyPrefix: store.snapshot.settings.updateProxyUrl)
                    if let url = URL(string: target) { UIApplication.shared.open(url) }
                }
                startupUpdate = nil
            }
            Button("TrollStore 安装") {
                if let info = startupUpdate {
                    let target = VersionUtils.applyProxyPrefix(info.ipaUrl, proxyPrefix: store.snapshot.settings.updateProxyUrl)
                    if let tsUrl = VersionUtils.trollStoreInstallURL(ipaUrl: target) {
                        UIApplication.shared.open(tsUrl)
                    }
                }
                startupUpdate = nil
            }
            Button("稍后", role: .cancel) { startupUpdate = nil }
        } message: {
            Text("当前 v\(AppUpdater.currentVersion()) → 最新 v\(startupUpdate?.version ?? "")\n\(String((startupUpdate?.releaseNotes ?? "").prefix(240)))")
        }
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            ReadingHomeView(aiClient: aiClient, appUpdater: appUpdater, addRequest: $addRequest, resetToken: homeResetToken)
                .tabItem {
                    Label("今日", systemImage: "sun.max")
                }
                .tag(0)

            HomeworkHomeView(aiClient: aiClient)
                .tabItem {
                    Label("作业检查", systemImage: "checkmark.square")
                }
                .tag(1)

            ReviewBookView(aiClient: aiClient)
                .tabItem {
                    Label("复习本", systemImage: "bookmark")
                }
                .badge(reviewBadgeCount)
                .tag(2)
        }
        .onChange(of: selectedTab) { tab in
            if tab == 0 { homeResetToken += 1 }
        }
    }

    /// 只在全新安装（没做过引导、也没有任何文章和作业）时进入引导；老用户升级后不受打扰。
    /// 只在启动时判断一次：引导途中存进来的数据不会把引导顶掉。
    private func decideLaunchPhase() {
        guard case .undecided = phase else { return }
        let s = store.snapshot
        if !s.settings.onboardingDone && s.articles.isEmpty && s.homeworks.isEmpty {
            phase = .onboarding(step: 0)
        } else {
            phase = .main
        }
    }

    /// PDF 识别队列是 App 级的：离开页面任务照常继续；启动时把上次没做完的任务接着跑
    private func installPdfImportQueue() {
        PdfImportQueue.shared.install(store: store, aiClient: aiClient)
    }

    /// 引导的任一出口都把 onboardingDone 置为 true；选了「去背诵库选一篇」时接着打开添加篇目页
    private func finishOnboarding(openLibrary: Bool) {
        var settings = store.snapshot.settings
        if !settings.onboardingDone {
            settings.onboardingDone = true
            store.saveSettings(settings)
        }
        phase = .main
        if openLibrary {
            // 等主界面切换完再弹添加篇目页，避免 present 被忽略
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                addRequest = AddArticleRequest(openLibrary: true)
            }
        }
    }
}
