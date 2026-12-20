import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ReadingHomeView: View {
    @EnvironmentObject var store: LocalStore
    let aiClient: AiClient

    @State private var activeFilter: String = "all"
    @State private var currentPage: Int = 1
    @State private var showCaptureSheet: Bool = false
    @State private var deleteTarget: ArticleItem? = nil
    /// 从背诵库导入后待打开的文章：录文页面先收起，再进入朗读页
    @State private var pendingImportedId: String? = nil
    @State private var importedArticleId: String? = nil

    var body: some View {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let activeArticles = store.snapshot.articles.filter { !$0.archived }
        let archivedArticles = store.snapshot.articles.filter { $0.archived }
        let pendingSentTotal = activeArticles.reduce(0) { $0 + $1.pendingErrors.filter { !$0.resolved }.count }
        let pendingArtCnt = activeArticles.filter { $0.status != "PASSED" }.count
        let dueCnt = activeArticles.filter { PaginationEngine.isDueForReview(lastPassedAt: $0.lastPassedAt, reviewStage: $0.reviewStage, nowMs: nowMs) }.count
        let allSessions = activeArticles.flatMap { $0.sessions }
        let avgAcc = allSessions.isEmpty ? 0 : allSessions.map { $0.accuracy }.reduce(0, +) / allSessions.count

        let filtered: [ArticleItem] = {
            switch activeFilter {
            case "archived": return archivedArticles
            case "pending": return activeArticles.filter { $0.status != "PASSED" }
            case "passed": return activeArticles.filter { $0.status == "PASSED" }
            case "due": return activeArticles.filter { PaginationEngine.isDueForReview(lastPassedAt: $0.lastPassedAt, reviewStage: $0.reviewStage, nowMs: nowMs) }
            default: return activeArticles
            }
        }()
        let paged = PaginationEngine.paginateList(filtered, page: currentPage, pageSize: store.snapshot.settings.listPageSize, cumulative: true)

        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    // Hero Dashboard
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("专注阅读训练台")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(.white)
                                Text("DeepSeek ASR + OCR · 数据 100% 存本机")
                                    .font(.system(size: 11))
                                    .foregroundColor(Color.white.opacity(0.85))
                            }
                            Spacer()
                            Label("今日复习 \(dueCnt)", systemImage: "clock")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.white.opacity(0.2))
                                .cornerRadius(4)
                        }
                        HStack(spacing: 8) {
                            heroStat("\(activeArticles.count)", "在练文章")
                            heroStat("\(pendingSentTotal)", "待验错句")
                            heroStat("\(avgAcc)%", "平均准确度")
                        }
                    }
                    .padding(14)
                    .background(Arco.primary)
                    .cornerRadius(12)

                    // Filter Chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterChip("all", "全部 (\(activeArticles.count))")
                            filterChip("pending", "待验证 (\(pendingArtCnt))")
                            filterChip("due", "今日复习 (\(dueCnt))")
                            filterChip("passed", "已通关 (\(activeArticles.count - pendingArtCnt))")
                            filterChip("archived", "已归档 (\(archivedArticles.count))")
                        }
                    }

                    if paged.list.isEmpty {
                        ArcoCard {
                            VStack(spacing: 8) {
                                Image(systemName: "book")
                                    .font(.system(size: 28))
                                    .foregroundColor(Arco.textMuted)
                                Text("该分类暂无文章")
                                    .font(.system(size: 14, weight: .semibold))
                                Text("拍照框选书页、导入 PDF/Word，或从背诵库选一篇开始训练")
                                    .font(.system(size: 12))
                                    .foregroundColor(Arco.textMuted)
                                Button("立即录文") { showCaptureSheet = true }
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(Arco.primary)
                                    .cornerRadius(6)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                        }
                    }

                    ForEach(paged.list) { art in
                        let pendingCnt = art.pendingErrors.filter { !$0.resolved }.count
                        let segCnt = PaginationEngine.buildArticlePages(content: art.content, explicitPages: art.pages, sentencesPerPage: store.snapshot.settings.sentencesPerPage).count
                        ArcoCard {
                            NavigationLink(destination: ArticlePracticeView(articleId: art.id, aiClient: aiClient)) {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack(alignment: .top) {
                                        Text(art.title)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundColor(Arco.textPrimary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        Spacer()
                                        if art.status == "PASSED" {
                                            ArcoTag(text: "已通关", bg: Arco.successLight, fg: Arco.success)
                                        } else if pendingCnt > 0 {
                                            ArcoTag(text: "待验 \(pendingCnt) 句", bg: Arco.warningLight, fg: Arco.warning)
                                        } else {
                                            ArcoTag(text: "新录入", bg: Arco.primaryLight, fg: Arco.primary)
                                        }
                                    }
                                    HStack(spacing: 6) {
                                        ArcoTag(text: art.lang == "ZH" ? "中文" : (art.lang == "EN" ? "英文" : "中英混合"))
                                        ArcoTag(text: art.tag)
                                        if segCnt > 1 { ArcoTag(text: "共 \(segCnt) 段", bg: Arco.primaryLight, fg: Arco.primary) }
                                    }
                                    Text(art.content)
                                        .font(.system(size: 12))
                                        .foregroundColor(Arco.textSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .buttonStyle(.plain)

                            Divider()
                            HStack(spacing: 8) {
                                if let latest = art.sessions.last {
                                    Text("最近 \(latest.accuracy)% · \(art.sessions.count)次")
                                        .font(.system(size: 11))
                                        .foregroundColor(Arco.textMuted)
                                } else {
                                    Text("尚未开始朗读")
                                        .font(.system(size: 11))
                                        .foregroundColor(Arco.textMuted)
                                }
                                Spacer()
                                Button(action: {
                                    store.setArticleArchived(art.id, archived: !art.archived)
                                }) {
                                    Label(art.archived ? "恢复" : "归档", systemImage: art.archived ? "tray.and.arrow.up" : "archivebox")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(Arco.textSecondary)
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(Arco.fillSubtle)
                                        .cornerRadius(4)
                                }
                                .buttonStyle(.plain)
                                Button(action: { deleteTarget = art }) {
                                    Label("删除", systemImage: "trash")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(Arco.danger)
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(Arco.dangerLight)
                                        .cornerRadius(4)
                                }
                                .buttonStyle(.plain)
                                NavigationLink(destination: ArticlePracticeView(articleId: art.id, aiClient: aiClient)) {
                                    Text(pendingCnt > 0 ? "复读 →" : "训练 →")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(Arco.primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    if paged.total > 0 {
                        LoadMoreFooter(shownCount: paged.list.count, total: paged.total, hasMore: paged.hasMore) {
                            currentPage += 1
                        }
                    }
                }
                .padding(14)
            }
            .background(Arco.pageBg)
            .navigationTitle("阅读训练")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showCaptureSheet = true }) {
                        Label("录文", systemImage: "plus")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Arco.primary)
                            .cornerRadius(6)
                    }
                }
            }
            .sheet(isPresented: $showCaptureSheet) {
                ArticleCaptureView(aiClient: aiClient, appendToArticle: nil, onImported: { id in pendingImportedId = id })
            }
            .onChange(of: showCaptureSheet) { shown in
                // 从背诵库导入后，等录文页面收起再进入朗读页，避免推送被忽略
                guard !shown, let id = pendingImportedId else { return }
                pendingImportedId = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { importedArticleId = id }
            }
            .navigationDestination(isPresented: Binding(
                get: { importedArticleId != nil },
                set: { if !$0 { importedArticleId = nil } }
            )) {
                if let id = importedArticleId {
                    ArticlePracticeView(articleId: id, aiClient: aiClient)
                }
            }
            .alert("删除文章", isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )) {
                Button("取消", role: .cancel) { deleteTarget = nil }
                Button("确认删除", role: .destructive) {
                    if let target = deleteTarget {
                        store.deleteArticle(target.id)
                    }
                    deleteTarget = nil
                }
            } message: {
                Text("确定删除《\(deleteTarget?.title ?? "")》吗？相关朗读录音与错句记录将一并移除，不可恢复。")
            }
        }
    }

    private func heroStat(_ val: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(val).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
            Text(label).font(.system(size: 10)).foregroundColor(Color.white.opacity(0.88))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.15))
        .cornerRadius(8)
    }

    private func filterChip(_ key: String, _ label: String) -> some View {
        let sel = activeFilter == key
        return Button(action: { activeFilter = key; currentPage = 1 }) {
            Text(label)
                .font(.system(size: 12, weight: sel ? .semibold : .regular))
                .foregroundColor(sel ? Arco.primary : Arco.textSecondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(sel ? Arco.primaryLight : Color.white)
                .cornerRadius(6)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(sel ? Arco.primaryBorder : Arco.border, lineWidth: 1))
        }
    }
}

