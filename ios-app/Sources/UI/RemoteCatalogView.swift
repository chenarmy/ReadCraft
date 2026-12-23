import SwiftUI

/// 在添加篇目页的导航栈里打开「网络目录」的路由
struct RemoteCatalogRoute: Hashable {}

/**
 * 网络目录：用户自己添加 GitHub 目录或 JSON 索引，挑教材 PDF 下载后直接进入识别课文流程。
 * 目录列表不保存，每次进入时请求；下载到临时文件后交给 PdfImportQueue 建识别任务，再打开任务详情页。
 * App 不内置任何教材目录，目录地址只保存在这台设备上；界面文案与 Android 端一致。
 */
struct RemoteCatalogView: View {
    @EnvironmentObject var store: LocalStore
    /// 退出网络目录，回到添加篇目页
    let onBack: () -> Void
    /// 下载完、识别任务建好后打开任务详情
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
    /// 点了 PDF、等待确认「下载并识别」的那一项
    @State private var confirmItem: RemoteCatalogItem? = nil
    @State private var showConfirm: Bool = false

    /// 正在下载的那一项；同一时间只下载一份
    @State private var downloading: RemoteCatalogItem? = nil
    /// 下载进度 0...100；总长度未知时为 -1，只转圈
    @State private var progress: Int = -1
    /// 这一页是否还在屏幕上：离开后下载完成不再自动跳转（下载和识别任务照常进行）
    @State private var isOnScreen: Bool = false

    @State private var alertMsg: String = ""
    @State private var showAlert: Bool = false

    private var sources: [RemoteCatalogSource] { store.snapshot.remoteCatalogs }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !error.isEmpty {
                    errorCard
                }
                if let item = downloading {
                    downloadCard(item)
                }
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
                    HStack(spacing: 2) {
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
        .alert("下载并识别", isPresented: $showConfirm, presenting: confirmItem) { item in
            Button("取消", role: .cancel) {}
            Button("下载并识别") { startDownload(item) }
        } message: { item in
            Text(confirmMessage(item))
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
        .onAppear { isOnScreen = true }
        .onDisappear { isOnScreen = false }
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
            Text("可以添加 GitHub 仓库目录，或一个列出 PDF 的 JSON 索引。点一本教材下载后，会自动识别成一篇篇课文。目录只保存在这台设备上。")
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

    private func downloadCard(_ item: RemoteCatalogItem) -> some View {
        ArcoCard(bgColor: Arco.primaryLight) {
            Text("正在下载\(RcText.bookTitle(item.name))…" + (progress >= 0 ? " \(progress)%" : ""))
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Arco.primary)
                .fixedSize(horizontal: false, vertical: true)
            if progress >= 0 {
                DownloadProgressBar(fraction: CGFloat(progress) / 100)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            Text("下载完会自动开始识别课文，可以离开这个页面。")
                .font(.system(size: 13))
                .lineSpacing(4)
                .foregroundColor(Arco.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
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

    /// 当前这一层：面包屑、子目录、PDF 文件
    @ViewBuilder
    private func listingSection(_ listing: RemoteCatalogListing) -> some View {
        Text(breadcrumb)
            .font(.system(size: 12))
            .foregroundColor(Arco.textMuted)
            .lineLimit(2)
            .truncationMode(.tail)
            .padding(.horizontal, 4)
        let dirs = listing.items.filter { $0.kind == RemoteCatalogEngine.kindDir }.sorted { $0.name < $1.name }
        let pdfs = listing.items.filter { $0.kind == RemoteCatalogEngine.kindPdf }.sorted { $0.name < $1.name }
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

    /// 下载进行中时其他 PDF 暂时不能选，避免同时下两份
    private func pdfRow(_ item: RemoteCatalogItem) -> some View {
        let locked = downloading != nil
        return ArcoCard {
            Button {
                confirmItem = item
                showConfirm = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 22))
                        .foregroundColor(Arco.primary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(Arco.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        let size = RemoteCatalogEngine.displaySize(item.size)
                        if !size.isEmpty {
                            Text(size)
                                .font(.system(size: 12))
                                .foregroundColor(Arco.textMuted)
                        }
                    }
                    Spacer(minLength: 0)
                    Text("下载")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Arco.primary)
                }
                .frame(minHeight: Arco.minTapSize)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(locked)
            .opacity(locked ? 0.55 : 1)
        }
    }

    /// 面包屑：每层目录的名称，用「 / 」连起来
    private var breadcrumb: String {
        history.map { $0.title.isEmpty ? "目录" : $0.title }.joined(separator: " / ")
    }

    private func confirmMessage(_ item: RemoteCatalogItem) -> String {
        "\(RcText.bookTitle(item.name))\(RemoteCatalogEngine.displaySize(item.size))\n下载后会自动识别整本文字，再拆成一篇篇课文。识别文字按页计费。"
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

    /// 返回：正在读子目录时先停下这次读取；在子目录里退回上一层；退到最上层再回到目录列表；最后离开网络目录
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

    /// 下载 → 复制进 App 目录并建识别任务 → 打开任务详情页
    private func startDownload(_ item: RemoteCatalogItem) {
        if store.snapshot.settings.deepseek.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            alertMsg = "请先在「家长中心」里填好识别服务的 API Key，再下载识别。"
            showAlert = true
            return
        }
        if item.size > RemoteCatalogRepository.maxPdfBytes {
            alertMsg = "这个 PDF 超过 100 MB，识别服务一次处理不了，请换一份更小的。"
            showAlert = true
            return
        }
        guard downloading == nil else { return }
        downloading = item
        progress = -1
        // 非结构化的 Task 不随页面取消：离开这一页下载也照常跑完（文案里也是这么说的）
        Task { @MainActor in
            let fileURL: URL
            do {
                fileURL = try await RemoteCatalogRepository.shared.download(item.url) { done, total in
                    let percent = total > 0 ? Int(min(max(done * 100 / total, 0), 100)) : -1
                    DispatchQueue.main.async { progress = percent }
                }
            } catch {
                downloading = nil
                if !(error is CancellationError) {
                    alertMsg = RemoteCatalogRepository.describe(error)
                    showAlert = true
                }
                return
            }
            defer { try? FileManager.default.removeItem(at: fileURL) }
            let task = await PdfImportQueue.shared.enqueuePdf(from: fileURL, fileName: item.name)
            downloading = nil
            progress = -1
            guard let task = task else {
                alertMsg = "读取下载的 PDF 失败，请换一份再试"
                showAlert = true
                return
            }
            // 已经离开这一页（比如返回了添加篇目页）就不再跳转：任务在添加篇目页的「PDF 识别任务」里能看到
            if isOnScreen {
                // 等确认弹窗收起再打开详情页，避免跳转被忽略
                try? await Task.sleep(nanoseconds: 350_000_000)
                onOpenPdfImport(task.id)
            }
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
