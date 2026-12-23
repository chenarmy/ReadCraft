package com.readcraft.app.domain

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

    private fun encodePath(path: String): String =
        path.split('/').filter { it.isNotBlank() }
            .joinToString("/") { java.net.URLEncoder.encode(it, "UTF-8").replace("+", "%20") }

    private fun JsonObject.string(key: String): String = (this[key] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
    private fun JsonObject.long(key: String): Long = (this[key] as? JsonPrimitive)?.longOrNull ?: 0L
    private fun objString(obj: JsonObject, key: String): String? = (obj[key] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotBlank() }
    private fun objLong(obj: JsonObject, key: String): Long = (obj[key] as? JsonPrimitive)?.longOrNull ?: 0L
}