struct ArticleCaptureView: View {
    @EnvironmentObject var store: LocalStore
    @Environment(\.dismiss) private var dismiss
    let aiClient: AiClient
    let appendToArticle: ArticleItem?
    /// 从背诵库导入新文章后回调文章 id（由外层决定是否直接进入朗读页）
    var onImported: ((String) -> Void)? = nil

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
    @State private var cropImage: UIImage? = nil
    @State private var showCropper: Bool = false

    // 背诵库 / 音频转写 / 我的文库
    @State private var showLibrarySheet: Bool = false
    @State private var saveToLibrary: Bool = false
    @State private var audioBusy: Bool = false
    @State private var audioStatus: String = ""
    @State private var showAudioPicker: Bool = false
    /// 本次正文来源（音频转写时记录，保存文章时写进 sourceType）
    @State private var lastSourceType: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if let target = appendToArticle {
                        ArcoCard(borderColor: Arco.primaryBorder, bgColor: Arco.primaryLight) {
                            Text("续录合并模式：《\(target.title)》")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Arco.primary)
                            Text("新录入的段落将自动追加合并至文末，原有记录完整保留。")
                                .font(.system(size: 11))
                                .foregroundColor(Arco.textSecondary)
                        }
                    }

                    ArcoCard {
                        Text("背诵库 / 音频导入").font(.system(size: 14, weight: .semibold))
                        HStack(spacing: 8) {
                            captureTile("books.vertical", appendToArticle != nil ? "背诵库追加" : "背诵库导入") { showLibrarySheet = true }
                            captureTile("waveform", "音频转文字") { showAudioPicker = true }
                        }
                        if audioBusy {
                            HStack(spacing: 8) {
                                ProgressView().scaleEffect(0.8)
                                Text(audioStatus).font(.system(size: 12)).foregroundColor(Arco.primary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        Text("内置小学、初中、高中课标古诗文与课外名篇、英语名篇，选一篇即可导入为可编辑文章。教材音频可转写成文字，校对后保存，并打开下方「同时存入我的文库」反复使用；转写内容只保存在本机。")
                            .font(.system(size: 11))
                            .foregroundColor(Arco.textMuted)
                            .lineSpacing(3)
                    }

                    ArcoCard {
                        Text("分段拍照 / 选图 / 文档录入").font(.system(size: 14, weight: .semibold))
                        HStack(spacing: 8) {
                            captureTile("camera", segments.isEmpty ? "拍照裁剪" : "续拍下段") { showCamera = true }
                            PhotosPicker(selection: $pickedPhotoItem, matching: .images) {
                                VStack(spacing: 6) {
                                    Image(systemName: "photo.on.rectangle").font(.system(size: 20)).foregroundColor(Arco.primary)
                                    Text(segments.isEmpty ? "相册裁剪" : "相册续传").font(.system(size: 12, weight: .semibold)).foregroundColor(Arco.textPrimary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Arco.fillSubtle)
                                .cornerRadius(8)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Arco.border, lineWidth: 1))
                            }
                            captureTile("doc.text", "PDF/文档") { showDocPicker = true }
                        }

                        if lastRawImage != nil {
                            Button(action: { cropImage = lastRawImage; showCropper = true }) {
                                Label("同图再框选下一段（免重复拍照，自动合并）", systemImage: "crop")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Arco.primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(Arco.primaryLight)
                                    .cornerRadius(8)
                            }
                        }

                        Text("识别引擎").font(.system(size: 12, weight: .medium)).foregroundColor(Arco.textSecondary)
                        Picker("引擎", selection: $engineMode) {
                            Text("DeepSeek OCR 文字").tag("ds_ocr_text")
                            Text("DeepSeek OCR 版面").tag("ds_ocr_layout")
                            Text("多模态视觉直读").tag("vision")
                        }
                        .pickerStyle(.segmented)

                        if isLoading {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在识别并解析文本…").font(.system(size: 12)).foregroundColor(Arco.primary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }

                    if !segments.isEmpty {
                        ArcoCard {
                            HStack {
                                Text("分段校对与调序（已录 \(segments.count) 段）").font(.system(size: 14, weight: .semibold))
                                Spacer()
                                ArcoTag(text: "总字数 \(content.count)", bg: Arco.primaryLight, fg: Arco.primary)
                            }
                            if segments.count > 1 {
                                PageSwitcherBar(page: editingPage, totalPages: segments.count, subtitle: "切换段落微调") { editingPage = $0 }
                            }
                            HStack(spacing: 8) {
                                Button("↑ 上移") {
                                    let idx = editingPage - 1
                                    if idx > 0 { syncMerged(PaginationEngine.reorderSegments(segments, index: idx, direction: -1)); editingPage = idx }
                                }.font(.system(size: 11))
                                Button("↓ 下移") {
                                    let idx = editingPage - 1
                                    if idx < segments.count - 1 { syncMerged(PaginationEngine.reorderSegments(segments, index: idx, direction: 1)); editingPage = idx + 2 }
                                }.font(.system(size: 11))
                                Button("+ 加段") {
                                    segments.append("")
                                    editingPage = segments.count
                                }.font(.system(size: 11))
                                Spacer()
                                Button("删除本段") {
                                    let idx = editingPage - 1
                                    if idx >= 0 && idx < segments.count {
                                        var next = segments
                                        next.remove(at: idx)
                                        editingPage = max(1, min(editingPage, next.count))
                                        syncMerged(next)
                                    }
                                }.font(.system(size: 11)).foregroundColor(Arco.danger)
                            }
                            let curIdx = min(max(0, editingPage - 1), segments.count - 1)
                            TextEditor(text: Binding(
                                get: { segments[curIdx] },
                                set: { newVal in
                                    var next = segments
                                    next[curIdx] = newVal
                                    syncMerged(next)
                                }
                            ))
                            .frame(height: 100)
                            .padding(6)
                            .background(Arco.fillSubtle)
                            .cornerRadius(6)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Arco.borderStrong, lineWidth: 1))
                        }
                    }

                    ArcoCard {
                        HStack {
                            Text(appendToArticle != nil ? "待追加合并正文" : "文章档案与合并全文")
                                .font(.system(size: 14, weight: .semibold))
                            Spacer()
                            if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Button("按空行拆段") {
                                    let s = PaginationEngine.splitByBlankLine(content)
                                    if !s.isEmpty { editingPage = 1; syncMerged(s) }
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Arco.primary)
                            }
                        }
                        if appendToArticle == nil {
                            TextField("文章标题", text: $title)
                                .textFieldStyle(.roundedBorder)
                            HStack(spacing: 8) {
                                Picker("语言", selection: $lang) {
                                    Text("中文").tag("ZH")
                                    Text("英文").tag("EN")
                                    Text("双语").tag("MIXED")
                                }
                                .pickerStyle(.segmented)
                                TextField("分类", text: $tag)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 100)
                            }
                            Toggle(isOn: $saveToLibrary) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("同时存入「我的文库」").font(.system(size: 12, weight: .semibold)).foregroundColor(Arco.textPrimary)
                                    Text("之后可在录文页的「我的文库」里反复导入，只保存在本机").font(.system(size: 11)).foregroundColor(Arco.textMuted)
                                }
                            }
                            .tint(Arco.primary)
                        }
                        TextEditor(text: $content)
                            .frame(height: 130)
                            .padding(6)
                            .background(Color.white)
                            .cornerRadius(6)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Arco.borderStrong, lineWidth: 1))

                        Button(action: saveArticle) {
                            Text(appendToArticle != nil ? "合并追加到原文章" : "保存到本地文章库")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(Arco.primary)
                                .cornerRadius(8)
                        }
                    }
                }
                .padding(14)
            }
            .background(Arco.pageBg)
            .navigationTitle(appendToArticle != nil ? "续录合并段落" : "拍照 / 文档录文")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .onChange(of: pickedPhotoItem) { newItem in
                guard let newItem = newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        await MainActor.run {
                            lastRawImage = img
                            cropImage = img
                            showCropper = true
                            pickedPhotoItem = nil
                        }
                    }
                }
            }
            .sheet(isPresented: $showCamera) {
                CameraPickerView(sourceType: .camera) { img in
                    lastRawImage = img
                    cropImage = img
                    showCropper = true
                }
            }
            .sheet(isPresented: $showDocPicker) {
                DocumentPickerView(types: [.pdf, .image, .data]) { url in
                    recognizeFile(url: url, isDoc: true)
                }
            }
            .fullScreenCover(isPresented: $showCropper) {
                if let img = cropImage {
                    ImageCropperSheet(
                        image: img,
                        onCancel: { showCropper = false },
                        onConfirm: { cropped in
                            showCropper = false
                            if let savedURL = store.saveImageToDisk(cropped, prefix: "crop") {
                                recognizeFile(url: savedURL, isDoc: false)
                            }
                        }
                    )
                }
            }
            .alert("提示", isPresented: $showAlert) {
                Button("好的", role: .cancel) {}
            } message: { Text(alertMsg) }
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
    }

    private func captureTile(_ sysImg: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: sysImg).font(.system(size: 20)).foregroundColor(Arco.primary)
                Text(label).font(.system(size: 12, weight: .semibold)).foregroundColor(Arco.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(Arco.fillSubtle)
            .cornerRadius(8)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Arco.border, lineWidth: 1))
        }
    }

    private func syncMerged(_ newSegs: [String]) {
        segments = newSegs
        let m = PaginationEngine.mergeSegments(newSegs)
        content = m
        if !m.isEmpty { lang = ReadingDiffEngine.detectLanguage(m) }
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

    private func saveArticle() {
        let cleanSegs = (segments.isEmpty ? PaginationEngine.splitByBlankLine(content) : segments)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let finalContent = cleanSegs.isEmpty ? content.trimmingCharacters(in: .whitespacesAndNewlines) : PaginationEngine.mergeSegments(cleanSegs)
        guard !finalContent.isEmpty else {
            alertMsg = "请先识别或输入正文"; showAlert = true; return
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000)

        if var existing = appendToArticle {
            // 追加时保留原有分段原文（长页再切分只用于朗读，不改写已保存的段落）
            let baseSegs = existing.pages.count > 1
                ? existing.pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                : [existing.content]
            let combined = baseSegs + cleanSegs
            let merged = PaginationEngine.mergeSegments(combined)
            existing.pages = combined
            existing.content = merged
            existing.lang = ReadingDiffEngine.detectLanguage(merged)
            existing.status = "PRACTICING"
            // 文章有新增内容，复习周期从下一次通关重新开始
            existing.lastPassedAt = 0
            existing.reviewStage = 0
            existing.updatedAt = now
            store.upsertArticle(existing)
            dismiss()
            return
        }

        let item = ArticleItem(
            id: "art_\(now)",
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? String(finalContent.prefix(18)) : title.trimmingCharacters(in: .whitespacesAndNewlines),
            lang: lang,
            tag: tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "日常精读" : tag,
            sourceType: lastSourceType.isEmpty ? (engineMode == "vision" ? "多模态视觉直读" : "DeepSeek OCR") : lastSourceType,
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
        onImported?(article.id)
        dismiss()
    }

    /// 把用户选的音频文件解码成 16kHz WAV，交给 DeepSeek ASR 转写成可校对的正文
    private func importAudio(from url: URL) {
        guard !audioBusy else { return }
        if store.snapshot.settings.deepseek.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            alertMsg = "请先在「模型设置」中配置 DeepSeek API Key"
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
                audioStatus = "正在上传并转写…"
                let transcript = try await aiClient.transcribeAudio(profile: settings.deepseek, wavURL: wavURL) { done, total in
                    audioStatus = "正在转写 \(done)/\(total) 段…"
                }
                try? FileManager.default.removeItem(at: wavURL)
                let cleaned = RecitationLibrary.cleanTranscript(transcript)
                audioBusy = false
                audioStatus = ""
                if cleaned.isEmpty {
                    alertMsg = "没有识别到语音，请换一段更清晰的音频"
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
                alertMsg = "音频转写失败：\(error.localizedDescription)"
                showAlert = true
            }
        }
    }
}

