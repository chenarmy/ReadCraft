import Foundation

struct PendingReadingError: Codable, Identifiable, Equatable {
    var id: String { "\(pageIndex)_\(sentenceIndex)" }
    var sentenceIndex: Int
    var pageIndex: Int = 0
    var text: String
    var summary: String
    var resolved: Bool = false
    var lastVerifyAccuracy: Int = 0
    var lastRecognizedText: String = ""
    var lastAudioPath: String = ""

    enum CodingKeys: String, CodingKey {
        case sentenceIndex, pageIndex, text, summary, resolved, lastVerifyAccuracy, lastRecognizedText, lastAudioPath
    }

    init(
        sentenceIndex: Int,
        pageIndex: Int = 0,
        text: String,
        summary: String,
        resolved: Bool = false,
        lastVerifyAccuracy: Int = 0,
        lastRecognizedText: String = "",
        lastAudioPath: String = ""
    ) {
        self.sentenceIndex = sentenceIndex
        self.pageIndex = pageIndex
        self.text = text
        self.summary = summary
        self.resolved = resolved
        self.lastVerifyAccuracy = lastVerifyAccuracy
        self.lastRecognizedText = lastRecognizedText
        self.lastAudioPath = lastAudioPath
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sentenceIndex = try c.decode(Int.self, forKey: .sentenceIndex)
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        text = try c.decode(String.self, forKey: .text)
        summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        resolved = try c.decodeIfPresent(Bool.self, forKey: .resolved) ?? false
        lastVerifyAccuracy = try c.decodeIfPresent(Int.self, forKey: .lastVerifyAccuracy) ?? 0
        lastRecognizedText = try c.decodeIfPresent(String.self, forKey: .lastRecognizedText) ?? ""
        lastAudioPath = try c.decodeIfPresent(String.self, forKey: .lastAudioPath) ?? ""
    }
}

struct ReadingSession: Codable, Identifiable, Equatable {
    var id: String
    var articleId: String
    var createdAt: Int64
    var createdAtLabel: String
    var mode: String
    var pageIndex: Int = 0
    var audioPath: String = ""
    var durationSec: Int = 0
    var wpm: Int = 0
    var recognizedText: String
    var accuracy: Int
    var errorCount: Int
    var aiFeedback: String = ""
    // 本次朗读覆盖的句子在全文中的全局起始序号与句数（-1 表示旧数据，按转写文本归位）
    var sentenceStartIndex: Int = -1
    var sentenceCount: Int = 0

    enum CodingKeys: String, CodingKey {
        case id, articleId, createdAt, createdAtLabel, mode, pageIndex, audioPath, durationSec, wpm
        case recognizedText, accuracy, errorCount, aiFeedback, sentenceStartIndex, sentenceCount
    }

    init(
        id: String,
        articleId: String,
        createdAt: Int64,
        createdAtLabel: String,
        mode: String,
        pageIndex: Int = 0,
        audioPath: String = "",
        durationSec: Int = 0,
        wpm: Int = 0,
        recognizedText: String,
        accuracy: Int,
        errorCount: Int,
        aiFeedback: String = "",
        sentenceStartIndex: Int = -1,
        sentenceCount: Int = 0
    ) {
        self.id = id
        self.articleId = articleId
        self.createdAt = createdAt
        self.createdAtLabel = createdAtLabel
        self.mode = mode
        self.pageIndex = pageIndex
        self.audioPath = audioPath
        self.durationSec = durationSec
        self.wpm = wpm
        self.recognizedText = recognizedText
        self.accuracy = accuracy
        self.errorCount = errorCount
        self.aiFeedback = aiFeedback
        self.sentenceStartIndex = sentenceStartIndex
        self.sentenceCount = sentenceCount
    }

    // 兼容旧备份：缺失的字段（含后加的 sentenceStartIndex / sentenceCount）一律取默认值
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        articleId = try c.decode(String.self, forKey: .articleId)
        createdAt = try c.decode(Int64.self, forKey: .createdAt)
        createdAtLabel = try c.decodeIfPresent(String.self, forKey: .createdAtLabel) ?? ""
        mode = try c.decodeIfPresent(String.self, forKey: .mode) ?? ""
        pageIndex = try c.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        audioPath = try c.decodeIfPresent(String.self, forKey: .audioPath) ?? ""
        durationSec = try c.decodeIfPresent(Int.self, forKey: .durationSec) ?? 0
        wpm = try c.decodeIfPresent(Int.self, forKey: .wpm) ?? 0
        recognizedText = try c.decodeIfPresent(String.self, forKey: .recognizedText) ?? ""
        accuracy = try c.decodeIfPresent(Int.self, forKey: .accuracy) ?? 0
        errorCount = try c.decodeIfPresent(Int.self, forKey: .errorCount) ?? 0
        aiFeedback = try c.decodeIfPresent(String.self, forKey: .aiFeedback) ?? ""
        sentenceStartIndex = try c.decodeIfPresent(Int.self, forKey: .sentenceStartIndex) ?? -1
        sentenceCount = try c.decodeIfPresent(Int.self, forKey: .sentenceCount) ?? 0
    }
}

