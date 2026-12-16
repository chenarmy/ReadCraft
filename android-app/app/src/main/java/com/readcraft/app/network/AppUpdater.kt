package com.readcraft.app.network

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.widget.Toast
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.TimeUnit

data class AppUpdateInfo(
    val version: String,
    val tag: String,
    val releaseNotes: String,
    val downloadUrl: String,
    val releasePageUrl: String,
    val hasUpdate: Boolean
)

object VersionUtils {
    const val REPO_OWNER = "chenarmy"
    const val REPO_NAME = "ReadCraft"
    const val VERSION_MANIFEST_URL =
        "https://github.com/$REPO_OWNER/$REPO_NAME/releases/latest/download/version.json"
    const val GITHUB_LATEST_API_URL =
        "https://api.github.com/repos/$REPO_OWNER/$REPO_NAME/releases/latest"
    const val RELEASES_PAGE_URL =
        "https://github.com/$REPO_OWNER/$REPO_NAME/releases"

    fun normalizeVersion(raw: String): String {
        return raw.trim().removePrefix("v").removePrefix("V").substringBefore("-").trim()
    }

    fun compareVersions(v1: String, v2: String): Int {
        val p1 = normalizeVersion(v1).split('.').map { it.toIntOrNull() ?: 0 }
        val p2 = normalizeVersion(v2).split('.').map { it.toIntOrNull() ?: 0 }
        val len = maxOf(p1.size, p2.size)
        for (i in 0 until len) {
            val a = p1.getOrElse(i) { 0 }
            val b = p2.getOrElse(i) { 0 }
            if (a != b) return a.compareTo(b)
        }
        return 0
    }

    fun isNewerVersion(remoteVersion: String, localVersion: String): Boolean {
        return compareVersions(remoteVersion, localVersion) > 0
    }

    fun applyProxyPrefix(url: String, proxyPrefix: String): String {
        val cleanProxy = proxyPrefix.trim()
        if (cleanProxy.isEmpty() || !url.startsWith("https://github.com/")) {
            return url
        }
        val normalized = if (cleanProxy.endsWith("/")) cleanProxy else "$cleanProxy/"
        return normalized + url
    }
}

class AppUpdater(private val context: Context) {

    private val json = Json { ignoreUnknownKeys = true }