struct ArticlePracticeView: View {
    @EnvironmentObject var store: LocalStore
    @Environment(\.dismiss) private var dismiss
    let articleId: String
    let aiClient: AiClient
    var initialSubTab: Int = 0

    @State private var subTab: Int = 0
    @State private var readingPage: Int = 1
    @State private var maskMode: Int = 0
    @State private var isPeeking: Bool = false
    @State private var fontSize: CGFloat = 16
    @State private var showAppendSheet: Bool = false
    @State private var showDeleteConfirm: Bool = false
    @State private var showEditorSheet: Bool = false
    /// 转写失败后保留的录音，等待用户重试或放弃
    @State private var pendingRetry: PendingTranscribe? = nil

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
    @State private var expandedParaSentIdx: Int = -1
    @State private var editableTranscript: String = ""
    @State private var verifyPage: Int = 1
    @State private var historyPage: Int = 1
    @State private var alertMsg: String = ""
    @State private var showAlert: Bool = false

    @State private var recorder = WavAudioRecorder()
    @State private var player = WavAudioPlayer()
    @State private var ttsPlayer = TtsPronunciationPlayer()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var article: ArticleItem? {
        store.snapshot.articles.first { $0.id == articleId }
    }

    var body: some View {
        Group {
            if let source = article {
                let settings = store.snapshot.settings
                let pages = PaginationEngine.buildArticlePages(content: source.content, explicitPages: source.pages, sentencesPerPage: settings.sentencesPerPage)
                // 分段方式可能变化（每页句数调整、长页再切分、内容修改）：先把错句与朗读记录重新归位到当前分段
                let art = PaginationEngine.reconcileArticle(source, pages: pages)
                let segProg = PaginationEngine.computeSegmentProgressList(pageCount: pages.count, sessions: art.sessions, pendingErrors: art.pendingErrors, passThreshold: settings.passThreshold)
                let pendingCnt = art.pendingErrors.filter { !$0.resolved }.count

                VStack(spacing: 0) {
                    Picker("模式", selection: $subTab) {
                        Text("朗读背诵").tag(0)
                        Text("查错报告").tag(1)
                        Text("验证(\(pendingCnt))").tag(2)
                        Text("轨迹").tag(3)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.white)

                    Divider()

                    ScrollView {
                        VStack(spacing: 10) {
                            if subTab == 0 {
                                readTabView(art: art, pages: pages, segProg: segProg)
                            } else if subTab == 1 {
                                reportTabView(art: art, pages: pages, settings: settings, pendingCnt: pendingCnt)
                            } else if subTab == 2 {
                                verifyTabView(art: art, pages: pages, settings: settings)
                            } else {
                                historyTabView(art: art, settings: settings)
                            }
                        }
                        .padding(14)
                    }
                    .background(Arco.pageBg)
                }
                .navigationTitle(art.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        Button("+ 追加段") { showAppendSheet = true }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Arco.primary)
                        Button(action: { showEditorSheet = true }) {
                            Image(systemName: "pencil")
                                .foregroundColor(Arco.primary)
                        }
                        Button(action: {
                            store.setArticleArchived(art.id, archived: !art.archived)
                            alertMsg = art.archived ? "已取消归档" : "已归档到「已归档」分类"
                            showAlert = true
                        }) {
                            Image(systemName: art.archived ? "tray.and.arrow.up" : "archivebox")
                                .foregroundColor(art.archived ? Arco.primary : Arco.textSecondary)
                        }
                        Button(action: { showDeleteConfirm = true }) {
                            Image(systemName: "trash")
                                .foregroundColor(Arco.danger)
                        }
                    }
                }
                .sheet(isPresented: $showAppendSheet) {
                    ArticleCaptureView(aiClient: aiClient, appendToArticle: art)
                }
                .onAppear {
                    subTab = initialSubTab
                    editableTranscript = art.sessions.last?.recognizedText ?? ""
                }
                .onDisappear {
                    _ = recorder.stop()
                    stopAllPlayback()
                    // 离开页面时丢弃尚未重试成功的转写录音，避免遗留无引用文件
                    discardPendingRetry()
                }
                .onReceive(timer) { _ in
                    if isFullRecording || recSentenceIdx >= 0 {
                        recordSec += 1
                    }
                }
                .alert("提示", isPresented: $showAlert) {
                    Button("好的", role: .cancel) {}
                } message: { Text(alertMsg) }
                .alert("删除文章", isPresented: $showDeleteConfirm) {
                    Button("取消", role: .cancel) {}
                    Button("确认删除", role: .destructive) {
                        stopAllPlayback()
                        store.deleteArticle(art.id)
                        dismiss()
                    }
                } message: {
                    Text("确定删除《\(art.title)》吗？相关朗读录音与错句记录将一并移除，不可恢复。")
                }
                .alert("录音转写未完成", isPresented: Binding(
                    get: { pendingRetry != nil },
                    set: { _ in }
                )) {
                    Button("重试转写") {
                        if let p = pendingRetry {
                            pendingRetry = nil
                            processWav(art: art, pages: pages, wavURL: p.url, durationSec: p.durationSec, targetSentenceIdx: p.sentenceIdx)
                        }
                    }
                    Button("放弃", role: .destructive) { discardPendingRetry() }
                } message: {
                    Text(pendingRetry?.message ?? "")
                }
                .sheet(isPresented: $showEditorSheet) {
                    ArticleEditorView(article: art, sentencesPerPage: settings.sentencesPerPage, passThreshold: settings.passThreshold) { updated in
                        stopAllPlayback()
                        store.upsertArticle(updated)
                    }
                }
            } else {
                Text("文章不存在")
            }
        }
    }

    @ViewBuilder
    private func readTabView(art: ArticleItem, pages: [ArticlePageBlock], segProg: [SegmentProgress]) -> some View {
        if pages.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(segProg) { seg in
                        let active = readingPage == seg.pageNumber
                        Button(action: { readingPage = seg.pageNumber }) {
                            let st = seg.passed ? "✓" : (seg.attemptCount > 0 ? "\(seg.bestAccuracy)%" : "未读")
                            Text("第\(seg.pageNumber)段 \(st)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(active ? .white : (seg.passed ? Arco.success : Arco.textSecondary))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(active ? Arco.primary : (seg.passed ? Arco.successLight : .white))
                                .cornerRadius(6)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? Arco.primary : Arco.border, lineWidth: 1))
                        }
                    }
                }
            }
            PageSwitcherBar(page: readingPage, totalPages: pages.count, subtitle: "分段朗读 · 超长自动切片适配 ASR") {
                readingPage = $0
            }
        }

        let block = pages[min(max(0, readingPage - 1), max(0, pages.count - 1))]
        let settings = store.snapshot.settings
        let readParaKey = "read_para_\(block.pageIndex)"
        let isReadingPara = ttsActiveKey == readParaKey
        let isLoadingPara = ttsLoadingKey == readParaKey
        let voiceBadge: String = (settings.ttsMode != "system" && !settings.deepseek.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ? (settings.ttsVoice == "tide" ? "AI 暗潮" : "AI 海星")
            : "系统语音"
        ArcoCard {
            HStack {
                Picker("遮盖", selection: $maskMode) {
                    Text("原文").tag(0)
                    Text("首字").tag(1)
                    Text("全遮").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(width: 165)
                Spacer()
                Button("A-") { fontSize = max(13, fontSize - 2) }.font(.system(size: 12))
                Button("A+") { fontSize = min(24, fontSize + 2) }.font(.system(size: 12))
            }
            HStack(spacing: 6) {
                Button(action: { toggleTtsPlay(key: readParaKey, text: block.text) }) {
                    HStack(spacing: 4) {
                        if isLoadingPara {
                            ProgressView().scaleEffect(0.7).tint(.white)
                        } else {
                            Image(systemName: isReadingPara ? "stop.fill" : "speaker.wave.2.fill").font(.system(size: 11))
                        }
                        Text(isLoadingPara ? "合成中…" : (isReadingPara ? "停止朗读" : "听本段"))
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(isReadingPara ? .white : Arco.primary)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(isReadingPara ? Arco.primary : Arco.primaryLight)
                    .cornerRadius(6)
                }
                Button(action: {
                    ttsSlowMode.toggle()
                    ttsPlayer.updateSpeed(ttsSlowMode)
                }) {
                    Label(ttsSlowMode ? "慢速" : "常速", systemImage: "gauge.medium")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(ttsSlowMode ? Arco.primary : Arco.textSecondary)
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(ttsSlowMode ? Arco.primaryLight : Color.white)
                        .cornerRadius(5)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(ttsSlowMode ? Arco.primaryBorder : Arco.border, lineWidth: 1))
                }
                Button(action: {
                    ttsLoopMode.toggle()
                    ttsPlayer.updateLoop(ttsLoopMode)
                }) {
                    Label(ttsLoopMode ? "循环:开" : "循环", systemImage: "repeat")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(ttsLoopMode ? Arco.primary : Arco.textSecondary)
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(ttsLoopMode ? Arco.primaryLight : Color.white)
                        .cornerRadius(5)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(ttsLoopMode ? Arco.primaryBorder : Arco.border, lineWidth: 1))
                }
                Spacer()
                ArcoTag(text: voiceBadge, bg: .white, fg: Arco.textMuted)
            }
            .padding(7)
            .background(Arco.fillSubtle)
            .cornerRadius(8)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Arco.border, lineWidth: 1))
            Divider()
            let txt: String = (maskMode == 0 || isPeeking) ? block.text : block.sentences.map { s in
                maskMode == 2 ? "████████████" : "\(s.prefix(2)) ████████…"
            }.joined(separator: "\n")
            Text(txt)
                .font(.system(size: fontSize))
                .lineSpacing(6)
                .foregroundColor(Arco.textPrimary)

            if maskMode != 0 {
                HStack {
                    Spacer()
                    Label("按住临时偷看原文", systemImage: "eye")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Arco.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Arco.primaryLight)
                        .cornerRadius(6)
                        .onLongPressGesture(minimumDuration: 0.05, pressing: { p in isPeeking = p }, perform: {})
                    Spacer()
                }
            }
        }

        ArcoCard {
            VStack(spacing: 10) {
                let estimatedSec = ReadingLoad.estimateSeconds(block.text)
                let recordingTooLong = isFullRecording && recordSec >= longRecordHintSec
                Text(
                    isFullRecording
                        ? "正在录制 · \(formatSec(recordSec))" + (recordingTooLong ? " · 已偏长，读完本段请及时停止" : "")
                        : (estimatedSec > 0 ? "点击开始录音 · 本段预计朗读约 \(estimatedSec) 秒" : "点击开始录音，结束后自动 DeepSeek ASR 查错")
                )
                    .font(.system(size: 12))
                    .foregroundColor(recordingTooLong ? Arco.warning : Arco.textSecondary)

                Button(action: { toggleFullRecord(art: art, pages: pages) }) {
                    Image(systemName: isFullRecording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 24))
                        .foregroundColor(.white)
                        .frame(width: 64, height: 64)
                        .background(isFullRecording ? Arco.danger : Arco.primary)
                        .clipShape(Circle())
                }
                .disabled(isBusy)

                Text("16kHz PCM WAV · 超长按停顿自动分段上传 · POST /v1/tools/asr")
                    .font(.system(size: 11))
                    .foregroundColor(Arco.textMuted)

                if isBusy {
                    HStack(spacing: 6) {
                        ProgressView()
                        Text("正在上传语音并计算精确查错…").font(.system(size: 12)).foregroundColor(Arco.primary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private func reportTabView(art: ArticleItem, pages: [ArticlePageBlock], settings: AppSettings, pendingCnt: Int) -> some View {
        if let latest = art.sessions.last {
            let block = pages[min(max(0, latest.pageIndex), max(0, pages.count - 1))]
            let diff = ReadingDiffEngine.computeDiff(expectedText: block.text, actualText: latest.recognizedText, homophoneTolerance: settings.homophoneTolerance)
            ArcoCard {
                HStack {
                    VStack(alignment: .leading) {
                        Text("\(latest.createdAtLabel) · \(latest.mode) · 第\(latest.pageIndex + 1)段")
                            .font(.system(size: 11))
                            .foregroundColor(Arco.textMuted)
                        Text("\(latest.accuracy)%")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundColor(latest.accuracy >= settings.passThreshold ? Arco.success : Arco.primary)
                    }
                    Spacer()
                    ArcoTag(
                        text: latest.accuracy >= settings.passThreshold ? "已达合格线" : "目标 ≥\(settings.passThreshold)%",
                        bg: latest.accuracy >= settings.passThreshold ? Arco.successLight : Arco.warningLight,
                        fg: latest.accuracy >= settings.passThreshold ? Arco.success : Arco.warning
                    )
                }

                HStack(spacing: 6) {
                    miniStat("\(diff.ok)", "读对", Arco.success)
                    miniStat("\(diff.miss)", "漏读", Arco.danger)
                    miniStat("\(diff.sub)", "错读", Arco.warning)
                    miniStat("\(diff.extra)", "多读", Arco.cyan)
                }

                if !latest.audioPath.isEmpty && FileManager.default.fileExists(atPath: latest.audioPath) {
                    HStack {
                        Button(action: { toggleReplay(latest.audioPath) }) {
                            Label(playingPath == latest.audioPath ? "停止回放" : "回听本次录音", systemImage: playingPath == latest.audioPath ? "pause.fill" : "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Arco.primary)
                        }
                        Spacer()
                        Text("\(latest.durationSec)s · \(latest.wpm)/分").font(.system(size: 11)).foregroundColor(Arco.textMuted)
                    }
                    .padding(9)
                    .background(Arco.fillSubtle)
                    .cornerRadius(8)
                }

                HStack(spacing: 8) {
                    Text("绿=正确").font(.system(size: 10)).foregroundColor(Arco.success)
                    if diff.homophone > 0 {
                        Text("蓝=同音放行(\(diff.homophone))").font(.system(size: 10)).foregroundColor(Arco.primary)
                    }
                    Text("红删=漏读").font(.system(size: 10)).foregroundColor(Arco.danger)
                    Text("橙=错读").font(.system(size: 10)).foregroundColor(Arco.warning)
                    Text("青=多读").font(.system(size: 10)).foregroundColor(Arco.cyan)
                }

                Text(buildDiffAttributed(diff))
                    .font(.system(size: 14))
                    .lineSpacing(6)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Arco.fillSubtle)
                    .cornerRadius(8)

                TextEditor(text: $editableTranscript)
                    .frame(height: 70)
                    .padding(4)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Arco.borderStrong, lineWidth: 1))

                HStack(spacing: 8) {
                    Button("重新比对") {
                        let clean = editableTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
                        let nd = ReadingDiffEngine.computeDiff(expectedText: block.text, actualText: clean, homophoneTolerance: settings.homophoneTolerance)
                        let errs = ReadingDiffEngine.detectErrorSentences(expectedText: block.text, actualText: clean, pageIndex: block.pageIndex, sentenceOffset: block.sentenceStartIndex, homophoneTolerance: settings.homophoneTolerance)
                        var updatedArt = art
                        updatedArt.sessions[updatedArt.sessions.count - 1].recognizedText = clean
                        updatedArt.sessions[updatedArt.sessions.count - 1].accuracy = nd.accuracy
                        updatedArt.sessions[updatedArt.sessions.count - 1].errorCount = nd.miss + nd.sub + nd.extra
                        updatedArt.pendingErrors = art.pendingErrors.filter { $0.pageIndex != block.pageIndex && !$0.resolved } + errs
                        let segs = PaginationEngine.computeSegmentProgressList(pageCount: pages.count, sessions: updatedArt.sessions, pendingErrors: updatedArt.pendingErrors, passThreshold: settings.passThreshold)
                        let allPassed = !segs.isEmpty && segs.allSatisfy({ $0.passed })
                        let now = Int64(Date().timeIntervalSince1970 * 1000)
                        let pass = PaginationEngine.applyPassResult(article: art, allPassed: allPassed, nowMs: now)
                        updatedArt.status = pass.status
                        updatedArt.lastPassedAt = pass.lastPassedAt
                        updatedArt.reviewStage = pass.reviewStage
                        updatedArt.updatedAt = now
                        store.upsertArticle(updatedArt)
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Arco.borderStrong, lineWidth: 1))

                    Button(action: { runAiFeedback(art: art, block: block, session: latest) }) {
                        Label(isAiLoading ? "分析中…" : "AI 深度点评", systemImage: "sparkles")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Arco.primary)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Arco.primaryLight)
                            .cornerRadius(6)
                    }
                    .disabled(isAiLoading)
                }

                if !latest.aiFeedback.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("AI 深度纠错点评").font(.system(size: 12, weight: .semibold))
                        Text(latest.aiFeedback).font(.system(size: 12)).foregroundColor(Arco.textSecondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Arco.fillSubtle)
                    .cornerRadius(8)
                }

                if pendingCnt > 0 {
                    Button(action: { subTab = 2 }) {
                        Text("进入错句复读验证（剩 \(pendingCnt) 句）")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(Arco.primary).cornerRadius(8)
                    }
                }
                if latest.accuracy >= settings.passThreshold && latest.pageIndex + 1 < pages.count {
                    Button(action: { readingPage = latest.pageIndex + 2; subTab = 0 }) {
                        Text("本段通过 · 进入第 \(latest.pageIndex + 2) 段朗读 →")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(Arco.success).cornerRadius(8)
                    }
                }
            }
        } else {
            ArcoCard {
                Text("还没有朗读记录，请先在「朗读背诵」录音。")
                    .font(.system(size: 13)).foregroundColor(Arco.textMuted)
            }
        }
    }

    @ViewBuilder
    private func verifyTabView(art: ArticleItem, pages: [ArticlePageBlock], settings: AppSettings) -> some View {
        if art.pendingErrors.isEmpty {
            ArcoCard {
                Text("当前无待验证错句，可以切换全遮背诵巩固全文。")
                    .font(.system(size: 13, weight: .medium)).foregroundColor(Arco.success)
            }
        } else {
            let paged = PaginationEngine.paginateList(art.pendingErrors, page: verifyPage, pageSize: 6, cumulative: true)
            let doneCnt = art.pendingErrors.filter { $0.resolved }.count
            ArcoCard(borderColor: Arco.primaryBorder, bgColor: Arco.primaryLight) {
                HStack {
                    Text("错句靶向销项进度").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("\(doneCnt) / \(art.pendingErrors.count) 句").font(.system(size: 13, weight: .bold)).foregroundColor(Arco.primary)
                }
                Text("单句重录准确度 ≥ \(settings.passThreshold)% 自动销项").font(.system(size: 11)).foregroundColor(Arco.textSecondary)
            }

            ForEach(paged.list) { err in
                let isThisRec = recSentenceIdx == err.sentenceIndex
                let paraText = (err.pageIndex >= 0 && err.pageIndex < pages.count) ? pages[err.pageIndex].text : art.content
                let sentTtsKey = "verify_sent_\(err.sentenceIndex)"
                let paraTtsKey = "verify_para_\(err.sentenceIndex)"
                let isPlayingSent = ttsActiveKey == sentTtsKey
                let isLoadingSent = ttsLoadingKey == sentTtsKey
                let isPlayingPara = ttsActiveKey == paraTtsKey
                let isLoadingPara = ttsLoadingKey == paraTtsKey
                let isFailed = !err.resolved && !err.lastRecognizedText.isEmpty
                let isParaExpanded = expandedParaSentIdx == err.sentenceIndex

                ArcoCard(
                    borderColor: err.resolved ? Arco.success : (isFailed ? Arco.danger : Arco.warning),
                    bgColor: err.resolved ? Color(red: 250/255, green: 1, blue: 251/255) : .white
                ) {
                    HStack {
                        ArcoTag(
                            text: err.resolved ? "已验证通过 (\(err.lastVerifyAccuracy)%)" : (isFailed ? "未通过 (\(err.lastVerifyAccuracy)%) · 第\(err.pageIndex + 1)段第\(err.sentenceIndex + 1)句" : "第\(err.pageIndex + 1)段 · 第\(err.sentenceIndex + 1)句"),
                            bg: err.resolved ? Arco.successLight : (isFailed ? Arco.dangerLight : Arco.warningLight),
                            fg: err.resolved ? Arco.success : (isFailed ? Arco.danger : Arco.warning)
                        )
                        Spacer()
                        if err.resolved {
                            Button("重测") {
                                var updated = art
                                if let i = updated.pendingErrors.firstIndex(where: { $0.sentenceIndex == err.sentenceIndex }) {
                                    updated.pendingErrors[i].resolved = false
                                    updated.pendingErrors[i].lastRecognizedText = ""
                                    updated.status = "PRACTICING"
                                    store.upsertArticle(updated)
                                }
                            }.font(.system(size: 11))
                        }
                    }
                    Text(err.text).font(.system(size: 14, weight: .semibold))
                    Text(err.resolved ? "错处已修复" : "读错提示：\(err.summary)")
                        .font(.system(size: 12))
                        .foregroundColor(err.resolved ? Arco.success : Arco.danger)

                    if isFailed {
                        let verifyDiff = ReadingDiffEngine.computeDiff(expectedText: err.text, actualText: err.lastRecognizedText, homophoneTolerance: settings.homophoneTolerance)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("未达合格线（\(err.lastVerifyAccuracy)% < \(settings.passThreshold)%）· 错误位置对照")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(Arco.danger)
                            HStack(spacing: 8) {
                                Text("绿=正确").font(.system(size: 10)).foregroundColor(Arco.success)
                                if verifyDiff.homophone > 0 {
                                    Text("蓝=同音放行").font(.system(size: 10)).foregroundColor(Arco.primary)
                                }
                                Text("红删=漏读").font(.system(size: 10)).foregroundColor(Arco.danger)
                                Text("橙=错读").font(.system(size: 10)).foregroundColor(Arco.warning)
                                Text("青=多读").font(.system(size: 10)).foregroundColor(Arco.cyan)
                            }
                            Text(buildDiffAttributed(verifyDiff))
                                .font(.system(size: 13))
                                .lineSpacing(4)
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.white)
                                .cornerRadius(6)
                            Text("ASR 转写结果：\(err.lastRecognizedText)")
                                .font(.system(size: 11))
                                .foregroundColor(Arco.textSecondary)
                            if !err.lastAudioPath.isEmpty && FileManager.default.fileExists(atPath: err.lastAudioPath) {
                                Button(action: {
                                    ttsPlayer.stop()
                                    ttsActiveKey = ""
                                    toggleReplay(err.lastAudioPath)
                                }) {
                                    Label(playingPath == err.lastAudioPath ? "停止回放录音" : "回听我刚才的录音", systemImage: playingPath == err.lastAudioPath ? "pause.fill" : "play.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(Arco.primary)
                                        .padding(.horizontal, 9).padding(.vertical, 5)
                                        .background(Color.white)
                                        .cornerRadius(5)
                                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Arco.primaryBorder, lineWidth: 1))
                                }
                            }
                        }
                        .padding(9)
                        .background(Arco.dangerLight)
                        .cornerRadius(8)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(red: 253/255, green: 194/255, blue: 184/255), lineWidth: 1))
                    }

                    if !err.resolved {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Button(action: { toggleTtsPlay(key: sentTtsKey, text: err.text) }) {
                                    Label(isLoadingSent ? "合成中…" : (isPlayingSent ? "停止本句" : "听本句读音"), systemImage: isPlayingSent ? "stop.fill" : "speaker.wave.2.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(isPlayingSent ? .white : Arco.primary)
                                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                                        .background(isPlayingSent ? Arco.primary : Arco.primaryLight)
                                        .cornerRadius(6)
                                }
                                Button(action: { toggleTtsPlay(key: paraTtsKey, text: paraText) }) {
                                    Label(isLoadingPara ? "合成中…" : (isPlayingPara ? "停止本段" : "听本段读音"), systemImage: isPlayingPara ? "stop.fill" : "speaker.wave.2")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(isPlayingPara ? .white : Arco.textPrimary)
                                        .frame(maxWidth: .infinity).padding(.vertical, 7)
                                        .background(isPlayingPara ? Arco.primary : Color.white)
                                        .cornerRadius(6)
                                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(isPlayingPara ? Arco.primary : Arco.borderStrong, lineWidth: 1))
                                }
                            }
                            HStack(spacing: 6) {
                                Button(action: {
                                    ttsSlowMode.toggle()
                                    ttsPlayer.updateSpeed(ttsSlowMode)
                                }) {
                                    Label(ttsSlowMode ? "慢速 0.78x" : "常速", systemImage: "gauge.medium")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(ttsSlowMode ? Arco.primary : Arco.textSecondary)
                                        .padding(.horizontal, 7).padding(.vertical, 4)
                                        .background(ttsSlowMode ? Arco.primaryLight : Color.white)
                                        .cornerRadius(5)
                                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(ttsSlowMode ? Arco.primaryBorder : Arco.border, lineWidth: 1))
                                }
                                Button(action: {
                                    ttsLoopMode.toggle()
                                    ttsPlayer.updateLoop(ttsLoopMode)
                                }) {
                                    Label(ttsLoopMode ? "循环播放:开" : "循环播放", systemImage: "repeat")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(ttsLoopMode ? Arco.primary : Arco.textSecondary)
                                        .padding(.horizontal, 7).padding(.vertical, 4)
                                        .background(ttsLoopMode ? Arco.primaryLight : Color.white)
                                        .cornerRadius(5)
                                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(ttsLoopMode ? Arco.primaryBorder : Arco.border, lineWidth: 1))
                                }
                                Spacer()
                                Button(action: {
                                    expandedParaSentIdx = isParaExpanded ? -1 : err.sentenceIndex
                                }) {
                                    Label(isParaExpanded ? "收起段落" : "查看所在段落", systemImage: isParaExpanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(Arco.primary)
                                }
                            }
                            if isParaExpanded {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("第 \(err.pageIndex + 1) 段完整原文：")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(Arco.textMuted)
                                    Text(paraText)
                                        .font(.system(size: 12))
                                        .lineSpacing(4)
                                        .foregroundColor(Arco.textPrimary)
                                }
                                .padding(8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.white)
                                .cornerRadius(6)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Arco.border, lineWidth: 1))
                            }
                        }
                        .padding(8)
                        .background(Arco.fillSubtle)
                        .cornerRadius(8)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Arco.border, lineWidth: 1))

                        Button(action: { toggleSentenceRecord(art: art, pages: pages, sentenceIdx: err.sentenceIndex) }) {
                            Label(isThisRec ? "停止并验证 (\(formatSec(recordSec)))" : (isFailed ? "再次录音复读验证此句" : "录音复读验证此句"), systemImage: isThisRec ? "stop.fill" : "mic.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity).padding(.vertical, 9)
                                .background(isThisRec ? Arco.danger : Arco.primary).cornerRadius(6)
                        }
                        Button(action: {
                            markErrorManuallyResolved(art: art, pages: pages, sentenceIdx: err.sentenceIndex, settings: settings)
                        }) {
                            Label("识别偏差 · 我已读对，手动销项", systemImage: "checkmark.circle")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Arco.textSecondary)
                                .frame(maxWidth: .infinity).padding(.vertical, 8)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Arco.borderStrong, lineWidth: 1))
                        }
                    }
                }
            }
            LoadMoreFooter(shownCount: paged.list.count, total: paged.total, hasMore: paged.hasMore) { verifyPage += 1 }
        }
    }

    @ViewBuilder
    private func historyTabView(art: ArticleItem, settings: AppSettings) -> some View {
        let rev = Array(art.sessions.reversed())
        let paged = PaginationEngine.paginateList(rev, page: historyPage, pageSize: 8, cumulative: true)
        if rev.isEmpty {
            ArcoCard { Text("暂无历史训练记录").font(.system(size: 13)).foregroundColor(Arco.textMuted) }
        } else {
            ForEach(paged.list) { sess in
                ArcoCard {
                    HStack {
                        Text("\(sess.mode) · 第\(sess.pageIndex + 1)段 · \(sess.accuracy)%").font(.system(size: 13, weight: .semibold))
                        Spacer()
                        ArcoTag(
                            text: sess.errorCount == 0 ? "零错误" : "\(sess.errorCount) 处错误",
                            bg: sess.accuracy >= settings.passThreshold ? Arco.successLight : Arco.warningLight,
                            fg: sess.accuracy >= settings.passThreshold ? Arco.success : Arco.warning
                        )
                    }
                    HStack {
                        Text("\(sess.createdAtLabel) · \(sess.durationSec)s · \(sess.wpm)/分").font(.system(size: 11)).foregroundColor(Arco.textMuted)
                        Spacer()
                        if !sess.audioPath.isEmpty && FileManager.default.fileExists(atPath: sess.audioPath) {
                            Button(playingPath == sess.audioPath ? "停止" : "回听") { toggleReplay(sess.audioPath) }
                                .font(.system(size: 12, weight: .semibold)).foregroundColor(Arco.primary)
                        }
                    }
                }
            }
            LoadMoreFooter(shownCount: paged.list.count, total: paged.total, hasMore: paged.hasMore) { historyPage += 1 }
        }
    }

    private func toggleFullRecord(art: ArticleItem, pages: [ArticlePageBlock]) {
        if isFullRecording {
            let (url, dur) = recorder.stop()
            isFullRecording = false
            if let u = url { processWav(art: art, pages: pages, wavURL: u, durationSec: dur, targetSentenceIdx: -1) }
        } else {
            discardPendingRetry()
            stopAllPlayback()
            recordSec = 0
            recorder.start(outputURL: store.newAudioURL()) { ok, err in
                if ok { isFullRecording = true }
                else { alertMsg = err ?? "无法启动录音"; showAlert = true }
            }
        }
    }

    private func toggleSentenceRecord(art: ArticleItem, pages: [ArticlePageBlock], sentenceIdx: Int) {
        if recSentenceIdx == sentenceIdx {
            let (url, dur) = recorder.stop()
            recSentenceIdx = -1
            if let u = url { processWav(art: art, pages: pages, wavURL: u, durationSec: dur, targetSentenceIdx: sentenceIdx) }
        } else {
            discardPendingRetry()
            stopAllPlayback()
            recordSec = 0
            recorder.start(outputURL: store.newAudioURL()) { ok, err in
                if ok { recSentenceIdx = sentenceIdx }
                else { alertMsg = err ?? "无法启动录音"; showAlert = true }
            }
        }
    }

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
        let lang = ReadingDiffEngine.detectLanguage(text)
        ttsPlayer.speak(
            key: key,
            text: text,
            lang: lang,
            aiClient: aiClient,
            settings: store.snapshot.settings,
            slow: ttsSlowMode,
            loop: ttsLoopMode,
            onState: { active, loading in
                ttsActiveKey = active
                ttsLoadingKey = loading ? active : ""
            },
            onNotice: { msg in
                alertMsg = msg
                showAlert = true
            }
        )
    }

    private func markErrorManuallyResolved(art: ArticleItem, pages: [ArticlePageBlock], sentenceIdx: Int, settings: AppSettings) {
        var updated = art
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if let i = updated.pendingErrors.firstIndex(where: { $0.sentenceIndex == sentenceIdx }) {
            updated.pendingErrors[i].resolved = true
            updated.pendingErrors[i].lastVerifyAccuracy = max(updated.pendingErrors[i].lastVerifyAccuracy, settings.passThreshold)
            updated.pendingErrors[i].lastRecognizedText = ""
            updated.pendingErrors[i].summary = "已人工复核确认读对（同音/ASR 识别偏差）"
            let segs = PaginationEngine.computeSegmentProgressList(pageCount: pages.count, sessions: updated.sessions, pendingErrors: updated.pendingErrors, passThreshold: settings.passThreshold)
            let allPassed = !segs.isEmpty && segs.allSatisfy({ $0.passed })
            let pass = PaginationEngine.applyPassResult(article: art, allPassed: allPassed, nowMs: now)
            updated.status = pass.status
            updated.lastPassedAt = pass.lastPassedAt
            updated.reviewStage = pass.reviewStage
            updated.updatedAt = now
            store.upsertArticle(updated)
            alertMsg = "已确认读对并手动销项"
            showAlert = true
        }
    }

    /// 放弃尚未重试的转写录音（开始新录音或离开页面时调用），避免遗留无引用文件
    private func discardPendingRetry() {
        if let p = pendingRetry {
            try? FileManager.default.removeItem(at: p.url)
        }
        pendingRetry = nil
    }

    /// 转写失败或没有识别到语音时不丢弃录音：弹窗让用户「重试转写」或「放弃」，无需重新朗读
    private func processWav(art: ArticleItem, pages: [ArticlePageBlock], wavURL: URL, durationSec: Int, targetSentenceIdx: Int) {
        isBusy = true
        pendingRetry = nil
        let settings = store.snapshot.settings
        Task {
            do {
                let recognized = try await aiClient.transcribeAudio(profile: settings.deepseek, wavURL: wavURL)
                await MainActor.run {
                    isBusy = false
                    if recognized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        pendingRetry = PendingTranscribe(
                            url: wavURL, durationSec: durationSec, sentenceIdx: targetSentenceIdx,
                            message: "没有识别到清晰的语音。可以重试转写，或放弃后重新朗读。"
                        )
                        return
                    }
                    let now = Int64(Date().timeIntervalSince1970 * 1000)
                    if targetSentenceIdx >= 0 {
                        var updated = art
                        if let i = updated.pendingErrors.firstIndex(where: { $0.sentenceIndex == targetSentenceIdx }) {
                            let d = ReadingDiffEngine.computeDiff(expectedText: updated.pendingErrors[i].text, actualText: recognized, homophoneTolerance: settings.homophoneTolerance)
                            let passedThis = d.accuracy >= settings.passThreshold
                            let errSummary = ReadingDiffEngine.summarizeDiffErrors(d)
                            updated.pendingErrors[i].lastVerifyAccuracy = d.accuracy
                            updated.pendingErrors[i].lastAudioPath = wavURL.path
                            if passedThis {
                                updated.pendingErrors[i].resolved = true
                                updated.pendingErrors[i].lastRecognizedText = ""
                                if d.homophone > 0 {
                                    updated.pendingErrors[i].summary = "验证通过（含 \(d.homophone) 处同音转写自动放行）"
                                }
                            } else {
                                updated.pendingErrors[i].lastRecognizedText = recognized
                                updated.pendingErrors[i].summary = errSummary
                            }
                            let segs = PaginationEngine.computeSegmentProgressList(pageCount: pages.count, sessions: updated.sessions, pendingErrors: updated.pendingErrors, passThreshold: settings.passThreshold)
                            let allPassed = !segs.isEmpty && segs.allSatisfy({ $0.passed })
                            let pass = PaginationEngine.applyPassResult(article: art, allPassed: allPassed, nowMs: now)
                            updated.status = pass.status
                            updated.lastPassedAt = pass.lastPassedAt
                            updated.reviewStage = pass.reviewStage
                            store.upsertArticle(updated)
                            alertMsg = passedThis
                                ? (d.homophone > 0 ? "该句验证通过 (\(d.accuracy)% · 含\(d.homophone)处同音放行)" : "该句验证通过 (\(d.accuracy)%)")
                                : "未通过 (\(d.accuracy)% < \(settings.passThreshold)%)：\(errSummary)\n可回听刚才录音核对，若是识别偏差也可点击手动销项。"
                            showAlert = true
                        }
                        return
                    }

                    let block = pages[min(max(0, readingPage - 1), max(0, pages.count - 1))]
                    let diff = ReadingDiffEngine.computeDiff(expectedText: block.text, actualText: recognized, homophoneTolerance: settings.homophoneTolerance)
                    let toks = ReadingDiffEngine.countTokens(recognized)
                    let wpm = durationSec > 0 ? (toks * 60) / durationSec : toks
                    let sess = ReadingSession(
                        id: "sess_\(now)", articleId: art.id, createdAt: now, createdAtLabel: LocalStore.formatTime(now),
                        mode: maskMode == 0 ? "分段朗读" : "背诵遮盖", pageIndex: block.pageIndex, audioPath: wavURL.path,
                        durationSec: durationSec, wpm: wpm, recognizedText: recognized,
                        accuracy: diff.accuracy, errorCount: diff.miss + diff.sub + diff.extra,
                        sentenceStartIndex: block.sentenceStartIndex, sentenceCount: block.sentences.count
                    )
                    let newErrs = ReadingDiffEngine.detectErrorSentences(expectedText: block.text, actualText: recognized, pageIndex: block.pageIndex, sentenceOffset: block.sentenceStartIndex, homophoneTolerance: settings.homophoneTolerance)
                    var updated = art
                    updated.sessions.append(sess)
                    updated.pendingErrors = art.pendingErrors.filter { $0.pageIndex != block.pageIndex && !$0.resolved } + newErrs
                    updated.updatedAt = now
                    let segs = PaginationEngine.computeSegmentProgressList(pageCount: pages.count, sessions: updated.sessions, pendingErrors: updated.pendingErrors, passThreshold: settings.passThreshold)
                    let allPassed = !segs.isEmpty && segs.allSatisfy({ $0.passed })
                    let pass = PaginationEngine.applyPassResult(article: art, allPassed: allPassed, nowMs: now)
                    updated.status = pass.status
                    updated.lastPassedAt = pass.lastPassedAt
                    updated.reviewStage = pass.reviewStage
                    store.upsertArticle(updated)
                    editableTranscript = recognized
                    subTab = 1
                }
            } catch {
                await MainActor.run {
                    isBusy = false
                    pendingRetry = PendingTranscribe(
                        url: wavURL, durationSec: durationSec, sentenceIdx: targetSentenceIdx,
                        message: "转写失败：\(error.localizedDescription)\n刚才的录音已保留，可以直接重试转写，无需重新朗读。"
                    )
                }
            }
        }
    }

    private func runAiFeedback(art: ArticleItem, block: ArticlePageBlock, session: ReadingSession) {
        isAiLoading = true
        let settings = store.snapshot.settings
        let tp = aiClient.resolveProfile(settings: settings, routeKey: settings.routeText)
        Task {
            do {
                let reply = try await aiClient.analyzeReadingErrors(profile: tp, expectedText: block.text, recognizedText: session.recognizedText, accuracy: session.accuracy)
                await MainActor.run {
                    isAiLoading = false
                    var updated = art
                    if !updated.sessions.isEmpty {
                        updated.sessions[updated.sessions.count - 1].aiFeedback = "[\(tp.name) · \(tp.textModel)]\n\(reply)"
                        store.upsertArticle(updated)
                    }
                }
            } catch {
                await MainActor.run {
                    isAiLoading = false
                    alertMsg = "AI 点评失败：\(error.localizedDescription)"; showAlert = true
                }
            }
        }
    }

    private func toggleReplay(_ path: String) {
        if playingPath == path {
            player.stop(); playingPath = ""
        } else {
            playingPath = path
            player.play(path: path) { playingPath = "" }
        }
    }

    private func miniStat(_ v: String, _ k: String, _ c: Color) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.system(size: 15, weight: .bold)).foregroundColor(c)
            Text(k).font(.system(size: 10)).foregroundColor(Arco.textMuted)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Arco.fillSubtle)
        .cornerRadius(8)
    }

    private func buildDiffAttributed(_ diff: ReadingDiffResult) -> AttributedString {
        var result = AttributedString()
        for op in diff.ops {
            let sp = op.isEn ? " " : ""
            var seg: AttributedString
            switch op.type {
            case .ok:
                seg = AttributedString(op.expected + sp)
                seg.foregroundColor = Color(red: 0, green: 122/255, blue: 28/255)
            case .homophone:
                seg = AttributedString("\(op.expected)(≈\(op.actual))" + sp)
                seg.foregroundColor = Arco.primary
                seg.backgroundColor = Arco.primaryLight
            case .miss:
                seg = AttributedString(op.expected + sp)
                seg.foregroundColor = Arco.danger
                seg.backgroundColor = Arco.dangerLight
                seg.strikethroughStyle = .single
            case .sub:
                seg = AttributedString("\(op.expected)→\(op.actual)" + sp)
                seg.foregroundColor = Arco.warning
                seg.backgroundColor = Arco.warningLight
            case .extra:
                seg = AttributedString("+\(op.actual)" + sp)
                seg.foregroundColor = Arco.cyan
                seg.backgroundColor = Arco.cyanLight
            }
            result.append(seg)
        }
        return result
    }

    private func formatSec(_ s: Int) -> String {
        String(format: "%02d:%02d", s / 60, s % 60)
    }
}

