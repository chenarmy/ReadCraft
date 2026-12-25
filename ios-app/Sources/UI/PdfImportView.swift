import SwiftUI

/// 在添加篇目页里打开某条 PDF 识别任务详情的路由
struct PdfImportRoute: Hashable {
    let taskId: String
}

/// PDF 识别课文的详情页：看进度、勾选要导入的课文、批量导入。
/// 从网络目录下载的任务在这里能看到同样的几步：正在下载 → 已下载 → 识别 → 导入，每一步都有对应的操作
struct PdfImportView: View {
    @EnvironmentObject var store: LocalStore
    /// 下载中的任务的实时进度
    @ObservedObject private var downloader = RemotePdfDownloader.shared

    /// 要打开的任务
    let taskId: String
    /// 返回添加篇目页（点返回、删除记录之后）
    let onBack: () -> Void
    /// 导入完成：外层据此提示「已导入 n 篇课文」并收起这一页
    var onImported: ((Int) -> Void)? = nil

    @State private var saveToLibrary: Bool = true
    /// 正在展开预览正文的课文
    @State private var expandedId: String? = nil
    @State private var confirmDelete: Bool = false
    @State private var alertMsg: String = ""
    @State private var showAlert: Bool = false

    private var task: PdfImportTask? {
        store.snapshot.pdfImports.first { $0.id == taskId }
    }

    var body: some View {
        Group {
            if let task = task {
                content(task)
            } else {
                missingView
            }
        }
        .background(Arco.pageBg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("返回") { onBack() }
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text("识别课文")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(Arco.textPrimary)
                    Text(task?.fileName ?? "PDF 导入")
                        .font(.system(size: 12))
                        .foregroundColor(Arco.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .alert("删除这条记录", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                // 还在下载的会先停掉下载
                RemoteCatalogRepository.shared.deleteTask(taskId: taskId, store: store)
                onBack()
            }
        } message: {
            Text(deleteMessage)
        }
        .alert("提示", isPresented: $showAlert) {
            Button("好的", role: .cancel) {}
        } message: {
            Text(alertMsg)
        }
    }

    private func content(_ task: PdfImportTask) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    statusCard(task)
                    if task.status == "ready" && !task.lessons.isEmpty {
                        selectAllBar(task)
                    }
                    // 按位置标识每一行：即使从其他端的备份恢复了 id 重复的课文，列表也不会乱
                    ForEach(Array(task.lessons.enumerated()), id: \.offset) { _, lesson in
                        lessonCard(task: task, lesson: lesson)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            bottomBar(task)
        }
    }

    /// 任务记录已经不在了（被删除，或恢复了另一份备份）
    private var missingView: some View {
        VStack(spacing: 12) {
            Text("这条导入任务已经不在了")
                .font(.system(size: 15))
                .foregroundColor(Arco.textSecondary)
            Button("返回") { onBack() }
                .buttonStyle(RcSecondaryButtonStyle(color: Arco.textPrimary, bg: Arco.cardBg))
                .frame(maxWidth: 180)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 状态卡

    /// 按任务处在哪一步显示：下载中 / 已下载 / 下载失败 / PDF 不在了 / 识别失败 / 识别中 / 已找到或已导入
    private func statusCard(_ task: PdfImportTask) -> some View {
        let fileExists = RemoteCatalogRepository.pdfFileExists(atPath: task.filePath)
        let fromCatalog = !task.sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return ArcoCard(bgColor: Arco.primaryLight) {
            if task.status == "downloading" {
                downloadingSection(task)
            } else if task.status == "downloaded" {
                downloadedSection(task)
            } else if task.status == "download_failed" {
                downloadFailedSection(task)
            } else if task.status == "failed" && fromCatalog && !fileExists {
                fileMissingSection(task)
            } else if task.status == "failed" {
                failedSection(task)
            } else if task.processing {
                processingSection(task)
            } else {
                resultSection(task)
            }
        }
    }

    /// 正在从网络目录下载：进度按百分比；下载在后台进行
    private func downloadingSection(_ task: PdfImportTask) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            let percent = downloadPercent(task)
            Text(percent > 0 ? "正在下载 \(percent)%" : "正在下载…")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Arco.primary)
            progressBar(task, fraction: percent > 0 ? CGFloat(percent) / 100 : nil)
            Text(task.startAfterDownload
                ? "下载完会自动开始识别课文，可以离开这个页面，也可以切到后台。"
                : "下载在后台进行，完成后标记「已下载」，可以离开这个页面，也可以切到后台。")
                .font(.system(size: 13))
                .lineSpacing(5)
                .foregroundColor(Arco.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            deleteButton("删除")
        }
    }