struct ArticleItem: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var lang: String = "ZH" // ZH | EN | MIXED
    var tag: String = "日常精读"
    var sourceType: String = "DeepSeek OCR"
    var sourceImagePath: String = ""
    var content: String
    var pages: [String] = []
    var status: String = "NEW" // NEW | PRACTICING | PASSED
    var archived: Bool = false
    var createdAt: Int64
    var updatedAt: Int64
    var lastPassedAt: Int64 = 0
    var reviewStage: Int = 0
    var sessions: [ReadingSession] = []
    var pendingErrors: [PendingReadingError] = []

    enum CodingKeys: String, CodingKey {
        case id, title, lang, tag, sourceType, sourceImagePath, content, pages, status, archived
        case createdAt, updatedAt, lastPassedAt, reviewStage, sessions, pendingErrors
    }

    init(
        id: String,
        title: String,
        lang: String = "ZH",
        tag: String = "日常精读",
        sourceType: String = "DeepSeek OCR",
        sourceImagePath: String = "",
        content: String,
        pages: [String] = [],
        status: String = "NEW",
        archived: Bool = false,
        createdAt: Int64,
        updatedAt: Int64,
        lastPassedAt: Int64 = 0,
        reviewStage: Int = 0,
        sessions: [ReadingSession] = [],
        pendingErrors: [PendingReadingError] = []
    ) {
        self.id = id
        self.title = title
        self.lang = lang
        self.tag = tag
        self.sourceType = sourceType
        self.sourceImagePath = sourceImagePath
        self.content = content
        self.pages = pages
        self.status = status
        self.archived = archived
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastPassedAt = lastPassedAt
        self.reviewStage = reviewStage
        self.sessions = sessions
        self.pendingErrors = pendingErrors
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? "ZH"
        tag = try c.decodeIfPresent(String.self, forKey: .tag) ?? "日常精读"
        sourceType = try c.decodeIfPresent(String.self, forKey: .sourceType) ?? "DeepSeek OCR"
        sourceImagePath = try c.decodeIfPresent(String.self, forKey: .sourceImagePath) ?? ""
        content = try c.decode(String.self, forKey: .content)
        pages = try c.decodeIfPresent([String].self, forKey: .pages) ?? []
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "NEW"
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        createdAt = try c.decode(Int64.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? createdAt
        lastPassedAt = try c.decodeIfPresent(Int64.self, forKey: .lastPassedAt) ?? 0
        reviewStage = try c.decodeIfPresent(Int.self, forKey: .reviewStage) ?? 0
        sessions = try c.decodeIfPresent([ReadingSession].self, forKey: .sessions) ?? []
        pendingErrors = try c.decodeIfPresent([PendingReadingError].self, forKey: .pendingErrors) ?? []
    }
}

struct HomeworkQuestionItem: Codable, Identifiable, Equatable {
    var id: String
    var no: String
    var question: String
    var userAnswer: String
    var correctAnswer: String
    var status: String = "WRONG" // CORRECT | WRONG | PARTIAL
    var explanation: String
    var knowledge: String = "综合"
    var inMistakeBook: Bool = false
    var mastered: Bool = false
}

struct HomeworkRecord: Codable, Identifiable, Equatable {
    var id: String
    var subject: String
    var title: String
    var imagePath: String = ""
    var ocrText: String = ""
    var summary: String
    var modelUsed: String
    var createdAt: Int64
    var createdAtLabel: String
    var items: [HomeworkQuestionItem] = []
}

struct LlmProfile: Codable, Equatable {
    var id: String
    var name: String
    var baseUrl: String
    var apiKey: String = ""
    var textModel: String
    var visionModel: String
    var ocrPurpose: String = "text_recognition"
}

