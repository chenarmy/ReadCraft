import SwiftUI

/// 在添加篇目页的导航栈里打开「网络目录」的路由
struct RemoteCatalogRoute: Hashable {}

/// 目录里一项对应的任务、处在哪一步、下载到百分之几（每次按当前数据现算，见 RemoteCatalogView.itemInfo）
private struct RemoteCatalogItemInfo {
    let task: PdfImportTask?
    let state: RemoteCatalogEngine.ItemState
    let percent: Int
    /// 下载已经开始收到数据（算不出百分比时也据此显示「下载中…」）
    let started: Bool
}

/**
 * 网络目录：用户自己添加 GitHub 目录或 JSON 索引，挑教材 PDF 下载到本机，再识别成课文。
 * 目录列表不保存，每次进入时请求。
 * 下载在后台进行（RemotePdfDownloader）：离开页面、切到后台都不停；下载过一次就标记「已下载」，
 * 以后不用重复下载，随时可以识别。选了「下载并识别」且这一页在前台时，下载完自动打开任务详情。
 * App 不内置任何教材目录，目录地址只保存在这台设备上；界面文案与 Android 端一致。
 */
struct RemoteCatalogView: View {
    @EnvironmentObject var store: LocalStore
    @Environment(\.scenePhase) private var scenePhase
    /// 下载中的任务的实时进度（内存里每 1% 更新；落盘的进度每 5% 一档）
    @ObservedObject private var downloader = RemotePdfDownloader.shared

    /// 退出网络目录，回到添加篇目页
    let onBack: () -> Void
    /// 打开任务详情
    let onOpenPdfImport: (String) -> Void

    /// 正在浏览的目录；nil 表示停在目录列表
    @State private var selectedSource: RemoteCatalogSource? = nil
    /// 浏览过的各层目录，最后一层是当前显示的
    @State private var history: [RemoteCatalogListing] = []
    @State private var loading: Bool = false
    /// 读取目录失败的提示，显示在顶部的卡片里
    @State private var error: String = ""
    /// 每发一次请求加一：返回或换目录后，旧请求回来时不再改动目录层级
    @State private var loadToken: Int = 0

    @State private var showAdd: Bool = false
    @State private var showDeleteConfirm: Bool = false
    @State private var deleteTarget: RemoteCatalogSource? = nil
    /// 点了 PDF、等待确认的那一项，以及给它的对话框标题（按点的时候处在哪一步决定）
    @State private var dialogItem: RemoteCatalogItem? = nil
    @State private var dialogTitle: String = ""
    @State private var showDialog: Bool = false

    /// 这一页是否还在屏幕上：离开后下载完成不再自动跳转（下载和识别任务照常进行）
    @State private var isOnScreen: Bool = false
    /// 上一次看到的各任务状态：用来发现「刚刚下载完」的任务
    @State private var seenStatuses: [String: String] = [:]

    @State private var alertMsg: String = ""
    @State private var showAlert: Bool = false

