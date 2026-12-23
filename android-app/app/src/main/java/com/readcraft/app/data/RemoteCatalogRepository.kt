package com.readcraft.app.data

import com.readcraft.app.domain.RemoteCatalogEngine
import com.readcraft.app.domain.RemoteCatalogListing
import com.readcraft.app.model.RemoteCatalogSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.util.concurrent.TimeUnit

/** 读取用户添加的网络目录，并把选中的 PDF 下载到本机；目录和文件都由第三方提供 */
class RemoteCatalogRepository {

    private val client = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(60, TimeUnit.SECONDS)
        .writeTimeout(60, TimeUnit.SECONDS)
        .build()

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

    /** 下载 PDF 到 [dest]；每 1% 回调一次进度（0..100） */
    suspend fun download(url: String, dest: File, onProgress: (Int) -> Unit): File = withContext(Dispatchers.IO) {
        dest.parentFile?.mkdirs()
        if (dest.exists()) dest.delete()
        val req = Request.Builder().url(url).header("User-Agent", "ReadCraft").build()
        client.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) error("下载失败（${resp.code}），请稍后再试。")
            val body = resp.body ?: error("下载失败：文件是空的。")
            val total = body.contentLength()
            var lastPercent = -1
            body.byteStream().use { input ->
                dest.outputStream().use { output ->
                    val buffer = ByteArray(32 * 1024)
                    var read: Int
                    var done = 0L
                    while (input.read(buffer).also { read = it } >= 0) {
                        output.write(buffer, 0, read)
                        done += read
                        if (total > 0) {
                            val percent = (done * 100 / total).toInt().coerceIn(0, 100)
                            if (percent != lastPercent) {
                                lastPercent = percent
                                onProgress(percent)
                            }
                        }
                    }
                    output.flush()
                }
            }
            if (dest.length() == 0L) error("下载到的文件是空的，请换一个试试。")
        }
        dest
    }
}
