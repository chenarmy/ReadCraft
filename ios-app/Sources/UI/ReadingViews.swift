import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

// MARK: - 路由

/// 进入朗读页的方式。从复习本进来时（openErrors）直接进入结果态，
/// 并定位到第一句还没读准的话所在的段。
struct PracticeRoute: Hashable {
    let articleId: String
    var initialPage: Int = 1
    var openErrors: Bool = false
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - 今日

/// 「我的篇目」的状态筛选项：列表上方的状态标签和筛选弹窗里的「状态」是同一个值，两边同步
private struct HomeFilter {
    let key: String
    let label: String
}

/// 「今日」：孩子每天进来的一页。上面是今日任务卡（只给一个主操作），下面是「我的篇目」。
/// 顶部导航栏不写标题（底部 Tab 已经标明是哪一页），只在右上角放家长中心的齿轮，不再占用底部 Tab。
/// 篇目多的时候：列表上方只放状态标签；标题行右侧是三个图标——筛选（打开弹窗，按搜索、教材、语言、来源、只看、排序、倒序筛）、批量、添加
/// （docs/design/v1.8-interactions.md 第 4 节）。
/// 筛选条件和滚动位置会一直记着（4.6）：切 Tab、进出朗读页、退出 App 再打开都不变，直到自己清除 / 重置。
struct ReadingHomeView: View {
    @EnvironmentObject var store: LocalStore
    /// 退到后台时再记一次位置：系统可能随时结束后台中的 App
    @Environment(\.scenePhase) private var scenePhase
    let aiClient: AiClient
    let appUpdater: AppUpdater
    /// 打开添加篇目页的请求：首次引导结束时也能由外层发起
    @Binding var addRequest: AddArticleRequest?
    /// 外层每次切回「今日」时加一：让首页退出批量选择模式（筛选条件和位置都保留，不复位）
    let resetToken: Int
    /// 「我的篇目」记住的筛选条件和位置存在这里（默认是 UserDefaults）
    private let memoryStore: HomeListMemoryStore

    /// 状态标签：all | practice | review | passed | archived（和弹窗里的「状态」是同一个值）。第一次进来接着用上次留下的
    @State private var activeFilter: String
    /// 生效中的筛选条件（搜索 / 教材 / 语言 / 来源 / 只看 / 排序 / 倒序）。只在弹窗里点「查看 N 篇」才写回；默认值 = 不限
    @State private var options: ArticleFilterOptions
    /// 回到这一页时要不要先回到上次的位置（冷启动时从存档读出来）；滚过一次或者条件变了就是 nil
    @State private var pendingRestore: HomeListState?
    @State private var showFilterSheet: Bool = false
    @State private var currentPage: Int = 1
    @State private var deleteTarget: ArticleItem? = nil
    @State private var showSettings: Bool = false
    /// 批量删除的选择模式与已选篇目
    @State private var isSelecting: Bool = false
    @State private var selectedIds: Set<String> = []
    @State private var showBatchDeleteConfirm: Bool = false
    /// 添加篇目页收起后要打开的文章：等 sheet 完全收起再进入朗读页，避免推送被忽略
    @State private var pendingOpenArticleId: String? = nil
    @State private var path: [PracticeRoute] = []
    /// 条件变了要让列表回到最上面：加一，由列表上的 onChange 执行滚动
    @State private var scrollToTopToken: Int = 0
    /// 记住位置要用的东西：每篇在列表里的位置、列表滚出去的距离、0.3 秒的延时。
    /// 放在引用类型里：滚动时只改它，不触发界面重算
    @State private var tracker: HomeListScrollTracker = HomeListScrollTracker()

    /// 记住位置用的坐标空间名：listScroll 是列表自己（内容在它里面滚动），listContent 是列表的内容（每篇的位置相对它算）
    private static let listScrollSpace = "homeListScroll"
    private static let listContentSpace = "homeListContent"
    /// 列表内容顶部的标记：条件变了以后「回到最上面」就滚到它
    private static let listTopId = "homeListTop"

    /// 第一次进来时从 memoryStore 读上次的筛选条件和位置接着用：状态标签不在表里的当成「全部」
    init(
        aiClient: AiClient,
        appUpdater: AppUpdater,
        addRequest: Binding<AddArticleRequest?>,
        resetToken: Int,
        memoryStore: HomeListMemoryStore = HomeListMemoryStore()
    ) {
        self.aiClient = aiClient
        self.appUpdater = appUpdater
        self._addRequest = addRequest
        self.resetToken = resetToken
        self.memoryStore = memoryStore
        let memory = memoryStore.load()
        _activeFilter = State(initialValue: HomeListMemory.validFilter(memory.filter, validKeys: Self.filters.map { $0.key }))
        _options = State(initialValue: memory.options)
        // 记了位置才需要回到位置；没记（或者一直就在最上面）就留在最上面
        _pendingRestore = State(initialValue: HomeListMemory.hasPosition(memory) ? memory : nil)
    }

    fileprivate static let filters: [HomeFilter] = [
        HomeFilter(key: "all", label: "全部"),
        HomeFilter(key: "practice", label: "练习中"),
        HomeFilter(key: "review", label: "今日复习"),
        HomeFilter(key: "passed", label: "已过关"),
        HomeFilter(key: "archived", label: "已归档")
    ]

    /// 状态标签上的数字 = 其它条件筛过之后各状态的篇数（所见即所得）。「全部」不含已归档的；其余按状态一一对应
    private func filterCounts(_ scoped: [ArticleItem], summaries: [String: HomeAgenda.ArticleSummary]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for f in Self.filters {
            counts[f.key] = scoped.filter { ArticleFilter.matchesStatus(summaries[$0.id]?.state ?? "practice", filterKey: f.key) }.count
        }
        return counts
    }

