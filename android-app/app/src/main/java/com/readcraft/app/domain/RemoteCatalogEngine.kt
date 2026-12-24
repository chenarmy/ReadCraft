package com.readcraft.app.domain

import com.readcraft.app.model.PdfImportTask
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull

/** 网络目录里的一项：GitHub 目录、PDF 文件，或其他文件（界面不显示其他文件） */
data class RemoteCatalogItem(
    val name: String,
    val url: String,
    // dir | pdf
    val kind: String,
    val size: Long = 0
)

data class RemoteCatalogListing(
    val title: String,
    val sourceUrl: String,
    val items: List<RemoteCatalogItem>
)

/**
 * 网络目录的纯逻辑：GitHub 网页地址 → API 地址、目录 JSON → 条目、文件名 → 标签。
 * App 不内置任何教材目录；目录由用户自己添加，内容只在本机使用。
 */
object RemoteCatalogEngine {
    private val githubTree = Regex("^https?://github\\.com/([^/]+)/([^/]+?)(?:\\.git)?/tree/([^/]+)(?:/(.*))?$")
    private val githubRepo = Regex("^https?://github\\.com/([^/]+)/([^/]+?)(?:\\.git)?/?$")
    private val githubApi = Regex("^https?://api\\.github\\.com/repos/([^/]+)/([^/]+)/contents(/.*)?$")
    private val githubEmbedded = Regex("<script[^>]*data-target=\"react-app\\.embeddedData\"[^>]*>([\\s\\S]*?)</script>")

    /** GitHub 网页目录拆出来的定位信息：仓库、分支/提交、目录路径 */
    data class GithubWebRef(val owner: String, val repo: String, val ref: String, val path: String)

    /**
     * 把用户粘贴的地址规范化：
     * - GitHub 仓库根 → 默认分支的 tree/HEAD 页面；
     * - GitHub 网页目录保持网页地址（直接读网页里嵌入的目录数据，不走有限流的 API）；
     * - GitHub API 地址和其他 http(s) 地址原样保留；
     * - 不合法返回空串。
     */
    fun normalizeSourceUrl(raw: String): String {
        val url = raw.trim()
        if (!url.startsWith("http://", true) && !url.startsWith("https://", true)) return ""
        githubRepo.find(url)?.let { m ->
            val (owner, repo) = m.destructured
            return "https://github.com/$owner/$repo/tree/HEAD"
        }
        return url
    }

    /** 是不是 GitHub 网页目录（tree 页面）；是的话返回仓库/分支/路径 */
    fun parseGithubWebUrl(url: String): GithubWebRef? {
        val m = githubTree.find(url.trim()) ?: return null
        val (owner, repo, ref) = m.destructured
        val path = m.groupValues.getOrNull(4)?.trim('/')?.orEmpty().orEmpty()
        return GithubWebRef(owner = owner, repo = repo, ref = ref, path = path)
    }

    fun isGithubApiUrl(url: String): Boolean = githubApi.containsMatchIn(url.trim())