struct AppSettings: Codable, Equatable {
    var passThreshold: Int = 95
    var sentencesPerPage: Int = 5
    var listPageSize: Int = 10
    var routeVision: String = "deepseek"
    var routeText: String = "deepseek"
    var ttsMode: String = "deepseek"
    var ttsVoice: String = "stella"
    var homophoneTolerance: Bool = true
    var updateProxyUrl: String = ""
    /// 首次引导是否已完成或跳过（v1.4 新增；旧备份缺这个字段时取 false）
    var onboardingDone: Bool = false
    /// 朗读正文字号，范围 16–32（v1.4 新增；旧备份缺这个字段时取 20）
    var readingFontSize: Int = 20
    var deepseek: LlmProfile = LlmProfile(
        id: "deepseek",
        name: "DeepSeek（主力）",
        baseUrl: "https://api.deepseek.com",
        apiKey: "",
        textModel: "deepseek-chat",
        visionModel: "deepseek-flash",
        ocrPurpose: "text_recognition"
    )
    var zhipu: LlmProfile = LlmProfile(
        id: "zhipu",
        name: "智谱 GLM Coding Plan",
        baseUrl: "https://open.bigmodel.cn/api/coding/paas/v4",
        apiKey: "",
        textModel: "glm-4.7",
        visionModel: "glm-4.6v",
        ocrPurpose: "vision_fallback"
    )

    enum CodingKeys: String, CodingKey {
        case passThreshold, sentencesPerPage, listPageSize, routeVision, routeText, ttsMode, ttsVoice, homophoneTolerance, updateProxyUrl, deepseek, zhipu
        case onboardingDone, readingFontSize
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let def = AppSettings()
        passThreshold = try c.decodeIfPresent(Int.self, forKey: .passThreshold) ?? def.passThreshold
        sentencesPerPage = try c.decodeIfPresent(Int.self, forKey: .sentencesPerPage) ?? def.sentencesPerPage
        listPageSize = try c.decodeIfPresent(Int.self, forKey: .listPageSize) ?? def.listPageSize
        routeVision = try c.decodeIfPresent(String.self, forKey: .routeVision) ?? def.routeVision
        routeText = try c.decodeIfPresent(String.self, forKey: .routeText) ?? def.routeText
        ttsMode = try c.decodeIfPresent(String.self, forKey: .ttsMode) ?? def.ttsMode
        ttsVoice = try c.decodeIfPresent(String.self, forKey: .ttsVoice) ?? def.ttsVoice
        homophoneTolerance = try c.decodeIfPresent(Bool.self, forKey: .homophoneTolerance) ?? true
        updateProxyUrl = try c.decodeIfPresent(String.self, forKey: .updateProxyUrl) ?? ""
        // v1.3.7 及更早的备份没有这两个字段：按默认值补上，其余设置原样保留
        onboardingDone = try c.decodeIfPresent(Bool.self, forKey: .onboardingDone) ?? def.onboardingDone
        readingFontSize = try c.decodeIfPresent(Int.self, forKey: .readingFontSize) ?? def.readingFontSize
        deepseek = try c.decodeIfPresent(LlmProfile.self, forKey: .deepseek) ?? def.deepseek
        zhipu = try c.decodeIfPresent(LlmProfile.self, forKey: .zhipu) ?? def.zhipu
    }
}

// MARK: - 背诵库

/// 背诵库数据来源署名（内置包自带，界面上展示）
struct RecitationAttribution: Codable, Equatable {
    var zh: String = ""
    var en: String = ""

    enum CodingKeys: String, CodingKey { case zh, en }

    init() {}
    init(zh: String, en: String) {
        self.zh = zh
        self.en = en
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        zh = try c.decodeIfPresent(String.self, forKey: .zh) ?? ""
        en = try c.decodeIfPresent(String.self, forKey: .en) ?? ""
    }
}

/// 背诵库中的一篇素材（内置库条目；自建文库条目也会转换成同样结构用于浏览）。
/// text 约定：段落/诗节之间空一行，诗节内的诗行用单个换行分隔；导入时按空行切成朗读段。
struct RecitationItem: Codable, Identifiable, Equatable {
    var id: String
    var lang: String = "ZH" // ZH | EN
    var stage: String = "" // 小学 | 初中 | 高中 | 课外 | 英语 | 我的文库
    var level: Int = 0 // 小学/初中：年级 1-9；英语：1 基础 / 2 进阶
    var category: String = ""
    var title: String
    var author: String = ""
    var dynasty: String = ""
    var volume: String = "" // 教材册次或难度档
    var recite: String = "full" // full 全文 | section 课标只要求背名句
    var text: String
    var keyLines: [String] = []
    /// 单篇来源标注（预览页「来源：」一行优先显示它，为空时退回数据包的 zh / en 署名）
    var source: String = ""