    var body: some View {
        let settings = store.snapshot.settings
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let articles = store.snapshot.articles
        // 教材 / 来源 / 语言的可选项按整个文库算，不受条件和状态筛选影响
        let tagCounts = ArticleFilter.tagCounts(articles)
        let sourceCounts = ArticleFilter.sourceCounts(articles)
        let langCounts = ArticleFilter.langCounts(articles)
        // 选中的教材 / 来源 / 语言在文库里已经不存在时，当作没选
        let effective = ArticleFilter.sanitized(options, tagCounts: tagCounts, sourceCounts: sourceCounts, langCounts: langCounts)
        // 同时满足所有条件的篇目（已排序）：状态标签上的数字和下面的列表都以它为准（各条件是「并且」的关系）
        let scoped = ArticleFilter.apply(articles, effective)
        let activeCount = ArticleFilter.activeCount(effective)
        let summary = ArticleFilter.describe(effective, tagOrder: tagCounts.map { $0.tag }, sourceOrder: sourceCounts.map { $0.value })
        // 每篇的状态：列表、状态数字和筛选弹窗里的「查看 N 篇」都按它算
        let summaries = Dictionary(
            articles.map { ($0.id, HomeAgenda.summarize(article: $0, settings: settings, nowMs: nowMs)) },
            uniquingKeysWith: { first, _ in first }
        )
        // 今日任务卡不受筛选影响
        let tasks = HomeAgenda.todayTasks(articles: articles, settings: settings, nowMs: nowMs)
        let filtered = scoped.filter { ArticleFilter.matchesStatus(summaries[$0.id]?.state ?? "practice", filterKey: activeFilter) }
        let paged = PaginationEngine.paginateList(filtered, page: currentPage, pageSize: settings.listPageSize, cumulative: true)
        let counts = filterCounts(scoped, summaries: summaries)
        // 「全选」按当前筛选下的全部篇目算，不只是已经加载出来的那几篇
        let filteredIds = Set(filtered.map { $0.id })
        let allSelected = !filteredIds.isEmpty && filteredIds.allSatisfy { selectedIds.contains($0) }
        // 记住位置（4.6）：找回位置要按筛选结果的全部篇目算序号，不只是已经加载出来的那几页
        let filteredIdList = filtered.map { $0.id }

        return NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                listMemory(
                    proxy: proxy,
                    filteredIds: filteredIdList,
                    pageSize: settings.listPageSize
                ) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            TodayTaskCard(
                                tasks: tasks,
                                settings: settings,
                                onStart: {
                                    // 打开标题那一篇；今天的都完成了就打开排在最前的一篇再复习
                                    if let target = tasks.first(where: { !$0.doneToday }) ?? tasks.first {
                                        path.append(PracticeRoute(articleId: target.article.id))
                                    }
                                },
                                onPick: { addRequest = AddArticleRequest(openLibrary: true) }
                            )
        
                            VStack(alignment: .leading, spacing: 2) {
                                sectionHeader(activeCount: activeCount)
                                filterChips(counts)
                                filterSummary(summary, effective: effective)
                            }
                            .padding(.top, 4)
        
                            if paged.list.isEmpty {
                                emptyState(hasAnyArticle: !articles.isEmpty, effective: effective)
                            } else {
                                // 带上序号（它在筛选结果里排第几）：记「第一个看得见的篇目」要用
                                ForEach(Array(paged.list.enumerated()), id: \.element.id) { index, art in
                                    ArticleRow(
                                        article: art,
                                        summary: summaries[art.id] ?? HomeAgenda.summarize(article: art, settings: settings, nowMs: nowMs),
                                        onArchive: { store.setArticleArchived(art.id, archived: !art.archived) },
                                        onDelete: { deleteTarget = art },
                                        selectionMode: isSelecting,
                                        selected: selectedIds.contains(art.id),
                                        onToggleSelect: { toggleSelection(art.id) }
                                    )
                                    // 报出这一行在列表内容里的位置（记住位置用）
                                    .background(rowFrameReader(id: art.id, index: index))
                                }
                            }

                            if paged.total > 0 {
                                LoadMoreFooter(shownCount: paged.list.count, total: paged.total, hasMore: paged.hasMore) {
                                    currentPage += 1
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .padding(.bottom, 24)
                        // 记住位置（4.6）：每篇的位置都相对这块内容算；这块内容的顶部也是「回到最上面」的滚动目标
                        .coordinateSpace(name: Self.listContentSpace)
                        .id(Self.listTopId)
                        // 报出内容顶部滚到了哪里：变了就是在滚动
                        .background(scrollOffsetReader)
                        // 回到上次位置的那几帧先不画，免得先闪一下顶部再跳过去
                        .opacity(pendingRestore == nil ? 1 : 0)
                    }
                    .background(Arco.pageBg.ignoresSafeArea())
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if isSelecting {
                            batchActionBar(filteredIds: filteredIds, allSelected: allSelected)
                        }
                    }
                    .alert("批量删除", isPresented: $showBatchDeleteConfirm) {
                        Button("取消", role: .cancel) {}
                        Button("删除", role: .destructive) { deleteSelectedArticles() }
                    } message: {
                        Text("确定删除选中的 \(selectedIds.count) 篇吗？它们的朗读记录和录音会一起删掉，找不回来。")
                    }
                    // 顶部不写「今日」：底部 Tab 已经标明是哪一页。inline + 空标题，导航栏只占一行，右上角只留齿轮
                    .navigationTitle("")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button(action: { showSettings = true }) {
                                Image(systemName: "gearshape")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundColor(Arco.textSecondary)
                                    .frame(width: 34, height: 34)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(Arco.cardBg)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .stroke(Arco.border.opacity(0.75), lineWidth: 0.75)
                                    )
                                    .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("家长中心")
                        }
                    }
                    .sheet(item: $addRequest) { req in
                        ArticleCaptureView(aiClient: aiClient, appendToArticle: nil, openLibrary: req.openLibrary) { id in
                            pendingOpenArticleId = id
                        }
                    }
                    .onChange(of: addRequest) { req in
                        // 添加篇目页收起后，再进入刚保存的文章
                        guard req == nil, let id = pendingOpenArticleId else { return }
                        pendingOpenArticleId = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            path.append(PracticeRoute(articleId: id))
                        }
                    }
                    .onAppear {
                        // 进入首页（冷启动 / 切回今日 Tab / 从朗读页返回）时退出批量选择模式；
                        // 筛选条件和滚动位置一直保留，不复位
                        exitSelectionMode()
                    }
                    .onDisappear {
                        // 离开首页（切换底部 Tab、进朗读页等）：先记下位置（批量选择模式下不记），再退出选择模式并清空已选
                        persistCurrentPosition()
                        exitSelectionMode()
                    }
                    .onChange(of: resetToken) { _ in
                        // 切回「今日」：只退出批量选择模式
                        exitSelectionMode()
                    }
                    .onChange(of: path.count) { _ in
                        // 进入其它页面或从朗读页返回首页时退出选择模式并清空已选
                        exitSelectionMode()
                    }
                    .onChange(of: scenePhase) { phase in
                        // 退到后台时再记一次位置：系统可能随时结束后台中的 App
                        if phase == .background {
                            persistCurrentPosition()
                        }
                    }
                    .navigationDestination(for: PracticeRoute.self) { route in
                        ArticlePracticeView(articleId: route.articleId, aiClient: aiClient, initialPage: route.initialPage, openErrors: route.openErrors)
                    }
                    .sheet(isPresented: $showFilterSheet) {
                        // 筛选弹窗：里面的修改先留在草稿上，点「查看 N 篇」才写回；「取消」或下滑丢弃草稿
                        ArticleFilterSheet(
                            options: effective,
                            filter: activeFilter,
                            articles: articles,
                            tagCounts: tagCounts,
                            sourceCounts: sourceCounts,
                            langCounts: langCounts,
                            states: summaries.mapValues { $0.state }
                        ) { newOptions, newFilter in
                            // 条件没变（只是打开看了看又点「查看」，状态也没换）：留在原来的位置，只把条件写回
                            let unchanged = newOptions == effective && newFilter == activeFilter
                            options = newOptions
                            activeFilter = newFilter
                            if unchanged { return }
                            onConditionsChanged()
                        }
                    }
                    .sheet(isPresented: $showSettings) {
                        ParentCenterView(aiClient: aiClient, appUpdater: appUpdater)
                    }
                    .alert("删除这篇", isPresented: Binding(
                        get: { deleteTarget != nil },
                        set: { if !$0 { deleteTarget = nil } }
                    )) {
                        Button("取消", role: .cancel) { deleteTarget = nil }
                        Button("删除", role: .destructive) {
                            if let target = deleteTarget {
                                store.deleteArticle(target.id)
                            }
                            deleteTarget = nil
                        }
                    } message: {
                        Text("确定删除\(RcText.bookTitle(deleteTarget?.title ?? ""))吗？它的朗读记录和录音会一起删掉，找不回来。")
                    }
                }
            }
        }
    }

    /// 小标题「我的篇目」与右侧操作：普通模式从左到右是筛选、批量、添加三个图标，选择模式只剩「完成」文字
    private func sectionHeader(activeCount: Int) -> some View {
        HStack(spacing: 12) {
            Text("我的篇目")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Arco.textPrimary)
                .lineLimit(1)
            Spacer()
            if isSelecting {
                Button(action: { exitSelectionMode() }) {
                    Text("完成")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Arco.primary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: Arco.minTapSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                // 三个图标排成一排：筛选 → 批量 → 添加。每个可点区域 44pt×44pt，之间留 2pt
                HStack(spacing: 2) {
                    filterButton(activeCount: activeCount)
                    headerIconButton(systemName: "checkmark.square", label: "批量") { enterSelectionMode() }
                    headerIconButton(systemName: "plus.circle", label: "添加") { addRequest = AddArticleRequest(openLibrary: false) }
                }
            }
        }
        .padding(.horizontal, 2)
    }

    /// 标题行的「批量」「添加」图标按钮：主色图标放进 36×36 轻卡片底板，外层可点区域保持 44pt×44pt。
    /// 必须写 accessibilityLabel——不写的话系统会按符号名读成「已选择」「添加」之类的默认值
    private func headerIconButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(Arco.primary)
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Arco.cardBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Arco.border.opacity(0.75), lineWidth: 0.75)
                )
                .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// 筛选入口（4.1）：没有条件生效时是次要文字色；有条件生效时是主色并换浅橙底板，
    /// 右上角一个小圆标写着生效条件的个数（不含状态）
    private func filterButton(activeCount: Int) -> some View {
        let hasFilters = activeCount > 0
        return Button(action: { showFilterSheet = true }) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(hasFilters ? Arco.primary : Arco.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(hasFilters ? Arco.primaryLight : Arco.cardBg)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(hasFilters ? Arco.primaryBorder : Arco.border.opacity(0.75), lineWidth: 0.75)
                    )
                    .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                if hasFilters {
                    Text("\(activeCount)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 16, minHeight: 16)
                        .background(Capsule().fill(Arco.primary))
                        // 小圆标和图标同色，描一圈页面底色把它们分开
                        .overlay(Capsule().stroke(Arco.pageBg, lineWidth: 1.5))
                        .padding(.top, 2)
                        .padding(.trailing, 2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hasFilters ? "筛选，\(activeCount) 个条件生效" : "筛选")
    }

    /// 状态筛选：外层保留 44pt 触控高度，视觉胶囊紧凑轻盈，放在横向滚动容器里
    private func filterChips(_ counts: [String: Int]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Self.filters, id: \.key) { f in
                    let selected = activeFilter == f.key
                    Button(action: {
                        // 点的就是当前这一类：条件没变，什么都不做，留在原来的位置
                        guard activeFilter != f.key else { return }
                        activeFilter = f.key
                        onConditionsChanged()
                    }) {
                        Text("\(f.label) \(counts[f.key] ?? 0)")
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundColor(selected ? .white : Arco.textSecondary)
                            .lineLimit(1)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(selected ? Arco.primary : Arco.cardBg, in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(selected ? Arco.primary : Arco.border, lineWidth: 0.75)
                            )
                            .frame(minHeight: Arco.minTapSize)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// 筛选摘要（4.3）：有条件生效时显示在状态标签下面——图标 + 条件文字（最多两行）+ 右侧「清除筛选」
    @ViewBuilder
    private func filterSummary(_ text: String, effective: ArticleFilterOptions) -> some View {
        if !text.isEmpty {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(Arco.primary)
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                Text(text)
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .foregroundColor(Arco.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
                Button(action: { clearFilters(effective: effective) }) {
                    Text("清除筛选")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Arco.primary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(minHeight: Arco.minTapSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除筛选")
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity)
            .background(Arco.primaryLight, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Arco.primaryBorder, lineWidth: 0.75))
        }
    }

    /// 选择模式底部操作栏：左边已选数量，右边全选 / 取消全选与批量删除
    private func batchActionBar(filteredIds: Set<String>, allSelected: Bool) -> some View {
        let selectedCount = selectedIds.count
        return HStack(spacing: 6) {
            Text("已选 \(selectedCount) 篇")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Arco.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 6)
            Button(action: { toggleSelectAll(filteredIds: filteredIds, allSelected: allSelected) }) {
                Text(allSelected ? "取消全选" : "全选")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Arco.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 10)
                    .frame(minHeight: Arco.minTapSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: { showBatchDeleteConfirm = true }) {
                Text(selectedCount > 0 ? "删除 \(selectedCount) 篇" : "删除")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Arco.danger)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 10)
                    .frame(minHeight: Arco.minTapSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(selectedCount == 0)
            .opacity(selectedCount == 0 ? 0.4 : 1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Arco.cardBg)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Arco.border)
                .frame(height: 1)
        }
    }

    private func enterSelectionMode() {
        selectedIds.removeAll()
        isSelecting = true
    }

    private func exitSelectionMode() {
        isSelecting = false
        selectedIds.removeAll()
    }

    /// 条件真的变了（弹窗里点「查看」且条件和之前不一样、点了别的状态标签、清除筛选，4.3 / 4.6）：
    /// 回到第 1 页和最上面，退出批量选择模式并清空已选，位置从最上面重新记
    private func onConditionsChanged() {
        if currentPage != 1 { currentPage = 1 }
        pendingRestore = nil
        if isSelecting || !selectedIds.isEmpty { exitSelectionMode() }
        scrollToTopToken += 1
        persistPosition()
    }

    /// 「清除筛选」：所有条件恢复默认（状态标签不变）。没有生效的条件时什么都不做，位置也不动
    private func clearFilters(effective: ArticleFilterOptions) {
        guard ArticleFilter.activeCount(effective) > 0 else { return }
        options = ArticleFilterOptions()
        onConditionsChanged()
    }

    // MARK: 记住位置（4.6）

    /// 把现在的筛选条件存下来。给了位置就是「第一个看得见的篇目」；不给就是回到最上面
    private func persistPosition(anchorId: String = "", anchorIndex: Int = 0, anchorOffset: Int = 0) {
        memoryStore.save(
            HomeListState(options: options, filter: activeFilter, anchorId: anchorId, anchorIndex: anchorIndex, anchorOffset: anchorOffset)
        )
    }

    /// 记下现在第一个看得见的篇目：它的 id、它在筛选结果里的序号、它上方被滚过去的像素。
    /// 篇目上方的内容（今日任务卡、状态标签）还露着，就当作在列表顶上，不记位置
    private func persistCurrentPosition() {
        // 还没回到上次的位置之前不记，免得把位置冲成最上面；批量选择模式是在挑篇目，不记
        guard pendingRestore == nil, !isSelecting else { return }
        let scrolled = tracker.scrolled
        // 第一个看得见的篇目 = 底边还在可视区顶部以下的第一个。它的顶边也在可视区顶部下方，说明上面的内容还露着
        guard scrolled > 0,
              let first = tracker.rows.first(where: { $0.minY + $0.height > scrolled }),
              first.minY <= scrolled else {
            persistPosition()
            return
        }
        let offset = max(0, Int((scrolled - first.minY).rounded()))
        persistPosition(anchorId: first.id, anchorIndex: first.index, anchorOffset: offset)
    }

    /// 列表滚动停下 0.3 秒后记一次位置：每滚动一下都重新计时
    private func schedulePositionSave() {
        tracker.saveWork?.cancel()
        let work = DispatchWorkItem { persistCurrentPosition() }
        tracker.saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    /// 回到这一页时回到上次的位置（冷启动）：先把「加载更多」补够，等那一篇加载出来再滚到它的顶部；滚过一次就不再滚。
    /// 没有记位置、或者现在一篇都没有 → 留在最上面。
    /// 偏移量带不上：ScrollViewReader 的 scrollTo 只能按篇目定位（iOS 17 的 scrollPosition 也是），所以回到那一篇的顶部
    private func restorePositionIfNeeded(_ proxy: ScrollViewProxy, filteredIds: [String], pageSize: Int) {
        guard let saved = pendingRestore else { return }
        guard let index = HomeListMemory.restoreIndex(saved, ids: filteredIds) else {
            pendingRestore = nil
            return
        }
        let page = HomeListMemory.pageNeeded(index, pageSize: pageSize)
        if currentPage < page {
            // 先把「加载更多」补够；新加载出来的篇目排好位以后会再进来一次
            currentPage = page
            return
        }
        // 那一篇要已经排进列表（行位置报上来了）才滚得到；还没有就等下一次布局，不在这里滚
        guard tracker.rows.contains(where: { $0.id == filteredIds[index] }) else { return }
        // 等这一轮布局完全提交以后再滚；再隔一拍、滚动已经生效了才把列表画出来，所以不会先闪一下顶部
        DispatchQueue.main.async {
            proxy.scrollTo(filteredIds[index], anchor: .top)
            DispatchQueue.main.async { pendingRestore = nil }
        }
    }

    /// 记住位置（4.6）要挂在列表上的几个修饰符。单独成一个函数：列表那一串修饰符已经很长，
    /// 再往上加编译器要花很长时间推类型
    private func listMemory<Content: View>(
        proxy: ScrollViewProxy,
        filteredIds: [String],
        pageSize: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            // 列表自己的坐标空间：内容在它里面的位置变了就是在滚动
            .coordinateSpace(name: Self.listScrollSpace)
            .onPreferenceChange(HomeRowFramesKey.self) { rows in
                tracker.rows = rows.sorted { $0.index < $1.index }
                // 行的位置变了（「加载更多」补出来的篇目排好位了）：接着回到位置。
                // 新篇目是往下追加的，内容顶部的位置不变，光靠下面那个回调推进不了
                restorePositionIfNeeded(proxy, filteredIds: filteredIds, pageSize: pageSize)
            }
            .onPreferenceChange(HomeScrollOffsetKey.self) { minY in
                // 这个值是可选的（还没有上报过就是 nil）
                if let minY = minY {
                    tracker.contentMoved(to: minY)
                }
                // 一篇都没有时上面那个回调不会触发，这里兜住「留在最上面」
                restorePositionIfNeeded(proxy, filteredIds: filteredIds, pageSize: pageSize)
                schedulePositionSave()
            }
            .onChange(of: scrollToTopToken) { _ in
                // 条件变了：回到最上面（第 1 页的条件已经变了，这里只管滚）
                proxy.scrollTo(Self.listTopId, anchor: .top)
            }
            .onAppear {
                // 兜底：回到位置的那几帧列表是隐藏的，万一流程没走完（一直没收到布局信息），1 秒后也把它画出来
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    if pendingRestore != nil { pendingRestore = nil }
                }
            }
    }

    /// 报出这一行在列表内容里的位置：GeometryReader 铺满这一行，不占地方也不影响布局
    private func rowFrameReader(id: String, index: Int) -> some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .named(Self.listContentSpace))
            Color.clear.preference(
                key: HomeRowFramesKey.self,
                value: [HomeRowFrame(id: id, index: index, minY: frame.minY, height: frame.height)]
            )
        }
    }

    /// 报出列表内容的顶部滚到了哪里（相对列表自己）：每滚动一下都会变
    private var scrollOffsetReader: some View {
        GeometryReader { geo in
            Color.clear.preference(key: HomeScrollOffsetKey.self, value: geo.frame(in: .named(Self.listScrollSpace)).minY)
        }
    }

    private func toggleSelection(_ id: String) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    private func toggleSelectAll(filteredIds: Set<String>, allSelected: Bool) {
        if allSelected {
            selectedIds.removeAll()
        } else {
            selectedIds = filteredIds
        }
    }

    private func deleteSelectedArticles() {
        let targets = selectedIds
        for id in targets {
            store.deleteArticle(id)
        }
        exitSelectionMode()
        currentPage = 1
    }

    /// 空态（4.3）：一篇都没有 →「还没有篇目」；有条件生效却筛不出 →「没有符合筛选条件的篇目」+「清除筛选」；
    /// 否则「这一类暂时没有篇目」
    @ViewBuilder
    private func emptyState(hasAnyArticle: Bool, effective: ArticleFilterOptions) -> some View {
        let hasActiveFilter = ArticleFilter.activeCount(effective) > 0
        if hasAnyArticle && hasActiveFilter {
            ArcoCard {
                // 卡片自带 16pt 内边距
                VStack(spacing: 0) {
                    Text("没有符合筛选条件的篇目")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Arco.textSecondary)
                        .multilineTextAlignment(.center)
                    Text("放宽一点条件，或者清除筛选")
                        .font(.system(size: 13))
                        .foregroundColor(Arco.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                    Button(action: { clearFilters(effective: effective) }) {
                        Text("清除筛选")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Arco.primary)
                            .lineLimit(1)
                            .padding(.horizontal, 18)
                            .frame(minHeight: Arco.minTapSize)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Arco.primary, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除筛选")
                    .padding(.top, 12)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        } else if hasAnyArticle {
            ArcoCard {
                Text("这一类暂时没有篇目")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Arco.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
        } else {
            ArcoCard {
                VStack(spacing: 0) {
                    Image(systemName: "books.vertical")
                        .font(.system(size: 36))
                        .foregroundColor(Arco.primary)
                        .accessibilityHidden(true)
                        // 插画与下方文字留 16 以上
                        .padding(.bottom, 16)
                    Text("还没有篇目")
                        .font(Arco.paperFont(20).weight(.bold))
                        .foregroundColor(Arco.textPrimary)
                        .padding(.bottom, 6)
                    Text("从背诵库选一篇，或者拍一页课本")
                        .font(.system(size: 14))
                        .foregroundColor(Arco.textSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.bottom, 18)
                    Button(action: { addRequest = AddArticleRequest(openLibrary: true) }) {
                        Text("从背诵库选一篇")
                    }
                    .buttonStyle(RcPrimaryButtonStyle())
                    .padding(.bottom, 10)
                    Button(action: { addRequest = AddArticleRequest(openLibrary: false) }) {
                        Text("拍照或粘贴")
                    }
                    .buttonStyle(RcSecondaryButtonStyle(color: Arco.textPrimary, bg: Arco.cardBg))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        }
    }
}

/// 列表里的一行（一篇）在列表内容坐标里的位置：找「第一个看得见的篇目」用
private struct HomeRowFrame: Equatable {
    let id: String
    /// 它在筛选结果里的序号（分页是累积的，和列表里的下标一样）
    let index: Int
    let minY: CGFloat
    let height: CGFloat
}

/// 列表里每一行各报一条自己的位置，合起来就是整张表
private struct HomeRowFramesKey: PreferenceKey {
    static let defaultValue: [HomeRowFrame] = []
    static func reduce(value: inout [HomeRowFrame], nextValue: () -> [HomeRowFrame]) {
        value.append(contentsOf: nextValue())
    }
}

/// 列表内容的顶部在列表坐标里的位置：变了就是在滚动
private struct HomeScrollOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() { value = next }
    }
}

/// 「我的篇目」的滚动记录（记住位置，4.6）：每篇的位置、列表滚出去的距离、「滚动停下 0.3 秒后记一次」的延时。
/// 做成引用类型是为了滚动时只改它、不触发界面重算（它存在 @State 里，改属性不算状态变化）。
private final class HomeListScrollTracker {
    /// 每一行的位置，按序号排好
    var rows: [HomeRowFrame] = []
    /// 「滚动停下 0.3 秒后记一次」的那次延时
    var saveWork: DispatchWorkItem? = nil
    /// 列表内容的顶部现在在列表坐标里的位置
    private var contentMinY: CGFloat? = nil
    /// 第一次布局（这时列表在最上面）时的 contentMinY：两者之差就是列表滚出去的距离
    private var baseMinY: CGFloat? = nil

    /// 列表从最上面滚出去的距离（还没布局过、或者在列表顶上回弹时 ≤ 0）
    var scrolled: CGFloat {
        guard let base = baseMinY, let current = contentMinY else { return 0 }
        return base - current
    }

    /// 列表内容的顶部挪到了 minY：滚动、重新布局都会调到这里
    func contentMoved(to minY: CGFloat) {
        contentMinY = minY
        if baseMinY == nil { baseMinY = minY }
    }
}

/// 「筛选篇目」弹窗（4.2）：从底部弹出，可以下滑或点「取消」关闭。从上到下：搜索、状态、教材、语言、来源、只看、排序（带倒序开关），
/// 底部「取消」和「查看 N 篇」。除了搜索都用点选；改动先放在草稿上，点「查看 N 篇」才写回并关闭，
/// 「重置」把草稿恢复默认（状态回「全部」、搜索清空）但不关闭。
private struct ArticleFilterSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// 文库和各行的可选项：按整个文库算，不随弹窗里的条件变
    let articles: [ArticleItem]
    let tagCounts: [ArticleFilter.TagCount]
    let sourceCounts: [ArticleFilter.OptionCount]
    let langCounts: [ArticleFilter.OptionCount]
    /// 每篇的状态（HomeAgenda.summarize 的 state）：算「查看 N 篇」用
    let states: [String: String]
    /// 点「查看 N 篇」：把草稿（条件 + 状态）写回
    let onApply: (ArticleFilterOptions, String) -> Void

    /// 草稿：弹窗里的修改都在它上面，关掉弹窗就丢掉
    @State private var draftOptions: ArticleFilterOptions
    @State private var draftFilter: String
    @FocusState private var queryFocused: Bool

    init(
        options: ArticleFilterOptions,
        filter: String,
        articles: [ArticleItem],
        tagCounts: [ArticleFilter.TagCount],
        sourceCounts: [ArticleFilter.OptionCount],
        langCounts: [ArticleFilter.OptionCount],
        states: [String: String],
        onApply: @escaping (ArticleFilterOptions, String) -> Void
    ) {
        self.articles = articles
        self.tagCounts = tagCounts
        self.sourceCounts = sourceCounts
        self.langCounts = langCounts
        self.states = states
        self.onApply = onApply
        _draftOptions = State(initialValue: options)
        _draftFilter = State(initialValue: filter)
    }

    /// 「查看 N 篇」的 N：按弹窗里当前的条件（其它条件 + 状态）实时算
    private var previewCount: Int {
        let effective = ArticleFilter.sanitized(draftOptions, tagCounts: tagCounts, sourceCounts: sourceCounts, langCounts: langCounts)
        return ArticleFilter.apply(articles, effective)
            .filter { ArticleFilter.matchesStatus(states[$0.id] ?? "practice", filterKey: draftFilter) }
            .count
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        searchField
                        section("状态") { statusChips }
                        // 文库里一个标签都没有时（空文库）没有可选的，整行不显示
                        if !tagCounts.isEmpty {
                            section("教材") { tagChips }
                        }
                        // 文库里只有一种语言 / 不足 2 种来源时，这一行没有筛选的意义
                        if langCounts.count >= 2 {
                            section("语言") { langChips }
                        }
                        if sourceCounts.count >= 2 {
                            section("来源") { sourceChips }
                        }
                        section("只看") { toggles }
                        section("排序") { sortSection }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                bottomBar
            }
            .background(Arco.pageBg.ignoresSafeArea())
            .navigationTitle("筛选篇目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("重置") { resetDraft() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// 弹窗里的一节：上面是行名，下面是选项（标签多了自动换行）
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Arco.textPrimary)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 搜索框：唯一要打字的地方，可以不填。浅底圆角 12，左侧放大镜；有内容时右侧出现「清除」。按搜索键只是收起键盘
    private var searchField: some View {
        let hasText = !draftOptions.query.isEmpty
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(Arco.textMuted)
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            TextField("搜索标题", text: $draftOptions.query)
                .font(.system(size: 15))
                .foregroundColor(Arco.textPrimary)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($queryFocused)
                .onSubmit { queryFocused = false }
                .frame(minHeight: Arco.minTapSize)
            if hasText {
                // 「清除」按钮：图标 18pt，可点区域 44pt
                Button(action: { draftOptions.query = "" }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(Arco.textMuted)
                        .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.leading, 12)
        // 「清除」按钮自带 44pt 的可点区域，右边只留一点；没有按钮时和左边对称
        .padding(.trailing, hasText ? 2 : 12)
        .frame(minHeight: Arco.minTapSize)
        .background(Arco.fillSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// 状态：单选，和列表上方的状态标签是同一个值
    private var statusChips: some View {
        RcFlowLayout(spacing: 8) {
            ForEach(ReadingHomeView.filters, id: \.key) { f in
                RcChip(text: f.label, selected: draftFilter == f.key) { draftFilter = f.key }
            }
        }
    }

    /// 教材：多选，文库里每个标签一个「标签 N」；一个都不选 = 全部教材
    private var tagChips: some View {
        RcFlowLayout(spacing: 8) {
            ForEach(tagCounts, id: \.tag) { tc in
                let on = draftOptions.tags.contains(tc.tag)
                RcChip(text: "\(tc.tag) \(tc.count)", selected: on) {
                    if on { draftOptions.tags.remove(tc.tag) } else { draftOptions.tags.insert(tc.tag) }
                }
            }
        }
    }

    /// 语言：单选（全部 + 文库里出现过的每种语言）
    private var langChips: some View {
        RcFlowLayout(spacing: 8) {
            RcChip(text: "全部", selected: draftOptions.lang.isEmpty) { draftOptions.lang = "" }
            ForEach(langCounts, id: \.value) { lc in
                RcChip(text: lc.label, selected: draftOptions.lang == lc.value) { draftOptions.lang = lc.value }
            }
        }
    }

    /// 来源：多选，文库里出现过的来源各一个「来源 N」；一个都不选 = 全部来源
    private var sourceChips: some View {
        RcFlowLayout(spacing: 8) {
            ForEach(sourceCounts, id: \.value) { sc in
                let on = draftOptions.sources.contains(sc.value)
                RcChip(text: "\(sc.label) \(sc.count)", selected: on) {
                    if on { draftOptions.sources.remove(sc.value) } else { draftOptions.sources.insert(sc.value) }
                }
            }
        }
    }

    /// 只看：两个开关
    private var toggles: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: $draftOptions.onlyWithErrors) {
                Text("还有没读准的句子")
                    .font(.system(size: 14))
                    .foregroundColor(Arco.textPrimary)
            }
            .tint(Arco.primary)
            Toggle(isOn: $draftOptions.onlyPracticed) {
                Text("练过的（有朗读记录）")
                    .font(.system(size: 14))
                    .foregroundColor(Arco.textPrimary)
            }
            .tint(Arco.primary)
        }
    }

    /// 排序：单选（默认 / 最近练过 / 标题），下面一个「倒序」开关（4.5）——打开后把当前排序的结果整个倒过来。
    /// 样式和「只看」里的开关一致；「查看 N 篇」的 N 按带倒序的 apply 实时算
    private var sortSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            RcFlowLayout(spacing: 8) {
                ForEach(ArticleSort.allCases, id: \.self) { sort in
                    RcChip(text: sort.label, selected: draftOptions.sort == sort) { draftOptions.sort = sort }
                }
            }
            Toggle(isOn: $draftOptions.reverse) {
                Text("倒序")
                    .font(.system(size: 14))
                    .foregroundColor(Arco.textPrimary)
            }
            .tint(Arco.primary)
        }
    }

    /// 底部固定：「取消」和主按钮「查看 N 篇」（N 按弹窗里当前的条件实时算）
    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button(action: { dismiss() }) {
                Text("取消")
            }
            .buttonStyle(RcSecondaryButtonStyle(color: Arco.textPrimary, bg: Arco.cardBg))
            Button(action: applyDraft) {
                Text("查看 \(previewCount) 篇")
            }
            .buttonStyle(RcPrimaryButtonStyle())
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Arco.cardBg)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Arco.border)
                .frame(height: 1)
        }
    }

    /// 「重置」：把弹窗里的条件全部恢复默认（状态回「全部」、搜索清空），不关闭弹窗
    private func resetDraft() {
        draftOptions = ArticleFilterOptions()
        draftFilter = "all"
    }

    /// 「查看 N 篇」：草稿写回正式的条件和状态，再收起弹窗
    private func applyDraft() {
        onApply(draftOptions, draftFilter)
        dismiss()
    }
}

