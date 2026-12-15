import Foundation

struct PendingReadingError: Codable, Identifiable, Equatable {
    var id: String { "\(pageIndex)_\(sentenceIndex)" }
    var sentenceIndex: Int
    var pageIndex: Int = 0
    var text: String
    var summary: String
    var resolved: Bool = false
    var lastVerifyAccuracy: Int = 0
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
    var createdAt: Int64
    var updatedAt: Int64
    var lastPassedAt: Int64 = 0
    var reviewStage: Int = 0
    var sessions: [ReadingSession] = []
    var pendingErrors: [PendingReadingError] = []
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
}

struct LocalDatabaseSnapshot: Codable, Equatable {
    var version: String = "1.1.0"
    var articles: [ArticleItem] = []
    var homeworks: [HomeworkRecord] = []
    var settings: AppSettings = AppSettings()
}

enum DiffOpType {
    case ok, miss, sub, extra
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