    private var sources: [RemoteCatalogSource] { store.snapshot.remoteCatalogs }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !error.isEmpty {
                    errorCard
                }
                downloadCards
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(Arco.pageBg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("返回") { goBack() }
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text("网络目录")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Arco.textPrimary)
                    Text(selectedSource?.title ?? "从你添加的目录里挑教材 PDF")
                        .font(.system(size: 12))
                        .foregroundColor(Arco.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { showAdd = true } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                        Text("添加目录")
                    }
                    .font(.system(size: 14))
                }
                .accessibilityLabel("添加目录")
            }
        }
        .sheet(isPresented: $showAdd) {
            AddRemoteCatalogSheet(onAdded: openAdded)
        }
        // 点了一份 PDF：没下载过的是「下载教材」，其余按处在哪一步给出识别 / 查看 / 重试 / 重新下载 / 删除
        .alert(dialogTitle, isPresented: $showDialog, presenting: dialogItem) { item in
            dialogButtons(for: item)
        } message: { item in
            Text(dialogMessage(for: item))
        }
        .alert("提示", isPresented: $showAlert) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(alertMsg)
        }
        .alert("删除这个目录", isPresented: $showDeleteConfirm, presenting: deleteTarget) { source in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                store.deleteRemoteCatalog(source.id)
            }
        } message: { _ in
            Text("只删除这台设备上保存的目录地址，已经下载并识别的课文不受影响。")
        }
        .onAppear {
            isOnScreen = true
            seenStatuses = currentStatuses()
        }
        .onDisappear { isOnScreen = false }
        .onChange(of: store.snapshot.pdfImports) { _ in openDetailIfJustDownloaded() }
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        if selectedSource != nil {
            if loading {
                loadingRow
            } else if let listing = history.last {
                listingSection(listing)
            }
        } else {
            introCard
            if sources.isEmpty {
                emptyCard
            } else {
                ForEach(sources) { source in
                    sourceRow(source)
                }
            }
        }
    }

    /// 说明卡片：能加什么、内容存在哪里、版权边界
    private var introCard: some View {
        ArcoCard {
            Text("从目录里挑教材")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Arco.textPrimary)
            Text("可以添加 GitHub 仓库目录，或一个列出 PDF 的 JSON 索引。点一本教材下载，下载过一次就会标记「已下载」，以后不用重复下载，随时可以识别成一篇篇课文。目录只保存在这台设备上。")
                .font(.system(size: 13))
                .lineSpacing(5)
                .foregroundColor(Arco.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("只添加你有权使用的目录；App 不内置教材，下载内容由第三方提供。")
                .font(.system(size: 12))
                .lineSpacing(4)
                .foregroundColor(Arco.textMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var emptyCard: some View {
        ArcoCard {
            Text("还没有目录")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Arco.textSecondary)
            Button { showAdd = true } label: {
                Text("添加第一个目录")
            }
            .buttonStyle(RcPrimaryButtonStyle())
        }
    }

    private var loadingRow: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text("正在读取目录…")
                .font(.system(size: 14))
                .foregroundColor(Arco.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    /// 读取失败：说明原因；正在浏览某个目录时可以重试当前这一层
    private var errorCard: some View {
        ArcoCard(bgColor: Arco.dangerLight) {
            Text(error)
                .font(.system(size: 14))
                .lineSpacing(4)
                .foregroundColor(Arco.danger)
                .fixedSize(horizontal: false, vertical: true)
            if selectedSource != nil {
                // 文字按钮自带 12 的左右留白，往左抵消掉，让它和上面的说明对齐
                RcTextButton(title: "重试", action: retry)
                    .padding(.leading, -12)
            }
        }
    }

    /// 正在进行的下载（不管在哪个目录里点的）：文件名和百分比；下载在后台进行，离开这个页面也不停。点开看任务详情
    @ViewBuilder
    private var downloadCards: some View {
        ForEach(store.snapshot.pdfImports.filter { $0.status == "downloading" }) { task in
            downloadCard(task)
        }
    }

    private func downloadCard(_ task: PdfImportTask) -> some View {
        let live = downloader.liveProgress[task.id]
        let percent = max(live?.percent ?? task.progressCurrent, 0)
        // 已经在收数据、但服务器没给总长度：画不出进度条，用转圈
        let indeterminate = percent == 0 && (live?.bytesWritten ?? 0) > 0
        return ArcoCard(bgColor: Arco.primaryLight) {
            Button {
                onOpenPdfImport(task.id)
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    Text("正在下载\(RcText.bookTitle(task.fileName))…" + (percent > 0 ? " \(percent)%" : ""))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Arco.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if indeterminate {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    } else {
                        DownloadProgressBar(fraction: CGFloat(percent) / 100)
                    }
                    Text(task.startAfterDownload
                        ? "下载完会自动开始识别课文，可以离开这个页面。"
                        : "下载在后台进行，完成后标记「已下载」，可以离开这个页面。")
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .foregroundColor(Arco.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: Arco.minTapSize, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("正在下载\(task.fileName)")
        }
    }

    // MARK: 目录列表与浏览

    /// 一个目录：名称 + 地址，点进去浏览；右侧删除
    private func sourceRow(_ source: RemoteCatalogSource) -> some View {
        ArcoCard {
            HStack(spacing: 0) {
                Button {
                    openSource(source)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "icloud.and.arrow.down")
                            .font(.system(size: 22))
                            .foregroundColor(Arco.primary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(source.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(Arco.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Text(source.url)
                                .font(.system(size: 12))
                                .foregroundColor(Arco.textMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(Arco.textMuted)
                    }
                    .frame(maxWidth: .infinity, minHeight: Arco.minTapSize, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    deleteTarget = source
                    showDeleteConfirm = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 18))
                        .foregroundColor(Arco.textMuted)
                        .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除目录")
            }
        }
    }

    /// 当前这一层：面包屑（右侧是「已下载 N/M」）、子目录、PDF 文件
    @ViewBuilder
    private func listingSection(_ listing: RemoteCatalogListing) -> some View {
        let dirs = listing.items.filter { $0.kind == RemoteCatalogEngine.kindDir }.sorted { $0.name < $1.name }
        let pdfs = listing.items.filter { $0.kind == RemoteCatalogEngine.kindPdf }.sorted { $0.name < $1.name }
        let downloaded = pdfs.filter { RemoteCatalogEngine.isDownloaded(itemInfo($0).state) }.count
        HStack(alignment: .top, spacing: 8) {
            Text(breadcrumb)
                .font(.system(size: 12))
                .foregroundColor(Arco.textMuted)
                .lineLimit(2)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if downloaded > 0 {
                Text("已下载 \(downloaded)/\(pdfs.count)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Arco.success)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(1)
            }
        }
        .padding(.horizontal, 4)
        if dirs.isEmpty && pdfs.isEmpty {
            ArcoCard {
                Text("这个目录里没有 PDF")
                    .font(.system(size: 14))
                    .foregroundColor(Arco.textSecondary)
                Text("可以进别的子目录看看，或者换一个目录地址。")
                    .font(.system(size: 13))
                    .foregroundColor(Arco.textMuted)
            }
        }
        // 按位置标识每一行：索引里出现重复地址的文件时，列表也不会乱
        ForEach(Array(dirs.enumerated()), id: \.offset) { _, item in
            dirRow(item)
        }
        ForEach(Array(pdfs.enumerated()), id: \.offset) { _, item in
            pdfRow(item)
        }
    }

    private func dirRow(_ item: RemoteCatalogItem) -> some View {
        ArcoCard {
            Button {
                openDir(item)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder")
                        .font(.system(size: 22))
                        .foregroundColor(Arco.primary)
                    Text(item.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(Arco.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Arco.textMuted)
                }
                .frame(minHeight: Arco.minTapSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    /// 一份 PDF：图标、文件名、第二行（大小和这一步的说明），右侧是标记（下载 / 下载中 45% / 已下载 / …）。
    /// 可以同时下载多份，各自显示进度
    private func pdfRow(_ item: RemoteCatalogItem) -> some View {
        let task = RemoteCatalogEngine.findItemTask(tasks: store.snapshot.pdfImports, item: item)
        let localBytes = task.map { RemoteCatalogRepository.pdfFileSize(atPath: $0.filePath) } ?? 0
        let state = RemoteCatalogEngine.itemState(task: task, fileExists: localBytes > 0)
        let live = task.flatMap { downloader.liveProgress[$0.id] }
        let percent = max(live?.percent ?? (task?.progressCurrent ?? 0), 0)
        let started = (live?.bytesWritten ?? 0) > 0
        let presentation = RemoteCatalogEngine.itemPresentation(state: state, percent: percent, started: started)
        let detail = RemoteCatalogEngine.itemDetail(
            size: item.size, localBytes: localBytes, state: state, task: task, percent: percent, started: started
        )
        return ArcoCard {
            Button {
                openItem(item)
            } label: {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 22))
                        .foregroundColor(Arco.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(Arco.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if !detail.isEmpty {
                            Text(detail)
                                .font(.system(size: 12))
                                .foregroundColor(state == .downloadFailed || state == .recognizeFailed ? Arco.danger : Arco.textMuted)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .truncationMode(.tail)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    itemBadge(presentation)
                }
                .frame(minHeight: Arco.minTapSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.name)，\(detail.isEmpty ? presentation.badge : detail)")
        }
    }

    /// 右侧标记：不换行、不被压缩；文字多时留给它足够的宽度，文件名那一列用省略号
    @ViewBuilder
    private func itemBadge(_ presentation: RemoteCatalogEngine.ItemPresentation) -> some View {
        switch presentation.badgeStyle {
        case .plain:
            Text(presentation.badge)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Arco.primary)
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
        case .success:
            ArcoTag(text: presentation.badge, bg: Arco.successLight, fg: Arco.success)
                .fixedSize()
                .layoutPriority(1)
        case .danger:
            ArcoTag(text: presentation.badge, bg: Arco.dangerLight, fg: Arco.danger)
                .fixedSize()
                .layoutPriority(1)
        }
    }

    /// 面包屑：每层目录的名称，用「 / 」连起来
    private var breadcrumb: String {
        history.map { $0.title.isEmpty ? "目录" : $0.title }.joined(separator: " / ")
    }

    // MARK: 一项处在哪一步

    /// 这一项对应的任务和它处在哪一步（按当前的数据现算）；百分比优先用内存里的实时值
    private func itemInfo(_ item: RemoteCatalogItem) -> RemoteCatalogItemInfo {
        let task = RemoteCatalogEngine.findItemTask(tasks: store.snapshot.pdfImports, item: item)
        let state = RemoteCatalogEngine.itemState(
            task: task,
            fileExists: task.map { RemoteCatalogRepository.pdfFileExists(atPath: $0.filePath) } ?? false
        )
        let live = task.flatMap { downloader.liveProgress[$0.id] }
        let percent = max(live?.percent ?? (task?.progressCurrent ?? 0), 0)
        return RemoteCatalogItemInfo(task: task, state: state, percent: percent, started: (live?.bytesWritten ?? 0) > 0)
    }

    // MARK: 操作

    private func openSource(_ source: RemoteCatalogSource) {
        selectedSource = source
        history = []
        load(url: source.url, title: source.title, failure: "读取目录失败，请稍后再试。") { listing in
            history = [listing]
        }
    }

    private func openDir(_ item: RemoteCatalogItem) {
        load(url: item.url, title: item.name, failure: "读取子目录失败，请稍后再试。") { listing in
            history.append(listing)
        }
    }

    /// 重试当前这一层；刚进入目录就失败（还没有层级）时重新打开这个目录
    private func retry() {
        if let listing = history.last {
            load(url: listing.sourceUrl, title: listing.title, failure: "读取失败，请稍后再试。") { listing in
                if !history.isEmpty {
                    history[history.count - 1] = listing
                }
            }
        } else if let source = selectedSource {
            openSource(source)
        }
    }

    /// 请求一层目录；成功后把结果交给 apply，失败把提示写进顶部的卡片
    private func load(
        url: String,
        title: String,
        failure: String,
        apply: @escaping (RemoteCatalogListing) -> Void
    ) {
        loading = true
        error = ""
        loadToken += 1
        let token = loadToken
        Task { @MainActor in
            do {
                let listing = try await RemoteCatalogRepository.shared.fetchUrl(url, fallbackTitle: title)
                guard token == loadToken else { return }
                apply(listing)
            } catch {
                guard token == loadToken else { return }
                let message = RemoteCatalogRepository.describe(error)
                self.error = message.isEmpty ? failure : message
            }
            if token == loadToken {
                loading = false
            }
        }
    }

    /// 添加目录校验通过：保存，并直接用刚拉到的内容进入这个目录
    private func openAdded(_ source: RemoteCatalogSource, _ listing: RemoteCatalogListing) {
        store.upsertRemoteCatalog(source)
        selectedSource = source
        history = [RemoteCatalogListing(title: source.title, sourceUrl: listing.sourceUrl, items: listing.items)]
        error = ""
    }

    /// 返回：正在读子目录时先停下这次读取；在子目录里退回上一层；退到最上层再回到目录列表；最后离开网络目录。
    /// 下载在页面之外进行，离开不影响
    private func goBack() {
        if loading && !history.isEmpty {
            // 作废还在路上的请求，停在当前这一层
            loadToken += 1
            loading = false
            error = ""
            return
        }
        loadToken += 1
        loading = false
        error = ""
        if history.count > 1 {
            history.removeLast()
        } else if selectedSource != nil {
            selectedSource = nil
            history = []
        } else {
            onBack()
        }
    }

    /// 点了一份 PDF：没下载过的弹「下载教材」；目录里已知超过 100 MB 的当场拒绝；其余按处在哪一步弹出对应的操作
    private func openItem(_ item: RemoteCatalogItem) {
        let info = itemInfo(item)
        if info.state == .notDownloaded, item.size > RemoteCatalogRepository.maxPdfBytes {
            showHint(RemoteDownloadFailure.tooLarge.message)
            return
        }
        dialogTitle = RemoteCatalogEngine.itemPresentation(state: info.state, percent: info.percent, started: info.started).dialogTitle
        dialogItem = item
        showDialog = true
    }

    @ViewBuilder
    private func dialogButtons(for item: RemoteCatalogItem) -> some View {
        let info = itemInfo(item)
        Button("取消", role: .cancel) {}
        ForEach(RemoteCatalogEngine.itemPresentation(state: info.state, percent: info.percent, started: info.started).actions, id: \.self) { action in
            dialogButton(action, item: item, info: info)
        }
    }

    @ViewBuilder
    private func dialogButton(_ action: RemoteCatalogEngine.ItemPresentation.Action, item: RemoteCatalogItem, info: RemoteCatalogItemInfo) -> some View {
        let task = info.task
        switch action {
        case .downloadOnly:
            Button("仅下载") { beginDownload(item, startAfterDownload: false) }
        case .downloadAndRecognize:
            Button("下载并识别") { beginDownload(item, startAfterDownload: true) }
        case .view:
            Button("查看") {
                if let task = task { onOpenPdfImport(task.id) }
            }
        case .startRecognize:
            Button("识别课文") {
                if let task = task { beginRecognition(task) }
            }
        case .retryRecognize:
            // 用本机的 PDF，不重新下载；已经识别过文字的直接从拆课文接着做
            Button("重试识别") {
                if let task = task {
                    PdfImportQueue.shared.retry(taskId: task.id)
                    onOpenPdfImport(task.id)
                }
            }
        case .redownload:
            Button(info.state == .downloadFailed ? "重试下载" : "重新下载") {
                if let task = task { redownload(task) }
            }
        case .delete:
            Button("删除", role: .destructive) {
                if let task = task { RemoteCatalogRepository.shared.deleteTask(taskId: task.id, store: store) }
            }
        }
    }

    /// 对话框里的说明
    private func dialogMessage(for item: RemoteCatalogItem) -> String {
        let info = itemInfo(item)
        let task = info.task
        let name = RcText.bookTitle(item.name)
        let size = RemoteCatalogEngine.displaySize(item.size)
        switch info.state {
        case .notDownloaded:
            return "\(name)\(size.isEmpty ? "" : " \(size)")\n下载在后台进行，完成后标记「已下载」，以后不用重复下载。\n「下载并识别」会在下载完自动识别整本文字，再拆成一篇篇课文（识别文字按页计费）。"
        case .downloading:
            return "\(name) 正在后台下载（\(info.percent)%），完成后会标记「已下载」。可以离开这个页面，也可以切到后台。"
        case .downloaded:
            return "\(name) 已经下载到这台设备，不用重复下载。\n接下来识别整本文字、拆成一篇篇课文（识别文字按页计费）。"
        case .recognizing:
            return "\(name) 正在识别课文，可以离开这个页面。"
        case .recognized:
            return "\(name) \(task.map { PdfImportEngine.taskStatusLabel($0) } ?? "")。"
        case .recognizeFailed:
            return "\(name) \(RemoteCatalogEngine.recognizeFailureDetail(task?.error ?? ""))\n重试会用本机已经下载好的 PDF，不会重新下载。"
        case .downloadFailed:
            return "\(name) 下载没有完成：\(task?.error ?? "")\n可以重试下载，或者删掉这条记录。"
        case .fileMissing:
            return "\(name) 的 PDF 不在这台设备上了（可能被系统清理了）。\n重新下载后会自动接着识别，不用重新找文件。"
        }
    }

    /// 开始下载；目录里已知大小的先拦下超限的。「下载并识别」要先填好 API Key，没填时提示（仍可选「仅下载」）
    private func beginDownload(_ item: RemoteCatalogItem, startAfterDownload: Bool) {
        if startAfterDownload, store.snapshot.settings.deepseek.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            showHint("请先在「家长中心」里填好识别服务的 API Key，再下载识别。")
            return
        }
        do {
            try RemoteCatalogRepository.shared.startDownload(item: item, startAfterDownload: startAfterDownload, store: store)
        } catch {
            showHint(RemoteCatalogRepository.describe(error))
        }
    }

    /// 已下载的 PDF 开始识别；文件一直在本机，没填 Key 时提示去填，不用重新下载
    private func beginRecognition(_ task: PdfImportTask) {
        if !PdfImportQueue.shared.startRecognizing(taskId: task.id),
           store.snapshot.pdfImports.contains(where: { $0.id == task.id && $0.status == "downloaded" }) {
            showHint("请先在「家长中心」里填好识别服务的 API Key，再开始识别。PDF 已经下载好了，不用重新下载。")
            return
        }
        onOpenPdfImport(task.id)
    }

    /// 下载失败后重试、PDF 不在了重新下载：复用同一条记录
    private func redownload(_ task: PdfImportTask) {
        do {
            try RemoteCatalogRepository.shared.redownload(taskId: task.id, store: store)
        } catch {
            showHint(RemoteCatalogRepository.describe(error))
        }
    }

    /// 弹一条提示。等当前的对话框收起再弹，避免前一个还在收起时被系统忽略
    private func showHint(_ message: String) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            alertMsg = message
            showAlert = true
        }
    }

    // MARK: 下载完自动打开任务详情

    private func currentStatuses() -> [String: String] {
        Dictionary(store.snapshot.pdfImports.map { ($0.id, $0.status) }, uniquingKeysWith: { first, _ in first })
    }

    /// 选了「下载并识别」、而且这一页正在前台：下载完自动打开任务详情
    private func openDetailIfJustDownloaded() {
        let previous = seenStatuses
        seenStatuses = currentStatuses()
        guard isOnScreen, scenePhase == .active else { return }
        for task in store.snapshot.pdfImports {
            guard previous[task.id] == "downloading", task.startAfterDownload,
                  ["downloaded", "pending", "ocr", "splitting"].contains(task.status) else { continue }
            let taskId = task.id
            // 等对话框收起再打开详情页，避免跳转被忽略
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard isOnScreen else { return }
                onOpenPdfImport(taskId)
            }
            break
        }
    }
}

/// 下载进度条：浅色轨道 + 主色胶囊；fraction 夹在 0...1
private struct DownloadProgressBar: View {
    let fraction: CGFloat

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Arco.primary.opacity(0.18))
                Capsule()
                    .fill(Arco.primary)
                    .frame(width: max(6, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 6)
        .animation(.easeInOut(duration: 0.2), value: fraction)
        .accessibilityLabel("下载进度")
    }
}

/// 「添加目录」表单：填目录地址和显示名称（可不填）；先拉一次目录校验，成功才保存
private struct AddRemoteCatalogSheet: View {
    @Environment(\.dismiss) private var dismiss
    /// 校验通过：把新建的目录和刚拉到的列表交回去，外层直接进入这个目录
    let onAdded: (RemoteCatalogSource, RemoteCatalogListing) -> Void

    @State private var urlText: String = ""
    @State private var nameText: String = ""
    @State private var errorText: String = ""
    @State private var adding: Bool = false

    private var trimmedUrl: String {
        urlText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("粘贴 GitHub 仓库目录地址，或一个列出 PDF 的 JSON 索引地址。")
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .foregroundColor(Arco.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    field(title: "目录地址", placeholder: "https://github.com/owner/repo/tree/main", text: $urlText, isUrl: true)
                    field(title: "显示名称（可不填）", placeholder: "比如：我的教材", text: $nameText, isUrl: false)
                    if !errorText.isEmpty {
                        Text(errorText)
                            .font(.system(size: 13))
                            .lineSpacing(4)
                            .foregroundColor(Arco.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Arco.pageBg.ignoresSafeArea())
            .navigationTitle("添加目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                        .disabled(adding)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: add) {
                        if adding {
                            ProgressView()
                        } else {
                            Text("添加")
                        }
                    }
                    .disabled(adding || trimmedUrl.isEmpty)
                }
            }
        }
        // 校验途中不许下滑关闭，否则结果回来时没人接
        .interactiveDismissDisabled(adding)
    }

    private func field(title: String, placeholder: String, text: Binding<String>, isUrl: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Arco.textSecondary)
            TextField(placeholder, text: text)
                .font(.system(size: 15))
                .keyboardType(isUrl ? .URL : .default)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { add() }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Arco.fillSubtle))
        }
    }

    /// 先拉一次目录校验；成功才保存。显示名称没填时用索引里的名字，再不行用主机名
    private func add() {
        let url = trimmedUrl
        guard !url.isEmpty, !adding else { return }
        adding = true
        errorText = ""
        Task { @MainActor in
            do {
                let listing = try await RemoteCatalogRepository.shared.fetchUrl(url)
                let name = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
                let now = Int64(Date().timeIntervalSince1970 * 1000)
                let source = RemoteCatalogSource(
                    id: "catalog_\(now)",
                    title: name.isEmpty ? (listing.title.isEmpty ? RemoteCatalogEngine.hostOf(url) : listing.title) : name,
                    url: url,
                    createdAt: now
                )
                onAdded(source, listing)
                dismiss()
            } catch {
                errorText = RemoteCatalogRepository.describe(error)
            }
            adding = false
        }
    }
}