/// 自动换行的标签布局（iOS 16 的 Layout 协议）：一行放不下就换到下一行，iPhone SE 的宽度下也不裁切。
/// 用在筛选弹窗里的各排标签上。
private struct RcFlowLayout: Layout {
    var spacing: CGFloat = 8

    /// 把每个子视图排成若干行：返回各自的 frame 和整体大小
    private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> (rects: [CGRect], size: CGSize) {
        var rects: [CGRect] = []
        rects.reserveCapacity(subviews.count)
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            // 单个标签比一行还宽：让它在这一行内省略，而不是伸出去被裁掉
            if size.width > maxWidth {
                size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            }
            if x > 0 && x + spacing + size.width > maxWidth {
                // 这一行放不下了，换行
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            let left = x > 0 ? x + spacing : 0
            rects.append(CGRect(x: left, y: y, width: size.width, height: size.height))
            x = left + size.width
            rowHeight = max(rowHeight, size.height)
            totalWidth = max(totalWidth, x)
        }
        let height = subviews.isEmpty ? 0 : y + rowHeight
        return (rects, CGSize(width: totalWidth, height: height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        let (_, size) = arrange(subviews, maxWidth: maxWidth)
        // 给了宽度就占满这一行，placeSubviews 才能按同样的宽度排
        return CGSize(width: proposal.width ?? size.width, height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (rects, _) = arrange(subviews, maxWidth: bounds.width)
        for (subview, rect) in zip(subviews, rects) {
            subview.place(
                at: CGPoint(x: bounds.minX + rect.minX, y: bounds.minY + rect.minY),
                proposal: ProposedViewSize(width: rect.width, height: rect.height)
            )
        }
    }
}

/// 今日任务卡（主色卡片）：标签与进度计数、标题、副标题、进度条、唯一的主按钮。
/// 标题占满整行，在自己的范围内换行省略，不与任何图标重叠。
private struct TodayTaskCard: View {
    let tasks: [HomeAgenda.TodayTask]
    let settings: AppSettings
    let onStart: () -> Void
    let onPick: () -> Void

    private var doneCount: Int { tasks.filter { $0.doneToday }.count }
    /// 标题对应的那一篇：第一个还没完成的任务
    private var focus: HomeAgenda.TodayTask? { tasks.first { !$0.doneToday } }

    private var title: String {
        if tasks.isEmpty { return "今天没有要背的" }
        if let f = focus { return HomeAgenda.displayTitle(article: f.article) }
        return "今天的任务都完成啦"
    }

    /// 副标题：到期复习说「复习一遍」，其余说还差几句或几段；全部完成、没有任务时给一句引导
    private var subtitle: String {
        if tasks.isEmpty { return "从背诵库挑一篇，或者让爸爸妈妈加一篇" }
        guard let f = focus else { return "明天再来复习一遍，会记得更牢" }
        return HomeAgenda.taskSubtitle(article: f.article, settings: settings, minutes: f.minutes, reviewDue: f.reviewDue)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("今日任务")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.90))
                Spacer()
                // 没有任务时不显示「0 / 0」
                if !tasks.isEmpty {
                    Text("\(doneCount) / \(tasks.count)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.22)))
                }
            }
            .padding(.bottom, 8)

            Text(title)
                .font(Arco.paperFont(23).weight(.bold))
                .foregroundColor(.white)
                .lineLimit(2)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 14))
                    .lineSpacing(4)
                    .foregroundColor(Color.white.opacity(0.88))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }

            if !tasks.isEmpty {
                HStack(spacing: 6) {
                    // 已完成的排在前面画，进度一眼可见（任务列表本身的顺序不变）
                    let ordered = tasks.filter { $0.doneToday } + tasks.filter { !$0.doneToday }
                    ForEach(Array(ordered.prefix(HomeAgenda.maxTasksShown).enumerated()), id: \.offset) { _, task in
                        Capsule()
                            .fill(Color.white.opacity(task.doneToday ? 1 : 0.32))
                            .frame(height: 5)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, 12)
                .accessibilityHidden(true)
            }

            // 任务都完成时按钮变成「再读一遍」，打开排在最前的一篇；不能出现按下去没反应的按钮
            Button(action: tasks.isEmpty ? onPick : onStart) {
                Text(tasks.isEmpty ? "去挑一篇" : (focus == nil ? "再读一遍" : "开始背诵"))
            }
            .buttonStyle(RcPrimaryButtonStyle(color: .white, textColor: Arco.primary, minHeight: 46, cornerRadius: 14, fontSize: 16))
            .padding(.top, 14)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack(alignment: .topTrailing) {
                Arco.todayGradient
                // 右上角柔光圆环装饰：位于底层并被卡片圆角裁切，不干扰文字阅读
                Circle()
                    .fill(Color.white.opacity(0.13))
                    .frame(width: 148, height: 148)
                    .offset(x: 42, y: -48)
                    .accessibilityHidden(true)
                Circle()
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 84, height: 84)
                    .offset(x: -18, y: -26)
                    .accessibilityHidden(true)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Arco.primary.opacity(0.22), radius: 14, x: 0, y: 6)
    }
}

/// 「我的篇目」的一条：左侧色条内嵌卡片左内缘，状态升级为浅色徽章，底栏带极淡分隔线并与上方左右对齐。
/// 批量选择模式下左侧显示复选框，点卡片任意位置切换选中，不再显示卡片上的操作。
private struct ArticleRow: View {
    let article: ArticleItem
    let summary: HomeAgenda.ArticleSummary
    let onArchive: () -> Void
    let onDelete: () -> Void
    var selectionMode: Bool = false
    var selected: Bool = false
    var onToggleSelect: () -> Void = {}

    private var stateColor: Color {
        switch summary.state {
        case "practice": return Arco.primary
        case "review": return Arco.review
        case "passed": return Arco.success
        default: return Arco.textMuted
        }
    }

    private var stateBg: Color {
        switch summary.state {
        case "practice": return Arco.primaryLight
        case "review": return Arco.reviewLight
        case "passed": return Arco.successLight
        default: return Arco.fillSubtle
        }
    }

