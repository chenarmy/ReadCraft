package com.readcraft.app.data

import android.content.Context
import com.readcraft.app.domain.RemoteCatalogEngine
import com.readcraft.app.domain.RemoteCatalogItem
import com.readcraft.app.domain.RemoteCatalogListing
import com.readcraft.app.model.PdfImportTask
import com.readcraft.app.model.RemoteCatalogSource
import com.readcraft.app.pdf.PdfImportQueue
import com.readcraft.app.service.PdfImportService
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * 读取用户添加的网络目录，并把挑中的 PDF 下载到本机；目录和文件都由第三方提供。
 *
 * 下载在 Application 级作用域里跑，由前台服务保活：离开网络目录页、切到后台、锁屏都继续。
 * 任务记录从下载一开始就有（[PdfImportTask.status] = downloading），中途被杀掉下次启动接着下，
 * 不会留下没人认领的半截文件。
 */
object RemoteCatalogRepository {

    /** 识别服务一次处理不了的 PDF 大小上限；超过的不下载 */
    const val MAX_PDF_BYTES: Long = 100L * 1024 * 1024

    /** 下载失败后自动再试的间隔：最多试 3 次（第一次 + 再试 2 次） */
    private val RETRY_DELAYS_MS = longArrayOf(2_000L, 5_000L)

    private const val TOO_LARGE = "这个 PDF 超过 100 MB，识别服务一次处理不了，请换一份更小的。"
    private const val NETWORK_ERROR = "下载失败：网络连接中断，请检查网络后再试。"

