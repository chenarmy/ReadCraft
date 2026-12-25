import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

// MARK: - 作业检查

struct HomeworkHomeView: View {
    @EnvironmentObject var store: LocalStore
    let aiClient: AiClient

    @State private var channel: String = "vision"
    @State private var selectedSubject: String = "自动识别"
    @State private var isGrading: Bool = false
    @State private var currentPage: Int = 1
    @State private var showCamera: Bool = false
    @State private var pickedPhotoItem: PhotosPickerItem? = nil
    /// 相机拍完还没弹出的照片：等相机弹层完全收起后再交给框选页，避免两个弹层抢着弹出（框选页会空白或被一起收掉）
    @State private var pendingCameraImage: UIImage? = nil
    @State private var cropImage: UIImage? = nil
    @State private var showCropper: Bool = false
    @State private var alertMsg: String = ""
    @State private var showAlert: Bool = false
    @State private var deleteTarget: HomeworkRecord? = nil

    private static let subjects = ["自动识别", "数学", "英语", "语文", "物理", "化学"]

    var body: some View {
        let settings = store.snapshot.settings
        let paged = PaginationEngine.paginateList(store.snapshot.homeworks, page: currentPage, pageSize: settings.listPageSize, cumulative: true)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ArcoCard {
                        Text("批改方式")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Arco.textPrimary)
                        Picker("批改方式", selection: $channel) {
                            Text("看图批改（推荐）").tag("vision")
                            Text("先认字再批改").tag("ocr_reason")
                        }
                        .pickerStyle(.segmented)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Self.subjects, id: \.self) { sub in
                                    RcChip(text: sub, selected: selectedSubject == sub) { selectedSubject = sub }
                                }
                            }
                        }

                        HStack(spacing: 10) {
                            Button(action: { showCamera = true }) {
                                Label("拍照批改", systemImage: "camera")
                            }
                            .buttonStyle(RcPrimaryButtonStyle())
                            .disabled(isGrading)

                            PhotosPicker(selection: $pickedPhotoItem, matching: .images) {
                                Label("相册选图", systemImage: "photo")
                            }
                            .buttonStyle(RcSecondaryButtonStyle())
                            .disabled(isGrading)
                        }

                        if isGrading {
                            HStack(spacing: 8) {
                                ProgressView().scaleEffect(0.8)
                                Text("正在批改，请稍候…")
                                    .font(.system(size: 14))
                                    .foregroundColor(Arco.primary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }

                    Text("批改记录（\(store.snapshot.homeworks.count)）")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Arco.textSecondary)
                        .padding(.horizontal, 4)

                    if paged.list.isEmpty {
                        ArcoCard {
                            Text("还没有批改记录")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(Arco.textSecondary)
                                .frame(maxWidth: .infinity)
                            Text("点上面的「拍照批改」，解析和错题会自动留在这台设备上")
                                .font(.system(size: 13))
                                .lineSpacing(4)
                                .foregroundColor(Arco.textMuted)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                        }
                    } else {
                        ForEach(paged.list) { hw in
                            HomeworkRow(hw: hw) { deleteTarget = hw }
                        }
                    }

                    if paged.total > 0 {
                        LoadMoreFooter(shownCount: paged.list.count, total: paged.total, hasMore: paged.hasMore) {
                            currentPage += 1
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .background(Arco.pageBg.ignoresSafeArea())
            .navigationTitle("作业检查")
            .navigationBarTitleDisplayMode(.large)
            .onChange(of: pickedPhotoItem) { newItem in
                guard let newItem = newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        await MainActor.run {
                            cropImage = img
                            showCropper = true
                            pickedPhotoItem = nil
                        }
                    }
                }
            }
            .sheet(isPresented: $showCamera, onDismiss: {
                // 相机弹层完全收起后再显示框选页：同一次更新里又关 sheet 又开 fullScreenCover，框选页会空白或被一起收掉
                guard let img = pendingCameraImage else { return }
                pendingCameraImage = nil
                DispatchQueue.main.async {
                    cropImage = img
                    showCropper = true
                }
            }) {
                CameraPickerView(sourceType: .camera) { img in
                    pendingCameraImage = img
                }
            }
            .fullScreenCover(isPresented: $showCropper) {
                if let img = cropImage {
                    ImageCropperSheet(
                        image: img,
                        onCancel: { showCropper = false },
                        onConfirm: { cropped in
                            showCropper = false
                            if let url = store.saveImageToDisk(cropped, prefix: "hw") {
                                runGrade(url: url)
                            }
                        }
                    )
                }
            }
            .alert("提示", isPresented: $showAlert) {
                Button("好的", role: .cancel) {}
            } message: {
                Text(alertMsg)
            }
            .alert("删除批改记录", isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )) {
                Button("取消", role: .cancel) { deleteTarget = nil }
                Button("删除", role: .destructive) {
                    if let target = deleteTarget {
                        store.deleteHomework(target.id)
                    }
                    deleteTarget = nil
                }
            } message: {
                Text("确定删除「\(deleteTarget?.title ?? "")」吗？这份作业放进复习本的错题也会一起移除，找不回来。")
            }
        }
    }

    private func runGrade(url: URL) {
        isGrading = true
        let settings = store.snapshot.settings
        Task {
            do {
                let res = try await aiClient.gradeHomework(settings: settings, imageURL: url, channel: channel, subjectHint: selectedSubject)
                await MainActor.run {
                    isGrading = false
                    let now = Int64(Date().timeIntervalSince1970 * 1000)
                    let rec = HomeworkRecord(
                        id: "hw_\(now)", subject: res.subject, title: res.title, imagePath: url.path,
                        ocrText: res.ocrText, summary: res.summary, modelUsed: res.modelUsed,
                        createdAt: now, createdAtLabel: LocalStore.formatTime(now), items: res.items
                    )
                    store.upsertHomework(rec)
                    currentPage = 1
                }
            } catch {
                await MainActor.run {
                    isGrading = false
                    alertMsg = "批改失败：\(error.localizedDescription)"
                    showAlert = true
                }
            }
        }
    }
}