    enum CodingKeys: String, CodingKey {
        case id, lang, stage, level, category, title, author, dynasty, volume, recite, text, keyLines, source
    }

    init(
        id: String,
        lang: String = "ZH",
        stage: String = "",
        level: Int = 0,
        category: String = "",
        title: String,
        author: String = "",
        dynasty: String = "",
        volume: String = "",
        recite: String = "full",
        text: String,
        keyLines: [String] = [],
        source: String = ""
    ) {
        self.id = id
        self.lang = lang
        self.stage = stage
        self.level = level
        self.category = category
        self.title = title
        self.author = author
        self.dynasty = dynasty
        self.volume = volume
        self.recite = recite
        self.text = text
        self.keyLines = keyLines
        self.source = source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? "ZH"
        stage = try c.decodeIfPresent(String.self, forKey: .stage) ?? ""
        level = try c.decodeIfPresent(Int.self, forKey: .level) ?? 0
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        title = try c.decode(String.self, forKey: .title)
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        dynasty = try c.decodeIfPresent(String.self, forKey: .dynasty) ?? ""
        volume = try c.decodeIfPresent(String.self, forKey: .volume) ?? ""
        recite = try c.decodeIfPresent(String.self, forKey: .recite) ?? "full"
        text = try c.decode(String.self, forKey: .text)
        keyLines = try c.decodeIfPresent([String].self, forKey: .keyLines) ?? []
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
    }
}

struct RecitationPack: Codable {
    var schemaVersion: Int = 1
    var packVersion: String = ""
    var attribution: RecitationAttribution = RecitationAttribution()
    var counts: [String: Int] = [:]
    var items: [RecitationItem] = []

    enum CodingKeys: String, CodingKey { case schemaVersion, packVersion, attribution, counts, items }

    init() {}

    init(schemaVersion: Int, packVersion: String, attribution: RecitationAttribution, counts: [String: Int], items: [RecitationItem]) {
        self.schemaVersion = schemaVersion
        self.packVersion = packVersion
        self.attribution = attribution
        self.counts = counts
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        packVersion = try c.decodeIfPresent(String.self, forKey: .packVersion) ?? ""
        attribution = try c.decodeIfPresent(RecitationAttribution.self, forKey: .attribution) ?? RecitationAttribution()
        counts = try c.decodeIfPresent([String: Int].self, forKey: .counts) ?? [:]
        items = try c.decodeIfPresent([RecitationItem].self, forKey: .items) ?? []
    }
}

/// 自建文库条目：用户自己录入、拍照识别或音频转写得到的背诵素材，只保存在本机
struct LibraryItem: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var lang: String = "ZH" // ZH | EN | MIXED
    var tag: String = ""
    var text: String
    var sourceType: String = ""
    var createdAt: Int64
    var updatedAt: Int64

    enum CodingKeys: String, CodingKey { case id, title, lang, tag, text, sourceType, createdAt, updatedAt }

    init(
        id: String,
        title: String,
        lang: String = "ZH",
        tag: String = "",
        text: String,
        sourceType: String = "",
        createdAt: Int64,
        updatedAt: Int64
    ) {
        self.id = id
        self.title = title
        self.lang = lang
        self.tag = tag
        self.text = text
        self.sourceType = sourceType
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? "ZH"
        tag = try c.decodeIfPresent(String.self, forKey: .tag) ?? ""
        text = try c.decode(String.self, forKey: .text)
        sourceType = try c.decodeIfPresent(String.self, forKey: .sourceType) ?? ""
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
    }
}

// MARK: - PDF 导入

/// PDF 里识别出来的一篇课文
struct PdfImportLesson: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var author: String = ""
    var text: String
    var startPage: Int = 0
    var endPage: Int = 0
    var selected: Bool = true
    /// 导入后对应文章的 id；非空表示这一篇已经导入过
    var importedArticleId: String = ""

    enum CodingKeys: String, CodingKey {
        case id, title, author, text, startPage, endPage, selected, importedArticleId
    }

    init(
        id: String,
        title: String,
        author: String = "",
        text: String,
        startPage: Int = 0,
        endPage: Int = 0,
        selected: Bool = true,
        importedArticleId: String = ""
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.text = text
        self.startPage = startPage
        self.endPage = endPage
        self.selected = selected
        self.importedArticleId = importedArticleId
    }

    // 兼容旧版本或其他端写出的数据：缺失的字段一律取默认值，不能让解码失败而丢失数据
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        author = try c.decodeIfPresent(String.self, forKey: .author) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        startPage = try c.decodeIfPresent(Int.self, forKey: .startPage) ?? 0
        endPage = try c.decodeIfPresent(Int.self, forKey: .endPage) ?? 0
        selected = try c.decodeIfPresent(Bool.self, forKey: .selected) ?? true
        importedArticleId = try c.decodeIfPresent(String.self, forKey: .importedArticleId) ?? ""
    }
}