/// 转写失败后保留的录音，等待用户重试或放弃
private struct PendingTranscribe {
    let url: URL
    let durationSec: Int
    let sentenceIdx: Int
    let message: String
}

/// 录音超过该秒数时提示及时停止（DeepSeek ASR 单段上限 120 秒，110 秒起按停顿自动分段上传）
private let longRecordHintSec = 100

/// 编辑已保存的文章：修改标题、逐段改文字、调序、删除或新增段落。
/// OCR 识别错的字如果只能重新录文，就会被当成标准答案反复判错，所以保存后必须能改。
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
                        .font(.system(size: 11))
                        .foregroundColor(Arco.textMuted)
                    TextField("文章标题", text: $title)
                        .textFieldStyle(.roundedBorder)
                    ForEach(segments.indices, id: \.self) { idx in
                        // 删除/调序后索引会变化，越界时跳过渲染，避免崩溃
                        if segments.indices.contains(idx) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text("第 \(idx + 1) 段 · \(segments[idx].count) 字")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(Arco.textSecondary)
                                    Spacer()
                                    Button(action: { move(idx, -1) }) { Image(systemName: "chevron.up") }
                                        .disabled(idx == 0)
                                    Button(action: { move(idx, 1) }) { Image(systemName: "chevron.down") }
                                        .disabled(idx == segments.count - 1)
                                    Button(role: .destructive, action: { remove(idx) }) { Image(systemName: "trash") }
                                        .disabled(segments.count == 1)
                                }
                                TextEditor(text: Binding(
                                    get: { segments.indices.contains(idx) ? segments[idx] : "" },
                                    set: { newValue in
                                        if segments.indices.contains(idx) { segments[idx] = newValue }
                                    }
                                ))
                                .font(.system(size: 14))
                                .frame(minHeight: 96)
                                .padding(6)
                                .background(Arco.fillSubtle)
                                .cornerRadius(6)
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Arco.borderStrong, lineWidth: 1))
                            }
                        }
                    }
                    Button(action: { segments.append("") }) {
                        Label("+ 在末尾新增一段", systemImage: "plus")
                            .font(.system(size: 12))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(Arco.fillSubtle)
                            .cornerRadius(6)
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Arco.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    Button(action: save) {
                        Text("保存修改")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Arco.primary)
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
            }
            .background(Arco.pageBg)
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
