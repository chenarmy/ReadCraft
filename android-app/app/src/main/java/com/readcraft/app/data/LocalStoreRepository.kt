package com.readcraft.app.data

import android.content.Context
import com.readcraft.app.model.AppSettings
import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.HomeworkRecord
import com.readcraft.app.model.LibraryItem
import com.readcraft.app.model.LocalDatabaseSnapshot
import com.readcraft.app.model.PendingReadingError
import com.readcraft.app.model.PdfImportTask
import com.readcraft.app.model.RemoteCatalogSource
import com.readcraft.app.model.RecitationPack
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.concurrent.Executors
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class LocalStoreRepository(private val context: Context) {

    private val json = Json {
        prettyPrint = true
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    private val dbFile = File(context.filesDir, "readcraft_db.json")
    val imagesDir = File(context.filesDir, "images").apply { mkdirs() }
    val audioDir = File(context.filesDir, "audio").apply { mkdirs() }

    /**
     * 数据文件在后台线程按顺序写入（单线程队列，后写的覆盖先写的），不再在界面线程里整份重写。
     * 序列化也在后台做；快照是不可变数据，写入期间的界面改动会排在后面。
     * 必须声明在 _state 之前：初始化 _state 时就会用到它。
     */
    private val ioExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "ReadCraftDbWriter").apply { isDaemon = true }
    }

    private val _state = MutableStateFlow(loadInitial())
    val state: StateFlow<LocalDatabaseSnapshot> = _state.asStateFlow()

    private fun loadInitial(): LocalDatabaseSnapshot {
        if (dbFile.exists()) {
            runCatching {
                return json.decodeFromString<LocalDatabaseSnapshot>(dbFile.readText())
            }
            // 文件在但解析失败：不拿空数据覆盖它，保留原文件以便手动抢救
            return createSeedSnapshot()
        }
        val seeded = createSeedSnapshot()
        persist(seeded)
        return seeded
    }

    /** 全新安装从空列表开始：不再内置示例文章（v1.4 起由首次引导带用户去背诵库选第一篇） */
    private fun createSeedSnapshot(): LocalDatabaseSnapshot =
        LocalDatabaseSnapshot(articles = emptyList(), homeworks = emptyList(), settings = AppSettings())

    private fun persist(snapshot: LocalDatabaseSnapshot) {
        ioExecutor.execute {
            runCatching {
                val text = json.encodeToString(snapshot)
                val tmp = File(context.filesDir, "readcraft_db.json.tmp")
                tmp.writeText(text)
                if (!tmp.renameTo(dbFile)) {
                    // 个别文件系统上 rename 可能失败（目标被占用），退回直接写
                    dbFile.writeText(text)
                    tmp.delete()
                }
            }
        }
    }

    private fun update(block: (LocalDatabaseSnapshot) -> LocalDatabaseSnapshot) {
        val next = block(_state.value)
        _state.value = next
        persist(next)
    }

    fun upsertArticle(article: ArticleItem) {
        update { snap ->
            val exists = snap.articles.any { it.id == article.id }
            val nextList = if (exists) {
                snap.articles.map { if (it.id == article.id) article else it }
            } else {
                listOf(article) + snap.articles
            }
            snap.copy(articles = nextList)
        }
    }

    fun setArticleArchived(id: String, archived: Boolean) {
        val now = System.currentTimeMillis()
        update { snap ->
            snap.copy(
                articles = snap.articles.map {
                    if (it.id == id) it.copy(archived = archived, updatedAt = now) else it
                }
            )
        }
    }

    fun deleteArticle(id: String) {
        val target = _state.value.articles.firstOrNull { it.id == id }
        update { snap ->
            snap.copy(articles = snap.articles.filterNot { it.id == id })
        }
        target?.let { art ->
            // 朗读录音、错句验证录音与录文原图一并清理，避免内部存储只增不减
            art.sessions.forEach { deleteFileIfOwned(it.audioPath, audioDir) }
            art.pendingErrors.forEach { deleteFileIfOwned(it.lastAudioPath, audioDir) }
            deleteFileIfOwned(art.sourceImagePath, imagesDir)
        }
    }

    /**
     * 清理不再被任何数据引用的录音与图片（如识别完成后的裁剪图/原图、转写失败后遗弃的录音、
     * 被新一轮朗读替换掉的错句验证录音）。仅在 App 启动时调用一次，
     * 且只清理启动前就已存在的文件，不会误删刚进入的录文/录音流程正在使用的文件。
     */
    fun cleanupOrphanFiles() {
        val snap = _state.value
        val referenced = HashSet<String>()
        fun add(path: String) {
            if (path.isNotBlank()) referenced.add(File(path).absolutePath)
        }
        snap.articles.forEach { a ->
            add(a.sourceImagePath)
            a.sessions.forEach { add(it.audioPath) }
            a.pendingErrors.forEach { add(it.lastAudioPath) }
        }
        snap.homeworks.forEach { add(it.imagePath) }
        val cutoff = System.currentTimeMillis() - 60_000L
        for (dir in listOf(audioDir, imagesDir)) {
            dir.listFiles()?.forEach { f ->
                val isStale = f.lastModified() < cutoff
                if (f.isFile && isStale && f.absolutePath !in referenced) {
                    runCatching { f.delete() }
                }
            }
        }
    }

    private fun deleteFileIfOwned(path: String, dir: File) {
        if (path.isBlank()) return
        runCatching {
            val f = File(path)
            if (f.exists() && f.parentFile == dir) f.delete()
        }
    }

    fun upsertHomework(hw: HomeworkRecord) {
        update { snap ->
            val exists = snap.homeworks.any { it.id == hw.id }
            val nextList = if (exists) {
                snap.homeworks.map { if (it.id == hw.id) hw else it }
            } else {
                listOf(hw) + snap.homeworks
            }
            snap.copy(homeworks = nextList)
        }
    }

    fun deleteHomework(id: String) {
        val target = _state.value.homeworks.firstOrNull { it.id == id }
        update { snap ->
            snap.copy(homeworks = snap.homeworks.filterNot { it.id == id })
        }
        if (target != null && target.imagePath.isNotBlank()) {
            runCatching {
                val f = File(target.imagePath)
                if (f.exists() && f.parentFile == imagesDir) f.delete()
            }
        }
    }

    fun saveSettings(settings: AppSettings) {
        update { snap -> snap.copy(settings = settings) }
    }

    /** 读取内置背诵库（assets/recitation_pack.json，约 1.0MB，调用方应放在后台线程） */
    fun loadRecitationPack(): RecitationPack {
        val text = context.assets.open("recitation_pack.json").bufferedReader(Charsets.UTF_8).use { it.readText() }
        return json.decodeFromString<RecitationPack>(text)
    }

    fun upsertLibraryItem(item: LibraryItem) {
        update { snap ->
            val exists = snap.libraryItems.any { it.id == item.id }
            val next = if (exists) snap.libraryItems.map { if (it.id == item.id) item else it } else listOf(item) + snap.libraryItems
            snap.copy(libraryItems = next)
        }
    }

    fun deleteLibraryItem(id: String) {
        update { snap -> snap.copy(libraryItems = snap.libraryItems.filterNot { it.id == id }) }
    }

    fun upsertPdfImportTask(task: PdfImportTask) {
        update { snap ->
            val exists = snap.pdfImports.any { it.id == task.id }
            val next = if (exists) snap.pdfImports.map { if (it.id == task.id) task else it } else listOf(task) + snap.pdfImports
            snap.copy(pdfImports = next)
        }
    }

    fun updatePdfImportTask(id: String, block: (PdfImportTask) -> PdfImportTask) {
        update { snap ->
            snap.copy(pdfImports = snap.pdfImports.map { if (it.id == id) block(it).copy(updatedAt = System.currentTimeMillis()) else it })
        }
    }

    fun deletePdfImportTask(id: String) {
        update { snap -> snap.copy(pdfImports = snap.pdfImports.filterNot { it.id == id }) }
    }

    fun upsertRemoteCatalog(source: RemoteCatalogSource) {
        update { snap ->
            val exists = snap.remoteCatalogs.any { it.id == source.id }
            val next = if (exists) snap.remoteCatalogs.map { if (it.id == source.id) source else it } else listOf(source) + snap.remoteCatalogs
            snap.copy(remoteCatalogs = next)
        }
    }

    fun deleteRemoteCatalog(id: String) {
        update { snap -> snap.copy(remoteCatalogs = snap.remoteCatalogs.filterNot { it.id == id }) }
    }

    fun exportBackupJson(): String = json.encodeToString(_state.value)

    fun importBackupJson(raw: String): Boolean {
        return runCatching {
            val parsed = json.decodeFromString<LocalDatabaseSnapshot>(raw)
            _state.value = parsed
            persist(parsed)
            true
        }.getOrDefault(false)
    }

    fun newAudioFile(): File = File(audioDir, "rec_${System.currentTimeMillis()}.wav")

    fun newImageFile(prefix: String = "img"): File = File(imagesDir, "${prefix}_${System.currentTimeMillis()}.jpg")

    companion object {
        fun formatTime(ts: Long): String {
            return SimpleDateFormat("MM-dd HH:mm", Locale.getDefault()).format(Date(ts))
        }
    }
}