    /// 已下载、还没识别：PDF 一直在本机，随时可以开始，也可以删除
    private func downloadedSection(_ task: PdfImportTask) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("已下载，还没有识别课文")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Arco.primary)
            Text("PDF 已经保存在这台设备上，不用重新下载。识别整本文字、拆成一篇篇课文按页计费。")
                .font(.system(size: 13))
                .lineSpacing(5)
                .foregroundColor(Arco.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("识别课文") { beginRecognition(task) }
                    .buttonStyle(RcSecondaryButtonStyle())
                deleteButton("删除")
            }
        }
    }

    /// 下载失败：原因 + 重试下载 / 删除记录
    private func downloadFailedSection(_ task: PdfImportTask) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("下载没有完成")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Arco.primary)
            Text(task.error.isEmpty ? "请再试一次。" : task.error)
                .font(.system(size: 14))
                .lineSpacing(6)
                .foregroundColor(Arco.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("重试下载") { redownload(task) }
                    .buttonStyle(RcSecondaryButtonStyle())
                deleteButton("删除记录")
            }
        }
    }

    /// 识别失败，而且 PDF 已经不在了：重新下载（下完自动接着识别）/ 删除记录
    private func fileMissingSection(_ task: PdfImportTask) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("PDF 文件不在了")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Arco.primary)
            Text(task.error.isEmpty ? "PDF 不在这台设备上了（可能被系统清理了）。" : task.error)
                .font(.system(size: 14))
                .lineSpacing(6)
                .foregroundColor(Arco.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text("重新下载后会自动接着识别" + (task.pages.isEmpty ? "。" : "，已经识别过文字的部分不用重做。"))
                .font(.system(size: 13))
                .lineSpacing(5)
                .foregroundColor(Arco.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("重新下载") { redownload(task) }
                    .buttonStyle(RcSecondaryButtonStyle())
                deleteButton("删除记录")
            }
        }
    }

    /// 识别失败（PDF 还在本机，或本机选的文件）：再试一次 / 删除记录
    private func failedSection(_ task: PdfImportTask) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("识别没有完成")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Arco.primary)
            // 标题已经是「识别没有完成」，原因里自带的这一句去掉
            Text(RemoteCatalogEngine.recognizeFailureReason(task.error).isEmpty ? "请再试一次，或者换一份 PDF。" : RemoteCatalogEngine.recognizeFailureReason(task.error))
                .font(.system(size: 14))
                .lineSpacing(6)
                .foregroundColor(Arco.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("再试一次") { PdfImportQueue.shared.retry(taskId: task.id) }
                    .buttonStyle(RcSecondaryButtonStyle())
                deleteButton("删除记录")
            }
        }
    }

    /// 识别中：阶段文案 + 进度条
    private func processingSection(_ task: PdfImportTask) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(processingTitle(task.status))
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Arco.primary)
            let fraction: CGFloat? = (task.status == "splitting" && task.progressTotal > 0)
                ? CGFloat(min(max(task.progressCurrent, 0), task.progressTotal)) / CGFloat(task.progressTotal)
                : nil
            progressBar(task, fraction: fraction)
            Text(task.stageLabel.isEmpty ? PdfImportEngine.taskStatusLabel(task) : task.stageLabel)
                .font(.system(size: 14))
                .foregroundColor(Arco.textPrimary)
            Text("可以离开这个页面，识别会继续；回来就能看到找到的课文。")
                .font(.system(size: 13))
                .lineSpacing(5)
                .foregroundColor(Arco.textSecondary)
        }
    }

    /// 找到课文 / 已导入
    private func resultSection(_ task: PdfImportTask) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            let imported = task.lessons.filter { !$0.importedArticleId.isEmpty }.count
            Text(task.status == "done" ? "已导入 \(imported) 篇课文" : "找到 \(task.lessons.count) 篇课文")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(Arco.primary)
            Text(task.status == "done" ? "这些课文已经在「我的篇目」里了" : "勾选要导入的篇目，可以一次导入多篇")
                .font(.system(size: 13))
                .foregroundColor(Arco.textSecondary)
        }
    }

    /// 删除这条记录（连同本机文件）。识别进行中的不给出这个入口
    private func deleteButton(_ title: String) -> some View {
        Button(title) { confirmDelete = true }
            .buttonStyle(RcSecondaryButtonStyle(color: Arco.danger, bg: Arco.dangerLight))
    }

    private var deleteMessage: String {
        let fromCatalog = !(task?.sourceUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if fromCatalog {
            return "PDF 和已经识别出的文字会一起删掉，之后可以到「网络目录」里重新下载。"
        }
        return "已经识别出的文字会一起删掉，之后需要重新选择这份 PDF。"
    }

    private func processingTitle(_ status: String) -> String {
        switch status {
        case "importing": return "正在导入…"
        case "ocr": return "正在识别整本文字…"
        case "splitting": return "正在拆分课文…"
        default: return "准备开始识别…"
        }
    }

    /// 下载的百分比：优先用内存里的实时值（每 1% 更新），没有时用落盘的（每 5% 一档）；服务器没给总长度时是 0
    private func downloadPercent(_ task: PdfImportTask) -> Int {
        max(downloader.liveProgress[task.id]?.percent ?? task.progressCurrent, 0)
    }

    /// 进度条：给了 fraction 画确定长度；否则（长度未知、拆分以外的阶段）是不定长度的转圈
    private func progressBar(_ task: PdfImportTask, fraction: CGFloat?) -> some View {
        return Group {
            if let fraction = fraction {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Arco.primary.opacity(0.18))
                        Capsule()
                            .fill(Arco.primary)
                            .frame(width: max(6, geo.size.width * min(max(fraction, 0), 1)))
                    }
                }
                .frame(height: 6)
                .animation(.easeInOut(duration: 0.3), value: fraction)
                .accessibilityLabel(task.status == "downloading" ? "下载进度" : "拆分进度")
                .accessibilityValue(task.status == "downloading" ? "\(downloadPercent(task))%" : "\(task.progressCurrent)/\(task.progressTotal)")
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
        }
    }

    // MARK: 下载相关的操作

    /// 已下载的 PDF 开始识别；没填 API Key 时记录停在「已下载」，PDF 留在本机，填好后随时能开始
    private func beginRecognition(_ task: PdfImportTask) {
        if PdfImportQueue.shared.startRecognizing(taskId: task.id) { return }
        let stillDownloaded = store.snapshot.pdfImports.contains { $0.id == task.id && $0.status == "downloaded" }
        presentHint(after: 0.3, stillDownloaded
            ? "请先在「家长中心」里填好识别服务的 API Key，再开始识别。PDF 已经下载好了，不用重新下载。"
            : "这条任务的状态已经变了，请返回后重新打开。")
    }

    /// 下载失败后重试、PDF 不在了重新下载：复用同一条记录；之后识别失败的会自动接着识别
    private func redownload(_ task: PdfImportTask) {
        do {
            try RemoteCatalogRepository.shared.redownload(taskId: task.id, store: store)
        } catch {
            presentHint(after: 0.3, RemoteCatalogRepository.describe(error))
        }
    }

    /// 弹一条提示。等当前的对话框收起再弹，避免前一个还在收起时被系统忽略
    private func presentHint(after delay: TimeInterval, _ message: String) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            alertMsg = message
            showAlert = true
        }
    }

    // MARK: 课文清单

    /// 课文清单上方的全选 / 全不选：只在任务已经拆出课文、还没导入（ready）时显示。
    /// 只作用于还没导入的篇目，已经导入的篇目不在范围内，也不改它们
    private func selectAllBar(_ task: PdfImportTask) -> some View {
        let selectable = task.lessons.filter { $0.importedArticleId.isEmpty }
        let allSelected = !selectable.isEmpty && selectable.allSatisfy { $0.selected }
        let anySelected = selectable.contains { $0.selected }
        return HStack(spacing: 0) {
            Spacer(minLength: 0)
            RcTextButton(
                title: "全选",
                color: allSelected ? Arco.textMuted : Arco.primary,
                action: { setAllSelected(task, true) }
            )
            .disabled(allSelected)
            RcTextButton(
                title: "全不选",
                color: anySelected ? Arco.primary : Arco.textMuted,
                action: { setAllSelected(task, false) }
            )
            .disabled(!anySelected)
        }
    }

    private func setAllSelected(_ task: PdfImportTask, _ selected: Bool) {
        store.updatePdfImportTask(task.id) { t in
            for i in t.lessons.indices where t.lessons[i].importedArticleId.isEmpty {
                t.lessons[i].selected = selected
            }
        }
    }

    private func lessonCard(task: PdfImportTask, lesson: PdfImportLesson) -> some View {
        let imported = !lesson.importedArticleId.isEmpty
        let checked = lesson.selected || imported
        let expanded = expandedId == lesson.id
        return ArcoCard {
            HStack(alignment: .center, spacing: 0) {
                Button(action: { toggleSelected(task, lesson) }) {
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 20))
                        .foregroundColor(checked ? Arco.primary : Arco.textMuted)
                        .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(task.processing || imported)
                .accessibilityLabel(checked ? "已选中" : "未选中")

                VStack(alignment: .leading, spacing: 4) {
                    Text(lesson.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Arco.textPrimary)
                        .lineLimit(expanded ? 5 : 1)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(lessonMeta(lesson))
                        .font(.system(size: 13))
                        .foregroundColor(Arco.textSecondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { expandedId = expanded ? nil : lesson.id }

                if imported {
                    ArcoTag(text: "已导入", bg: Arco.successLight, fg: Arco.success)
                }
            }
            .padding(.vertical, 2)
            if expanded {
                Text(lesson.text)
                    .font(.system(size: 15))
                    .lineSpacing(8)
                    .foregroundColor(Arco.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// 作者 · 页码 · 字数（没有的不显示）
    private func lessonMeta(_ lesson: PdfImportLesson) -> String {
        var parts: [String] = []
        if !lesson.author.isEmpty {
            parts.append(lesson.author)
        }
        if lesson.startPage > 0 {
            parts.append("第 \(lesson.startPage)\(lesson.endPage > lesson.startPage ? "–\(lesson.endPage)" : "") 页")
        }
        parts.append("\(RecitationLibrary.countChars(lesson.text)) 字")
        return parts.joined(separator: " · ")
    }

    private func toggleSelected(_ task: PdfImportTask, _ lesson: PdfImportLesson) {
        let checked = lesson.selected
        store.updatePdfImportTask(task.id) { t in
            for i in t.lessons.indices where t.lessons[i].id == lesson.id {
                t.lessons[i].selected = !checked
            }
        }
    }

    // MARK: 底部操作

    @ViewBuilder
    private func bottomBar(_ task: PdfImportTask) -> some View {
        if task.status == "ready" {
            let selectedCount = task.lessons.filter { $0.selected && $0.importedArticleId.isEmpty }.count
            VStack(spacing: 10) {
                Toggle(isOn: $saveToLibrary) {
                    Text("同时存入我的文库")
                        .font(.system(size: 14))
                        .foregroundColor(Arco.textPrimary)
                }
                .tint(Arco.primary)
                Button(action: { importSelected(task) }) {
                    Text("导入选中的 \(selectedCount) 篇")
                }
                .buttonStyle(RcPrimaryButtonStyle())
                .disabled(selectedCount == 0)
                .opacity(selectedCount == 0 ? 0.45 : 1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Arco.cardBg)
        } else if task.status == "done" {
            Button(action: onBack) {
                Text("完成")
            }
            .buttonStyle(RcSecondaryButtonStyle(color: Arco.textPrimary, bg: Arco.cardBg))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Arco.cardBg)
        }
    }

    /// 把勾选的课文各生成一篇文章（按开关同时存进我的文库），记下对应的文章 id，然后回到添加篇目页
    private func importSelected(_ task: PdfImportTask) {
        let chosen = task.lessons.filter { $0.selected && $0.importedArticleId.isEmpty }
        guard !chosen.isEmpty else { return }
        store.updatePdfImportTask(task.id) {
            $0.status = "importing"
            $0.stageLabel = "正在导入…"
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for (index, lesson) in chosen.enumerated() {
            let article = PdfImportEngine.toArticle(lesson: lesson, tag: task.tag, now: now + Int64(index))
            store.upsertArticle(article)
            if saveToLibrary {
                store.upsertLibraryItem(RecitationLibrary.toLibraryItem(
                    title: article.title,
                    lang: article.lang,
                    tag: article.tag,
                    text: article.content,
                    sourceType: article.sourceType,
                    now: article.createdAt,
                    id: "lib_\(now)_\(index)"
                ))
            }
            store.updatePdfImportTask(task.id) { t in
                for i in t.lessons.indices where t.lessons[i].id == lesson.id {
                    t.lessons[i].importedArticleId = article.id
                }
            }
        }
        store.updatePdfImportTask(task.id) {
            $0.status = "done"
            $0.stageLabel = "已导入 \(chosen.count) 篇"
        }
        onImported?(chosen.count)
    }
}
