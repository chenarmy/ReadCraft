import SwiftUI

/// 在添加篇目页里打开某条 PDF 识别任务详情的路由
struct PdfImportRoute: Hashable {
    let taskId: String
}

/// PDF 识别课文的详情页：看进度、勾选要导入的课文、批量导入
struct PdfImportView: View {
    @EnvironmentObject var store: LocalStore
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
                store.deletePdfImportTask(taskId)
                onBack()
            }
        } message: {
            Text("已经识别出的文字会一起删掉，之后需要重新选择这份 PDF。")
        }
    }

    private func content(_ task: PdfImportTask) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    statusCard(task)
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

    private func statusCard(_ task: PdfImportTask) -> some View {
        ArcoCard(bgColor: Arco.primaryLight) {
            if task.status == "failed" {
                Text("识别没有完成")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(Arco.primary)
                Text(task.error.isEmpty ? "请再试一次，或者换一份 PDF。" : task.error)
                    .font(.system(size: 14))
                    .lineSpacing(6)
                    .foregroundColor(Arco.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("再试一次") { PdfImportQueue.shared.retry(taskId: task.id) }
                        .buttonStyle(RcSecondaryButtonStyle())
                    Button("删除记录") { confirmDelete = true }
                        .buttonStyle(RcSecondaryButtonStyle(color: Arco.danger, bg: Arco.dangerLight))
                }
            } else if task.processing {
                Text(processingTitle(task.status))
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(Arco.primary)
                progressBar(task)
                Text(task.stageLabel.isEmpty ? PdfImportEngine.taskStatusLabel(task) : task.stageLabel)
                    .font(.system(size: 14))
                    .foregroundColor(Arco.textPrimary)
                Text("可以离开这个页面，识别会继续；回来就能看到找到的课文。")
                    .font(.system(size: 13))
                    .lineSpacing(5)
                    .foregroundColor(Arco.textSecondary)
            } else {
                let imported = task.lessons.filter { !$0.importedArticleId.isEmpty }.count
                Text(task.status == "done" ? "已导入 \(imported) 篇课文" : "找到 \(task.lessons.count) 篇课文")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(Arco.primary)
                Text(task.status == "done" ? "这些课文已经在「我的篇目」里了" : "勾选要导入的篇目，可以一次导入多篇")
                    .font(.system(size: 13))
                    .foregroundColor(Arco.textSecondary)
            }
        }
    }

    private func processingTitle(_ status: String) -> String {
        switch status {
        case "importing": return "正在导入…"
        case "ocr": return "正在识别整本文字…"
        case "splitting": return "正在拆分课文…"
        default: return "准备开始识别…"
        }
    }

    /// 拆分阶段按「当前块 / 总块数」显示进度条；其余阶段是不定长度的转圈
    @ViewBuilder
    private func progressBar(_ task: PdfImportTask) -> some View {
        if task.status == "splitting", task.progressTotal > 0 {
            GeometryReader { geo in
                let fraction = CGFloat(min(max(task.progressCurrent, 0), task.progressTotal)) / CGFloat(task.progressTotal)
                ZStack(alignment: .leading) {
                    Capsule().fill(Arco.primary.opacity(0.18))
                    Capsule()
                        .fill(Arco.primary)
                        .frame(width: max(6, geo.size.width * fraction))
                }
            }
            .frame(height: 6)
            .animation(.easeInOut(duration: 0.3), value: task.progressCurrent)
            .accessibilityLabel("拆分进度")
            .accessibilityValue("\(task.progressCurrent)/\(task.progressTotal)")
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
    }

    // MARK: 课文清单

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