/// 一次 PDF 导入任务：下载 → 识别 → 拆分课文 → 勾选 → 入库，状态与进度都持久化，退出 App 后可以继续。
/// 从网络目录下载的任务从「下载中」起就有记录，一份 PDF 一条，重新下载、重试都复用它
struct PdfImportTask: Codable, Identifiable, Equatable {
    var id: String
    var fileName: String
    var filePath: String
    var tag: String = "PDF导入"
    /// v1.7：从网络目录下载时记下下载地址，目录里据此标记「已下载」；本机选的文件、v1.6.1 及更早建的任务为空
    var sourceUrl: String = ""
    /// v1.7：用户点的是「下载并识别」，下载完自动开始识别
    var startAfterDownload: Bool = false
    // downloading | downloaded | download_failed | pending | ocr | splitting | ready | importing | done | failed | cancelled
    // downloading 时 progressCurrent 是百分比（0..100），progressTotal 是 100
    var status: String = "pending"
    var progressCurrent: Int = 0
    var progressTotal: Int = 0
    var stageLabel: String = ""
    var error: String = ""
    var pageCount: Int = 0
    var pages: [String] = []
    var lessons: [PdfImportLesson] = []
    var createdAt: Int64
    var updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id, fileName, filePath, tag, sourceUrl, startAfterDownload, status, progressCurrent, progressTotal, stageLabel, error
        case pageCount, pages, lessons, createdAt, updatedAt
    }

    init(
        id: String,
        fileName: String,
        filePath: String,
        tag: String = "PDF导入",
        sourceUrl: String = "",
        startAfterDownload: Bool = false,
        status: String = "pending",
        progressCurrent: Int = 0,
        progressTotal: Int = 0,
        stageLabel: String = "",
        error: String = "",
        pageCount: Int = 0,
        pages: [String] = [],
        lessons: [PdfImportLesson] = [],
        createdAt: Int64,
        updatedAt: Int64
    ) {
        self.id = id
        self.fileName = fileName
        self.filePath = filePath
        self.tag = tag
        self.sourceUrl = sourceUrl
        self.startAfterDownload = startAfterDownload
        self.status = status
        self.progressCurrent = progressCurrent
        self.progressTotal = progressTotal
        self.stageLabel = stageLabel
        self.error = error
        self.pageCount = pageCount
        self.pages = pages
        self.lessons = lessons
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    // 兼容旧版本或其他端写出的数据：缺失的字段一律取默认值
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        fileName = try c.decodeIfPresent(String.self, forKey: .fileName) ?? ""
        filePath = try c.decodeIfPresent(String.self, forKey: .filePath) ?? ""
        tag = try c.decodeIfPresent(String.self, forKey: .tag) ?? "PDF导入"
        // v1.7 新增的两个字段：旧数据里没有时按空串 / false 处理
        sourceUrl = try c.decodeIfPresent(String.self, forKey: .sourceUrl) ?? ""
        startAfterDownload = PdfImportTask.decodeFlag(c, .startAfterDownload)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "pending"
        progressCurrent = try c.decodeIfPresent(Int.self, forKey: .progressCurrent) ?? 0
        progressTotal = try c.decodeIfPresent(Int.self, forKey: .progressTotal) ?? 0
        stageLabel = try c.decodeIfPresent(String.self, forKey: .stageLabel) ?? ""
        error = try c.decodeIfPresent(String.self, forKey: .error) ?? ""
        pageCount = try c.decodeIfPresent(Int.self, forKey: .pageCount) ?? 0
        pages = try c.decodeIfPresent([String].self, forKey: .pages) ?? []
        lessons = try c.decodeIfPresent([PdfImportLesson].self, forKey: .lessons) ?? []
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? createdAt
    }

    /// 宽松地读一个布尔字段：正常是 true / false；其他端万一写成 1 / 0，也按布尔读，不让整份数据解码失败。
    /// 没有这个字段（旧数据）时为 false
    private static func decodeFlag(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Bool {
        if let flag = try? c.decodeIfPresent(Bool.self, forKey: key) {
            return flag
        }
        if let number = try? c.decodeIfPresent(Int.self, forKey: key) {
            return number != 0
        }
        return false
    }
}

