package com.readcraft.app.model

import kotlinx.serialization.Serializable

@Serializable
data class PendingReadingError(
    val sentenceIndex: Int,
    val pageIndex: Int = 0,
    val text: String,
    val summary: String,
    val resolved: Boolean = false,
    val lastVerifyAccuracy: Int = 0,
    val lastRecognizedText: String = "",
    val lastAudioPath: String = ""
)

@Serializable
data class ReadingSession(
    val id: String,
    val articleId: String,
    val createdAt: Long,
    val createdAtLabel: String,
    val mode: String,
    val pageIndex: Int = 0,
    val audioPath: String = "",
    val durationSec: Int = 0,
    val wpm: Int = 0,
    val recognizedText: String,
    val accuracy: Int,
    val errorCount: Int,
    val aiFeedback: String = "",
    // 本次朗读覆盖的句子在全文中的全局起始序号与句数（-1 表示旧数据，按转写文本归位）
    val sentenceStartIndex: Int = -1,
    val sentenceCount: Int = 0
)

@Serializable
data class ArticleItem(
    val id: String,
    val title: String,
    val lang: String = "ZH", // ZH | EN | MIXED
    val tag: String = "日常精读",
    val sourceType: String = "DeepSeek OCR",
    val sourceImagePath: String = "",
    val content: String,
    val pages: List<String> = emptyList(),
    val status: String = "NEW", // NEW | PRACTICING | PASSED
    val archived: Boolean = false,
    val createdAt: Long,
    val updatedAt: Long,
    val lastPassedAt: Long = 0L,
    val reviewStage: Int = 0,
    val sessions: List<ReadingSession> = emptyList(),
    val pendingErrors: List<PendingReadingError> = emptyList()
)

@Serializable
data class HomeworkQuestionItem(
    val id: String,
    val no: String,
    val question: String,
    val userAnswer: String,
    val correctAnswer: String,
    val status: String = "WRONG", // CORRECT | WRONG | PARTIAL
    val explanation: String,
    val knowledge: String = "综合",
    val inMistakeBook: Boolean = false,
    val mastered: Boolean = false
)

@Serializable
data class HomeworkRecord(
    val id: String,
    val subject: String,
    val title: String,
    val imagePath: String = "",
    val ocrText: String = "",
    val summary: String,
    val modelUsed: String,
    val createdAt: Long,
    val createdAtLabel: String,
    val items: List<HomeworkQuestionItem> = emptyList()
)

@Serializable
data class LlmProfile(
    val id: String,
    val name: String,
    val baseUrl: String,
    val apiKey: String = "",
    val textModel: String,
    val visionModel: String,
    val ocrPurpose: String = "text_recognition"
)

@Serializable
data class AppSettings(
    val passThreshold: Int = 95,
    val sentencesPerPage: Int = 5,
    val listPageSize: Int = 10,
    val routeVision: String = "deepseek",
    val routeText: String = "deepseek",
    val ttsMode: String = "deepseek", // deepseek | system
    val ttsVoice: String = "stella", // stella (海星女声) | tide (暗潮男声)
    val homophoneTolerance: Boolean = true, // 中文同音字 ASR 容错（如“雹→暴”）
    val updateProxyUrl: String = "",
    // v1.4：首次引导是否已完成或跳过；朗读正文字号（sp）
    val onboardingDone: Boolean = false,
    val readingFontSize: Int = 20,
    val deepseek: LlmProfile = LlmProfile(
        id = "deepseek",
        name = "DeepSeek（主力）",
        baseUrl = "https://api.deepseek.com",
        apiKey = "",
        textModel = "deepseek-chat",
        visionModel = "deepseek-flash",
        ocrPurpose = "text_recognition"
    ),
    val zhipu: LlmProfile = LlmProfile(
        id = "zhipu",
        name = "智谱 GLM Coding Plan",
        baseUrl = "https://open.bigmodel.cn/api/coding/paas/v4",
        apiKey = "",
        textModel = "glm-4.7",
        visionModel = "glm-4.6v",
        ocrPurpose = "vision_fallback"
    )
)

@Serializable
data class LocalDatabaseSnapshot(
    val version: String = "1.0.0",
    val articles: List<ArticleItem> = emptyList(),
    val homeworks: List<HomeworkRecord> = emptyList(),
    val libraryItems: List<LibraryItem> = emptyList(),
    val settings: AppSettings = AppSettings(),
    // PDF 识别课文的任务队列（只保存在本机；旧备份没有这一项时为空）
    val pdfImports: List<PdfImportTask> = emptyList(),
    // 用户自己添加的网络目录（GitHub 目录或 JSON 索引）；App 不内置任何教材目录
    val remoteCatalogs: List<RemoteCatalogSource> = emptyList()
)

/** 用户添加的一个网络目录：GitHub 仓库目录，或一个 JSON 索引地址 */
@Serializable
data class RemoteCatalogSource(
    val id: String,
    val title: String,
    val url: String,
    val createdAt: Long
)

/** PDF 里识别出来的一篇课文 */
@Serializable
data class PdfImportLesson(
    val id: String,
    val title: String,
    val author: String = "",
    val text: String,
    val startPage: Int = 0,
    val endPage: Int = 0,
    val selected: Boolean = true,
    val importedArticleId: String = ""
)

/** 一次 PDF 导入任务：识别 → 拆分课文 → 勾选 → 入库，状态与进度都持久化，退出 App 后可以继续 */
@Serializable
data class PdfImportTask(
    val id: String,
    val fileName: String,
    val filePath: String,
    val tag: String = "PDF导入",
    // 从网络目录下载时记下下载地址，目录里据此标记「已下载」；本机选的文件和旧版本建的任务为空
    val sourceUrl: String = "",
    // 从网络目录下载时用户点的是「下载并识别」：下载完自动开始识别
    val startAfterDownload: Boolean = false,
    // downloading | downloaded | download_failed | pending | ocr | splitting | ready | importing | done | failed | cancelled
    // downloading 时 progressCurrent 是百分比（0..100）
    val status: String = "pending",
    val progressCurrent: Int = 0,
    val progressTotal: Int = 0,
    val stageLabel: String = "",
    val error: String = "",
    val pageCount: Int = 0,
    val pages: List<String> = emptyList(),
    val lessons: List<PdfImportLesson> = emptyList(),
    val createdAt: Long,
    val updatedAt: Long
)

enum class DiffOpType { OK, HOMOPHONE, MISS, SUB, EXTRA }

data class DiffToken(
    val type: DiffOpType,
    val expected: String,
    val actual: String,
    val isEn: Boolean
)

data class ReadingDiffResult(
    val ops: List<DiffToken>,
    val ok: Int,
    val miss: Int,
    val sub: Int,
    val extra: Int,
    val totalExpected: Int,
    val accuracy: Int,
    val completeness: Int,
    val homophone: Int = 0
)

data class PageResult<T>(
    val list: List<T>,
    val page: Int,
    val pageSize: Int,
    val total: Int,
    val totalPages: Int,
    val hasMore: Boolean
)

data class ArticlePageBlock(
    val pageIndex: Int,
    val pageNumber: Int,
    val text: String,
    val sentences: List<String>,
    val sentenceStartIndex: Int
)

data class SegmentProgress(
    val pageIndex: Int,
    val pageNumber: Int,
    val bestAccuracy: Int,
    val attemptCount: Int,
    val pendingErrorCount: Int,
    val passed: Boolean
)

data class MistakeEntry(
    val homeworkId: String,
    val subject: String,
    val homeworkTitle: String,
    val itemIndex: Int,
    val item: HomeworkQuestionItem
)
