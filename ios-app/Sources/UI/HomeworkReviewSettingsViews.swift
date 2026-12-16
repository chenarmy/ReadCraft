import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct HomeworkHomeView: View {
    @EnvironmentObject var store: LocalStore
    let aiClient: AiClient

    @State private var channel: String = "vision"
    @State private var selectedSubject: String = "自动识别"
    @State private var isGrading: Bool = false
    @State private var currentPage: Int = 1
    @State private var showCamera: Bool = false
    @State private var pickedPhotoItem: PhotosPickerItem? = nil
    @State private var cropImage: UIImage? = nil
    @State private var showCropper: Bool = false
    @State private var alertMsg: String = ""
    @State private var showAlert: Bool = false
    @State private var deleteTarget: HomeworkRecord? = nil

    var body: some View {
        let settings = store.snapshot.settings
        let paged = PaginationEngine.paginateList(store.snapshot.homeworks, page: currentPage, pageSize: settings.listPageSize, cumulative: true)

        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    ArcoCard {
                        Text("批改引擎通道").font(.system(size: 13, weight: .semibold))
                        Picker("通道", selection: $channel) {
                            Text("视觉直批").tag("vision")
                            Text("DeepSeek OCR + 推理").tag("ocr_reason")
                        }
                        .pickerStyle(.segmented)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(["自动识别", "数学", "英语", "语文", "物理", "化学"], id: \.self) { sub in
                                    let sel = selectedSubject == sub
                                    Button(action: { selectedSubject = sub }) {
                                        Text(sub)
                                            .font(.system(size: 12, weight: sel ? .semibold : .regular))
                                            .foregroundColor(sel ? Arco.primary : Arco.textSecondary)
                                            .padding(.horizontal, 10).padding(.vertical, 5)
                                            .background(sel ? Arco.primaryLight : Arco.fillSubtle)
                                            .cornerRadius(6)
                                    }
                                }
                            }
                        }

                        HStack(spacing: 8) {
                            Button(action: { showCamera = true }) {
                                Label("拍照批改", systemImage: "camera")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                                    .background(Arco.primary).cornerRadius(8)
                            }
                            .disabled(isGrading)

                            PhotosPicker(selection: $pickedPhotoItem, matching: .images) {
                                Label("相册选图", systemImage: "photo")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(Arco.primary)
                                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                                    .background(Arco.primaryLight).cornerRadius(8)
                            }
                            .disabled(isGrading)
                        }

                        if isGrading {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("正在智能批改作业…").font(.system(size: 12)).foregroundColor(Arco.primary)
                            }.frame(maxWidth: .infinity)
                        }
                    }

                    HStack {
                        Text("本地批改历史 (\(store.snapshot.homeworks.count))")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Arco.textSecondary)
                        Spacer()
                    }

                    if paged.list.isEmpty {
                        ArcoCard {
                            Text("暂无作业批改记录，拍照或选图即可自动解析并存本地。")
                                .font(.system(size: 12)).foregroundColor(Arco.textMuted)
                        }
                    }

                    ForEach(paged.list) { hw in
                        let rescued = HomeworkJsonParser.rescueRecordIfNeeded(hw)
                        let okCnt = rescued.items.filter { $0.status == "CORRECT" }.count
                        ArcoCard {
                            NavigationLink(destination: HomeworkDetailView(homeworkId: hw.id)) {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text(rescued.title).font(.system(size: 14, weight: .semibold)).foregroundColor(Arco.textPrimary)
                                        Spacer()
                                        ArcoTag(
                                            text: "\(okCnt)/\(rescued.items.count) 正确",
                                            bg: okCnt == rescued.items.count ? Arco.successLight : Arco.dangerLight,
                                            fg: okCnt == rescued.items.count ? Arco.success : Arco.danger
                                        )
                                    }
                                    HStack(spacing: 6) {
                                        ArcoTag(text: rescued.subject, bg: Arco.primaryLight, fg: Arco.primary)
                                        ArcoTag(text: rescued.modelUsed)
                                    }
                                    Text(rescued.summary)
                                        .font(.system(size: 12))
                                        .foregroundColor(Arco.textSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                            }
                            .buttonStyle(.plain)

                            Divider()
                            HStack(spacing: 10) {
                                Text(hw.createdAtLabel).font(.system(size: 11)).foregroundColor(Arco.textMuted)
                                Spacer()
                                Button(action: { deleteTarget = hw }) {
                                    Label("删除", systemImage: "trash")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundColor(Arco.danger)
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(Arco.dangerLight)
                                        .cornerRadius(4)
                                }
                                .buttonStyle(.plain)
                                NavigationLink(destination: HomeworkDetailView(homeworkId: hw.id)) {
                                    Text("查看解析 →").font(.system(size: 12, weight: .semibold)).foregroundColor(Arco.primary)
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
            .navigationTitle("作业检查")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: pickedPhotoItem) { newItem in
                guard let newItem = newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let img = UIImage(data: data) {
                        await MainActor.run {
                            cropImage = img; showCropper = true; pickedPhotoItem = nil
                        }
                    }
                }
            }
            .sheet(isPresented: $showCamera) {
                CameraPickerView(sourceType: .camera) { img in
                    cropImage = img; showCropper = true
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
            } message: { Text(alertMsg) }
            .alert("删除批改记录", isPresented: Binding(
                get: { deleteTarget != nil },
                set: { if !$0 { deleteTarget = nil } }
            )) {
                Button("取消", role: .cancel) { deleteTarget = nil }
                Button("确认删除", role: .destructive) {
                    if let target = deleteTarget {
                        store.deleteHomework(target.id)
                    }
                    deleteTarget = nil
                }
            } message: {
                Text("确定删除「\(deleteTarget?.title ?? "")」吗？关联的复习本错题也会一并移除，不可恢复。")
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
                    alertMsg = "批改失败：\(error.localizedDescription)"; showAlert = true
                }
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
                    VStack(spacing: 10) {
                        ArcoCard {
                            if !displayHw.imagePath.isEmpty, let uiImg = UIImage(contentsOfFile: displayHw.imagePath) {
                                Image(uiImage: uiImg)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxHeight: 190)
                                    .frame(maxWidth: .infinity)
                                    .cornerRadius(8)
                            }
                            Text(displayHw.summary).font(.system(size: 12)).foregroundColor(Arco.textSecondary)
                        }

                        ForEach(Array(paged.list.enumerated()), id: \.element.id) { idx, item in
                            let bCol: Color = item.status == "CORRECT" ? Arco.success : (item.status == "PARTIAL" ? Arco.warning : Arco.danger)
                            ArcoCard(borderColor: bCol) {
                                HStack {
                                    Text(item.no).font(.system(size: 13, weight: .bold))
                                    Spacer()
                                    ArcoTag(
                                        text: item.status == "CORRECT" ? "正确" : (item.status == "PARTIAL" ? "步骤不完整" : "错误"),
                                        bg: item.status == "CORRECT" ? Arco.successLight : (item.status == "PARTIAL" ? Arco.warningLight : Arco.dangerLight),
                                        fg: bCol
                                    )
                                }
                                Text(item.question).font(.system(size: 13, weight: .semibold))
                                Text("你的作答：\(item.userAnswer)").font(.system(size: 12)).foregroundColor(item.status == "CORRECT" ? Arco.success : Arco.danger)
                                Text("参考答案：\(item.correctAnswer)").font(.system(size: 12, weight: .semibold)).foregroundColor(Arco.success)
                                Text("解析：\(HomeworkJsonParser.sanitizeExplanationForDisplay(item.explanation))")
                                    .font(.system(size: 12))
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Arco.fillSubtle)
                                    .cornerRadius(6)
                                HStack {
                                    ArcoTag(text: item.knowledge)
                                    Spacer()
                                    if item.status != "CORRECT" {
                                        Button(action: {
                                            var updated = displayHw
                                            if idx < updated.items.count {
                                                updated.items[idx].inMistakeBook.toggle()
                                                store.upsertHomework(updated)
                                            }
                                        }) {
                                            Label(item.inMistakeBook ? "已在复习本" : "加入复习本", systemImage: item.inMistakeBook ? "star.fill" : "star")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundColor(item.inMistakeBook ? .white : Arco.primary)
                                                .padding(.horizontal, 9).padding(.vertical, 5)
                                                .background(item.inMistakeBook ? Arco.primary : Arco.primaryLight)
                                                .cornerRadius(5)
                                        }
                                    }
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
                .navigationTitle(displayHw.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button(action: { showDeleteConfirm = true }) {
                            Image(systemName: "trash")
                                .foregroundColor(Arco.danger)
                        }
                    }
                }
                .alert("删除批改记录", isPresented: $showDeleteConfirm) {
                    Button("取消", role: .cancel) {}
                    Button("确认删除", role: .destructive) {
                        store.deleteHomework(hw.id)
                        dismiss()
                    }
                } message: {
                    Text("确定删除「\(displayHw.title)」吗？操作不可恢复。")
                }
            } else {
                Text("记录不存在")
            }
        }
    }
}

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

        NavigationStack {
            VStack(spacing: 0) {
                Picker("分类", selection: $activeTab) {
                    Text("待复读错句 (\(readingGroups.count))").tag(0)
                    Text("作业错题 (\(allMistakes.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.white)
                Divider()

                ScrollView {
                    VStack(spacing: 10) {
                        if activeTab == 0 {
                            if pagedGroups.list.isEmpty {
                                ArcoCard { Text("所有朗读错句均已销项").font(.system(size: 14, weight: .semibold)).foregroundColor(Arco.success) }
                            }
                            ForEach(pagedGroups.list) { art in
                                let errs = art.pendingErrors.filter { !$0.resolved }
                                ArcoCard {
                                    HStack {
                                        Text(art.title).font(.system(size: 14, weight: .semibold))
                                        Spacer()
                                        ArcoTag(text: "待验 \(errs.count) 句", bg: Arco.warningLight, fg: Arco.warning)
                                    }
                                    ForEach(errs.prefix(3)) { err in
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(err.text).font(.system(size: 13, weight: .semibold))
                                            Text("错处：\(err.summary)").font(.system(size: 11)).foregroundColor(Arco.danger)
                                        }
                                        .padding(8)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Arco.warningLight)
                                        .cornerRadius(6)
                                    }
                                    NavigationLink(destination: ArticlePracticeView(articleId: art.id, aiClient: aiClient, initialSubTab: 2)) {
                                        Text("立即去复读验证 →")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(.white)
                                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                                            .background(Arco.primary).cornerRadius(6)
                                    }
                                }
                            }
                            if pagedGroups.total > 0 {
                                LoadMoreFooter(shownCount: pagedGroups.list.count, total: pagedGroups.total, hasMore: pagedGroups.hasMore) { readingPage += 1 }
                            }
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(subjects, id: \.self) { sub in
                                        let sel = subjectFilter == sub
                                        Button(action: { subjectFilter = sub; mistakePage = 1 }) {
                                            Text(sub)
                                                .font(.system(size: 12))
                                                .foregroundColor(sel ? Arco.primary : Arco.textSecondary)
                                                .padding(.horizontal, 10).padding(.vertical, 5)
                                                .background(sel ? Arco.primaryLight : Color.white)
                                                .cornerRadius(6)
                                        }
                                    }
                                }
                            }
                            ForEach(pagedMistakes.list) { entry in
                                ArcoCard(borderColor: entry.item.mastered ? Arco.success : Arco.danger) {
                                    HStack {
                                        ArcoTag(text: "\(entry.subject) · \(entry.item.knowledge)", bg: Arco.primaryLight, fg: Arco.primary)
                                        Spacer()
                                        Button(entry.item.mastered ? "已掌握" : "标记已掌握") {
                                            if var hw = store.snapshot.homeworks.first(where: { $0.id == entry.homeworkId }),
                                               entry.itemIndex < hw.items.count {
                                                hw.items[entry.itemIndex].mastered.toggle()
                                                store.upsertHomework(hw)
                                            }
                                        }
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(entry.item.mastered ? Arco.success : Arco.textSecondary)
                                    }
                                    Text(entry.item.question).font(.system(size: 13, weight: .semibold))
                                    Text("原错答：\(entry.item.userAnswer)").font(.system(size: 12)).foregroundColor(Arco.danger)
                                    Text("正确解：\(entry.item.correctAnswer)").font(.system(size: 12, weight: .semibold)).foregroundColor(Arco.success)
                                    Text(HomeworkJsonParser.sanitizeExplanationForDisplay(entry.item.explanation)).font(.system(size: 12)).foregroundColor(Arco.textSecondary)
                                }
                            }
                            if pagedMistakes.total > 0 {
                                LoadMoreFooter(shownCount: pagedMistakes.list.count, total: pagedMistakes.total, hasMore: pagedMistakes.hasMore) { mistakePage += 1 }
                            }
                        }
                    }
                    .padding(14)
                }
                .background(Arco.pageBg)
            }
            .navigationTitle("复习本")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: LocalStore
    let aiClient: AiClient
    let appUpdater: AppUpdater

    @State private var settings: AppSettings = AppSettings()
    @State private var testingProvider: String = ""
    @State private var isCheckingUpdate: Bool = false
    @State private var foundUpdate: AppUpdateInfo? = nil
    @State private var alertMsg: String = ""
    @State private var showAlert: Bool = false
    @State private var showImportPicker: Bool = false
    @State private var ttsPreviewPlayer = TtsPronunciationPlayer()
    @State private var ttsPreviewActive: Bool = false
    @State private var ttsPreviewLoading: Bool = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    // DeepSeek
                    ArcoCard {
                        HStack {
                            VStack(alignment: .leading) {
                                Text("DeepSeek（主力全能配置）").font(.system(size: 14, weight: .bold)).foregroundColor(Arco.primary)
                                Text("支持 /v1/tools/asr、/v1/tools/ocr、deepseek-flash").font(.system(size: 11)).foregroundColor(Arco.textMuted)
                            }
                            Spacer()
                            Button(testingProvider == "deepseek" ? "测速中" : "测速") { test("deepseek") }
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(Arco.primaryLight).cornerRadius(6)
                        }
                        TextField("Base URL", text: $settings.deepseek.baseUrl).textFieldStyle(.roundedBorder)
                        SecureField("DeepSeek API Key（仅存本机）", text: $settings.deepseek.apiKey).textFieldStyle(.roundedBorder)
                        HStack(spacing: 8) {
                            TextField("视觉模型", text: $settings.deepseek.visionModel).textFieldStyle(.roundedBorder)
                            TextField("文本模型", text: $settings.deepseek.textModel).textFieldStyle(.roundedBorder)
                        }
                    }

                    // Zhipu GLM Coding Plan
                    ArcoCard {
                        HStack {
                            VStack(alignment: .leading) {
                                Text("智谱 GLM Coding Plan").font(.system(size: 14, weight: .bold))
                                Text("支持 Coding Plan 端点与标准端点一键切换").font(.system(size: 11)).foregroundColor(Arco.textMuted)
                            }
                            Spacer()
                            Button(testingProvider == "zhipu" ? "测速中" : "测速") { test("zhipu") }
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(Arco.primaryLight).cornerRadius(6)
                        }
                        TextField("Base URL", text: $settings.zhipu.baseUrl).textFieldStyle(.roundedBorder)
                        HStack(spacing: 8) {
                            Button("Coding Plan 端点") { settings.zhipu.baseUrl = "https://open.bigmodel.cn/api/coding/paas/v4" }
                                .font(.system(size: 11)).padding(5).background(Arco.pageBg).cornerRadius(4)
                            Button("标准开放平台端点") { settings.zhipu.baseUrl = "https://open.bigmodel.cn/api/paas/v4" }
                                .font(.system(size: 11)).padding(5).background(Arco.pageBg).cornerRadius(4)
                        }
                        SecureField("智谱 API Key（仅存本机）", text: $settings.zhipu.apiKey).textFieldStyle(.roundedBorder)
                        HStack(spacing: 8) {
                            TextField("文本模型 (glm-4.7)", text: $settings.zhipu.textModel).textFieldStyle(.roundedBorder)
                            TextField("视觉模型 (glm-4.6v)", text: $settings.zhipu.visionModel).textFieldStyle(.roundedBorder)
                        }
                    }

                    // Routing & Rules
                    ArcoCard {
                        Text("分场景路由与分页参数").font(.system(size: 14, weight: .bold))
                        Picker("视觉路由", selection: $settings.routeVision) {
                            Text("DeepSeek (\(settings.deepseek.visionModel))").tag("deepseek")
                            Text("智谱 (\(settings.zhipu.visionModel))").tag("zhipu")
                        }
                        .pickerStyle(.segmented)

                        Picker("文本路由", selection: $settings.routeText) {
                            Text("DeepSeek (\(settings.deepseek.textModel))").tag("deepseek")
                            Text("智谱 (\(settings.zhipu.textModel))").tag("zhipu")
                        }
                        .pickerStyle(.segmented)

                        Stepper("复读验证合格线：\(settings.passThreshold)%", value: $settings.passThreshold, in: 80...100, step: 5)
                            .font(.system(size: 13))
                        Stepper("长文分段（每段句数）：\(settings.sentencesPerPage) 句", value: $settings.sentencesPerPage, in: 2...15)
                            .font(.system(size: 13))
                        Stepper("列表每页加载：\(settings.listPageSize) 条", value: $settings.listPageSize, in: 5...30, step: 5)
                            .font(.system(size: 13))
                        Toggle(isOn: $settings.homophoneTolerance) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("中文同音字 ASR 容错（推荐）").font(.system(size: 13, weight: .medium))
                                Text("如「雹→暴」「汤→商」等同音转写偏差自动放行").font(.system(size: 11)).foregroundColor(Arco.textMuted)
                            }
                        }
                        .tint(Arco.primary)

                        Button(action: {
                            store.saveSettings(settings)
                            alertMsg = "全部配置已保存到本机"; showAlert = true
                        }) {
                            Text("保存全部模型与分页配置")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity).padding(.vertical, 11)
                                .background(Arco.primary).cornerRadius(8)
                        }
                    }

                    // TTS Voice Settings
                    ArcoCard {
                        Text("朗读语音设置（TTS）").font(.system(size: 14, weight: .bold))
                        Text("优先使用 DeepSeek 真人神经语音（本地缓存、慢速不变调）；离线自动切换系统高质量音色，并修正《岳阳楼记》“浩浩汤汤(shāng shāng)”等古文多音字。")
                            .font(.system(size: 11))
                            .foregroundColor(Arco.textMuted)

                        Picker("语音引擎", selection: $settings.ttsMode) {
                            Text("DeepSeek 真人语音").tag("deepseek")
                            Text("仅系统离线语音").tag("system")
                        }
                        .pickerStyle(.segmented)

                        if settings.ttsMode != "system" {
                            Picker("AI 音色", selection: $settings.ttsVoice) {
                                Text("海星女声 (stella)").tag("stella")
                                Text("暗潮男声 (tide)").tag("tide")
                            }
                            .pickerStyle(.segmented)
                        }

                        Button(action: {
                            store.saveSettings(settings)
                            alertMsg = "语音设置已保存"; showAlert = true
                        }) {
                            Text("保存语音设置")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Arco.textPrimary)
                                .frame(maxWidth: .infinity).padding(.vertical, 8)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Arco.borderStrong, lineWidth: 1))
                        }

                        Button(action: {
                            if ttsPreviewActive || ttsPreviewLoading {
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
                                    ttsPreviewActive = !activeKey.isEmpty
                                    ttsPreviewLoading = loading
                                },
                                onNotice: { msg in
                                    alertMsg = msg
                                    showAlert = true
                                }
                            )
                        }) {
                            HStack(spacing: 6) {
                                if ttsPreviewLoading {
                                    ProgressView().scaleEffect(0.75).tint(.white)
                                } else {
                                    Image(systemName: ttsPreviewActive ? "stop.fill" : "speaker.wave.2.fill")
                                }
                                Text(ttsPreviewLoading ? "正在合成真人语音…" : (ttsPreviewActive ? "停止试听" : "试听《岳阳楼记》· 校验「浩浩汤汤」读音"))
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundColor((ttsPreviewActive || ttsPreviewLoading) ? .white : Arco.primary)
                            .frame(maxWidth: .infinity).padding(.vertical, 10)
                            .background((ttsPreviewActive || ttsPreviewLoading) ? Arco.primary : Arco.primaryLight)
                            .cornerRadius(8)
                        }
                    }

                    // Local Backup
                    ArcoCard {
                        Text("本地数据备份与恢复").font(.system(size: 14, weight: .bold))
                        Text("本机保存：\(store.snapshot.articles.count) 篇文章 · \(store.snapshot.homeworks.count) 份作业")
                            .font(.system(size: 11)).foregroundColor(Arco.textMuted)
                        HStack(spacing: 8) {
                            Button(action: {
                                UIPasteboard.general.string = store.exportBackupJson()
                                alertMsg = "已复制本地 JSON 备份到剪贴板"; showAlert = true
                            }) {
                                Label("复制备份 JSON", systemImage: "doc.on.doc")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(Arco.primary)
                                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                                    .background(Arco.primaryLight).cornerRadius(8)
                            }
                            Button(action: { showImportPicker = true }) {
                                Label("导入 JSON 文件", systemImage: "square.and.arrow.down")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(Arco.textPrimary)
                                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Arco.borderStrong, lineWidth: 1))
                            }
                        }
                    }

                    // Serverless Update via GitHub Releases & AltStore/SideStore Source
                    ArcoCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("应用版本与无服务器更新").font(.system(size: 14, weight: .bold))
                                Text("更新源：GitHub Releases（支持 AltStore / SideStore / TrollStore）")
                                    .font(.system(size: 11)).foregroundColor(Arco.textMuted)
                            }
                            Spacer()
                            ArcoTag(text: "v\(AppUpdater.currentVersion())", bg: Arco.primaryLight, fg: Arco.primary)
                        }
                        TextField("GitHub 加速代理前缀（选填，如 https://ghfast.top/）", text: $settings.updateProxyUrl)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                        HStack(spacing: 8) {
                            Button(action: checkUpdate) {
                                Label(isCheckingUpdate ? "检查中…" : "检查新版本", systemImage: "arrow.down.circle")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                                    .background(Arco.primary).cornerRadius(8)
                            }
                            .disabled(isCheckingUpdate)

                            Button(action: {
                                if let url = URL(string: VersionUtils.releasesPageUrl) {
                                    UIApplication.shared.open(url)
                                }
                            }) {
                                Text("打开发布页")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(Arco.textPrimary)
                                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Arco.borderStrong, lineWidth: 1))
                            }
                        }
                        Button(action: {
                            UIPasteboard.general.string = VersionUtils.applyProxyPrefix(VersionUtils.altStoreSourceUrl, proxyPrefix: settings.updateProxyUrl)
                            alertMsg = "已复制 AltStore / SideStore 软件源地址！在 AltStore 或 SideStore 中添加该源后即可一键更新并自动续签。"
                            showAlert = true
                        }) {
                            Label("复制 AltStore / SideStore 订阅源地址", systemImage: "link")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(Arco.primary)
                                .frame(maxWidth: .infinity).padding(.vertical, 8)
                                .background(Arco.primaryLight).cornerRadius(6)
                        }
                    }
                }
                .padding(14)
            }
            .background(Arco.pageBg)
            .navigationTitle("模型设置")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { settings = store.snapshot.settings }
            .onDisappear { ttsPreviewPlayer.stop() }
            .sheet(isPresented: $showImportPicker) {
                DocumentPickerView(types: [.json, .plainText]) { url in
                    if let raw = try? String(contentsOf: url, encoding: .utf8), store.importBackupJson(raw) {
                        settings = store.snapshot.settings
                        alertMsg = "本地数据恢复成功"; showAlert = true
                    } else {
                        alertMsg = "文件不是有效的 ReadCraft 备份 JSON"; showAlert = true
                    }
                }
            }
            .alert("提示", isPresented: $showAlert) {
                Button("好的", role: .cancel) {}
            } message: { Text(alertMsg) }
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
                        alertMsg = "当前已是最新版本 (v\(AppUpdater.currentVersion()))"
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

    private func test(_ provider: String) {
        store.saveSettings(settings)
        let profile = provider == "zhipu" ? settings.zhipu : settings.deepseek
        testingProvider = provider
        Task {
            do {
                let ms = try await aiClient.testConnection(profile: profile)
                await MainActor.run {
                    testingProvider = ""
                    alertMsg = "\(profile.name) 连接成功 (\(ms)ms)"; showAlert = true
                }
            } catch {
                await MainActor.run {
                    testingProvider = ""
                    alertMsg = "连接失败：\(error.localizedDescription)"; showAlert = true
                }
            }
        }
    }
}