// MARK: - 网络目录

/// 用户自己添加的一个网络目录：GitHub 仓库目录，或一个列出 PDF 的 JSON 索引地址。
/// App 不内置任何教材目录；目录地址只保存在本机，下载的教材由第三方提供
struct RemoteCatalogSource: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var url: String
    var createdAt: Int64

    enum CodingKeys: String, CodingKey { case id, title, url, createdAt }

    init(id: String, title: String, url: String, createdAt: Int64) {
        self.id = id
        self.title = title
        self.url = url
        self.createdAt = createdAt
    }

    // 兼容旧版本或其他端写出的数据：缺失的字段取默认值，不让解码失败而丢失数据
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
    }
}

struct LocalDatabaseSnapshot: Codable, Equatable {
    var version: String = "1.2.0"
    var articles: [ArticleItem] = []
    var homeworks: [HomeworkRecord] = []
    var libraryItems: [LibraryItem] = []
    var settings: AppSettings = AppSettings()
    /// PDF 识别课文的任务队列（只保存在本机；旧备份没有这一项时为空）
    var pdfImports: [PdfImportTask] = []
    /// 用户自己添加的网络目录（GitHub 目录或 JSON 索引）。App 不内置任何教材目录；旧备份没有这一项时为空
    var remoteCatalogs: [RemoteCatalogSource] = []

    enum CodingKeys: String, CodingKey {
        case version, articles, homeworks, libraryItems, settings, pdfImports, remoteCatalogs
    }

    init() {}

    init(
        version: String = "1.2.0",
        articles: [ArticleItem],
        homeworks: [HomeworkRecord],
        libraryItems: [LibraryItem] = [],
        settings: AppSettings,
        pdfImports: [PdfImportTask] = [],
        remoteCatalogs: [RemoteCatalogSource] = []
    ) {
        self.version = version
        self.articles = articles
        self.homeworks = homeworks
        self.libraryItems = libraryItems
        self.settings = settings
        self.pdfImports = pdfImports
        self.remoteCatalogs = remoteCatalogs
    }

    // 旧版本的本地数据与备份没有 libraryItems / pdfImports / remoteCatalogs 字段：缺失时取默认值，不能让解码失败而丢失数据
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(String.self, forKey: .version) ?? "1.2.0"
        articles = try c.decodeIfPresent([ArticleItem].self, forKey: .articles) ?? []
        homeworks = try c.decodeIfPresent([HomeworkRecord].self, forKey: .homeworks) ?? []
        libraryItems = try c.decodeIfPresent([LibraryItem].self, forKey: .libraryItems) ?? []
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
        pdfImports = try c.decodeIfPresent([PdfImportTask].self, forKey: .pdfImports) ?? []
        remoteCatalogs = try c.decodeIfPresent([RemoteCatalogSource].self, forKey: .remoteCatalogs) ?? []
    }
}

enum DiffOpType {
    case ok, homophone, miss, sub, extra
}

struct DiffToken: Identifiable {
    let id = UUID()
    let type: DiffOpType
    let expected: String
    let actual: String
    let isEn: Bool
}

struct ReadingDiffResult {
    let ops: [DiffToken]
    let ok: Int
    let miss: Int
    let sub: Int
    let extra: Int
    let totalExpected: Int
    let accuracy: Int
    let completeness: Int
    let homophone: Int
}

struct PageResult<T> {
    let list: [T]
    let page: Int
    let pageSize: Int
    let total: Int
    let totalPages: Int
    let hasMore: Bool
}

struct ArticlePageBlock: Identifiable {
    var id: Int { pageIndex }
    let pageIndex: Int
    let pageNumber: Int
    let text: String
    let sentences: [String]
    let sentenceStartIndex: Int
}

struct SegmentProgress: Identifiable {
    var id: Int { pageIndex }
    let pageIndex: Int
    let pageNumber: Int
    let bestAccuracy: Int
    let attemptCount: Int
    let pendingErrorCount: Int
    let passed: Bool
}

struct MistakeEntry: Identifiable {
    var id: String { item.id }
    let homeworkId: String
    let subject: String
    let homeworkTitle: String
    let itemIndex: Int
    let item: HomeworkQuestionItem
}