    private var stripeColor: Color {
        switch summary.state {
        case "practice": return Arco.primary
        case "review": return Arco.review
        case "passed": return Arco.success
        default: return Arco.borderStrong
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(article.title)
                .font(Arco.paperFont(18).weight(.semibold))
                .foregroundColor(Arco.textPrimary)
                .lineLimit(2)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(HomeAgenda.langLabel(lang: article.lang)) · \(ArticleFilter.tagOf(article))")
                .font(.system(size: 13))
                .foregroundColor(Arco.textMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summaryBlock: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(summary.primary)
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(stateColor)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(stateBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            if !summary.caption.isEmpty {
                Text(summary.caption)
                    .font(.system(size: 12))
                    .foregroundColor(Arco.textMuted)
                    .lineLimit(1)
            }
        }
        .layoutPriority(1)
    }

    private func cardSurface<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) {
                // 左侧状态色条：右圆角内嵌于卡片左内缘（offset -2 后被卡片圆角裁切，兼容低版本 iOS）
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(stripeColor)
                    .frame(width: 6, height: 38)
                    .offset(x: -2)
                    .padding(.top, 16)
                    .accessibilityHidden(true)
            }
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(selectionMode && selected ? Arco.primaryLight : Arco.cardBg)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(selectionMode && selected ? Arco.primary : Arco.border.opacity(0.75), lineWidth: selectionMode && selected ? 1.5 : 0.75)
            )
            .shadow(color: Arco.shadow, radius: 6, x: 0, y: 2)
    }

    var body: some View {
        if selectionMode {
            Button(action: onToggleSelect) {
                cardSurface {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: selected ? "checkmark.square.fill" : "square")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundColor(selected ? Arco.primary : Arco.borderStrong)
                            .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                            .accessibilityHidden(true)
                        titleBlock
                        summaryBlock
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(article.title)，\(selected ? "已选中" : "未选中")")
        } else {
            cardSurface {
                VStack(alignment: .leading, spacing: 0) {
                    NavigationLink(value: PracticeRoute(articleId: article.id)) {
                        HStack(alignment: .center, spacing: 14) {
                            titleBlock
                            summaryBlock
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 11)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Rectangle()
                        .fill(Arco.border.opacity(0.6))
                        .frame(height: 0.75)
                        .padding(.horizontal, 16)

                    HStack(spacing: 0) {
                        Button(action: onArchive) {
                            Text(article.archived ? "恢复" : "归档")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(Arco.textSecondary)
                                .lineLimit(1)
                                .padding(.leading, 16)
                                .padding(.trailing, 10)
                                .frame(minHeight: Arco.minTapSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button(action: onDelete) {
                            Text("删除")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(Arco.danger)
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .frame(minHeight: Arco.minTapSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Spacer(minLength: 0)

                        NavigationLink(value: PracticeRoute(articleId: article.id)) {
                            HStack(spacing: 4) {
                                Text(summary.state == "passed" || summary.state == "archived" ? "打开" : "继续")
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Arco.primary)
                            .padding(.leading, 12)
                            .padding(.trailing, 16)
                            .frame(minHeight: Arco.minTapSize)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - 添加篇目

/// 识别方式的三个选项（文案见规格 4.3）
private struct RecognitionMode {
    let key: String
    let label: String
}

struct ArticleCaptureView: View {
    @EnvironmentObject var store: LocalStore
    @Environment(\.dismiss) private var dismiss
    let aiClient: AiClient
    let appendToArticle: ArticleItem?
    /// 新文章保存或从背诵库导入后回调文章 id（由外层决定是否直接进入朗读页）
    var onSaved: ((String) -> Void)? = nil

    @State private var engineMode: String = "ds_ocr_text"
    @State private var title: String = ""
    @State private var lang: String = "ZH"
    @State private var tag: String = "日常精读"
    @State private var segments: [String] = []
    @State private var editingPage: Int = 1
    @State private var content: String = ""
    @State private var isLoading: Bool = false
    @State private var alertMsg: String = ""
    @State private var showAlert: Bool = false

    @State private var showCamera: Bool = false
    @State private var showDocPicker: Bool = false
    @State private var pickedPhotoItem: PhotosPickerItem? = nil
    @State private var lastRawImage: UIImage? = nil
    /// 相机拍完还没弹出的照片：等相机弹层完全收起后再显示框选页，两个弹层不抢着弹
    @State private var pendingCameraImage: UIImage? = nil
    /// 要框选的照片；非空时弹出框选页。用 item 驱动而不是 isPresented：同一次更新里先放图再置 isPresented，框选页会读到旧的空值而整屏空白
    @State private var cropImage: CropImageItem? = nil

    // 背诵库 / 音频转文字 / 网络目录 / 我的文库
    @State private var showLibrarySheet: Bool = false
    @State private var saveToLibrary: Bool = false
    @State private var audioBusy: Bool = false
    @State private var audioStatus: String = ""
    @State private var showAudioPicker: Bool = false
    /// 本次正文来源（音频转写时记录，保存文章时写进 sourceType）
    @State private var lastSourceType: String = ""
    @State private var showAdvanced: Bool = false
    @State private var didAutoOpenLibrary: Bool = false

    // PDF 识别课文与网络目录：任务详情页、网络目录都在本页的导航栈里打开；导入完成后的提示由本页显示。
    // 栈里有两种页面（PdfImportRoute、RemoteCatalogRoute），所以用不限定类型的 NavigationPath
    @State private var navPath = NavigationPath()
    @State private var toast: String? = nil

    /// 打开这一页时是否直接进背诵库（今日任务卡「去挑一篇」、首次引导）
    private let openLibraryOnOpen: Bool

    private static let recognitionModes: [RecognitionMode] = [
        RecognitionMode(key: "ds_ocr_text", label: "只认文字（推荐）"),
        RecognitionMode(key: "ds_ocr_layout", label: "保留版面（多栏、表格）"),
        RecognitionMode(key: "vision", label: "看图识别（手写、模糊）")
    ]

    init(
        aiClient: AiClient,
        appendToArticle: ArticleItem?,
        openLibrary: Bool = false,
        onSaved: ((String) -> Void)? = nil
    ) {
        self.aiClient = aiClient
        self.appendToArticle = appendToArticle
        self.openLibraryOnOpen = openLibrary
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let target = appendToArticle {
                        ArcoCard(bgColor: Arco.primaryLight) {
                            Text("续录：追加到\(RcText.bookTitle(target.title))")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundColor(Arco.primary)
                            Text("新内容会接在原文后面，朗读记录都保留。")
                                .font(.system(size: 13))
                                .lineSpacing(4)
                                .foregroundColor(Arco.textSecondary)
                        }
                    }

                    sourceCard
                    pdfTasksCard
                    captureCard

                    if !segments.isEmpty {
                        proofreadCard
                    }

                    infoCard
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .background(Arco.pageBg.ignoresSafeArea())
            .navigationTitle(appendToArticle != nil ? "追加一段" : "添加篇目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear(perform: autoOpenLibraryIfNeeded)
            .navigationDestination(for: PdfImportRoute.self) { route in
                PdfImportView(
                    taskId: route.taskId,
                    onBack: { navPath = NavigationPath() },
                    onImported: { count in
                        navPath = NavigationPath()
                        toast = "已导入 \(count) 篇课文"
                    }
                )
            }
            // 网络目录：挑教材 PDF 下载后，在同一个栈里接着打开识别任务详情页；
            // 详情页点「返回」回到的是本页（和 Android 端一样），不再退回目录
            .navigationDestination(for: RemoteCatalogRoute.self) { _ in
                RemoteCatalogView(
                    onBack: { navPath = NavigationPath() },
                    onOpenPdfImport: { taskId in navPath.append(PdfImportRoute(taskId: taskId)) }
                )
            }
            .onChange(of: pickedPhotoItem) { newItem in
                guard let newItem = newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        await MainActor.run {
                            lastRawImage = img
                            cropImage = CropImageItem(image: img)
                            pickedPhotoItem = nil
                        }
                    }
                }
            }
            .sheet(isPresented: $showCamera, onDismiss: {
                // 相机弹层完全收起后再显示框选页，两个弹层不抢着弹
                guard let img = pendingCameraImage else { return }
                pendingCameraImage = nil
                DispatchQueue.main.async {
                    lastRawImage = img
                    cropImage = CropImageItem(image: img)
                }
            }) {
                CameraPickerView(sourceType: .camera) { img in
                    pendingCameraImage = img
                }
            }
            .sheet(isPresented: $showDocPicker) {
                DocumentPickerView(types: [.pdf, .image, .data]) { url in
                    handlePickedDocument(url)
                }
            }
            .fullScreenCover(item: $cropImage) { item in
                ImageCropperSheet(
                    image: item.image,
                    onCancel: { cropImage = nil },
                    onConfirm: { cropped in
                        cropImage = nil
                        if let savedURL = store.saveImageToDisk(cropped, prefix: "crop") {
                            recognizeFile(url: savedURL, isDoc: false)
                        }
                    }
                )
            }
            .alert("提示", isPresented: $showAlert) {
                Button("好的", role: .cancel) {}
            } message: {
                Text(alertMsg)
            }
            .fileImporter(isPresented: $showAudioPicker, allowedContentTypes: [.audio], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    importAudio(from: url)
                }
            }
            .sheet(isPresented: $showLibrarySheet) {
                RecitationLibraryView(appendMode: appendToArticle != nil) { item, keyLinesOnly in
                    importFromLibrary(item, keyLinesOnly: keyLinesOnly)
                }
            }
        }
        .rcToast($toast)
    }

    /// 「PDF 识别任务」：选了教材 PDF、或从网络目录下载后在这里显示进度，点进去可以勾选要导入的课文
    @ViewBuilder
    private var pdfTasksCard: some View {
        let tasks = store.snapshot.pdfImports
        if !tasks.isEmpty {
            // 识别中的和下载中的都算进行中
            let active = tasks.filter { $0.inProgress || $0.isDownloading }.count
            ArcoCard {
                HStack {
                    Text("PDF 识别任务")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Arco.textPrimary)
                    Spacer()
                    Text(active > 0 ? "\(active) 个进行中" : "都可以查看了")
                        .font(.system(size: 13))
                        .foregroundColor(active > 0 ? Arco.primary : Arco.textMuted)
                }
                ForEach(Array(tasks.prefix(3))) { task in
                    pdfTaskRow(task)
                }
            }
        }
    }

    private func pdfTaskRow(_ task: PdfImportTask) -> some View {
        Button {
            navPath.append(PdfImportRoute(taskId: task.id))
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.fileName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Arco.textPrimary)
                        .lineLimit(1)
                    // 与任务详情页同一套文案：正在下载 45% / 已下载，还没有识别课文 / 等待识别 / 找到 n 篇课文 / 识别失败 / 下载失败 …
                    Text(PdfImportEngine.taskStatusLabel(task))
                        .font(.system(size: 13))
                        .foregroundColor(Self.pdfTaskStatusColor(task.status))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if task.inProgress || task.isDownloading {
                    ProgressView().scaleEffect(0.7)
                } else {
                    Text("查看")
                        .font(.system(size: 13))
                        .foregroundColor(Arco.primary)
                }
            }
            .frame(minHeight: Arco.minTapSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 任务卡片上状态文字的颜色：两类失败是红色，已下载待识别是深绿，其余是次要文字色
    private static func pdfTaskStatusColor(_ status: String) -> Color {
        switch status {
        case "failed", "download_failed": return Arco.danger
        case "downloaded": return Arco.successDeep
        default: return Arco.textSecondary
        }
    }

    /// 卡片「从哪里来？」：背诵库 / 音频转文字 / 网络目录
    private var sourceCard: some View {
        ArcoCard {
            Text("从哪里来？")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Arco.textPrimary)
            HStack(spacing: 10) {
                captureTile("books.vertical", appendToArticle != nil ? "背诵库追加" : "背诵库") { showLibrarySheet = true }
                captureTile("waveform", "音频转文字") { showAudioPicker = true }
                // 续录模式下 PDF 走的是直接识别成正文的路（见 handlePickedDocument），不提供整本识别的网络目录
                if appendToArticle == nil {
                    captureTile("icloud.and.arrow.down", "网络目录") { navPath.append(RemoteCatalogRoute()) }
                }
            }
            if audioBusy {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text(audioStatus)
                        .font(.system(size: 14))
                        .foregroundColor(Arco.primary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity)
            }
            Text("背诵库里有古诗文、名著、散文、作文和英语名篇。教材音频可以转成文字，存进「我的文库」反复用。内容只存在这台设备上。")
                .font(.system(size: 13))
                .lineSpacing(5)
                .foregroundColor(Arco.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 卡片「拍照或粘贴」：拍照 / 相册 / 文档，识别方式收在可折叠的「高级设置」里
    private var captureCard: some View {
        ArcoCard {
            Text("拍照或粘贴")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Arco.textPrimary)
            HStack(spacing: 10) {
                captureTile("camera", segments.isEmpty ? "拍照" : "再拍一张") { showCamera = true }
                PhotosPicker(selection: $pickedPhotoItem, matching: .images) {
                    tileLabel("photo.on.rectangle", "相册")
                }
                .buttonStyle(.plain)
                captureTile("doc.text", "文档") { showDocPicker = true }
            }

            if lastRawImage != nil {
                Button(action: {
                    if let raw = lastRawImage {
                        cropImage = CropImageItem(image: raw)
                    }
                }) {
                    Label("同一张图再框一块", systemImage: "crop")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Arco.primary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: Arco.minTapSize)
                        .background(Arco.primaryLight, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            DisclosureGroup(isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("识别方式")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Arco.textSecondary)
                    ForEach(Self.recognitionModes, id: \.key) { mode in
                        let selected = engineMode == mode.key
                        Button(action: { engineMode = mode.key }) {
                            HStack(spacing: 10) {
                                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                                    .font(.system(size: 18))
                                    .foregroundColor(selected ? Arco.primary : Arco.textMuted)
                                Text(mode.label)
                                    .font(.system(size: 14, weight: selected ? .semibold : .regular))
                                    .foregroundColor(Arco.textPrimary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .frame(minHeight: Arco.minTapSize)
                            .background(selected ? Arco.primaryLight : Arco.fillSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8)
            } label: {
                Text(showAdvanced ? "收起高级设置" : "高级设置")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Arco.textSecondary)
                    .frame(minHeight: Arco.minTapSize)
            }

            if isLoading {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text("正在识别…")
                        .font(.system(size: 14))
                        .foregroundColor(Arco.primary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// 分段校对：已录 n 段，上移 / 下移 / 加一段 / 删除
    private var proofreadCard: some View {
        ArcoCard {
            HStack(alignment: .firstTextBaseline) {
                Text("已录 \(segments.count) 段")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Arco.textPrimary)
                Spacer()
                ArcoTag(text: "总字数 \(content.count)", bg: Arco.primaryLight, fg: Arco.primary)
            }
            if segments.count > 1 {
                PageSwitcherBar(page: editingPage, totalPages: segments.count, subtitle: "左右切换，逐段校对") { editingPage = $0 }
            }
            HStack(spacing: 8) {
                Button("上移") {
                    let idx = editingPage - 1
                    if idx > 0 {
                        syncMerged(PaginationEngine.reorderSegments(segments, index: idx, direction: -1))
                        editingPage = idx
                    }
                }
                .buttonStyle(RcSecondaryButtonStyle(color: Arco.textPrimary, bg: Arco.fillSubtle))
                Button("下移") {
                    let idx = editingPage - 1
                    if idx < segments.count - 1 {
                        syncMerged(PaginationEngine.reorderSegments(segments, index: idx, direction: 1))
                        editingPage = idx + 2
                    }
                }
                .buttonStyle(RcSecondaryButtonStyle(color: Arco.textPrimary, bg: Arco.fillSubtle))
                Button("加一段") {
                    segments.append("")
                    editingPage = segments.count
                }
                .buttonStyle(RcSecondaryButtonStyle(color: Arco.textPrimary, bg: Arco.fillSubtle))
                Button("删除") {
                    let idx = editingPage - 1
                    if idx >= 0 && idx < segments.count {
                        var next = segments
                        next.remove(at: idx)
                        editingPage = max(1, min(editingPage, next.count))
                        syncMerged(next)
                    }
                }
                .buttonStyle(RcSecondaryButtonStyle(color: Arco.danger, bg: Arco.dangerLight))
            }
            let curIdx = min(max(0, editingPage - 1), segments.count - 1)
            Text("第 \(curIdx + 1) 段")
                .font(.system(size: 13))
                .foregroundColor(Arco.textSecondary)
            TextEditor(text: Binding(
                get: { segments[safe: curIdx] ?? "" },
                set: { newVal in
                    var next = segments
                    if next.indices.contains(curIdx) { next[curIdx] = newVal }
                    syncMerged(next)
                }
            ))
            .font(.system(size: 14))
            .lineSpacing(5)
            .frame(height: 110)
            .padding(10)
            .scrollContentBackground(.hidden)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Arco.fillSubtle))
        }
    }

    /// 文章信息与全文，保存按钮
    private var infoCard: some View {
        ArcoCard {
            HStack(spacing: 12) {
                Text(appendToArticle != nil ? "追加的内容" : "这篇的信息")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Arco.textPrimary)
                    .lineLimit(1)
                Spacer()
                if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("按空行拆段") {
                        let s = PaginationEngine.splitByBlankLine(content)
                        if !s.isEmpty {
                            editingPage = 1
                            syncMerged(s)
                        }
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Arco.primary)
                    .frame(minHeight: Arco.minTapSize)
                }
            }

            if appendToArticle == nil {
                TextField("标题", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 15))
                Picker("语言", selection: $lang) {
                    Text("中文").tag("ZH")
                    Text("英文").tag("EN")
                    Text("中英混合").tag("MIXED")
                }
                .pickerStyle(.segmented)
                TextField("分类（比如：古诗文、英语课本）", text: $tag)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 15))
                Toggle(isOn: $saveToLibrary) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("同时存入「我的文库」，以后可以反复导入")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Arco.textPrimary)
                        Text("内容只存在这台设备上")
                            .font(.system(size: 13))
                            .foregroundColor(Arco.textMuted)
                    }
                }
                .tint(Arco.primary)
            }

            Text("全文（可以直接粘贴，空行分段）")
                .font(.system(size: 13))
                .foregroundColor(Arco.textSecondary)
            TextEditor(text: $content)
                .font(.system(size: 15))
                .lineSpacing(5)
                .frame(height: 150)
                .padding(10)
                .scrollContentBackground(.hidden)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Arco.fillSubtle))

            Button(action: saveArticle) {
                Label(appendToArticle != nil ? "追加到这篇文章" : "保存并开始背诵", systemImage: "checkmark")
            }
            .buttonStyle(RcPrimaryButtonStyle())
        }
    }

    private func tileLabel(_ sysImg: String, _ label: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: sysImg)
                .font(.system(size: 24))
                .foregroundColor(Arco.primary)
                .frame(height: 24)
            Text(label)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Arco.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: 72)
        .background(Arco.fillSubtle, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func captureTile(_ sysImg: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            tileLabel(sysImg, label)
        }
        .buttonStyle(.plain)
    }

    /// 从「去挑一篇」或首次引导进来时直接弹出背诵库：
    /// 等这一页的转场结束再弹，否则系统的 present 会被忽略
    private func autoOpenLibraryIfNeeded() {
        guard openLibraryOnOpen, !didAutoOpenLibrary else { return }
        didAutoOpenLibrary = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            showLibrarySheet = true
        }
    }

    private func syncMerged(_ newSegs: [String]) {
        segments = newSegs
        let m = PaginationEngine.mergeSegments(newSegs)
        content = m
        if !m.isEmpty { lang = ReadingDiffEngine.detectLanguage(m) }
    }

    /// 文档选择器回调：选的是 PDF 就交给识别课文的任务（整本识别文字，再拆成一篇篇课文）；
    /// 续录模式，以及图片、Word 文档，仍按原来的流程直接识别成一段正文
    private func handlePickedDocument(_ url: URL) {
        if appendToArticle == nil && Self.isPdfFile(url) {
            startPdfImport(from: url)
        } else {
            recognizeFile(url: url, isDoc: true)
        }
    }

    private static func isPdfFile(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "pdf" { return true }
        // 没有扩展名或扩展名不对的，再看系统判定的类型
        let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType
        return type?.conforms(to: .pdf) == true
    }

    /// 选了 PDF：不直接整本塞进编辑框，而是建一个识别任务（复制文件 → 排队 → 打开详情页）
    private func startPdfImport(from url: URL) {
        if store.snapshot.settings.deepseek.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            alertMsg = "请先在「家长中心」里填好识别服务的 API Key，才能识别教材 PDF"
            showAlert = true
            return
        }
        let fileName = url.lastPathComponent
        isLoading = true
        Task { @MainActor in
            let task = await PdfImportQueue.shared.enqueuePdf(from: url, fileName: fileName.isEmpty ? "教材.pdf" : fileName)
            isLoading = false
            guard let task = task else {
                alertMsg = "读取 PDF 失败，请换一份文件再试"
                showAlert = true
                return
            }
            // 等系统选择器完全收起再打开详情页，避免推送被忽略
            try? await Task.sleep(nanoseconds: 400_000_000)
            navPath = NavigationPath()
            navPath.append(PdfImportRoute(taskId: task.id))
        }
    }

    private func recognizeFile(url: URL, isDoc: Bool) {
        isLoading = true
        lastSourceType = ""
        let settings = store.snapshot.settings
        Task {
            do {
                if !isDoc && engineMode == "vision" {
                    let vp = aiClient.resolveProfile(settings: settings, routeKey: settings.routeVision)
                    let res = try await aiClient.extractArticleVision(profile: vp, imageURL: url)
                    await MainActor.run {
                        isLoading = false
                        if appendToArticle == nil && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = res.title }
                        let base = (segments.isEmpty && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? [content.trimmingCharacters(in: .whitespacesAndNewlines)] : segments
                        let updated = base + [res.content]
                        editingPage = updated.count
                        syncMerged(updated)
                    }
                } else {
                    let purpose = engineMode == "ds_ocr_layout" ? "rich_layout_recognition" : "text_recognition"
                    let res = try await aiClient.recognizeFileOcr(profile: settings.deepseek, fileURL: url, purpose: purpose)
                    await MainActor.run {
                        isLoading = false
                        let base = (segments.isEmpty && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? [content.trimmingCharacters(in: .whitespacesAndNewlines)] : segments
                        let updated = base + res.pages
                        editingPage = max(1, updated.count)
                        syncMerged(updated)
                        if appendToArticle == nil && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            title = String((res.fullText.components(separatedBy: "\n").first ?? "").prefix(22))
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    isLoading = false
                    alertMsg = "识别失败：\(error.localizedDescription)"
                    showAlert = true
                }
            }
        }
    }

    /// 保存来源的叫法：界面上不出现引擎和模型名
    private func sourceTypeName() -> String {
        switch engineMode {
        case "ds_ocr_layout": return "拍照识别（保留版面）"
        case "vision": return "看图识别"
        default: return "拍照识别"
        }
    }

    private func saveArticle() {
        let cleanSegs = (segments.isEmpty ? PaginationEngine.splitByBlankLine(content) : segments)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let finalContent = cleanSegs.isEmpty ? content.trimmingCharacters(in: .whitespacesAndNewlines) : PaginationEngine.mergeSegments(cleanSegs)
        guard !finalContent.isEmpty else {
            alertMsg = "先加一点内容再保存"
            showAlert = true
            return
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000)

        if var existing = appendToArticle {
            // 追加时保留原有分段原文（长页再切分只用于朗读，不改写已保存的段落）
            let baseSegs = existing.pages.count > 1
                ? existing.pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                : [existing.content]
            let combined = baseSegs + cleanSegs
            existing.pages = combined
            existing.content = PaginationEngine.mergeSegments(combined)
            existing.lang = ReadingDiffEngine.detectLanguage(existing.content)
            existing.status = "PRACTICING"
            // 文章有新增内容，复习周期从下一次通关重新开始
            existing.lastPassedAt = 0
            existing.reviewStage = 0
            existing.updatedAt = now
            store.upsertArticle(existing)
            dismiss()
            return
        }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = ArticleItem(
            id: "art_\(now)",
            title: trimmedTitle.isEmpty ? String(finalContent.prefix(18)) : trimmedTitle,
            lang: lang,
            tag: tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "日常精读" : tag,
            sourceType: lastSourceType.isEmpty ? sourceTypeName() : lastSourceType,
            content: finalContent,
            pages: cleanSegs.count > 1 ? cleanSegs : [],
            status: "NEW",
            createdAt: now,
            updatedAt: now
        )
        store.upsertArticle(item)
        if saveToLibrary {
            store.upsertLibraryItem(RecitationLibrary.toLibraryItem(
                title: item.title, lang: item.lang, tag: item.tag, text: item.content, sourceType: item.sourceType, now: now
            ))
        }
        // 新文章直接进入朗读页：由外层在页面收起后打开
        onSaved?(item.id)
        dismiss()
    }

    /// 从背诵库或我的文库导入：新文章直接进入朗读；续录模式下追加到原文章
    private func importFromLibrary(_ item: RecitationItem, keyLinesOnly: Bool) {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let fromPersonal = item.stage == RecitationLibrary.stagePersonal
        let perPage = store.snapshot.settings.sentencesPerPage
        let article = RecitationLibrary.toArticle(
            item: item,
            now: now,
            keyLinesOnly: keyLinesOnly,
            sourceType: fromPersonal ? RecitationLibrary.sourcePersonal : RecitationLibrary.sourceBuiltIn,
            maxLines: min(8, max(2, perPage))
        )
        if var existing = appendToArticle {
            // 追加时保留原有分段原文（长页再切分只用于朗读，不改写已保存的段落）
            let baseSegs = existing.pages.isEmpty ? [existing.content] : existing.pages
            let combined = baseSegs + article.pages
            existing.pages = combined
            existing.content = PaginationEngine.mergeSegments(combined)
            existing.lang = ReadingDiffEngine.detectLanguage(existing.content)
            existing.status = "PRACTICING"
            // 文章有新增内容，复习周期从下一次通关重新开始
            existing.lastPassedAt = 0
            existing.reviewStage = 0
            existing.updatedAt = now
            store.upsertArticle(existing)
            dismiss()
            return
        }
        store.upsertArticle(article)
        onSaved?(article.id)
        dismiss()
    }

    /// 把用户选的音频文件解码成 16kHz WAV，交给识别服务转写成可校对的正文
    private func importAudio(from url: URL) {
        guard !audioBusy else { return }
        if store.snapshot.settings.deepseek.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            alertMsg = "请先在「家长中心」里填好 API Key，才能把音频转成文字"
            showAlert = true
            return
        }
        audioBusy = true
        audioStatus = "正在解码音频…"
        let settings = store.snapshot.settings
        let fileName = url.deletingPathExtension().lastPathComponent
        let wavURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("import_\(Int64(Date().timeIntervalSince1970 * 1000)).wav")
        Task { @MainActor in
            do {
                let decoded = try await Task.detached(priority: .userInitiated) {
                    () -> (durationMs: Int, truncated: Bool) in
                    try AudioFileDecoder.decodeToWav(sourceURL: url, outputURL: wavURL)
                }.value
                if decoded.truncated {
                    alertMsg = "音频超过 \(AudioFileDecoder.maxSeconds / 60) 分钟，只转写了前面部分"
                    showAlert = true
                }
                let transcript = try await aiClient.transcribeAudio(profile: settings.deepseek, wavURL: wavURL) { done, total in
                    audioStatus = "正在转写 \(done)/\(total) 段…"
                }
                try? FileManager.default.removeItem(at: wavURL)
                let cleaned = RecitationLibrary.cleanTranscript(transcript)
                audioBusy = false
                audioStatus = ""
                if cleaned.isEmpty {
                    alertMsg = "没有听出声音，请换一段更清晰的音频"
                    showAlert = true
                    return
                }
                let newSegs = PaginationEngine.splitByBlankLine(cleaned)
                let base = (segments.isEmpty && !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    ? [content.trimmingCharacters(in: .whitespacesAndNewlines)]
                    : segments
                lastSourceType = RecitationLibrary.sourceAudio
                if appendToArticle == nil && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { title = fileName }
                syncMerged(base + newSegs)
                editingPage = segments.count
                alertMsg = "转写完成（\(RecitationLibrary.countChars(cleaned)) 字），请逐段校对后保存"
                showAlert = true
            } catch {
                try? FileManager.default.removeItem(at: wavURL)
                audioBusy = false
                audioStatus = ""
                alertMsg = "音频没能转成文字：\(error.localizedDescription)"
                showAlert = true
            }
        }
    }
}

// MARK: - 朗读页

/// 朗读页的两种状态：背诵态（看原文、录音）和结果态（先结论，再错句）
private enum PracticeMode: Equatable {
    case read
    case result
}

/// 转写失败后保留的录音，等待用户重试或放弃
private struct PendingTranscribe {
    let url: URL
    let durationSec: Int
    let sentenceIdx: Int
    let pageIndex: Int
}

/// 录音超过该秒数时提示及时停止（单段识别有时长上限，超长会在停顿处自动分段）
private let longRecordHintSec = 100

/// 朗读页（v1.4）：一屏只做一件事。
/// - 背诵态：正文 + 段切换 + 三个操作（听示范、录音、遮盖）。
/// - 结果态：先说过的没过关，再列读错的句子，每句可以单独重读；逐字对照默认折叠。
/// - 编辑、追加、朗读记录、归档、删除都在右上角「更多」里。
struct ArticlePracticeView: View {
    @EnvironmentObject var store: LocalStore
    @Environment(\.dismiss) private var dismiss
    let articleId: String
    let aiClient: AiClient
    var initialPage: Int = 1
    var openErrors: Bool = false

    @State private var mode: PracticeMode = .read
    /// 当前段（1 基）。0 表示还没选，按进入方式推算
    @State private var readingPage: Int = 0
    /// 0=显示原文，1=全部遮住，2=只看首字
    @State private var maskMode: Int = 0
    @State private var isPeeking: Bool = false
    /// 这次打开页面后调整过的字号；nil 时用设置里记住的
    @State private var fontSizeOverride: Int? = nil
    @State private var detailsExpanded: Bool = false

    @State private var showFontSheet: Bool = false
    @State private var showTtsOptions: Bool = false
    @State private var showHistory: Bool = false
    @State private var showDeleteConfirm: Bool = false
    @State private var showEditorSheet: Bool = false
    @State private var showAppendSheet: Bool = false
    @State private var showRetryAlert: Bool = false
    @State private var pendingRetry: PendingTranscribe? = nil
    @State private var toast: String? = nil
    @State private var alertMsg: String = ""
    @State private var showAlert: Bool = false

    @State private var isFullRecording: Bool = false
    @State private var recSentenceIdx: Int = -1
    @State private var recordSec: Int = 0
    @State private var isBusy: Bool = false
    @State private var isAiLoading: Bool = false
    @State private var playingPath: String = ""
    @State private var ttsActiveKey: String = ""
    @State private var ttsLoadingKey: String = ""
    @State private var ttsSlowMode: Bool = false
    @State private var ttsLoopMode: Bool = false
    /// 「识别出的文字」编辑框：跟着当前段最近一次朗读记录走
    @State private var editableTranscript: String = ""
    @State private var editableSessionId: String = ""

    /// 横向翻页：手指横向拖动产生的临时偏移，以及本次拖动是否已判定为竖向滚动
    @State private var dragOffset: CGFloat = 0
    @State private var draggingHorizontal: Bool = false
    @State private var dragLockedVertical: Bool = false

    @State private var recorder = WavAudioRecorder()
    @State private var player = WavAudioPlayer()
    @State private var ttsPlayer = TtsPronunciationPlayer()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(articleId: String, aiClient: AiClient, initialPage: Int = 1, openErrors: Bool = false) {
        self.articleId = articleId
        self.aiClient = aiClient
        self.initialPage = initialPage
        self.openErrors = openErrors
        // 从复习本进来直接看结果
        _mode = State(initialValue: openErrors ? .result : .read)
    }

    private var article: ArticleItem? {
        store.snapshot.articles.first { $0.id == articleId }
    }

    /// 按当前设置归位后的文章、分段与设置。分段方式可能变化（每页句数调整、长页再切分、内容修改），
    /// 所以每次都把错句与朗读记录重新归位到当前分段。
    private func resolved() -> (art: ArticleItem, pages: [ArticlePageBlock], settings: AppSettings)? {
        guard let source = article else { return nil }
        let settings = store.snapshot.settings
        let pages = PaginationEngine.buildArticlePages(content: source.content, explicitPages: source.pages, sentencesPerPage: settings.sentencesPerPage)
        return (PaginationEngine.reconcileArticle(source, pages: pages), pages, settings)
    }

    /// 当前段的 0 基序号。刚进入时按进入方式推算：
    /// 从复习本进来定位到第一句还没读准的话所在的段，否则用 initialPage。
    private func currentPageIndex(art: ArticleItem, pageCount: Int) -> Int {
        let last = max(0, pageCount - 1)
        if readingPage > 0 { return min(max(0, readingPage - 1), last) }
        if openErrors, let e = art.pendingErrors.first(where: { !$0.resolved }) {
            return min(max(0, e.pageIndex), last)
        }
        return min(max(0, initialPage - 1), last)
    }

    private func fontSize(settings: AppSettings) -> Int {
        min(max(fontSizeOverride ?? settings.readingFontSize, 16), 32)
    }

    private func showToast(_ msg: String) {
        toast = msg
    }

    private func syncEditableTranscript(_ session: ReadingSession?) {
        editableSessionId = session?.id ?? ""
        editableTranscript = session?.recognizedText ?? ""
    }

    // MARK: 正文

    var body: some View {
        Group {
            if let source = article {
                practiceBody(source: source)
            } else {
                Text("这篇已经不在了")
                    .font(.system(size: 15))
                    .foregroundColor(Arco.textSecondary)
            }
        }
    }

    private func practiceBody(source: ArticleItem) -> some View {
        let settings = store.snapshot.settings
        let pages = PaginationEngine.buildArticlePages(content: source.content, explicitPages: source.pages, sentencesPerPage: settings.sentencesPerPage)
        let art = PaginationEngine.reconcileArticle(source, pages: pages)
        let segProg = PaginationEngine.computeSegmentProgressList(pageCount: pages.count, sessions: art.sessions, pendingErrors: art.pendingErrors, passThreshold: settings.passThreshold)
        let pageCount = max(pages.count, 1)
        let curIdx = min(max(0, currentPageIndex(art: art, pageCount: pages.count)), pageCount - 1)
        let block = pages[safe: curIdx] ?? ArticlePageBlock(pageIndex: curIdx, pageNumber: curIdx + 1, text: source.content, sentences: [], sentenceStartIndex: 0)
        let latestForPage = art.sessions.last { $0.pageIndex == block.pageIndex }
        let font = fontSize(settings: settings)

        // 正文骨架与弹窗 / sheet 分成两段修饰符链，减轻类型检查的负担
        let stack = VStack(spacing: 0) {
            if mode == .read {
                // 背诵态：翻页区 → 固定的段切换条 → 操作栏
                readPager(art: art, pages: pages, curIdx: curIdx, fontSize: font)
                if pageCount > 1 {
                    SegmentSwitcher(progress: segProg, current: curIdx + 1) { newPage in
                        switchPage(to: newPage)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 4)
                }
                readActionBar(block: block)
            } else {
                // 结果态：固定的段切换条 → 翻页区 → 操作栏
                if pageCount > 1 {
                    SegmentSwitcher(progress: segProg, current: curIdx + 1) { newPage in
                        switchPage(to: newPage)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 2)
                }
                resultPager(art: art, pages: pages, curIdx: curIdx, settings: settings)
                resultActionBar(hasNext: curIdx + 1 < pages.count)
            }
        }
        .background(Arco.pageBg.ignoresSafeArea())
        .navigationTitle(art.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button(action: { showFontSheet = true }) {
                    Image(systemName: "textformat.size")
                        .foregroundColor(Arco.textSecondary)
                        .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("字号")
                Menu {
                    Button(action: { showEditorSheet = true }) {
                        Label("编辑文章", systemImage: "pencil")
                    }
                    Button(action: { showAppendSheet = true }) {
                        Label("追加一段", systemImage: "plus.rectangle.on.rectangle")
                    }
                    Button(action: {
                        mode = .result
                        detailsExpanded = true
                    }) {
                        Label("逐字对照", systemImage: "character.cursor.ibeam")
                    }
                    Button(action: { showHistory = true }) {
                        Label("朗读记录", systemImage: "clock.arrow.circlepath")
                    }
                    Button(action: { toggleArchive() }) {
                        Label(art.archived ? "取消归档" : "归档", systemImage: art.archived ? "tray.and.arrow.up" : "archivebox")
                    }
                    Button(role: .destructive, action: { showDeleteConfirm = true }) {
                        Label("删除文章", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundColor(Arco.textSecondary)
                        .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("更多")
            }
        }
        .rcToast($toast)
        .onAppear {
            // 朗读和录音期间屏幕常亮，离开页面时恢复
            UIApplication.shared.isIdleTimerDisabled = true
            if let r = resolved() {
                syncEditableTranscript(r.art.sessions.last { $0.pageIndex == currentPageIndex(art: r.art, pageCount: r.pages.count) })
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            _ = recorder.stop()
            isFullRecording = false
            recSentenceIdx = -1
            stopAllPlayback()
            resetDragState()
            // 离开页面时丢弃尚未重试成功的转写录音，避免遗留无引用文件
            discardPendingRetry()
        }
        .onReceive(timer) { _ in
            if isFullRecording || recSentenceIdx >= 0 {
                recordSec += 1
            }
        }
        .onChange(of: latestForPage?.id) { _ in
            // 换了段或有了新的朗读记录：编辑框回到这次识别出的文字
            syncEditableTranscript(latestForPage)
        }
        .onChange(of: mode) { _ in
            resetDragState()
        }
        return alertAndSheetChrome(stack, art: art, pages: pages, settings: settings, font: font)
    }

    /// 朗读页的弹窗与 sheet
    private func alertAndSheetChrome<V: View>(
        _ content: V,
        art: ArticleItem,
        pages: [ArticlePageBlock],
        settings: AppSettings,
        font: Int
    ) -> some View {
        content
            .alert("提示", isPresented: $showAlert) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(alertMsg)
        }
        .alert("删除文章", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                if let r = resolved() {
                    stopAllPlayback()
                    store.deleteArticle(r.art.id)
                }
                dismiss()
            }
        } message: {
            Text("确定删除\(RcText.bookTitle(art.title))吗？它的朗读记录和录音会一起删掉，找不回来。")
        }
        .alert("录音没听清", isPresented: $showRetryAlert) {
            Button("再试一次") {
                if let p = pendingRetry {
                    pendingRetry = nil
                    processWav(wavURL: p.url, durationSec: p.durationSec, targetSentenceIdx: p.sentenceIdx, pageIndex: p.pageIndex)
                }
            }
            Button("放弃", role: .destructive) { discardPendingRetry() }
        } message: {
            Text("刚才的录音保留了，可以直接再试一次，不用重读。")
        }
        .sheet(isPresented: $showAppendSheet) {
            if let r = resolved() {
                ArticleCaptureView(aiClient: aiClient, appendToArticle: r.art)
            }
        }
        .sheet(isPresented: $showEditorSheet) {
            if let r = resolved() {
                ArticleEditorView(article: r.art, sentencesPerPage: r.settings.sentencesPerPage, passThreshold: r.settings.passThreshold) { updated in
                    stopAllPlayback()
                    store.upsertArticle(updated)
                    showToast("文章已更新，进度已按新内容重算")
                }
            }
        }
        .sheet(isPresented: $showFontSheet) {
            FontSizeSheet(initial: font) { size in
                fontSizeOverride = size
                var s = store.snapshot.settings
                s.readingFontSize = size
                store.saveSettings(s)
            }
        }
        .sheet(isPresented: $showTtsOptions) {
            TtsOptionsSheet(
                slow: ttsSlowMode,
                loop: ttsLoopMode,
                onSlow: { v in
                    ttsSlowMode = v
                    ttsPlayer.updateSpeed(v)
                },
                onLoop: { v in
                    ttsLoopMode = v
                    ttsPlayer.updateLoop(v)
                }
            )
        }
        .sheet(isPresented: $showHistory) {
            ReadingHistoryView(sessions: art.sessions, pages: pages, settings: settings, playingPath: playingPath) { path in
                toggleReplay(path)
            }
        }
    }

    // MARK: 横向翻页容器

    /// 背诵态的翻页区：每段一张课文纸，各自竖向滚动
    private func readPager(art: ArticleItem, pages: [ArticlePageBlock], curIdx: Int, fontSize: Int) -> some View {
        pagedContainer(pages: pages, curIdx: curIdx) { _, block in
            let pagePendingCount = art.pendingErrors.filter { $0.pageIndex == block.pageIndex && !$0.resolved }.count
            readContent(block: block, pagePendingCount: pagePendingCount, fontSize: fontSize)
        }
    }

    /// 结果态的翻页区：每段各自的结论卡、错句与逐字对照
    private func resultPager(art: ArticleItem, pages: [ArticlePageBlock], curIdx: Int, settings: AppSettings) -> some View {
        pagedContainer(pages: pages, curIdx: curIdx) { _, block in
            let pageErrors = art.pendingErrors.filter { $0.pageIndex == block.pageIndex }
            let latest = art.sessions.last { $0.pageIndex == block.pageIndex }
            resultContent(block: block, art: art, pageErrors: pageErrors, latest: latest, settings: settings)
        }
    }

    /// 横向排列各段，内容跟手平移；只有超过阈值或快速滑动才切换，边界段抵抗拖动不循环
    private func pagedContainer<PageContent: View>(
        pages: [ArticlePageBlock],
        curIdx: Int,
        @ViewBuilder page: @escaping (Int, ArticlePageBlock) -> PageContent
    ) -> some View {
        let items = pages.isEmpty
            ? [ArticlePageBlock(pageIndex: 0, pageNumber: 1, text: "", sentences: [], sentenceStartIndex: 0)]
            : pages
        let count = items.count
        let safeCur = min(max(0, curIdx), count - 1)
        return GeometryReader { geo in
            let width = geo.size.width
            let height = geo.size.height
            let content = HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, block in
                    ScrollView(.vertical) {
                        page(idx, block)
                    }
                    .frame(width: width, height: height)
                }
            }
            .offset(x: -CGFloat(safeCur) * width + dragOffset)
            .frame(height: height, alignment: .topLeading)
            if count > 1 {
                content.simultaneousGesture(pagerSwipeGesture(width: width, pageCount: count, curIdx: safeCur))
            } else {
                content
            }
        }
        .clipped()
        .contentShape(Rectangle())
    }

    private func pagerSwipeGesture(width: CGFloat, pageCount: Int, curIdx: Int) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard pageCount > 1, !isRecordingOrBusy else { return }
                if !draggingHorizontal {
                    draggingHorizontal = true
                    dragLockedVertical = false
                }
                if dragLockedVertical { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if abs(dy) > abs(dx) && abs(dy) > 10 {
                    dragLockedVertical = true
                    withAnimation(.easeOut(duration: 0.15)) { dragOffset = 0 }
                    return
                }
                guard abs(dx) >= abs(dy) else { return }
                dragOffset = resistedDragOffset(dx, curIdx: curIdx, pageCount: pageCount)
            }
            .onEnded { value in
                let wasActive = draggingHorizontal
                let lockedVertical = dragLockedVertical
                draggingHorizontal = false
                dragLockedVertical = false
                guard pageCount > 1, !isRecordingOrBusy, wasActive, !lockedVertical else {
                    if dragOffset != 0 {
                        withAnimation(.easeOut(duration: 0.18)) { dragOffset = 0 }
                    }
                    return
                }
                let dx = value.translation.width
                let projected = value.predictedEndTranslation.width - dx
                let distanceThreshold = max(width / 5, 44)
                let velocityThreshold: CGFloat = 80
                var target = curIdx
                if dx <= -distanceThreshold || (dx <= -12 && projected <= -velocityThreshold) {
                    if curIdx + 1 < pageCount { target = curIdx + 1 }
                } else if dx >= distanceThreshold || (dx >= 12 && projected >= velocityThreshold) {
                    if curIdx > 0 { target = curIdx - 1 }
                }
                if target != curIdx {
                    withAnimation(.easeOut(duration: 0.24)) {
                        dragOffset = 0
                        switchPage(to: target + 1)
                    }
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        dragOffset = 0
                    }
                }
            }
    }

    /// 第一段继续向右、最后一段继续向左时加阻尼，停在原地不循环
    private func resistedDragOffset(_ dx: CGFloat, curIdx: Int, pageCount: Int) -> CGFloat {
        if dx < 0 && curIdx >= pageCount - 1 { return dx * 0.25 }
        if dx > 0 && curIdx <= 0 { return dx * 0.25 }
        return dx
    }

    /// 录音中或识别忙碌中禁止翻页，防止录音归到错的一段
    private var isRecordingOrBusy: Bool {
        isBusy || isFullRecording || recSentenceIdx >= 0
    }

    /// 点箭头 / 圆点与横向滑动共用的切段入口：更新当前段、「第 n / N 段」、圆点高亮，
    /// 停止示范语音与朗读回放，不自动开始录音或播放
    private func switchPage(to newPage: Int) {
        guard let r = resolved() else { return }
        let count = max(r.pages.count, 1)
        let clamped = min(max(1, newPage), count)
        let current = currentPageIndex(art: r.art, pageCount: r.pages.count) + 1
        guard clamped != current else { return }
        readingPage = clamped
        isPeeking = false
        dragOffset = 0
        stopAllPlayback()
    }

    private func resetDragState() {
        dragOffset = 0
        draggingHorizontal = false
        dragLockedVertical = false
    }

    // MARK: 背诵态

    private func readContent(block: ArticlePageBlock, pagePendingCount: Int, fontSize: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if pagePendingCount > 0 {
                pendingHintBar(count: pagePendingCount)
            }
            paperCard(block: block, fontSize: fontSize)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// 待练提示条：这一段还有没读准的句子
    private func pendingHintBar(count: Int) -> some View {
        Button(action: { mode = .result }) {
            HStack(spacing: 8) {
                Text("这一段还有 \(count) 句没读准")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Arco.warningDeep)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("去练一句")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Arco.warningDeep)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Arco.warningDeep)
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .frame(minHeight: Arco.minTapSize)
            .background(Arco.warningLight, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func maskedText(_ block: ArticlePageBlock) -> String {
        if maskMode == 0 || isPeeking { return block.text }
        let lines = block.sentences.isEmpty ? [block.text] : block.sentences
        return lines.map { HomeAgenda.maskedSentence($0, maskMode: maskMode) }.joined(separator: "\n")
    }

    /// 一张「课本纸」：正文是这一屏最大的字，行距约为字号的 1.8 倍。诗按行居中，像课本；长句散文靠左。
    private func paperCard(block: ArticlePageBlock, fontSize: Int) -> some View {
        let centered = HomeAgenda.isVerse(block.text)
        return VStack(alignment: centered ? .center : .leading, spacing: 22) {
            // 原文是墨色，遮盖用的填空线排成浅色，像课本上的横线，而不是一排黑色色块
            Text(MaskedText.tinted(maskedText(block)))
                .font(Arco.paperFont(CGFloat(fontSize)))
                .lineSpacing(CGFloat(fontSize) * 0.6)
                .foregroundColor(Arco.textPrimary)
                .multilineTextAlignment(centered ? .center : .leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
            if maskMode != 0 {
                Text("按住偷看原文")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Arco.primary)
                    .padding(.horizontal, 20)
                    .frame(minHeight: Arco.minTapSize)
                    .background(Arco.primaryLight, in: Capsule())
                    .onLongPressGesture(minimumDuration: 0.05, pressing: { p in isPeeking = p }, perform: {})
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Arco.cardBg)
                .shadow(color: Arco.shadow, radius: 10, x: 0, y: 4)
        )
    }

    private func readActionBar(block: ArticlePageBlock) -> some View {
        let readParaKey = "read_para_\(block.pageIndex)"
        return VStack(spacing: 12) {
            // 三个操作各占自己的宽度：听示范 | 录音 | 遮盖，左右两块与录音按钮等高，互不挤压
            HStack(spacing: 12) {
                listenTile(
                    isLoading: ttsLoadingKey == readParaKey,
                    isListening: ttsActiveKey == readParaKey,
                    onTap: { toggleTtsPlay(key: readParaKey, text: block.text) },
                    onLongPress: { showTtsOptions = true }
                )
                recordButton
                maskTile
            }
            // 提示文字独占一整行，不受上面三块宽度的影响
            Text(recordingCaption(estimatedSec: ReadingLoad.estimateSeconds(block.text)))
                .font(.system(size: 13))
                .lineSpacing(5)
                .multilineTextAlignment(.center)
                .foregroundColor(isFullRecording && recordSec >= longRecordHintSec ? Arco.danger : Arco.textSecondary)
                .frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(Arco.pageBg)
    }

    /// 听示范：点一下播放 / 停止，长按弹出「慢速」「循环」
    private func listenTile(isLoading: Bool, isListening: Bool, onTap: @escaping () -> Void, onLongPress: @escaping () -> Void) -> some View {
        VStack(spacing: 6) {
            if isLoading {
                ProgressView()
                    .frame(width: 24, height: 24)
            } else {
                Image(systemName: isListening ? "stop.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 24))
                    .foregroundColor(Arco.primary)
                    .frame(width: 24, height: 24)
            }
            Text(isLoading ? "请稍等" : (isListening ? "停止" : "听示范"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Arco.primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 84)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Arco.cardBg)
                .shadow(color: Arco.shadow, radius: 6, x: 0, y: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .gesture(
            // 长按优先；没按够时间的算点一下
            LongPressGesture(minimumDuration: 0.5)
                .exclusively(before: TapGesture())
                .onEnded { value in
                    switch value {
                    case .first(true):
                        onLongPress()
                    case .second():
                        onTap()
                    default:
                        break
                    }
                }
        )
    }

    private var recordButton: some View {
        Button(action: { toggleFullRecord() }) {
            Image(systemName: isFullRecording ? "stop.fill" : "mic.fill")
                .font(.system(size: 34))
                .foregroundColor(.white)
                .frame(width: 84, height: 84)
                .background(isFullRecording ? Arco.danger : Arco.primary)
                .clipShape(Circle())
                .shadow(color: Arco.primary.opacity(0.35), radius: 10, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .accessibilityLabel(isFullRecording ? "读完了，点一下停止" : "开始背诵")
    }

    private var maskTile: some View {
        Button(action: {
            withAnimation(.easeInOut(duration: 0.2)) {
                maskMode = (maskMode + 1) % 3
                isPeeking = false
            }
        }) {
            VStack(spacing: 6) {
                Image(systemName: maskMode == 0 ? "eye.slash" : "eye")
                    .font(.system(size: 24))
                    .foregroundColor(Arco.textPrimary)
                    .frame(width: 24, height: 24)
                Text(HomeAgenda.maskActionLabel(maskMode: maskMode))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Arco.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 84)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Arco.cardBg)
                    .shadow(color: Arco.shadow, radius: 6, x: 0, y: 2)
            )
        }
        .buttonStyle(.plain)
    }

    /// 录音提示：没开始 / 录音中 / 处理中（文案见规格 4.5）
    private func recordingCaption(estimatedSec: Int) -> String {
        if isBusy { return "正在听写你的朗读…" }
        if isFullRecording {
            var s = "正在听你读 · \(RcText.clock(recordSec))　读完了就点一下"
            if recordSec >= longRecordHintSec { s += "\n有点长了，读完请停下" }
            return s
        }
        if estimatedSec > 0 { return "点一下开始，读完再点一下 · 本段大约 \(estimatedSec) 秒" }
        return "点一下开始，读完再点一下"
    }

    // MARK: 结果态

    private func currentVerdict(latestDiff: ReadingDiffResult?, pagePendingCount: Int, attempts: Int, settings: AppSettings) -> HomeAgenda.Verdict {
        if let d = latestDiff {
            return HomeAgenda.verdict(accuracy: d.accuracy, threshold: settings.passThreshold, pendingErrors: pagePendingCount, attempt: attempts)
        }
        if pagePendingCount > 0 {
            return HomeAgenda.Verdict(passed: false, title: "还要练 \(pagePendingCount) 句", subtitle: "把这几句再读一遍就过关了")
        }
        return HomeAgenda.Verdict(passed: false, title: "这一段还没读过", subtitle: "先读一遍，看看读得怎么样")
    }

    /// 没读准的排前面，其余按句序
    private func sortedPageErrors(_ errors: [PendingReadingError]) -> [PendingReadingError] {
        errors.sorted { a, b in
            if a.resolved != b.resolved { return !a.resolved }
            return a.sentenceIndex < b.sentenceIndex
        }
    }

    private func resultContent(block: ArticlePageBlock, art: ArticleItem, pageErrors: [PendingReadingError], latest: ReadingSession?, settings: AppSettings) -> some View {
        let pagePending = pageErrors.filter { !$0.resolved }
        let latestDiff = latest.map { ReadingDiffEngine.computeDiff(expectedText: block.text, actualText: $0.recognizedText, homophoneTolerance: settings.homophoneTolerance) }
        let attempts = art.sessions.filter { $0.pageIndex == block.pageIndex }.count
        let verdict = currentVerdict(latestDiff: latestDiff, pagePendingCount: pagePending.count, attempts: attempts, settings: settings)
        let caption: String
        if !pagePending.isEmpty {
            caption = "点「只练这句」单独重读"
        } else if latest != nil {
            caption = "这一段没有读错的地方"
        } else {
            caption = "读一遍就知道哪里读错了"
        }

        return VStack(alignment: .leading, spacing: 14) {
            VerdictCard(verdict: verdict, diff: latestDiff)

            // 小标题 + 说明：靠间距分开，不叠在一起
            VStack(alignment: .leading, spacing: 6) {
                Text("读错的地方")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(Arco.textPrimary)
                Text(caption)
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .foregroundColor(Arco.textMuted)
            }
            .padding(.leading, 4)

            ForEach(sortedPageErrors(pageErrors)) { err in
                errorCard(err, block: block, settings: settings)
            }

            if let latest = latest, let diff = latestDiff {
                detailsCard(latest: latest, diff: diff, source: block.text)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// 一句读错的话：标签（类型 n 处）+ 第几句；句子原文用荧光笔标出错词；听这句 / 只练这句；我读对了
    private func errorCard(_ err: PendingReadingError, block: ArticlePageBlock, settings: AppSettings) -> some View {
        let isThisRec = recSentenceIdx == err.sentenceIndex
        let isFailed = !err.resolved && !err.lastRecognizedText.isEmpty
        let kind = HomeAgenda.errorKind(summary: err.summary)
        let count = HomeAgenda.errorCount(summary: err.summary)
        let tokens = HomeAgenda.expectedTokens(summary: err.summary)
        let sentTtsKey = "verify_sent_\(err.sentenceIndex)"
        let isPlayingSent = ttsActiveKey == sentTtsKey
        let isLoadingSent = ttsLoadingKey == sentTtsKey
        let sentenceNo = max(1, err.sentenceIndex - block.sentenceStartIndex + 1)
        let hasAudio = !err.lastAudioPath.isEmpty && FileManager.default.fileExists(atPath: err.lastAudioPath)
        let tagBg = err.resolved ? Arco.successLight : (isFailed ? Arco.dangerLight : Arco.warningLight)
        let tagFg = err.resolved ? Arco.success : (isFailed ? Arco.danger : Arco.warningDeep)

        return ArcoCard(borderColor: err.resolved ? Arco.success : (isFailed ? Arco.danger : Arco.warning)) {
            VStack(alignment: .leading, spacing: 10) {
                // 标签、句序靠左，「再测」靠右，中间用 Spacer 撑开
                HStack(spacing: 10) {
                    ArcoTag(text: err.resolved ? "已读准" : "\(kind) \(count) 处", bg: tagBg, fg: tagFg)
                    Text("第 \(sentenceNo) 句")
                        .font(.system(size: 13))
                        .foregroundColor(Arco.textMuted)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if err.resolved {
                        RcTextButton(title: "再测") { retest(err) }
                    }
                }

                Group {
                    if err.resolved {
                        Text(err.text)
                    } else {
                        Text(RcText.highlighted(err.text, tokens: tokens))
                    }
                }
                .font(Arco.paperFont(20))
                .lineSpacing(10)
                .foregroundColor(Arco.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

                if isFailed {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("你读的是：\(err.lastRecognizedText)")
                            .font(.system(size: 13))
                            .lineSpacing(4)
                            .foregroundColor(Arco.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if hasAudio {
                            RcTextButton(
                                title: playingPath == err.lastAudioPath ? "停止回听" : "回听",
                                action: { toggleReplay(err.lastAudioPath) }
                            )
                        }
                    }
                }

                if err.resolved {
                    Label("这句已经读准了", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundColor(Arco.success)
                } else {
                    HStack(spacing: 10) {
                        Button(action: { toggleTtsPlay(key: sentTtsKey, text: err.text) }) {
                            HStack(spacing: 6) {
                                if isLoadingSent {
                                    ProgressView().scaleEffect(0.7)
                                } else {
                                    Image(systemName: isPlayingSent ? "stop.fill" : "speaker.wave.2.fill")
                                }
                                Text(isPlayingSent ? "停止" : "听这句").lineLimit(1)
                            }
                            .font(.system(size: 14, weight: .semibold))
                        }
                        .buttonStyle(RcSecondaryButtonStyle())
                        .disabled(isLoadingSent)

                        Button(action: { toggleSentenceRecord(sentenceIdx: err.sentenceIndex) }) {
                            HStack(spacing: 6) {
                                Image(systemName: isThisRec ? "stop.fill" : "mic.fill")
                                Text(isThisRec ? "读完了 (\(RcText.clock(recordSec)))" : (isFailed ? "再读一次这句" : "只练这句"))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .font(.system(size: 14, weight: .semibold))
                        }
                        .buttonStyle(RcPrimaryButtonStyle(color: isThisRec ? Arco.danger : Arco.primary))
                        .disabled(isBusy)
                    }

                    RcTextButton(title: "我读对了", color: Arco.textSecondary) {
                        markErrorManuallyResolved(sentenceIdx: err.sentenceIndex)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    /// 图例一行放不下时自动折成两行，最后一项「蓝=多读」不会被屏边裁掉
    private var diffLegend: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text("绿=读对").foregroundColor(Arco.success)
                Text("黄底=要注意").foregroundColor(Arco.warningDeep)
                Text("红删除线=漏读").foregroundColor(Arco.danger)
                Text("橙=读错").foregroundColor(Arco.warning)
                Text("蓝=多读").foregroundColor(Arco.review)
            }
            .font(.system(size: 13))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    Text("绿=读对").foregroundColor(Arco.success)
                    Text("黄底=要注意").foregroundColor(Arco.warningDeep)
                    Text("红删除线=漏读").foregroundColor(Arco.danger)
                }
                HStack(spacing: 12) {
                    Text("橙=读错").foregroundColor(Arco.warning)
                    Text("蓝=多读").foregroundColor(Arco.review)
                }
            }
            .font(.system(size: 13))
        }
    }

    /// 可折叠的「逐字对照」：图例、逐字高亮、可改的识别文字、重新比对、AI 点评
    private func detailsCard(latest: ReadingSession, diff: ReadingDiffResult, source: String) -> some View {
        ArcoCard {
            VStack(alignment: .leading, spacing: 12) {
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        detailsExpanded.toggle()
                    }
                }) {
                    HStack(spacing: 8) {
                        Text("逐字对照")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Arco.textPrimary)
                        Spacer()
                        Text(detailsExpanded ? "收起" : "展开")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Arco.primary)
                        Image(systemName: detailsExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Arco.primary)
                    }
                    .frame(minHeight: Arco.minTapSize)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if detailsExpanded {
                    diffLegend

                    Text(RcText.diffAttributed(diff, source: source))
                        .font(.system(size: 16))
                        .lineSpacing(10)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Arco.fillSubtle))

                    Text("识别出的文字（可以修改后重新比对）")
                        .font(.system(size: 13))
                        .foregroundColor(Arco.textSecondary)
                    TextEditor(text: $editableTranscript)
                        .font(.system(size: 14))
                        .lineSpacing(6)
                        .frame(height: 88)
                        .padding(10)
                        .scrollContentBackground(.hidden)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Arco.fillSubtle))

                    HStack(spacing: 10) {
                        Button(action: { recomputeDiff() }) {
                            Text("重新比对").lineLimit(1)
                        }
                        .buttonStyle(RcSecondaryButtonStyle())
                        Button(action: { runAiFeedback() }) {
                            HStack(spacing: 6) {
                                if isAiLoading {
                                    ProgressView().scaleEffect(0.7)
                                } else {
                                    Image(systemName: "sparkles")
                                }
                                Text(isAiLoading ? "点评中…" : "AI 点评").lineLimit(1)
                            }
                            .font(.system(size: 14, weight: .semibold))
                        }
                        .buttonStyle(RcSecondaryButtonStyle())
                        .disabled(isAiLoading)
                    }

                    if !latest.aiFeedback.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("AI 点评")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Arco.textPrimary)
                            Text(latest.aiFeedback)
                                .font(.system(size: 14))
                                .lineSpacing(6)
                                .foregroundColor(Arco.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Arco.fillSubtle))
                    }
                }
            }
        }
    }

    /// 结果态底部：主按钮「下一段」（最后一段或只有一段时「完成」），次按钮「再读一遍」
    private func resultActionBar(hasNext: Bool) -> some View {
        VStack(spacing: 10) {
            Button(action: { goNextSegment() }) {
                Text(hasNext ? "下一段" : "完成")
            }
            .buttonStyle(RcPrimaryButtonStyle())
            Button(action: {
                mode = .read
                isPeeking = false
            }) {
                Text("再读一遍")
            }
            .buttonStyle(RcSecondaryButtonStyle(color: Arco.textPrimary, bg: Arco.cardBg))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Arco.pageBg)
    }

    // MARK: 操作

    private func stopAllPlayback() {
        player.stop()
        playingPath = ""
        ttsPlayer.stop()
        ttsActiveKey = ""
        ttsLoadingKey = ""
    }

    private func toggleTtsPlay(key: String, text: String) {
        if ttsActiveKey == key || ttsLoadingKey == key {
            ttsPlayer.stop()
            ttsActiveKey = ""
            ttsLoadingKey = ""
            return
        }
        player.stop()
        playingPath = ""
        ttsPlayer.speak(
            key: key,
            text: text,
            lang: ReadingDiffEngine.detectLanguage(text),
            aiClient: aiClient,
            settings: store.snapshot.settings,
            slow: ttsSlowMode,
            loop: ttsLoopMode,
            onState: { active, loading in
                ttsActiveKey = active
                ttsLoadingKey = loading ? active : ""
            },
            onNotice: { msg in
                showToast(msg)
            }
        )
    }

    private func toggleReplay(_ path: String) {
        if playingPath == path {
            player.stop()
            playingPath = ""
        } else {
            ttsPlayer.stop()
            ttsActiveKey = ""
            ttsLoadingKey = ""
            playingPath = path
            player.play(path: path) { playingPath = "" }
        }
    }

    private func toggleFullRecord() {
        guard let r = resolved() else { return }
        if isFullRecording {
            let (url, dur) = recorder.stop()
            isFullRecording = false
            if let u = url {
                processWav(wavURL: u, durationSec: dur, targetSentenceIdx: -1, pageIndex: currentPageIndex(art: r.art, pageCount: r.pages.count))
            }
        } else {
            guard !isBusy else { return }
            discardPendingRetry()
            stopAllPlayback()
            recordSec = 0
            recorder.start(outputURL: store.newAudioURL()) { ok, err in
                if ok {
                    isFullRecording = true
                } else {
                    alertMsg = err ?? "没能开始录音"
                    showAlert = true
                }
            }
        }
    }

    private func toggleSentenceRecord(sentenceIdx: Int) {
        guard let r = resolved() else { return }
        if recSentenceIdx == sentenceIdx {
            let (url, dur) = recorder.stop()
            recSentenceIdx = -1
            if let u = url {
                processWav(wavURL: u, durationSec: dur, targetSentenceIdx: sentenceIdx, pageIndex: currentPageIndex(art: r.art, pageCount: r.pages.count))
            }
        } else {
            guard !isBusy else { return }
            discardPendingRetry()
            stopAllPlayback()
            recordSec = 0
            recorder.start(outputURL: store.newAudioURL()) { ok, err in
                if ok {
                    recSentenceIdx = sentenceIdx
                } else {
                    alertMsg = err ?? "没能开始录音"
                    showAlert = true
                }
            }
        }
    }

    /// 放弃尚未重试的转写录音（开始新录音或离开页面时调用），避免遗留无引用文件
    private func discardPendingRetry() {
        if let p = pendingRetry {
            try? FileManager.default.removeItem(at: p.url)
        }
        pendingRetry = nil
    }

    /// 转写失败或没有识别到语音时不丢弃录音：弹窗让用户「再试一次」或「放弃」，不用重读
    private func processWav(wavURL: URL, durationSec: Int, targetSentenceIdx: Int, pageIndex: Int) {
        guard let r = resolved() else { return }
        isBusy = true
        pendingRetry = nil
        let settings = r.settings
        let art = r.art
        let pages = r.pages
        Task {
            do {
                let recognized = try await aiClient.transcribeAudio(profile: settings.deepseek, wavURL: wavURL)
                await MainActor.run {
                    isBusy = false
                    if recognized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        pendingRetry = PendingTranscribe(url: wavURL, durationSec: durationSec, sentenceIdx: targetSentenceIdx, pageIndex: pageIndex)
                        showRetryAlert = true
                        return
                    }
                    if targetSentenceIdx >= 0 {
                        applySentenceResult(art: art, pages: pages, settings: settings, recognized: recognized, wavURL: wavURL, sentenceIdx: targetSentenceIdx)
                    } else {
                        applyPageResult(art: art, pages: pages, settings: settings, recognized: recognized, durationSec: durationSec, wavURL: wavURL, pageIndex: pageIndex)
                    }
                }
            } catch {
                await MainActor.run {
                    isBusy = false
                    pendingRetry = PendingTranscribe(url: wavURL, durationSec: durationSec, sentenceIdx: targetSentenceIdx, pageIndex: pageIndex)
                    showRetryAlert = true
                }
            }
        }
    }

    /// 整段朗读的结果：记一条朗读记录，重算这一段的错句，然后切到结果态
    private func applyPageResult(art: ArticleItem, pages: [ArticlePageBlock], settings: AppSettings, recognized: String, durationSec: Int, wavURL: URL, pageIndex: Int) {
        let block = pages[safe: min(max(0, pageIndex), pages.count - 1)] ?? ArticlePageBlock(pageIndex: pageIndex, pageNumber: pageIndex + 1, text: art.content, sentences: [], sentenceStartIndex: 0)
        let diff = ReadingDiffEngine.computeDiff(expectedText: block.text, actualText: recognized, homophoneTolerance: settings.homophoneTolerance)
        let toks = ReadingDiffEngine.countTokens(recognized)
        let wpm = durationSec > 0 ? (toks * 60) / durationSec : toks
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let sess = ReadingSession(
            id: "sess_\(now)",
            articleId: art.id,
            createdAt: now,
            createdAtLabel: LocalStore.formatTime(now),
            mode: maskMode == 0 ? "看原文朗读" : "背诵",
            pageIndex: block.pageIndex,
            audioPath: wavURL.path,
            durationSec: durationSec,
            wpm: wpm,
            recognizedText: recognized,
            accuracy: diff.accuracy,
            errorCount: diff.miss + diff.sub + diff.extra,
            sentenceStartIndex: block.sentenceStartIndex,
            sentenceCount: block.sentences.count
        )
        let newErrs = ReadingDiffEngine.detectErrorSentences(expectedText: block.text, actualText: recognized, pageIndex: block.pageIndex, sentenceOffset: block.sentenceStartIndex, homophoneTolerance: settings.homophoneTolerance)
        var updated = art
        updated.sessions.append(sess)
        updated.pendingErrors = art.pendingErrors.filter { $0.pageIndex != block.pageIndex && !$0.resolved } + newErrs
        updated.updatedAt = now
        let segs = PaginationEngine.computeSegmentProgressList(pageCount: pages.count, sessions: updated.sessions, pendingErrors: updated.pendingErrors, passThreshold: settings.passThreshold)
        let allPassed = !segs.isEmpty && segs.allSatisfy { $0.passed }
        let pass = PaginationEngine.applyPassResult(article: art, allPassed: allPassed, nowMs: now)
        updated.status = pass.status
        updated.lastPassedAt = pass.lastPassedAt
        updated.reviewStage = pass.reviewStage
        store.upsertArticle(updated)

        syncEditableTranscript(sess)
        readingPage = block.pageIndex + 1
        mode = .result
        detailsExpanded = false
        isPeeking = false
        let verdict = HomeAgenda.verdict(accuracy: diff.accuracy, threshold: settings.passThreshold, pendingErrors: newErrs.count, attempt: 1)
        showToast("听完了！\(diff.accuracy)%" + (verdict.passed ? "，过关" : ""))
    }

    /// 单句重读的结果
    private func applySentenceResult(art: ArticleItem, pages: [ArticlePageBlock], settings: AppSettings, recognized: String, wavURL: URL, sentenceIdx: Int) {
        guard let i = art.pendingErrors.firstIndex(where: { $0.sentenceIndex == sentenceIdx }) else { return }
        let d = ReadingDiffEngine.computeDiff(expectedText: art.pendingErrors[i].text, actualText: recognized, homophoneTolerance: settings.homophoneTolerance)
        let passedThis = d.accuracy >= settings.passThreshold
        let errSummary = ReadingDiffEngine.summarizeDiffErrors(d)
        var updatedErrors = art.pendingErrors
        updatedErrors[i].lastVerifyAccuracy = d.accuracy
        updatedErrors[i].lastAudioPath = wavURL.path
        if passedThis {
            updatedErrors[i].resolved = true
            updatedErrors[i].lastRecognizedText = ""
            if d.homophone > 0 {
                updatedErrors[i].summary = "验证通过（含 \(d.homophone) 处同音转写自动放行）"
            }
        } else {
            updatedErrors[i].lastRecognizedText = recognized
            updatedErrors[i].summary = errSummary
        }
        let segs = PaginationEngine.computeSegmentProgressList(pageCount: pages.count, sessions: art.sessions, pendingErrors: updatedErrors, passThreshold: settings.passThreshold)
        let allPassed = !segs.isEmpty && segs.allSatisfy { $0.passed }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let pass = PaginationEngine.applyPassResult(article: art, allPassed: allPassed, nowMs: now)
        var updated = art
        updated.pendingErrors = updatedErrors
        updated.status = pass.status
        updated.lastPassedAt = pass.lastPassedAt
        updated.reviewStage = pass.reviewStage
        updated.updatedAt = now
        store.upsertArticle(updated)

        if passedThis && d.homophone > 0 {
            showToast("这句过关了（\(d.accuracy)%，有 \(d.homophone) 个字读音相近，已算对）")
        } else if passedThis {
            showToast("这句过关了（\(d.accuracy)%）")
        } else {
            showToast("还差一点（\(d.accuracy)%）：\(errSummary)")
        }
    }

    /// 人工确认读对
    private func markErrorManuallyResolved(sentenceIdx: Int) {
        guard let r = resolved() else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let updatedErrors = r.art.pendingErrors.map { e in
            guard e.sentenceIndex == sentenceIdx else { return e }
            var err = e
            err.resolved = true
            err.lastVerifyAccuracy = max(err.lastVerifyAccuracy, r.settings.passThreshold)
            err.lastRecognizedText = ""
            err.summary = "家长确认读对了"
            return err
        }
        let segs = PaginationEngine.computeSegmentProgressList(pageCount: r.pages.count, sessions: r.art.sessions, pendingErrors: updatedErrors, passThreshold: r.settings.passThreshold)
        let allPassed = !segs.isEmpty && segs.allSatisfy { $0.passed }
        let pass = PaginationEngine.applyPassResult(article: r.art, allPassed: allPassed, nowMs: now)
        var updated = r.art
        updated.pendingErrors = updatedErrors
        updated.status = pass.status
        updated.lastPassedAt = pass.lastPassedAt
        updated.reviewStage = pass.reviewStage
        updated.updatedAt = now
        store.upsertArticle(updated)
        showToast("已记为读对")
    }

    /// 已读准的句子再测一次：重新变回待练
    private func retest(_ err: PendingReadingError) {
        guard let r = resolved() else { return }
        var updated = r.art
        updated.pendingErrors = r.art.pendingErrors.map { e in
            guard e.sentenceIndex == err.sentenceIndex else { return e }
            var e2 = e
            e2.resolved = false
            e2.lastRecognizedText = ""
            return e2
        }
        updated.status = "PRACTICING"
        store.upsertArticle(updated)
    }

    /// 改过「识别出的文字」后按新文字重新比对这一段
    private func recomputeDiff() {
        guard let r = resolved() else { return }
        guard let session = r.art.sessions.first(where: { $0.id == editableSessionId }) else { return }
        let clean = editableTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let block = r.pages[safe: min(max(0, session.pageIndex), r.pages.count - 1)] ?? ArticlePageBlock(pageIndex: 0, pageNumber: 1, text: r.art.content, sentences: [], sentenceStartIndex: 0)
        let nd = ReadingDiffEngine.computeDiff(expectedText: block.text, actualText: clean, homophoneTolerance: r.settings.homophoneTolerance)
        let newErrs = ReadingDiffEngine.detectErrorSentences(expectedText: block.text, actualText: clean, pageIndex: block.pageIndex, sentenceOffset: block.sentenceStartIndex, homophoneTolerance: r.settings.homophoneTolerance)
        var updated = r.art
        updated.sessions = r.art.sessions.map { s in
            guard s.id == session.id else { return s }
            var s2 = s
            s2.recognizedText = clean
            s2.accuracy = nd.accuracy
            s2.errorCount = nd.miss + nd.sub + nd.extra
            return s2
        }
        updated.pendingErrors = r.art.pendingErrors.filter { $0.pageIndex != block.pageIndex && !$0.resolved } + newErrs
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let segs = PaginationEngine.computeSegmentProgressList(pageCount: r.pages.count, sessions: updated.sessions, pendingErrors: updated.pendingErrors, passThreshold: r.settings.passThreshold)
        let allPassed = !segs.isEmpty && segs.allSatisfy { $0.passed }
        let pass = PaginationEngine.applyPassResult(article: r.art, allPassed: allPassed, nowMs: now)
        updated.status = pass.status
        updated.lastPassedAt = pass.lastPassedAt
        updated.reviewStage = pass.reviewStage
        updated.updatedAt = now
        store.upsertArticle(updated)
        showToast("重新比对：\(nd.accuracy)%")
    }

    /// AI 点评当前段最近一次朗读
    private func runAiFeedback() {
        guard !isAiLoading, let r = resolved() else { return }
        guard let session = r.art.sessions.first(where: { $0.id == editableSessionId }) ?? r.art.sessions.last else { return }
        let block = r.pages[safe: min(max(0, session.pageIndex), r.pages.count - 1)] ?? ArticlePageBlock(pageIndex: 0, pageNumber: 1, text: r.art.content, sentences: [], sentenceStartIndex: 0)
        isAiLoading = true
        let tp = aiClient.resolveProfile(settings: r.settings, routeKey: r.settings.routeText)
        let art = r.art
        Task {
            do {
                let reply = try await aiClient.analyzeReadingErrors(profile: tp, expectedText: block.text, recognizedText: session.recognizedText, accuracy: session.accuracy)
                await MainActor.run {
                    isAiLoading = false
                    var updated = art
                    if let i = updated.sessions.firstIndex(where: { $0.id == session.id }) {
                        // 只存点评正文：界面里不出现模型名
                        updated.sessions[i].aiFeedback = reply
                        store.upsertArticle(updated)
                    }
                }
            } catch {
                await MainActor.run {
                    isAiLoading = false
                    showToast("点评失败：\(error.localizedDescription)")
                }
            }
        }
    }

    private func toggleArchive() {
        guard let r = resolved() else { return }
        store.setArticleArchived(r.art.id, archived: !r.art.archived)
        showToast(r.art.archived ? "已取消归档" : "已归档")
    }

    /// 「下一段」：还有下一段就切过去继续背；最后一段（或只有一段）就完成，回到今日
    private func goNextSegment() {
        guard let r = resolved() else { return }
        stopAllPlayback()
        let cur = currentPageIndex(art: r.art, pageCount: r.pages.count)
        if cur + 1 < r.pages.count {
            readingPage = cur + 2
            mode = .read
            detailsExpanded = false
            isPeeking = false
        } else {
            dismiss()
        }
    }
}

// MARK: - 朗读页的部件

/// 段切换：「‹」圆点「›」+「第 i / n 段」。每个可点区域高 44pt。
/// 段数超过 12 时圆点会挤到两边的箭头上，只留文字。
private struct SegmentSwitcher: View {
    let progress: [SegmentProgress]
    let current: Int
    let onChange: (Int) -> Void

    private var showDots: Bool { (2...12).contains(progress.count) }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                arrow("chevron.left", enabled: current > 1, label: "上一段") { onChange(current - 1) }

                if showDots {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 2) {
                            ForEach(progress) { seg in
                                let active = current == seg.pageNumber
                                Button(action: { onChange(seg.pageNumber) }) {
                                    // 外层只负责可点区域（44pt 高），内层才是看得见的圆点
                                    Capsule()
                                        .fill(active ? Arco.primary : (seg.passed ? Arco.success : Arco.borderStrong))
                                        .frame(width: active ? 22 : 10, height: 10)
                                        .frame(width: active ? 34 : 20, height: Arco.minTapSize)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    Text("第 \(current) / \(progress.count) 段")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Arco.textPrimary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                }

                arrow("chevron.right", enabled: current < progress.count, label: "下一段") { onChange(current + 1) }
            }
            if showDots {
                Text("第 \(current) / \(progress.count) 段")
                    .font(.system(size: 13))
                    .foregroundColor(Arco.textMuted)
            }
        }
    }

    private func arrow(_ symbol: String, enabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(enabled ? Arco.textPrimary : Arco.borderStrong)
                .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// 结论卡：先说过没过关，再给准确度圆环和读对 / 漏读 / 读错 / 多读。
/// 文字占满剩余宽度并在自己的范围内换行；圆环固定 84pt，两者之间留 16。
private struct VerdictCard: View {
    let verdict: HomeAgenda.Verdict
    let diff: ReadingDiffResult?

    private var strong: Color { verdict.passed ? Arco.successDeep : Arco.warningDeep }
    private var soft: Color { verdict.passed ? Arco.successLight : Arco.warningLight }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verdict.title)
                        .font(Arco.paperFont(28).weight(.bold))
                        .foregroundColor(strong)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verdict.subtitle)
                        .font(.system(size: 15))
                        .lineSpacing(5)
                        .foregroundColor(strong.opacity(0.9))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let d = diff {
                    AccuracyRing(accuracy: d.accuracy, color: verdict.passed ? Arco.success : Arco.warning, soft: soft, textColor: strong)
                }
            }

            if let d = diff {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(d.ok) 个字读对")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(strong)
                    Text("漏读 \(d.miss) · 读错 \(d.sub) · 多读 \(d.extra)")
                        .font(.system(size: 14))
                        .foregroundColor(strong.opacity(0.9))
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(soft, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Arco.shadow, radius: 8, x: 0, y: 2)
    }
}