    private val client = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(120, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    fun currentVersionName(): String {
        return runCatching {
            val info = context.packageManager.getPackageInfo(context.packageName, 0)
            info.versionName.orEmpty().ifBlank { "1.0.0" }
        }.getOrDefault("1.0.0")
    }

    suspend fun checkForUpdate(proxyPrefix: String = ""): AppUpdateInfo = withContext(Dispatchers.IO) {
        val localVer = currentVersionName()

        // 1) 优先读取 GitHub Releases 静态 version.json（走 CDN，无 60次/小时 API 限流）
        val manifestUrl = VersionUtils.applyProxyPrefix(VersionUtils.VERSION_MANIFEST_URL, proxyPrefix)
        val manifestResult = runCatching { fetchText(manifestUrl) }.getOrNull()
        if (!manifestResult.isNullOrBlank()) {
            val parsed = parseManifestJson(manifestResult, localVer)
            if (parsed != null) return@withContext parsed
        }

        // 2) 回退读取 GitHub Releases Latest API
        val apiRaw = fetchText(VersionUtils.GITHUB_LATEST_API_URL)
        parseGithubApiJson(apiRaw, localVer)
            ?: error("未能解析最新版本信息，请稍后重试")
    }

    suspend fun downloadApk(
        downloadUrl: String,
        proxyPrefix: String = "",
        onProgress: (Int) -> Unit
    ): File = withContext(Dispatchers.IO) {
        val finalUrl = VersionUtils.applyProxyPrefix(downloadUrl, proxyPrefix)
        val req = Request.Builder()
            .url(finalUrl)
            .header("User-Agent", "ReadCraft-Android/${currentVersionName()}")
            .get()
            .build()

        val updatesDir = File(context.cacheDir, "updates").apply { mkdirs() }
        val tmpFile = File(updatesDir, "ReadCraft-update.apk.tmp")
        val targetFile = File(updatesDir, "ReadCraft-update.apk")

        client.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) error("下载失败 (HTTP ${resp.code})")
            val body = resp.body ?: error("安装包内容为空")
            val totalBytes = body.contentLength()
            var downloaded = 0L
            var lastPct = -1

            body.byteStream().use { input ->
                FileOutputStream(tmpFile).use { output ->
                    val buffer = ByteArray(16 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        output.write(buffer, 0, read)
                        downloaded += read
                        if (totalBytes > 0) {
                            val pct = ((downloaded * 100L) / totalBytes).toInt().coerceIn(0, 100)
                            if (pct != lastPct) {
                                lastPct = pct
                                onProgress(pct)
                            }
                        }
                    }
                    output.flush()
                }
            }
        }
        if (targetFile.exists()) targetFile.delete()
        if (!tmpFile.renameTo(targetFile)) {
            tmpFile.copyTo(targetFile, overwrite = true)
            tmpFile.delete()
        }
        onProgress(100)
        targetFile
    }

    /**
     * 调起系统安装器安装 APK；若未授予「安装未知应用」权限则先引导前往系统开关
     */
    fun installApk(apkFile: File): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !context.packageManager.canRequestPackageInstalls()) {
            Toast.makeText(context, "请先开启「允许安装未知来源应用」，返回后再次点击安装", Toast.LENGTH_LONG).show()
            val permIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${context.packageName}")
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(permIntent)
            return false
        }

        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", apkFile)
        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(installIntent)
        return true
    }

    fun openUrlInBrowser(url: String) {
        runCatching {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
        }
    }

    private fun fetchText(url: String): String {
        val req = Request.Builder()
            .url(url)
            .header("User-Agent", "ReadCraft-Android/${currentVersionName()}")
            .header("Accept", "application/json")
            .get()
            .build()
        client.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) error("检查更新失败 (HTTP ${resp.code})")
            return resp.body?.string()?.trim().orEmpty()
        }
    }

    private fun parseManifestJson(raw: String, localVer: String): AppUpdateInfo? {
        return runCatching {
            val obj = json.parseToJsonElement(raw).jsonObject
            val remoteVer = obj.str("version").ifBlank { obj.str("tag") }
            if (remoteVer.isBlank()) return@runCatching null
            val tag = obj.str("tag").ifBlank { "v${VersionUtils.normalizeVersion(remoteVer)}" }
            val notes = obj.str("releaseNotes").ifBlank { "包含功能优化与问题修复。" }
            val releasePage = obj.str("releasePageUrl").ifBlank { "${VersionUtils.RELEASES_PAGE_URL}/tag/$tag" }
            val androidObj = obj["android"] as? JsonObject
            val apkUrl = androidObj?.str("apkUrl").orEmpty().ifBlank { releasePage }
            AppUpdateInfo(
                version = VersionUtils.normalizeVersion(remoteVer),
                tag = tag,
                releaseNotes = notes,
                downloadUrl = apkUrl,
                releasePageUrl = releasePage,
                hasUpdate = VersionUtils.isNewerVersion(remoteVer, localVer)
            )
        }.getOrNull()
    }

    private fun parseGithubApiJson(raw: String, localVer: String): AppUpdateInfo? {
        return runCatching {
            val obj = json.parseToJsonElement(raw).jsonObject
            val tag = obj.str("tag_name")
            if (tag.isBlank()) return@runCatching null
            val notes = obj.str("body").ifBlank { "包含功能优化与问题修复。" }
            val htmlUrl = obj.str("html_url").ifBlank { VersionUtils.RELEASES_PAGE_URL }
            val assets = obj["assets"] as? JsonArray
            val apkUrl = assets?.firstOrNull { el ->
                val name = (el as? JsonObject)?.str("name").orEmpty().lowercase()
                name.endsWith(".apk")
            }?.jsonObject?.str("browser_download_url").orEmpty().ifBlank { htmlUrl }
            AppUpdateInfo(
                version = VersionUtils.normalizeVersion(tag),
                tag = tag,
                releaseNotes = notes,
                downloadUrl = apkUrl,
                releasePageUrl = htmlUrl,
                hasUpdate = VersionUtils.isNewerVersion(tag, localVer)
            )
        }.getOrNull()
    }

    private fun JsonObject.str(key: String): String {
        val p = this[key] as? JsonPrimitive
        return p?.contentOrNull?.trim().orEmpty()
    }
}