/// 一条批改记录
private struct HomeworkRow: View {
    let hw: HomeworkRecord
    let onDelete: () -> Void

    var body: some View {
        let rescued = HomeworkJsonParser.rescueRecordIfNeeded(hw)
        let okCnt = rescued.items.filter { $0.status == "CORRECT" }.count
        let allOk = okCnt == rescued.items.count
        return ArcoCard {
            NavigationLink(destination: HomeworkDetailView(homeworkId: hw.id)) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(rescued.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Arco.textPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        ArcoTag(
                            text: "\(okCnt)/\(rescued.items.count) 正确",
                            bg: allOk ? Arco.successLight : Arco.dangerLight,
                            fg: allOk ? Arco.success : Arco.danger
                        )
                    }
                    Text(rescued.summary)
                        .font(.system(size: 13))
                        .lineSpacing(4)
                        .foregroundColor(Arco.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                Text(hw.createdAtLabel)
                    .font(.system(size: 13))
                    .foregroundColor(Arco.textMuted)
                Spacer()
                RcTextButton(title: "删除", color: Arco.danger, action: onDelete)
                NavigationLink(destination: HomeworkDetailView(homeworkId: hw.id)) {
                    HStack(spacing: 4) {
                        Text("查看解析")
                        Image(systemName: "chevron.right")
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Arco.primary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: Arco.minTapSize)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct HomeworkDetailView: View {
    @EnvironmentObject var store: LocalStore
    @Environment(\.dismiss) private var dismiss
    let homeworkId: String
    @State private var currentPage: Int = 1
    @State private var showDeleteConfirm: Bool = false

    private var record: HomeworkRecord? {
        store.snapshot.homeworks.first { $0.id == homeworkId }
    }

    var body: some View {
        Group {
            if let hw = record {
                let displayHw = HomeworkJsonParser.rescueRecordIfNeeded(hw)
                let paged = PaginationEngine.paginateList(displayHw.items, page: currentPage, pageSize: 6, cumulative: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ArcoCard {
                            if !displayHw.imagePath.isEmpty, let uiImg = UIImage(contentsOfFile: displayHw.imagePath) {
                                Image(uiImage: uiImg)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 220)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    // 图片与下方文字留 12 以上
                                    .padding(.bottom, 4)
                            }
                            Text(displayHw.summary)
                                .font(.system(size: 14))
                                .lineSpacing(4)
                                .foregroundColor(Arco.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        ForEach(Array(paged.list.enumerated()), id: \.element.id) { idx, item in
                            HomeworkItemCard(item: item) {
                                var updated = displayHw
                                if idx < updated.items.count {
                                    updated.items[idx].inMistakeBook.toggle()
                                    store.upsertHomework(updated)
                                }
                            }
                        }

                        if paged.total > 0 {
                            LoadMoreFooter(shownCount: paged.list.count, total: paged.total, hasMore: paged.hasMore) {
                                currentPage += 1
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                .background(Arco.pageBg.ignoresSafeArea())
                .navigationTitle(displayHw.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(action: { showDeleteConfirm = true }) {
                            Image(systemName: "trash")
                                .foregroundColor(Arco.danger)
                                .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .alert("删除批改记录", isPresented: $showDeleteConfirm) {
                    Button("取消", role: .cancel) {}
                    Button("删除", role: .destructive) {
                        store.deleteHomework(hw.id)
                        dismiss()
                    }
                } message: {
                    Text("确定删除「\(displayHw.title)」吗？删掉就找不回来了。")
                }
            } else {
                Text("这条记录已经不在了")
                    .font(.system(size: 15))
                    .foregroundColor(Arco.textSecondary)
            }
        }
    }
}

/// 一道题的批改结果
private struct HomeworkItemCard: View {
    let item: HomeworkQuestionItem
    let onToggleMistakeBook: () -> Void

    private var color: Color {
        item.status == "CORRECT" ? Arco.success : (item.status == "PARTIAL" ? Arco.warning : Arco.danger)
    }

    private var tagBg: Color {
        item.status == "CORRECT" ? Arco.successLight : (item.status == "PARTIAL" ? Arco.warningLight : Arco.dangerLight)
    }

    var body: some View {
        ArcoCard(borderColor: item.status == "CORRECT" ? nil : color) {
            HStack(spacing: 8) {
                Text(item.no)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Arco.textPrimary)
                    .lineLimit(1)
                Spacer()
                ArcoTag(
                    text: item.status == "CORRECT" ? "正确" : (item.status == "PARTIAL" ? "步骤不完整" : "错误"),
                    bg: tagBg,
                    fg: color
                )
            }
            Text(item.question)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(Arco.textPrimary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            Text("你的作答：\(item.userAnswer)")
                .font(.system(size: 14))
                .lineSpacing(4)
                .foregroundColor(item.status == "CORRECT" ? Arco.success : Arco.danger)
                .fixedSize(horizontal: false, vertical: true)
            Text("参考答案：\(item.correctAnswer)")
                .font(.system(size: 14, weight: .semibold))
                .lineSpacing(4)
                .foregroundColor(Arco.success)
                .fixedSize(horizontal: false, vertical: true)
            Text("解析：\(HomeworkJsonParser.sanitizeExplanationForDisplay(item.explanation))")
                .font(.system(size: 14))
                .lineSpacing(5)
                .foregroundColor(Arco.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Arco.fillSubtle))
            HStack(spacing: 10) {
                ArcoTag(text: item.knowledge, bg: Arco.primaryLight, fg: Arco.primary)
                Spacer()
                if item.status != "CORRECT" {
                    RcTextButton(title: item.inMistakeBook ? "已在复习本" : "加入复习本") {
                        onToggleMistakeBook()
                    }
                }
            }
        }
    }
}

// MARK: - 复习本

struct ReviewBookView: View {
    @EnvironmentObject var store: LocalStore
    let aiClient: AiClient

    @State private var activeTab: Int = 0
    @State private var readingPage: Int = 1
    @State private var mistakePage: Int = 1
    @State private var subjectFilter: String = "全部"

    var body: some View {
        let readingGroups = store.snapshot.articles.filter { !$0.archived && $0.pendingErrors.contains { !$0.resolved } }
        let allMistakes: [MistakeEntry] = store.snapshot.homeworks.flatMap { hw in
            hw.items.enumerated().compactMap { idx, it in
                it.inMistakeBook ? MistakeEntry(homeworkId: hw.id, subject: hw.subject, homeworkTitle: hw.title, itemIndex: idx, item: it) : nil
            }
        }
        let subjects = ["全部"] + Array(Set(allMistakes.map { $0.subject })).sorted()
        let filteredMistakes = allMistakes.filter { subjectFilter == "全部" || $0.subject == subjectFilter }

        let pagedGroups = PaginationEngine.paginateList(readingGroups, page: readingPage, pageSize: store.snapshot.settings.listPageSize, cumulative: true)
        let pagedMistakes = PaginationEngine.paginateList(filteredMistakes, page: mistakePage, pageSize: store.snapshot.settings.listPageSize, cumulative: true)

        return NavigationStack {
            VStack(spacing: 0) {
                Picker("分类", selection: $activeTab) {
                    Text("还要练的句子 \(readingGroups.count)").tag(0)
                    Text("错题 \(allMistakes.count)").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if activeTab == 0 {
                            if pagedGroups.list.isEmpty {
                                ArcoCard {
                                    Label("没有要练的句子了", systemImage: "checkmark.circle.fill")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(Arco.success)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                }
                            }
                            ForEach(pagedGroups.list) { art in
                                ReviewSentenceGroup(article: art)
                            }
                            if pagedGroups.total > 0 {
                                LoadMoreFooter(shownCount: pagedGroups.list.count, total: pagedGroups.total, hasMore: pagedGroups.hasMore) { readingPage += 1 }
                            }
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(subjects, id: \.self) { sub in
                                        RcChip(text: sub, selected: subjectFilter == sub) {
                                            subjectFilter = sub
                                            mistakePage = 1
                                        }
                                    }
                                }
                            }
                            if pagedMistakes.list.isEmpty {
                                ArcoCard {
                                    Text("错题本是空的")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(Arco.textSecondary)
                                        .frame(maxWidth: .infinity)
                                    Text("在作业批改结果里点「加入复习本」，错题就会留在这里")
                                        .font(.system(size: 13))
                                        .lineSpacing(4)
                                        .foregroundColor(Arco.textMuted)
                                        .multilineTextAlignment(.center)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            ForEach(pagedMistakes.list) { entry in
                                MistakeCard(entry: entry)
                            }
                            if pagedMistakes.total > 0 {
                                LoadMoreFooter(shownCount: pagedMistakes.list.count, total: pagedMistakes.total, hasMore: pagedMistakes.hasMore) { mistakePage += 1 }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
            }
            .background(Arco.pageBg.ignoresSafeArea())
            .navigationTitle("复习本")
            .navigationBarTitleDisplayMode(.large)
            .navigationDestination(for: PracticeRoute.self) { route in
                ArticlePracticeView(articleId: route.articleId, aiClient: aiClient, initialPage: route.initialPage, openErrors: route.openErrors)
            }
        }
    }
}

/// 复习本里的一篇：还要练的句子 + 「去练这句」
private struct ReviewSentenceGroup: View {
    let article: ArticleItem

    private var pending: [PendingReadingError] { article.pendingErrors.filter { !$0.resolved } }

    var body: some View {
        ArcoCard {
            HStack(alignment: .top, spacing: 8) {
                Text(article.title)
                    .font(Arco.paperFont(18).weight(.semibold))
                    .foregroundColor(Arco.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ArcoTag(text: "还要练 \(pending.count) 句", bg: Arco.warningLight, fg: Arco.warningDeep)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(pending.prefix(3)) { err in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(err.text)
                            .font(Arco.paperFont(17))
                            .lineSpacing(6)
                            .foregroundColor(Arco.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("哪里没读准：\(err.summary)")
                            .font(.system(size: 13))
                            .lineSpacing(4)
                            .foregroundColor(Arco.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Arco.warningLight))
                }
            }
            NavigationLink(value: PracticeRoute(articleId: article.id, openErrors: true)) {
                HStack(spacing: 6) {
                    Image(systemName: "mic.fill")
                    Text("去练这句")
                    Image(systemName: "arrow.right")
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Arco.primary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}

/// 复习本里的一道错题
private struct MistakeCard: View {
    let entry: MistakeEntry

    var body: some View {
        let mastered = entry.item.mastered
        return ArcoCard(borderColor: mastered ? Arco.success : nil) {
            HStack(spacing: 8) {
                ArcoTag(text: "\(entry.subject) · \(entry.item.knowledge)", bg: Arco.primaryLight, fg: Arco.primary)
                Spacer()
                Button(action: { toggleMastered() }) {
                    Text(mastered ? "已掌握" : "标记已掌握")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(mastered ? Arco.success : Arco.textSecondary)
                        .padding(.horizontal, 12)
                        .frame(minHeight: Arco.minTapSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text(entry.item.question)
                .font(.system(size: 15, weight: .semibold))
                .lineSpacing(4)
                .foregroundColor(Arco.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text("你的作答：\(entry.item.userAnswer)")
                .font(.system(size: 14))
                .lineSpacing(4)
                .foregroundColor(Arco.danger)
                .fixedSize(horizontal: false, vertical: true)
            Text("正确答案：\(entry.item.correctAnswer)")
                .font(.system(size: 14, weight: .semibold))
                .lineSpacing(4)
                .foregroundColor(Arco.success)
                .fixedSize(horizontal: false, vertical: true)
            Text(HomeworkJsonParser.sanitizeExplanationForDisplay(entry.item.explanation))
                .font(.system(size: 14))
                .lineSpacing(5)
                .foregroundColor(Arco.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @EnvironmentObject private var store: LocalStore

    private func toggleMastered() {
        if var hw = store.snapshot.homeworks.first(where: { $0.id == entry.homeworkId }),
           entry.itemIndex < hw.items.count {
            hw.items[entry.itemIndex].mastered.toggle()
            store.upsertHomework(hw)
        }
    }
}

// MARK: - 家长中心

/// 家长中心（原「模型设置」）：识别服务、朗读语音、阅读设置、备份与更新。
/// 从「今日」右上角的齿轮或首次引导进入，关掉时自动保存。
struct ParentCenterView: View {
    @EnvironmentObject var store: LocalStore
    @Environment(\.dismiss) private var dismiss
    let aiClient: AiClient
    let appUpdater: AppUpdater

    @State private var settings: AppSettings = AppSettings()
    @State private var testingProvider: String = ""
    @State private var isCheckingUpdate: Bool = false
    @State private var foundUpdate: AppUpdateInfo? = nil
    @State private var alertMsg: String = ""
    @State private var showAlert: Bool = false
    @State private var showImportPicker: Bool = false
    @State private var showZhipu: Bool = false
    @State private var showServiceAdvanced: Bool = false
    @State private var ttsPreviewPlayer = TtsPronunciationPlayer()
    @State private var ttsPreviewActive: Bool = false
    @State private var ttsPreviewLoading: Bool = false

    private var previewPlaying: Bool { ttsPreviewActive || ttsPreviewLoading }

    var body: some View {
        NavigationStack {
            List {
                serviceSection
                zhipuSection
                routingSection
                voiceSection
                readingSection
                backupSection
                updateSection
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Arco.pageBg.ignoresSafeArea())
            .navigationTitle("家长中心")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear { settings = store.snapshot.settings }
            .onDisappear {
                ttsPreviewPlayer.stop()
                // 改动在离开时自动保存，不必再找保存按钮
                store.saveSettings(settings)
            }
            .sheet(isPresented: $showImportPicker) {
                DocumentPickerView(types: [.json, .plainText]) { url in
                    if let raw = try? String(contentsOf: url, encoding: .utf8), store.importBackupJson(raw) {
                        settings = store.snapshot.settings
                        alertMsg = "数据恢复成功"
                        showAlert = true
                    } else {
                        alertMsg = "这个文件不是读伴的备份"
                        showAlert = true
                    }
                }
            }
            .alert("提示", isPresented: $showAlert) {
                Button("好的", role: .cancel) {}
            } message: {
                Text(alertMsg)
            }
            .alert("发现新版本 \(foundUpdate?.tag ?? "")", isPresented: Binding(
                get: { foundUpdate != nil },
                set: { if !$0 { foundUpdate = nil } }
            )) {
                Button("下载 IPA / 发布页") {
                    if let info = foundUpdate {
                        let target = VersionUtils.applyProxyPrefix(info.ipaUrl, proxyPrefix: settings.updateProxyUrl)
                        if let url = URL(string: target) { UIApplication.shared.open(url) }
                    }
                    foundUpdate = nil
                }
                Button("TrollStore 安装") {
                    if let info = foundUpdate {
                        let target = VersionUtils.applyProxyPrefix(info.ipaUrl, proxyPrefix: settings.updateProxyUrl)
                        if let tsUrl = VersionUtils.trollStoreInstallURL(ipaUrl: target) {
                            UIApplication.shared.open(tsUrl)
                        }
                    }
                    foundUpdate = nil
                }
                Button("稍后", role: .cancel) { foundUpdate = nil }
            } message: {
                Text("当前 v\(AppUpdater.currentVersion()) → 最新 v\(foundUpdate?.version ?? "")\n\(String((foundUpdate?.releaseNotes ?? "").prefix(260)))")
            }
        }
    }

    // MARK: 各分区

    private var serviceSection: some View {
        Section {
            Text("用来听录音、认照片里的字。需要一个 DeepSeek API Key。")
                .font(.system(size: 13))
                .lineSpacing(4)
                .foregroundColor(Arco.textSecondary)
            // 家长第一眼只需要填 API Key；服务地址和模型名一般不用改，收进「高级设置」
            SecureField("API Key（只存在这台设备上）", text: $settings.deepseek.apiKey)
            DisclosureGroup("高级设置", isExpanded: $showServiceAdvanced) {
                TextField("服务地址（一般不用改）", text: $settings.deepseek.baseUrl)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("看图用的模型", text: $settings.deepseek.visionModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("点评用的模型", text: $settings.deepseek.textModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Button(action: { test("deepseek") }) {
                Label(testingProvider == "deepseek" ? "测试中…" : "测试", systemImage: "bolt")
            }
            .disabled(testingProvider == "deepseek")
        } header: {
            Text("识别服务")
        }
    }

    private var zhipuSection: some View {
        Section {
            DisclosureGroup("备用服务（智谱）", isExpanded: $showZhipu) {
                Text("DeepSeek 不方便时可以用它。")
                    .font(.system(size: 13))
                    .foregroundColor(Arco.textMuted)
                TextField("服务地址（一般不用改）", text: $settings.zhipu.baseUrl)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Picker("通道", selection: Binding(
                    get: { settings.zhipu.baseUrl.contains("/coding/") ? "coding" : "standard" },
                    set: { settings.zhipu.baseUrl = $0 == "coding" ? "https://open.bigmodel.cn/api/coding/paas/v4" : "https://open.bigmodel.cn/api/paas/v4" }
                )) {
                    Text("默认通道").tag("coding")
                    Text("标准通道").tag("standard")
                }
                .pickerStyle(.segmented)
                SecureField("智谱 API Key", text: $settings.zhipu.apiKey)
                TextField("点评用的模型", text: $settings.zhipu.textModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("看图用的模型", text: $settings.zhipu.visionModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(action: { test("zhipu") }) {
                    Label(testingProvider == "zhipu" ? "测试中…" : "测试", systemImage: "bolt")
                }
                .disabled(testingProvider == "zhipu")
            }
        }
    }

    private var routingSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("拍照批改、看图认字时用哪个")
                    .font(.system(size: 13))
                    .foregroundColor(Arco.textSecondary)
                Picker("拍照批改、看图认字时用哪个", selection: $settings.routeVision) {
                    Text("DeepSeek（\(settings.deepseek.visionModel)）").tag("deepseek")
                    Text("智谱（\(settings.zhipu.visionModel)）").tag("zhipu")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("朗读点评、作业批改时用哪个")
                    .font(.system(size: 13))
                    .foregroundColor(Arco.textSecondary)
                Picker("朗读点评、作业批改时用哪个", selection: $settings.routeText) {
                    Text("DeepSeek（\(settings.deepseek.textModel)）").tag("deepseek")
                    Text("智谱（\(settings.zhipu.textModel)）").tag("zhipu")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
        } header: {
            Text("哪些功能用哪个服务")
        }
    }

    private var voiceSection: some View {
        Section {
            Picker("示范读音", selection: $settings.ttsMode) {
                Text("真人一样的声音").tag("deepseek")
                Text("系统自带的声音").tag("system")
            }
            .pickerStyle(.segmented)
            if settings.ttsMode != "system" {
                Picker("声音", selection: $settings.ttsVoice) {
                    Text("海星女声").tag("stella")
                    Text("暗潮男声").tag("tide")
                }
                .pickerStyle(.segmented)
            }
            Text("读示范时用真人一样的声音，还可以放慢速度，古文里的多音字会读准。没有联网或没填 Key 时，自动改用系统自带的声音。")
                .font(.system(size: 13))
                .lineSpacing(4)
                .foregroundColor(Arco.textMuted)
            Button(action: togglePreview) {
                HStack(spacing: 6) {
                    if ttsPreviewLoading {
                        ProgressView().scaleEffect(0.8)
                    } else {
                        Image(systemName: ttsPreviewActive ? "stop.fill" : "speaker.wave.2.fill")
                    }
                    Text(ttsPreviewLoading ? "正在准备示范音…" : (ttsPreviewActive ? "停止试听" : "试听《岳阳楼记》"))
                        .lineLimit(1)
                }
                .font(.system(size: 15, weight: .semibold))
            }
        } header: {
            Text("朗读语音")
        } footer: {
            Text("朗读页的「听示范」用的是这里的读音。")
        }
    }

    private var readingSection: some View {
        Section {
            Stepper("合格线 \(settings.passThreshold)%", value: $settings.passThreshold, in: 80...100, step: 5)
            Stepper("每段句数 \(settings.sentencesPerPage)", value: $settings.sentencesPerPage, in: 2...15)
            Stepper("正文字号 \(settings.readingFontSize)", value: $settings.readingFontSize, in: 16...32, step: 2)
            Stepper("列表每页显示 \(settings.listPageSize) 条", value: $settings.listPageSize, in: 5...30, step: 5)
            Toggle(isOn: $settings.homophoneTolerance) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("读音相近的字算读对")
                    Text("比如把「汤」听成「商」，算读对。古文里读音特殊的字很适合打开。")
                        .font(.system(size: 13))
                        .foregroundColor(Arco.textMuted)
                }
            }
            .tint(Arco.primary)
            Button(action: {
                store.saveSettings(settings)
                alertMsg = "设置已保存到这台设备"
                showAlert = true
            }) {
                Label("保存设置", systemImage: "checkmark")
            }
        } header: {
            Text("阅读设置")
        }
    }

    private var backupSection: some View {
        Section {
            Text("这台设备上保存了 \(store.snapshot.articles.count) 篇文章、\(store.snapshot.homeworks.count) 份作业。备份里包含文章、朗读记录、我的文库和这些设置。")
                .font(.system(size: 13))
                .lineSpacing(4)
                .foregroundColor(Arco.textMuted)
            Button(action: {
                UIPasteboard.general.string = store.exportBackupJson()
                alertMsg = "备份已复制，可以粘贴保存到别的地方"
                showAlert = true
            }) {
                Label("复制备份", systemImage: "doc.on.doc")
            }
            Button(action: { showImportPicker = true }) {
                Label("从文件导入备份", systemImage: "square.and.arrow.down")
            }
        } header: {
            Text("备份与恢复")
        } footer: {
            Text("导入会覆盖这台设备上现在的数据，请先做好备份。")
        }
    }

    private var updateSection: some View {
        Section {
            HStack(spacing: 12) {
                Text("当前版本")
                Spacer()
                Text("v\(AppUpdater.currentVersion())")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Arco.primary)
            }
            TextField("下载加速地址（一般不用填，如 https://ghfast.top/）", text: $settings.updateProxyUrl)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .font(.system(size: 14))
            Button(action: checkUpdate) {
                Label(isCheckingUpdate ? "检查中…" : "检查新版本", systemImage: "arrow.down.circle")
            }
            .disabled(isCheckingUpdate)
            Button(action: {
                if let url = URL(string: VersionUtils.releasesPageUrl) {
                    UIApplication.shared.open(url)
                }
            }) {
                Label("打开发布页", systemImage: "safari")
            }
            Button(action: {
                UIPasteboard.general.string = VersionUtils.applyProxyPrefix(VersionUtils.altStoreSourceUrl, proxyPrefix: settings.updateProxyUrl)
                alertMsg = "订阅源地址已复制，在 AltStore 或 SideStore 里添加后就能一键更新"
                showAlert = true
            }) {
                Label("复制 AltStore / SideStore 订阅源", systemImage: "link")
            }
        } header: {
            Text("版本与更新")
        } footer: {
            Text("更新来自 GitHub Releases，不需要自建服务器。")
        }
    }

    // MARK: 操作

    private func test(_ provider: String) {
        store.saveSettings(settings)
        let profile = provider == "zhipu" ? settings.zhipu : settings.deepseek
        testingProvider = provider
        Task {
            do {
                let ms = try await aiClient.testConnection(profile: profile)
                await MainActor.run {
                    testingProvider = ""
                    alertMsg = (provider == "zhipu" ? "备用服务" : "识别服务") + "连接成功（\(ms) 毫秒）"
                    showAlert = true
                }
            } catch {
                await MainActor.run {
                    testingProvider = ""
                    alertMsg = "连接失败：\(error.localizedDescription)"
                    showAlert = true
                }
            }
        }
    }

    private func togglePreview() {
        if previewPlaying {
            ttsPreviewPlayer.stop()
            ttsPreviewActive = false
            ttsPreviewLoading = false
            return
        }
        store.saveSettings(settings)
        ttsPreviewPlayer.speak(
            key: "ios_settings_preview",
            text: "予观夫巴陵胜状，在洞庭一湖。衔远山，吞长江，浩浩汤汤，横无际涯，朝晖夕阴，气象万千。",
            lang: "ZH",
            aiClient: aiClient,
            settings: settings,
            slow: false,
            loop: false,
            onState: { activeKey, loading in
                // 播放器停止时回调的是空 key：这时两个状态都要清掉
                ttsPreviewActive = !activeKey.isEmpty && !loading
                ttsPreviewLoading = loading
            },
            onNotice: { msg in
                alertMsg = msg
                showAlert = true
            }
        )
    }

    private func checkUpdate() {
        store.saveSettings(settings)
        isCheckingUpdate = true
        let proxy = settings.updateProxyUrl
        Task {
            do {
                let info = try await appUpdater.checkForUpdate(proxyPrefix: proxy)
                await MainActor.run {
                    isCheckingUpdate = false
                    if info.hasUpdate {
                        foundUpdate = info
                    } else {
                        alertMsg = "现在已经是最新版本（v\(AppUpdater.currentVersion())）"
                        showAlert = true
                    }
                }
            } catch {
                await MainActor.run {
                    isCheckingUpdate = false
                    alertMsg = "检查更新失败：\(error.localizedDescription)"
                    showAlert = true
                }
            }
        }
    }
}
