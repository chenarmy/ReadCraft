package com.readcraft.app.pdf

import android.content.Context
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.domain.PdfImportEngine
import com.readcraft.app.model.PdfImportLesson
import com.readcraft.app.model.PdfImportTask
import com.readcraft.app.network.AiClient
import com.readcraft.app.service.PdfImportService
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import java.io.File
import java.util.concurrent.atomic.AtomicBoolean

/**
 * PDF 识别课文的任务队列：一次只跑一个任务（识别整本 → 分块拆课文），其余排队。
 * 任务和进度都存在本地数据库里，退出 App / 被系统杀掉后下次启动接着跑。
 * Android 上同时开一个前台服务显示进度；iOS / uni-app x 端没有系统级后台，只保证在前台继续。
 */
object PdfImportQueue {
    private lateinit var appContext: Context
    private lateinit var repo: LocalStoreRepository
    private lateinit var aiClient: AiClient
    private lateinit var scope: CoroutineScope
    private val running = AtomicBoolean(false)

    fun install(context: Context, repo: LocalStoreRepository, aiClient: AiClient, scope: CoroutineScope) {
        this.appContext = context.applicationContext
        this.repo = repo
        this.aiClient = aiClient
        this.scope = scope
    }

    /** 有待处理的任务就开始跑；已经在跑时只负责在当前任务结束后再检查一遍 */
    fun kick() {
        if (running.compareAndSet(false, true)) {
            // 上次在「正在导入」途中被杀掉：已经导入的课文记上了 importedArticleId，剩下的回到 ready 让用户继续勾选
            repo.state.value.pdfImports.filter { it.status == "importing" }.forEach { task ->
                repo.updatePdfImportTask(task.id) { it.copy(status = "ready", stageLabel = "找到 ${it.lessons.size} 篇课文") }
            }
            scope.launch {
                var holdsService = false
                try {
                    while (true) {
                        val task = nextTask() ?: break
                        // 有任务要跑才开前台服务（没有任务时开了又立刻停，个别系统版本会报错）
                        if (!holdsService) {
                            PdfImportService.acquire(appContext)
                            holdsService = true
                        }
                        process(task.id)
                    }
                } finally {
                    running.set(false)
                    if (holdsService) PdfImportService.release(appContext)
                    if (nextTask() != null) {
                        kick()
                    }
                }
            }
        }
    }

    private fun nextTask(): PdfImportTask? =
        repo.state.value.pdfImports.firstOrNull { it.status in setOf("pending", "ocr", "splitting") }

    /** 下载成功的 PDF 开始识别课文 */
    fun startRecognition(taskId: String) {
        repo.updatePdfImportTask(taskId) {
            it.copy(status = "pending", error = "", stageLabel = "等待识别…", progressCurrent = 0, progressTotal = 0)
        }
        kick()
    }

    /** 识别失败后再试一次：已经识别过文字的不再重复上传，直接接着拆课文 */
    fun retryRecognition(taskId: String) {
        repo.updatePdfImportTask(taskId) {
            it.copy(
                status = if (it.pages.isNotEmpty()) "splitting" else "pending",
                error = "",
                lessons = emptyList(),
                progressCurrent = 0,
                progressTotal = 0
            )
        }
        kick()
    }

    private fun fail(task: PdfImportTask, message: String) {
        repo.updatePdfImportTask(task.id) {
            it.copy(status = "failed", error = message, stageLabel = "识别失败")
        }
    }

    private suspend fun process(taskId: String) {
        val task = repo.state.value.pdfImports.firstOrNull { it.id == taskId } ?: return
        val settings = repo.state.value.settings
        if (settings.deepseek.apiKey.isBlank()) {
            fail(
                task,
                if (task.sourceUrl.isNotBlank()) "请先在「家长中心」里填好识别服务的 API Key，再点「重试识别」。PDF 已经下载好了，不用重新下载。"
                else "请先在「家长中心」里填好识别服务的 API Key，再重新识别。"
            )
            return
        }
        val file = File(task.filePath)
        if (!file.exists() || file.length() == 0L) {
            fail(
                task,
                if (task.sourceUrl.isNotBlank()) "PDF 文件不在了（可能被系统清理了）。重新下载后可以接着识别，不用再识别整本文字。"
                else "PDF 文件不在了，请重新选择一次。"
            )
            return
        }
        if (file.length() > 100L * 1024 * 1024) {
            fail(task, "PDF 超过 100 MB，识别服务一次处理不了。请先把它拆成几份再导入。")
            return
        }
        try {
            // 已经识别过文字（上次在拆分阶段被打断）就不再重复上传，直接接着拆课文
            var pages = task.pages
            if (pages.isEmpty()) {
                repo.updatePdfImportTask(task.id) {
                    it.copy(status = "ocr", stageLabel = "正在识别文字…", progressCurrent = 0, progressTotal = 0, error = "")
                }
                PdfImportService.update(appContext, task.fileName, "正在识别整本文字…")
                val ocr = aiClient.recognizeFileOcr(settings.deepseek, file, "text_recognition")
                pages = ocr.pages.map { it.trim() }.filter { it.isNotEmpty() }
                if (pages.isEmpty()) {
                    fail(task, "没有从 PDF 里识别到文字，可能是扫描件太模糊，或者这份文件不是教材。")
                    return
                }
                repo.updatePdfImportTask(task.id) {
                    it.copy(pages = pages, pageCount = pages.size)
                }
            }

            val ranges = PdfImportEngine.chunkRanges(pages.size)
            repo.updatePdfImportTask(task.id) {
                it.copy(status = "splitting", stageLabel = "正在拆分课文…", progressCurrent = 0, progressTotal = ranges.size, error = "")
            }
            val profile = aiClient.resolveProfile(settings, settings.routeText)
            val collected = mutableListOf<PdfImportLesson>()
            for ((index, range) in ranges.withIndex()) {
                repo.updatePdfImportTask(task.id) {
                    it.copy(progressCurrent = index + 1, stageLabel = "正在拆分课文 ${index + 1}/${ranges.size}")
                }
                PdfImportService.update(appContext, task.fileName, "正在拆分课文 ${index + 1}/${ranges.size}", index + 1, ranges.size)
                val prompt = PdfImportEngine.buildUserPrompt(pages.subList(range.first, range.last + 1), range.first)
                val raw = aiClient.callChatText(profile, PdfImportEngine.SYSTEM_PROMPT, prompt, maxTokens = 6000)
                collected += PdfImportEngine.parseLessons(raw, pages.size)
            }
            val merged = PdfImportEngine.mergeLessons(collected, pages.size)
            if (merged.isEmpty()) {
                fail(task, "没有找到课文。请确认这是语文教材，或者点「再试一次」。")
                return
            }
            repo.updatePdfImportTask(task.id) {
                it.copy(
                    lessons = merged,
                    status = "ready",
                    stageLabel = "找到 ${merged.size} 篇课文",
                    progressCurrent = 0,
                    progressTotal = 0
                )
            }
            PdfImportService.update(appContext, task.fileName, "找到 ${merged.size} 篇课文")
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            fail(task, "识别没有完成：${e.message ?: "网络或识别服务暂时不可用，请稍后再试"}")
        }
    }
}