    /**
     * 解析 GitHub 网页目录里嵌入的目录数据（react-app.embeddedData）。
     * 网页里没有文件大小，所以 size 为 0；下载地址用 raw.githubusercontent.com 拼出来。
     */
    fun parseGithubTreeHtml(html: String, sourceUrl: String): RemoteCatalogListing? {
        val script = githubEmbedded.find(html)?.groupValues?.getOrNull(1)?.trim() ?: return null
        val jsonText = script.replace("&quot;", "\"").replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">")
        val root = runCatching { Json.parseToJsonElement(jsonText) }.getOrNull() as? JsonObject ?: return null
        val route = root["payload"]?.jsonObject?.get("codeViewTreeRoute")?.jsonObject ?: return null
        val refInfo = route["refInfo"]?.jsonObject
        val webRef = parseGithubWebUrl(sourceUrl)
        val owner = webRef?.owner ?: return null
        val repo = webRef?.repo ?: return null
        val ref = refInfo?.string("currentOid").orEmpty().ifBlank { refInfo?.string("name").orEmpty() }.ifBlank { webRef.ref.ifBlank { "HEAD" } }
        val items = mutableListOf<RemoteCatalogItem>()
        route["tree"]?.jsonObject?.get("items")?.jsonArray?.forEach { el ->
            val obj = el as? JsonObject ?: return@forEach
            val name = obj.string("name")
            val path = obj.string("path")
            val type = obj.string("contentType")
            if (name.isBlank() || path.isBlank()) return@forEach
            val encodedPath = encodePath(path)
            when (type) {
                "directory" -> items += RemoteCatalogItem(
                    name = name,
                    url = "https://github.com/$owner/$repo/tree/$ref/$encodedPath",
                    kind = "dir"
                )
                "file" -> if (name.lowercase().endsWith(".pdf")) {
                    items += RemoteCatalogItem(
                        name = name,
                        url = "https://raw.githubusercontent.com/$owner/$repo/$ref/$encodedPath",
                        kind = "pdf"
                    )
                }
            }
        }
        val refName = refInfo?.string("name").orEmpty()
        // 仓库根 tree/HEAD 页面里 refInfo.name 是 40 位提交号，不适合当标题
        val cleanRefName = if (Regex("^[0-9a-fA-F]{40}$").matches(refName)) "" else refName
        val title = webRef.path.split('/').filter { it.isNotBlank() }.lastOrNull()
            ?.let { runCatching { java.net.URLDecoder.decode(it, "UTF-8") }.getOrDefault(it) }
            .orEmpty()
            .ifBlank { cleanRefName }
            .ifBlank { hostOf(sourceUrl) }
        return RemoteCatalogListing(title = title, sourceUrl = sourceUrl, items = items)
    }

    /** 解析目录：GitHub contents API 的数组，或 {"name": "...", "items": [...]} / [...] 形式的 JSON 索引 */
    fun parseListing(json: String, sourceUrl: String): RemoteCatalogListing? {
        val root = runCatching { Json.parseToJsonElement(json) }.getOrNull() ?: return null
        val items = mutableListOf<RemoteCatalogItem>()
        var title = ""
        when (root) {
            is JsonArray -> {
                root.forEach { el ->
                    val obj = el as? JsonObject ?: return@forEach
                    // 有 type 字段的是 GitHub contents API 的条目；没有的是 JSON 索引里的文件
                    if (!obj.containsKey("type")) {
                        val name = objString(obj, "title") ?: objString(obj, "name") ?: return@forEach
                        val url = objString(obj, "url") ?: return@forEach
                        if (url.lowercase().endsWith(".pdf")) {
                            items += RemoteCatalogItem(name = name, url = url, kind = "pdf", size = objLong(obj, "size"))
                        }
                        return@forEach
                    }
                    val name = obj.string("name")
                    val type = obj.string("type")
                    val url = obj.string("url")
                    if (name.isBlank() || url.isBlank()) return@forEach
                    if (type == "dir") {
                        items += RemoteCatalogItem(name = name, url = url, kind = "dir")
                    } else if (type == "file" && name.lowercase().endsWith(".pdf")) {
                        val download = obj.string("download_url").ifBlank { url }
                        items += RemoteCatalogItem(
                            name = name,
                            url = download,
                            kind = "pdf",
                            size = obj.long("size")
                        )
                    }
                }
            }
            is JsonObject -> {
                title = objString(root, "name") ?: objString(root, "title") ?: ""
                val array = (root["items"] as? JsonArray) ?: return null
                array.forEach { el ->
                    val obj = el as? JsonObject ?: return@forEach
                    val name = objString(obj, "title") ?: objString(obj, "name") ?: return@forEach
                    val url = objString(obj, "url") ?: return@forEach
                    if (url.lowercase().endsWith(".pdf")) {
                        items += RemoteCatalogItem(name = name, url = url, kind = "pdf", size = objLong(obj, "size"))
                    }
                }
            }
            else -> return null
        }
        return RemoteCatalogListing(title = title.ifBlank { hostOf(sourceUrl) }, sourceUrl = sourceUrl, items = items)
    }

    fun hostOf(url: String): String = runCatching { java.net.URI(url).host }.getOrNull().orEmpty()

    fun displaySize(bytes: Long): String = when {
        bytes >= 1024L * 1024L -> String.format("%.1f MB", bytes / 1024.0 / 1024.0)
        bytes >= 1024L -> "${bytes / 1024} KB"
        bytes > 0 -> "$bytes B"
        else -> ""
    }

    fun tagFor(fileName: String): String = PdfImportEngine.tagFromFileName(fileName)

    // ---------- 下载与识别的每一步：下载过一次的 PDF 不再下载第二次 ----------

    /** GitHub 的文件下载地址：raw.githubusercontent.com/owner/repo/<分支或提交号>/路径 */
    private val githubRaw = Regex("^https?://raw\\.githubusercontent\\.com/([^/]+)/([^/]+)(?:/(.*))?$")
    private val commitSha = Regex("^[0-9a-fA-F]{40}$")

    /** GitHub raw 地址拆出来的部分：path 已经去掉提交号、逐段解码 */
    private data class GithubRawFile(val owner: String, val repo: String, val path: String, val pinnedByCommit: Boolean)

    /**
     * 两个地址是不是同一份远程文件。
     * - 都是 GitHub raw 地址：只看仓库和路径。按提交号固定的地址（目录页面给的都是这种）去掉提交号再比；
     *   另一边是分支名（接口或 JSON 索引给的）时，分支名只占一段，去掉这一段再比；
     * - 其他地址：去掉 # 后面部分后完全相同才算同一个；任一为空则不是。
     */
    fun isSameRemoteFile(a: String, b: String): Boolean {
        val ua = a.trim()
        val ub = b.trim()
        if (ua.isBlank() || ub.isBlank()) return false
        val files = listOfNotNull(githubRawFile(ua), githubRawFile(ub))
        if (files.size == 2) {
            val (first, second) = files
            if (!first.owner.equals(second.owner, true) || !first.repo.equals(second.repo, true)) return false
            if (first.path == second.path) return true
            val pinnedIndex = files.indexOfFirst { it.pinnedByCommit }
            if (pinnedIndex < 0) return false
            val pinned = files[pinnedIndex]
            val branched = files[1 - pinnedIndex]
            return !branched.pinnedByCommit && branched.path.substringAfter('/', "") == pinned.path
        }
        if (githubRaw.containsMatchIn(ua) || githubRaw.containsMatchIn(ub)) return false
        return ua.substringBefore('#') == ub.substringBefore('#')
    }

    private fun githubRawFile(url: String): GithubRawFile? {
        val m = githubRaw.find(url) ?: return null
        val (owner, repo, rest) = m.destructured
        val segments = rest.split('/').filter { it.isNotBlank() }
        val pinned = segments.firstOrNull()?.let { commitSha.matches(it) } == true
        val path = (if (pinned) segments.drop(1) else segments).joinToString("/") { decodeSegment(it) }
        return GithubRawFile(owner = owner, repo = repo, path = path, pinnedByCommit = pinned)
    }

    private fun decodeSegment(segment: String): String =
        runCatching { java.net.URLDecoder.decode(segment.replace("+", "%2B"), "UTF-8") }.getOrDefault(segment)

    /**
     * 目录里的这一项对应的识别任务（一份 PDF 一条，重新下载、重试都复用它），新的在前：
     * 按下载地址找；旧版本建的任务（和本机选的文件）没记地址，按文件名找。
     */
    fun findItemTask(tasks: List<PdfImportTask>, item: RemoteCatalogItem): PdfImportTask? =
        // 先按下载地址找（新的在前）；旧版本建的任务没记地址，再按文件名找
        tasks.firstOrNull { it.sourceUrl.isNotBlank() && isSameRemoteFile(it.sourceUrl, item.url) }
            ?: tasks.firstOrNull { it.sourceUrl.isBlank() && it.fileName == item.name }

    /** 目录里一项处在哪一步 */
    enum class ItemState { NOT_DOWNLOADED, DOWNLOADING, DOWNLOADED, RECOGNIZING, RECOGNIZED, RECOGNIZE_FAILED, DOWNLOAD_FAILED, FILE_MISSING }

    /**
     * 一项现在处在哪一步。[fileExists]：任务的 PDF 还在不在（存在且不是空的）。
     * 识别失败且 PDF 不在了、又有下载地址时是 FILE_MISSING（要重新下载）；本机选的文件没有下载地址，只能删除记录，按识别失败处理。
     */
    fun itemState(task: PdfImportTask?, fileExists: Boolean): ItemState = when {
        task == null -> ItemState.NOT_DOWNLOADED
        task.status == "downloading" -> ItemState.DOWNLOADING
        task.status == "download_failed" -> ItemState.DOWNLOAD_FAILED
        task.status == "failed" && !fileExists && task.sourceUrl.isNotBlank() -> ItemState.FILE_MISSING
        task.status in setOf("pending", "ocr", "splitting", "importing") -> ItemState.RECOGNIZING
        task.status in setOf("ready", "done") -> ItemState.RECOGNIZED
        task.status == "failed" -> ItemState.RECOGNIZE_FAILED
        else -> ItemState.DOWNLOADED
    }

    /** PDF 已经在这台设备上（之后识别的每一步都算已下载）；数「已下载 N/M」用 */
    fun isDownloaded(state: ItemState): Boolean =
        state in setOf(ItemState.DOWNLOADED, ItemState.RECOGNIZING, ItemState.RECOGNIZED, ItemState.RECOGNIZE_FAILED)

    /** 识别失败的原因：有些原因本身已经写着「识别没有完成：」，标题就是这句话时把它去掉，免得重复两遍 */
    fun recognizeFailureReason(error: String): String = error.removePrefix("识别没有完成：")

    /** 目录弹窗里对识别失败的完整说法：原因里没有「识别没有完成」时补上 */
    fun recognizeFailureDetail(error: String): String =
        if (error.startsWith("识别没有完成")) error else "识别没有完成：${error.ifBlank { "请再试一次。" }}"

    private fun encodePath(path: String): String =
        path.split('/').filter { it.isNotBlank() }
            .joinToString("/") { java.net.URLEncoder.encode(it, "UTF-8").replace("+", "%20") }

    private fun JsonObject.string(key: String): String = (this[key] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
    private fun JsonObject.long(key: String): Long = (this[key] as? JsonPrimitive)?.longOrNull ?: 0L
    private fun objString(obj: JsonObject, key: String): String? = (obj[key] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotBlank() }
    private fun objLong(obj: JsonObject, key: String): Long = (obj[key] as? JsonPrimitive)?.longOrNull ?: 0L
}