    private val client = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS)
        .build()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var appContext: Context
    private lateinit var repo: LocalStoreRepository

    /** 正在进行的请求，按任务 id；删除任务时用它取消 */
    private val calls = ConcurrentHashMap<String, Call>()

    /** 每个下载中的任务的实时百分比（只在内存里，每 1% 更新）；落盘的进度在任务记录里，每 5% 写一次 */
    private val _progress = MutableStateFlow<Map<String, Int>>(emptyMap())
    val progress: StateFlow<Map<String, Int>> = _progress.asStateFlow()

    /** 此刻正在联网下载的任务 id（等着自动重试的不算）：界面据此区分「下载中」和「等待下载」 */
    private val _active = MutableStateFlow<Set<String>>(emptySet())
    val active: StateFlow<Set<String>> = _active.asStateFlow()

    /** 网络目录页是不是正在显示；在的话，下载并识别的任务下载完直接打开任务页 */
    var pageVisible: Boolean = false

    /** 下载完成时页面设置的回调（参数是任务 id），只在 [pageVisible] 为 true 时调用 */
    var onDownloadFinished: ((String) -> Unit)? = null

    fun install(context: Context, repository: LocalStoreRepository) {
        appContext = context.applicationContext
        repo = repository
        resumeInterrupted()
    }

    /** 拉取目录列表；地址不合法、网络失败、GitHub 限流都转成给家长看的提示 */
    suspend fun fetch(source: RemoteCatalogSource): RemoteCatalogListing = fetchUrl(source.url, source.title)

    suspend fun fetchUrl(rawUrl: String, fallbackTitle: String = ""): RemoteCatalogListing = withContext(Dispatchers.IO) {
        val url = RemoteCatalogEngine.normalizeSourceUrl(rawUrl)
        require(url.isNotBlank()) { "目录地址不对，请粘贴完整的 http(s) 地址。" }
        if (RemoteCatalogEngine.parseGithubWebUrl(url) != null) {
            // GitHub 网页目录：直接读网页里嵌入的目录数据，不走有 60 次/小时限制的 API
            val req = Request.Builder()
                .url(url)
                .header("Accept", "text/html")
                .header("User-Agent", "ReadCraft")
                .build()
            client.newCall(req).execute().use { resp ->
                val body = resp.body?.string().orEmpty()
                if (!resp.isSuccessful) {
                    error(
                        when (resp.code) {
                            429 -> "GitHub 访问太频繁，请过一会儿再试。"
                            404 -> "目录不存在，或者这个仓库不是公开的。"
                            in (500..599) -> "目录服务暂时不可用，请稍后再试。"
                            else -> "读取目录失败（${resp.code}），请检查地址。"
                        }
                    )
                }
                RemoteCatalogEngine.parseGithubTreeHtml(body, url)
                    ?: error("这个 GitHub 页面里没有读到目录数据，请确认地址是 tree 目录页。")
            }
        } else {
            val req = Request.Builder()
                .url(url)
                .header("Accept", "application/vnd.github+json")
                .header("User-Agent", "ReadCraft")
                .build()
            client.newCall(req).execute().use { resp ->
                val body = resp.body?.string().orEmpty()
                if (!resp.isSuccessful) {
                    error(
                        when (resp.code) {
                            403 -> "GitHub 接口请求太频繁，请过一会儿再试。"
                            404 -> "目录不存在，或者这个仓库不是公开的。"
                            in (500..599) -> "目录服务暂时不可用，请稍后再试。"
                            else -> "读取目录失败（${resp.code}），请检查地址。"
                        }
                    )
                }
                RemoteCatalogEngine.parseListing(body, url)
                    ?: error("这个地址不是 GitHub 目录，也不是我们支持的 JSON 索引。")
            }
        }
    }

    // ---------- 下载：记录先落地，再联网；失败自动重试；中途被杀下次启动接着下 ----------

    /**
     * 从目录里下载一份 PDF：先写一条「下载中」的任务，再开始下载。
     * [startAfterDownload] 为 true（用户点的「下载并识别」）时，下载完自动开始识别。
     */
    fun enqueueDownload(item: RemoteCatalogItem, startAfterDownload: Boolean): PdfImportTask {
        val now = System.currentTimeMillis()
        val task = PdfImportTask(
            id = "pdf_$now",
            fileName = item.name,
            filePath = pdfFile(appContext, "pdf_$now"),
            tag = RemoteCatalogEngine.tagFor(item.name),
            sourceUrl = item.url,
            startAfterDownload = startAfterDownload,
            status = "downloading",
            progressCurrent = 0,
            progressTotal = 100,
            stageLabel = "正在下载…",
            createdAt = now,
            updatedAt = now
        )
        repo.upsertPdfImportTask(task)
        launchDownload(task.id)
        return task
    }

    /**
     * 重新下载一条已有的任务（下载失败重试、PDF 不在了、用户主动重新下载），复用同一条记录。
     * 之前已经开始过识别的，下完自动接着识别。
     */
    fun redownload(task: PdfImportTask, startAfterDownload: Boolean = task.startAfterDownload || task.status in setOf("failed", "pending", "ocr", "splitting")) {
        if (task.sourceUrl.isBlank()) return
        if (task.status == "downloading") return
        partFile(task).delete()
        repo.updatePdfImportTask(task.id) {
            it.copy(
                status = "downloading",
                progressCurrent = 0,
                progressTotal = 100,
                stageLabel = "正在下载…",
                error = "",
                startAfterDownload = startAfterDownload
            )
        }
        launchDownload(task.id)
    }

    /** 删除一条任务和它的 PDF；还在下载的先停掉。识别进行中的不能删（调用方不会给出这个入口） */
    fun deleteTask(task: PdfImportTask) {
        calls[task.id]?.cancel()
        File(task.filePath).delete()
        partFile(task).delete()
        repo.deletePdfImportTask(task.id)
    }

    /** 任务的 PDF 还在不在（存在且不是空的） */
    fun pdfFileExists(task: PdfImportTask?): Boolean {
        if (task == null || task.filePath.isBlank()) return false
        val file = File(task.filePath)
        return file.exists() && file.length() > 0L
    }

    /**
     * App 启动时调用：上次没下完的接着下；已经下完、只是没来得及标记的补上标记。
     * 下载途中被杀掉时记录还停在 downloading，所以不会有文件没人认领。
     */
    private fun resumeInterrupted() {
        repo.state.value.pdfImports.filter { it.status == "downloading" }.forEach { task ->
            when {
                task.sourceUrl.isBlank() -> failDownload(task, "这条记录没有下载地址，请删除后重新下载。")
                pdfFileExists(task) -> scope.launch { finishDownload(task) }
                else -> {
                    partFile(task).delete()
                    launchDownload(task.id)
                }
            }
        }
    }

    private fun launchDownload(taskId: String) {
        PdfImportService.acquire(appContext)
        scope.launch {
            try {
                runDownload(taskId)
            } finally {
                _progress.update { it - taskId }
                PdfImportService.release(appContext)
            }
        }
    }

    /** 下载一条任务：失败按 [RETRY_DELAYS_MS] 自动重试，还不行才标记为下载失败 */
    private suspend fun runDownload(taskId: String) {
        var attempt = 0
        while (true) {
            val task = repo.state.value.pdfImports.firstOrNull { it.id == taskId } ?: return
            if (task.status != "downloading" || task.sourceUrl.isBlank()) return
            attempt++
            val outcome = runCatching { download(task) }
            val current = repo.state.value.pdfImports.firstOrNull { it.id == taskId } ?: return
            if (current.status != "downloading") return
            val failure = outcome.exceptionOrNull()
            if (failure == null) {
                finishDownload(current)
                return
            }
            val retryable = failure !is DownloadException || failure.retryable
            if (!retryable || attempt > RETRY_DELAYS_MS.size) {
                failDownload(current, failure.message ?: "下载失败，请稍后再试。")
                return
            }
            delay(RETRY_DELAYS_MS[attempt - 1])
        }
    }

    /** 下载成功：先标记 downloaded；用户点的是「下载并识别」就紧接着交给识别队列 */
    private fun finishDownload(task: PdfImportTask) {
        if (task.startAfterDownload) {
            repo.updatePdfImportTask(task.id) {
                it.copy(status = "pending", progressCurrent = 100, stageLabel = "等待识别…", error = "")
            }
            PdfImportQueue.kick()
            PdfImportService.notifyFinished(appContext, "《${task.fileName}》下载完成", "已开始识别课文，可以打开 App 查看")
        } else {
            repo.updatePdfImportTask(task.id) {
                it.copy(status = "downloaded", progressCurrent = 100, stageLabel = "下载成功", error = "")
            }
            PdfImportService.notifyFinished(appContext, "《${task.fileName}》下载完成", "已标记「已下载」，以后不用重复下载；随时可以识别成课文")
        }
        // 用户点的是「下载并识别」、而且网络目录页还开着时，直接打开任务页；「仅下载」的留在目录里继续挑
        if (task.startAfterDownload && pageVisible) onDownloadFinished?.invoke(task.id)
    }

    private fun failDownload(task: PdfImportTask, message: String) {
        partFile(task).delete()
        repo.updatePdfImportTask(task.id) {
            it.copy(status = "download_failed", error = message, stageLabel = "下载失败", progressCurrent = 0)
        }
        PdfImportService.notifyFinished(appContext, "《${task.fileName}》下载没有完成", message)
    }

    /** 下载到 `<filePath>.part`，完整下完才改名为 filePath；任何失败都不留下半截文件 */
    private suspend fun download(task: PdfImportTask): File = withContext(Dispatchers.IO) {
        val dest = File(task.filePath)
        dest.parentFile?.mkdirs()
        val part = partFile(task)
        part.delete()
        val call = client.newCall(Request.Builder().url(task.sourceUrl).header("User-Agent", "ReadCraft").build())
        calls[task.id] = call
        _active.update { it + task.id }
        val outcome = runCatching {
            call.execute().use { resp ->
                if (!resp.isSuccessful) {
                    throw DownloadException(httpErrorMessage(resp.code), retryable = resp.code >= 500 || resp.code == 429)
                }
                val body = resp.body ?: throw DownloadException("下载失败：文件是空的。", retryable = false)
                val total = body.contentLength()
                // 目录页面不给文件大小，所以先看响应头，下载途中再按实际字节数兜底
                if (total > MAX_PDF_BYTES) throw DownloadException(TOO_LARGE, retryable = false)
                var lastPercent = -1
                var done = 0L
                body.byteStream().use { input ->
                    part.outputStream().use { output ->
                        val buffer = ByteArray(32 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            output.write(buffer, 0, read)
                            done += read
                            if (done > MAX_PDF_BYTES) throw DownloadException(TOO_LARGE, retryable = false)
                            if (total > 0) {
                                val percent = (done * 100 / total).toInt().coerceIn(0, 100)
                                if (percent != lastPercent) {
                                    lastPercent = percent
                                    onProgress(task.id, task.fileName, percent)
                                }
                            }
                        }
                        output.flush()
                    }
                }
                if (done == 0L) throw DownloadException("下载到的文件是空的，请换一个试试。", retryable = false)
            }
            if (dest.exists()) dest.delete()
            if (!part.renameTo(dest)) {
                part.copyTo(dest, overwrite = true)
                part.delete()
            }
            dest
        }
        calls.remove(task.id)
        _active.update { it - task.id }
        if (outcome.isFailure) part.delete()
        // 网络中断、超时、被取消都是 IOException：统一成给家长看的话，并标成可以重试
        outcome.exceptionOrNull()?.let { if (it is IOException) throw DownloadException(NETWORK_ERROR, retryable = true) }
        outcome.getOrThrow()
    }

    /** 每 1% 更新内存里的进度；落盘每 5% 一次，通知栏每 10% 一次 */
    private fun onProgress(taskId: String, fileName: String, percent: Int) {
        _progress.update { it + (taskId to percent) }
        if (percent % 5 == 0) {
            scope.launch { repo.updatePdfImportTask(taskId) { if (it.progressCurrent == percent) it else it.copy(progressCurrent = percent) } }
        }
        if (percent % 10 == 0) {
            PdfImportService.update(appContext, "正在下载《$fileName》", "$percent%", percent, 100)
        }
    }

    private class DownloadException(message: String, val retryable: Boolean) : Exception(message)

    private fun httpErrorMessage(code: Int): String = when (code) {
        404 -> "文件不存在（404），可能已经从目录里移走了。"
        403 -> "没有权限下载这个文件（403）。"
        in (500..599) -> "下载服务暂时不可用（$code），请稍后再试。"
        else -> "下载失败（$code），请稍后再试。"
    }

    private fun partFile(task: PdfImportTask): File = File(task.filePath + ".part")

    private fun pdfFile(context: Context, taskId: String): String =
        File(File(context.filesDir, "pdf_imports").apply { mkdirs() }, "$taskId.pdf").absolutePath
}