/// 准确度圆环
private struct AccuracyRing: View {
    let accuracy: Int
    let color: Color
    let soft: Color
    let textColor: Color

    var body: some View {
        let frac = CGFloat(min(max(accuracy, 0), 100)) / 100
        ZStack {
            Circle().stroke(soft, lineWidth: 8)
            Circle()
                .trim(from: 0, to: frac)
                .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(accuracy)%")
                .font(.system(size: 19, weight: .bold))
                .foregroundColor(textColor)
        }
        .frame(width: 84, height: 84)
        .accessibilityLabel("准确度 \(accuracy)%")
    }
}

/// 正文字号：小一些 / 大一些，16–32，确认后记住
private struct FontSizeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var size: Int
    let onConfirm: (Int) -> Void

    init(initial: Int, onConfirm: @escaping (Int) -> Void) {
        _size = State(initialValue: min(max(initial, 16), 32))
        self.onConfirm = onConfirm
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                HStack(spacing: 16) {
                    Button("小一些") { size = max(16, size - 2) }
                        .buttonStyle(.bordered)
                        .frame(minHeight: Arco.minTapSize)
                    Text("\(size)")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(Arco.textPrimary)
                        .frame(minWidth: Arco.minTapSize)
                    Button("大一些") { size = min(32, size + 2) }
                        .buttonStyle(.bordered)
                        .frame(minHeight: Arco.minTapSize)
                }
                Text("床前明月光，疑是地上霜。")
                    .font(Arco.paperFont(CGFloat(size)))
                    .lineSpacing(CGFloat(size) * 0.7)
                    .multilineTextAlignment(.center)
                    .foregroundColor(Arco.textPrimary)
                    .padding(.horizontal, 24)
                Spacer()
            }
            .padding(.top, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Arco.pageBg.ignoresSafeArea())
            .navigationTitle("正文字号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("好了") {
                        onConfirm(size)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// 长按「听示范」弹出：慢速、循环
private struct TtsOptionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var slow: Bool
    @State private var loop: Bool
    let onSlow: (Bool) -> Void
    let onLoop: (Bool) -> Void

    init(slow: Bool, loop: Bool, onSlow: @escaping (Bool) -> Void, onLoop: @escaping (Bool) -> Void) {
        _slow = State(initialValue: slow)
        _loop = State(initialValue: loop)
        self.onSlow = onSlow
        self.onLoop = onLoop
    }

    var body: some View {
        NavigationStack {
            List {
                Toggle(isOn: $slow) {
                    Text("慢速")
                }
                .onChange(of: slow) { onSlow($0) }
                Toggle(isOn: $loop) {
                    Text("循环")
                }
                .onChange(of: loop) { onLoop($0) }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Arco.pageBg.ignoresSafeArea())
            .navigationTitle("听示范")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("好了") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// 朗读记录：每行一次朗读，点行打开那一次的结果
private struct ReadingHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    let sessions: [ReadingSession]
    let pages: [ArticlePageBlock]
    let settings: AppSettings
    let playingPath: String
    let onReplay: (String) -> Void

    private var reversed: [ReadingSession] { Array(sessions.reversed()) }

    private func block(for session: ReadingSession) -> ArticlePageBlock {
        pages[safe: min(max(0, session.pageIndex), pages.count - 1)]
            ?? ArticlePageBlock(pageIndex: 0, pageNumber: 1, text: "", sentences: [], sentenceStartIndex: 0)
    }

    private func hasAudio(_ session: ReadingSession) -> Bool {
        !session.audioPath.isEmpty && FileManager.default.fileExists(atPath: session.audioPath)
    }

    /// 这一段的第一行，最多 24 个字
    private func firstLine(_ session: ReadingSession) -> String {
        String((block(for: session).text.components(separatedBy: "\n").first ?? "").prefix(24))
    }

    var body: some View {
        NavigationStack {
            Group {
                if reversed.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "clock")
                            .font(.system(size: 28))
                            .foregroundColor(Arco.textMuted)
                        Text("还没有朗读记录")
                            .font(.system(size: 15))
                            .foregroundColor(Arco.textMuted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(reversed) { sess in
                            NavigationLink {
                                SessionResultView(session: sess, block: block(for: sess), settings: settings, playingPath: playingPath, onReplay: onReplay)
                            } label: {
                                historyRow(sess)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Arco.pageBg.ignoresSafeArea())
            .navigationTitle("朗读记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    /// 每行「{时间} · 第 {i} 段 · {acc}% · {秒} 秒」，有录音时右侧「回听」
    private func historyRow(_ sess: ReadingSession) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(sess.createdAtLabel) · 第 \(sess.pageIndex + 1) 段 · \(sess.accuracy)% · \(sess.durationSec) 秒")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(sess.accuracy >= settings.passThreshold ? Arco.success : Arco.textPrimary)
                    .lineLimit(2)
                Text(firstLine(sess))
                    .font(.system(size: 13))
                    .foregroundColor(Arco.textMuted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if hasAudio(sess) {
                Button(action: { onReplay(sess.audioPath) }) {
                    Text(playingPath == sess.audioPath ? "停止" : "回听")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Arco.primary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: Arco.minTapSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

/// 某一次朗读的结果：准确度、读对 / 漏读 / 读错 / 多读、逐字对照
private struct SessionResultView: View {
    let session: ReadingSession
    let block: ArticlePageBlock
    let settings: AppSettings
    let playingPath: String
    let onReplay: (String) -> Void

    private var hasAudio: Bool {
        !session.audioPath.isEmpty && FileManager.default.fileExists(atPath: session.audioPath)
    }

    var body: some View {
        let diff = ReadingDiffEngine.computeDiff(expectedText: block.text, actualText: session.recognizedText, homophoneTolerance: settings.homophoneTolerance)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Text("\(session.createdAtLabel) · \(session.durationSec) 秒")
                        .font(.system(size: 13))
                        .foregroundColor(Arco.textMuted)
                        .lineLimit(2)
                    Spacer()
                    if hasAudio {
                        Button(action: { onReplay(session.audioPath) }) {
                            Text(playingPath == session.audioPath ? "停止回听" : "回听")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Arco.primary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: Arco.minTapSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text("\(diff.ok) 个字读对　漏读 \(diff.miss) · 读错 \(diff.sub) · 多读 \(diff.extra)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Arco.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(RcText.diffAttributed(diff, source: block.text))
                    .font(.system(size: 15))
                    .lineSpacing(9)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Arco.fillSubtle))

                VStack(alignment: .leading, spacing: 6) {
                    Text("第 \(session.pageIndex + 1) 段原文")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Arco.textMuted)
                    Text(block.text)
                        .font(Arco.paperFont(17))
                        .lineSpacing(10)
                        .foregroundColor(Arco.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
        }
        .background(Arco.pageBg.ignoresSafeArea())
        .navigationTitle("第 \(session.pageIndex + 1) 段 · \(session.accuracy)%")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 编辑文章

/// 编辑已保存的文章：修改标题、逐段改文字、调序、删除或新增段落。
/// 拍照认错的字如果只能重新录文，就会被当成标准答案反复判错，所以保存后必须能改。
struct ArticleEditorView: View {
    @Environment(\.dismiss) private var dismiss
    let article: ArticleItem
    let sentencesPerPage: Int
    let passThreshold: Int
    let onSave: (ArticleItem) -> Void

    @State private var title: String
    @State private var segments: [String]
    @State private var showEmptyAlert: Bool = false

    init(article: ArticleItem, sentencesPerPage: Int, passThreshold: Int, onSave: @escaping (ArticleItem) -> Void) {
        self.article = article
        self.sentencesPerPage = sentencesPerPage
        self.passThreshold = passThreshold
        self.onSave = onSave
        _title = State(initialValue: article.title)
        let trimmed = article.pages.count > 1
            ? article.pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            : [article.content]
        _segments = State(initialValue: trimmed.isEmpty ? [article.content] : trimmed)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("保存后朗读进度与错句会按新内容重新归位")
                        .font(.system(size: 13))
                        .foregroundColor(Arco.textMuted)
                    TextField("标题", text: $title)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 15))
                    ForEach(segments.indices, id: \.self) { idx in
                        // 删除/调序后索引会变化，越界时跳过渲染，避免崩溃
                        if segments.indices.contains(idx) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text("第 \(idx + 1) 段 · \(segments[idx].count) 字")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(Arco.textSecondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Button(action: { move(idx, -1) }) {
                                        Image(systemName: "chevron.up")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(Arco.textSecondary)
                                            .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(idx == 0)
                                    Button(action: { move(idx, 1) }) {
                                        Image(systemName: "chevron.down")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(Arco.textSecondary)
                                            .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(idx == segments.count - 1)
                                    Button(role: .destructive, action: { remove(idx) }) {
                                        Image(systemName: "trash")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(Arco.danger)
                                            .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(segments.count == 1)
                                }
                                TextEditor(text: Binding(
                                    get: { segments[safe: idx] ?? "" },
                                    set: { newValue in
                                        if segments.indices.contains(idx) { segments[idx] = newValue }
                                    }
                                ))
                                .font(.system(size: 14))
                                .lineSpacing(5)
                                .frame(height: 110)
                                .padding(10)
                                .scrollContentBackground(.hidden)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Arco.fillSubtle))
                            }
                        }
                    }
                    Button(action: { segments.append("") }) {
                        Label("在末尾新增一段", systemImage: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Arco.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: Arco.minTapSize)
                            .background(Arco.fillSubtle, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Button(action: save) {
                        Text("保存修改")
                    }
                    .buttonStyle(RcPrimaryButtonStyle())
                }
                .padding(16)
            }
            .background(Arco.pageBg.ignoresSafeArea())
            .navigationTitle("编辑文章")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
            .alert("无法保存", isPresented: $showEmptyAlert) {
                Button("好的", role: .cancel) {}
            } message: {
                Text("至少保留一段有效内容")
            }
        }
    }

    private func move(_ idx: Int, _ direction: Int) {
        let target = idx + direction
        guard segments.indices.contains(idx), segments.indices.contains(target) else { return }
        segments.swapAt(idx, target)
    }

    private func remove(_ idx: Int) {
        guard segments.count > 1, segments.indices.contains(idx) else { return }
        segments.remove(at: idx)
    }

    private func save() {
        guard let updated = PaginationEngine.applyEditedContent(
            article: article,
            segments: segments,
            sentencesPerPage: sentencesPerPage,
            passThreshold: passThreshold,
            newTitle: title,
            nowMs: Int64(Date().timeIntervalSince1970 * 1000)
        ) else {
            showEmptyAlert = true
            return
        }
        onSave(updated)
        dismiss()
    }
}
