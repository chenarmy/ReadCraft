package com.readcraft.app.network

import android.util.Base64
import com.readcraft.app.audio.WavHeaderUtils
import com.readcraft.app.model.AppSettings
import com.readcraft.app.model.HomeworkQuestionItem
import com.readcraft.app.model.HomeworkRecord
import com.readcraft.app.model.LlmProfile
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.TimeUnit

data class OcrResult(val pages: List<String>, val fullText: String)
data class VisionArticleResult(val title: String, val lang: String, val content: String)
data class HomeworkGradeResult(
    val subject: String,
    val title: String,
    val summary: String,
    val ocrText: String,
    val modelUsed: String,
    val items: List<HomeworkQuestionItem>
)

object ApiUrlUtils {
    fun chatCompletionsUrl(baseUrl: String): String {
        val clean = baseUrl.trim().trimEnd('/')
        return when {
            clean.endsWith("/chat/completions") -> clean
            clean.endsWith("/v4") || clean.endsWith("/v1") -> "$clean/chat/completions"
            else -> "$clean/v1/chat/completions"
        }
    }

    fun deepSeekToolUrl(baseUrl: String, toolPath: String): String {
        val clean = baseUrl.trim().trimEnd('/')
        return if (clean.endsWith("/v1")) "$clean$toolPath" else "$clean/v1$toolPath"
    }

    fun extractJsonBlock(raw: String): String {
        var text = raw.trim()
        // 优先提取 Markdown 代码块中的内容（即使代码块前后带有说明文字）
        val fenceRegex = Regex("```(?:json|JSON)?\\s*([\\s\\S]*?)```")
        val fenceMatch = fenceRegex.find(text)
        if (fenceMatch != null) {
            text = fenceMatch.groupValues[1].trim()
        } else {
            if (text.startsWith("```json", ignoreCase = true)) text = text.substring(7)
            else if (text.startsWith("```")) text = text.substring(3)
            if (text.endsWith("```")) text = text.removeSuffix("```")
            text = text.trim()
        }
        val firstObj = text.indexOf('{')
        val firstArr = text.indexOf('[')
        val start = when {
            firstObj >= 0 && firstArr >= 0 -> minOf(firstObj, firstArr)
            firstObj >= 0 -> firstObj
            firstArr >= 0 -> firstArr
            else -> -1
        }
        if (start < 0) return text
        val openChar = text[start]
        val closeChar = if (openChar == '{') '}' else ']'
        val end = text.lastIndexOf(closeChar)
        return if (end > start) text.substring(start, end + 1) else text.substring(start)
    }

    /**
     * 修复大模型 JSON 中常见的非标准转义（如数学 LaTeX \frac、\times、\sqrt）、字符串内未转义换行和尾逗号
     */
    fun repairJsonString(input: String): String {
        val sb = StringBuilder(input.length + 32)
        var inString = false
        var i = 0
        while (i < input.length) {
            val ch = input[i]
            if (!inString) {
                if (ch == '"') inString = true
                sb.append(ch)
                i++
                continue
            }
            when (ch) {
                '"' -> {
                    inString = false
                    sb.append(ch)
                    i++
                }
                '\n' -> {
                    sb.append("\\n")
                    i++
                }
                '\r' -> {
                    i++
                }
                '\t' -> {
                    sb.append("\\t")
                    i++
                }
                '\\' -> {
                    if (i + 1 >= input.length) {
                        sb.append("\\\\")
                        i++
                    } else {
                        val next = input[i + 1]
                        val isLatexCmd = (next == 'f' && input.startsWith("\\frac", i)) ||
                            (next == 't' && (input.startsWith("\\times", i) || input.startsWith("\\text", i) || input.startsWith("\\theta", i) || input.startsWith("\\tau", i))) ||
                            (next == 'b' && (input.startsWith("\\beta", i) || input.startsWith("\\bar", i))) ||
                            (next == 'r' && (input.startsWith("\\right", i) || input.startsWith("\\rho", i))) ||
                            (next == 'n' && (input.startsWith("\\nabla", i) || input.startsWith("\\neq", i) || input.startsWith("\\nu", i)))
                        val validSimpleEscape = next == '"' || next == '\\' || next == '/' ||
                            next == 'b' || next == 'f' || next == 'n' || next == 'r' || next == 't'
                        val validUnicode = next == 'u' && i + 5 < input.length &&
                            input.substring(i + 2, i + 6).all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }

                        if (!isLatexCmd && (validSimpleEscape || validUnicode)) {
                            sb.append('\\').append(next)
                            i += 2
                        } else {
                            sb.append("\\\\")
                            i++
                        }
                    }
                }
                else -> {
                    sb.append(ch)
                    i++
                }
            }
        }
        return sb.toString().replace(Regex(",\\s*([}\\]])"), "$1")
    }
}

object HomeworkJsonParser {
    private val lenientJson = Json {
        ignoreUnknownKeys = true
        isLenient = true
    }

    fun parseHomeworkResult(
        raw: String,
        fallbackSubject: String,
        ocrText: String,
        modelUsed: String,
        now: Long = System.currentTimeMillis()
    ): HomeworkGradeResult {
        val candidate = ApiUrlUtils.extractJsonBlock(raw)
        val repaired = ApiUrlUtils.repairJsonString(candidate)

        val direct = parseElementToResult(candidate, fallbackSubject, ocrText, modelUsed, now)
            ?: parseElementToResult(repaired, fallbackSubject, ocrText, modelUsed, now)
        if (direct != null) return direct

        // 若因 max_tokens 截断导致尾部未闭合，抢救已完整输出的单个题目对象
        val salvaged = salvageTruncatedJson(repaired, fallbackSubject, ocrText, modelUsed, now)
        if (salvaged != null) return salvaged

        // 兜底：绝对不把原始 JSON 文本直接塞进解析
        val readable = formatReadableFallback(raw)
        return HomeworkGradeResult(
            subject = fallbackSubject,
            title = "${fallbackSubject}作业批改结果",
            summary = "已完成智能批改，请核对下方解析内容。",
            ocrText = ocrText,
            modelUsed = modelUsed,
            items = listOf(
                HomeworkQuestionItem(
                    id = "hwi_${now}_0",
                    no = "完整批改报告",
                    question = "本次作业批改汇总",
                    userAnswer = "-",
                    correctAnswer = "-",
                    status = "PARTIAL",
                    explanation = readable,
                    knowledge = fallbackSubject
                )
            )
        )
    }

    /**
     * 兼容历史已落库的旧记录：若某条旧记录的解析里存了原始 JSON，则在展示时自动还原成结构化分题列表
     */
    fun rescueRecordIfNeeded(record: HomeworkRecord): HomeworkRecord {
        if (record.items.size == 1) {
            val exp = record.items[0].explanation.trim()
            if (looksLikeJsonPayload(exp)) {
                val parsed = parseHomeworkResult(
                    raw = exp,
                    fallbackSubject = record.subject,
                    ocrText = record.ocrText,
                    modelUsed = record.modelUsed,
                    now = record.createdAt
                )
                return record.copy(
                    subject = parsed.subject.ifBlank { record.subject },
                    title = parsed.title.ifBlank { record.title },
                    summary = parsed.summary.ifBlank { record.summary },
                    items = parsed.items
                )
            }
        }
        val cleaned = record.items.map { item ->
            val sanitized = sanitizeExplanationForDisplay(item.explanation)
            if (sanitized != item.explanation) item.copy(explanation = sanitized) else item
        }
        return record.copy(
            summary = sanitizeExplanationForDisplay(record.summary),
            items = cleaned
        )
    }

    fun sanitizeExplanationForDisplay(text: String): String {
        val trimmed = text.trim()
        if (trimmed.isEmpty()) return ""
        if (!looksLikeJsonPayload(trimmed)) return trimmed

        val extracted = ApiUrlUtils.extractJsonBlock(trimmed)
        val repaired = ApiUrlUtils.repairJsonString(extracted)
        val el = runCatching { lenientJson.parseToJsonElement(extracted) }.getOrNull()
            ?: runCatching { lenientJson.parseToJsonElement(repaired) }.getOrNull()
        if (el != null) {
            val formatted = formatJsonElementHumanReadable(el)
            if (formatted.isNotBlank()) return formatted
        }
        return formatReadableFallback(trimmed)
    }

    private fun looksLikeJsonPayload(text: String): Boolean {
        val t = text.trim()
        return t.startsWith("{") || t.startsWith("[") ||
            t.startsWith("```json", ignoreCase = true) ||
            (t.contains("\"items\"") && t.contains("\"explanation\"")) ||
            (t.contains("\"question\"") && t.contains("\"correctAnswer\""))
    }

    private fun parseElementToResult(
        jsonText: String,
        fallbackSubject: String,
        ocrText: String,
        modelUsed: String,
        now: Long
    ): HomeworkGradeResult? {
        val el = runCatching { lenientJson.parseToJsonElement(jsonText) }.getOrNull() ?: return null
        return when (el) {
            is JsonObject -> {
                val subject = el.readableStr("subject", fallbackSubject)
                val title = el.readableStr("title", "${subject}作业批改")
                val summary = el.readableStr("summary", "批改完成，请逐题核对解析。")
                val arr = (el["items"] ?: el["questions"] ?: el["results"] ?: el["problems"]) as? JsonArray
                val items = arr?.mapIndexedNotNull { idx, itemEl ->
                    (itemEl as? JsonObject)?.let { parseSingleItem(it, idx, subject, now) }
                }.orEmpty()
                if (items.isNotEmpty()) {
                    HomeworkGradeResult(subject, title, summary, ocrText, modelUsed, items)
                } else if (el["question"] != null || el["explanation"] != null || el["analysis"] != null) {
                    HomeworkGradeResult(subject, title, summary, ocrText, modelUsed, listOf(parseSingleItem(el, 0, subject, now)))
                } else null
            }
            is JsonArray -> {
                val items = el.mapIndexedNotNull { idx, itemEl ->
                    (itemEl as? JsonObject)?.let { parseSingleItem(it, idx, fallbackSubject, now) }
                }
                if (items.isNotEmpty()) {
                    HomeworkGradeResult(fallbackSubject, "${fallbackSubject}作业批改", "批改完成，共识别 ${items.size} 题。", ocrText, modelUsed, items)
                } else null
            }
            else -> null
        }
    }

    private fun parseSingleItem(it: JsonObject, idx: Int, subject: String, now: Long): HomeworkQuestionItem {
        val stRaw = it.readableStr("status", "WRONG").uppercase()
        val st = when {
            stRaw.contains("CORRECT") || stRaw == "RIGHT" || stRaw == "PASS" || stRaw == "正确" -> "CORRECT"
            stRaw.contains("PARTIAL") || stRaw.contains("HALF") || stRaw.contains("部分") -> "PARTIAL"
            else -> "WRONG"
        }
        val rawExp = it.firstReadable(listOf("explanation", "analysis", "reason", "detail", "solution"), "")
        val cleanExp = sanitizeExplanationForDisplay(rawExp).ifBlank { "请核对参考答案与解题步骤。" }
        return HomeworkQuestionItem(
            id = "hwi_${now}_$idx",
            no = it.firstReadable(listOf("no", "number", "index"), "第 ${idx + 1} 题"),
            question = it.firstReadable(listOf("question", "stem", "title", "content"), "第 ${idx + 1} 题"),
            userAnswer = it.firstReadable(listOf("userAnswer", "user_answer", "studentAnswer", "student_answer"), "未识别到作答"),
            correctAnswer = it.firstReadable(listOf("correctAnswer", "correct_answer", "answer", "referenceAnswer"), "-"),
            status = st,
            explanation = cleanExp,
            knowledge = it.firstReadable(listOf("knowledge", "knowledgePoint", "topic"), subject)
        )
    }

    private fun salvageTruncatedJson(
        text: String,
        fallbackSubject: String,
        ocrText: String,
        modelUsed: String,
        now: Long
    ): HomeworkGradeResult? {
        val subject = extractJsonFieldByRegex(text, "subject").ifBlank { fallbackSubject }
        val title = extractJsonFieldByRegex(text, "title").ifBlank { "${subject}作业批改" }
        val summary = extractJsonFieldByRegex(text, "summary").ifBlank { "批改完成，已解析出以下题目。" }

        val itemsKeyIdx = listOf("\"items\"", "\"questions\"", "\"results\"")
            .map { text.indexOf(it) }
            .firstOrNull { it >= 0 } ?: return null
        val arrStart = text.indexOf('[', itemsKeyIdx)
        if (arrStart < 0) return null

        val items = mutableListOf<HomeworkQuestionItem>()
        var i = arrStart + 1
        var depth = 0
        var objStart = -1
        var inStr = false
        var escaped = false

        while (i < text.length) {
            val ch = text[i]
            if (inStr) {
                if (escaped) escaped = false
                else if (ch == '\\') escaped = true
                else if (ch == '"') inStr = false
            } else {
                when (ch) {
                    '"' -> inStr = true
                    '{' -> {
                        if (depth == 0) objStart = i
                        depth++
                    }
                    '}' -> {
                        if (depth > 0) {
                            depth--
                            if (depth == 0 && objStart >= 0) {
                                val chunk = text.substring(objStart, i + 1)
                                val obj = runCatching { lenientJson.parseToJsonElement(chunk) as? JsonObject }.getOrNull()
                                if (obj != null) {
                                    items.add(parseSingleItem(obj, items.size, subject, now))
                                }
                                objStart = -1
                            }
                        }
                    }
                    ']' -> if (depth == 0) break
                }
            }
            i++
        }
        return if (items.isNotEmpty()) HomeworkGradeResult(subject, title, summary, ocrText, modelUsed, items) else null
    }

    private fun extractJsonFieldByRegex(text: String, field: String): String {
        val regex = Regex("\"$field\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"")
        val m = regex.find(text) ?: return ""
        return m.groupValues[1]
            .replace("\\n", "\n")
            .replace("\\\"", "\"")
            .replace("\\\\", "\\")
            .trim()
    }

    private fun formatJsonElementHumanReadable(el: JsonElement): String {
        return when (el) {
            is JsonNull -> ""
            is JsonPrimitive -> el.contentOrNull?.trim().orEmpty()
            is JsonArray -> el.mapNotNull { formatJsonElementHumanReadable(it).takeIf { s -> s.isNotEmpty() } }
                .joinToString("\n")
            is JsonObject -> {
                val itemsArr = (el["items"] ?: el["questions"] ?: el["results"]) as? JsonArray
                if (itemsArr != null && itemsArr.isNotEmpty()) {
                    val parts = mutableListOf<String>()
                    el.readableStr("summary", "").takeIf { it.isNotEmpty() }?.let { parts.add(it) }
                    itemsArr.forEachIndexed { idx, itemEl ->
                        val obj = itemEl as? JsonObject ?: return@forEachIndexed
                        val no = obj.firstReadable(listOf("no", "number"), "第 ${idx + 1} 题")
                        val q = obj.firstReadable(listOf("question", "stem"), "")
                        val ans = obj.firstReadable(listOf("correctAnswer", "answer"), "")
                        val exp = obj.firstReadable(listOf("explanation", "analysis"), "")
                        val line = buildString {
                            append("【").append(no).append("】")
                            if (q.isNotEmpty()) append(" ").append(q)
                            if (ans.isNotEmpty()) append("\n参考答案：").append(ans)
                            if (exp.isNotEmpty()) append("\n解析：").append(exp)
                        }
                        parts.add(line)
                    }
                    return parts.joinToString("\n\n")
                }
                val keyLabels = mapOf(
                    "summary" to "总结",
                    "question" to "题目",
                    "userAnswer" to "作答",
                    "correctAnswer" to "参考答案",
                    "explanation" to "解析",
                    "analysis" to "解析",
                    "steps" to "步骤",
                    "knowledge" to "知识点",
                    "tip" to "提示"
                )
                el.entries.mapNotNull { (k, v) ->
                    val valStr = formatJsonElementHumanReadable(v)
                    if (valStr.isEmpty()) null else "${keyLabels[k] ?: k}：$valStr"
                }.joinToString("\n")
            }
        }
    }

    private fun formatReadableFallback(raw: String): String {
        val cleaned = raw.trim()
            .replace(Regex("^```(?:json|JSON)?\\s*"), "")
            .replace(Regex("```\\s*$"), "")
            .trim()
        val exp = extractJsonFieldByRegex(cleaned, "explanation")
        val sum = extractJsonFieldByRegex(cleaned, "summary")
        if (exp.isNotEmpty() || sum.isNotEmpty()) {
            return listOf(sum, exp).filter { it.isNotEmpty() }.joinToString("\n\n")
        }
        return cleaned
            .replace(Regex("[{}\\[\\]]"), "")
            .replace(Regex("\"(\\w+)\"\\s*:\\s*"), "$1：")
            .replace("\"", "")
            .replace(Regex(",\\s*\n"), "\n")
            .trim()
    }

    private fun JsonObject.readableStr(key: String, defaultVal: String): String {
        val el = this[key] ?: return defaultVal
        val str = formatJsonElementHumanReadable(el).trim()
        return str.ifEmpty { defaultVal }
    }

    private fun JsonObject.firstReadable(keys: List<String>, defaultVal: String): String {
        for (k in keys) {
            val el = this[k] ?: continue
            val str = formatJsonElementHumanReadable(el).trim()
            if (str.isNotEmpty()) return str
        }
        return defaultVal
    }
}

class AiClient(private val cacheDir: File) {

    private val json = Json { ignoreUnknownKeys = true }

    private val client = OkHttpClient.Builder()
        .connectTimeout(30, TimeUnit.SECONDS)
        .readTimeout(180, TimeUnit.SECONDS)
        .writeTimeout(120, TimeUnit.SECONDS)
        .build()

    fun resolveProfile(settings: AppSettings, routeKey: String): LlmProfile =
        if (routeKey == "zhipu") settings.zhipu else settings.deepseek

    /**
     * DeepSeek 专用 TTS：POST /v1/tools/tts（返回 24kHz WAV 真人神经语音，自动本地磁盘缓存复听零延迟）
     */
    suspend fun synthesizeSpeech(
        profile: LlmProfile,
        text: String,
        voiceId: String = "stella"
    ): File = withContext(Dispatchers.IO) {
        require(profile.apiKey.isNotBlank()) { "请先在「模型设置」中配置 DeepSeek API Key" }
        val cleanText = text.trim()
        require(cleanText.isNotEmpty()) { "朗读文本为空" }

        val safeVoice = if (voiceId == "tide") "tide" else "stella"
        val ttsCacheDir = File(cacheDir, "tts_cache").apply { mkdirs() }
        val hash = sha256Hex("$safeVoice|$cleanText").take(24)
        val cachedFile = File(ttsCacheDir, "tts_$hash.wav")
        if (cachedFile.exists() && cachedFile.length() > 44L) {
            cachedFile.setLastModified(System.currentTimeMillis())
            return@withContext cachedFile
        }

        val url = ApiUrlUtils.deepSeekToolUrl(profile.baseUrl, "/tools/tts")
        val payload = buildJsonObject {
            put("text", cleanText.take(4000))
            put("voice_id", safeVoice)
            put("format", "wav")
            put("filter_markdown", true)
        }
        val req = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer ${profile.apiKey.trim()}")
            .header("Content-Type", "application/json")
            .post(payload.toString().toRequestBody("application/json; charset=utf-8".toMediaType()))
            .build()

        val tmpFile = File(ttsCacheDir, "tts_$hash.wav.tmp")
        client.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) {
                val errBody = resp.body?.string()?.take(200).orEmpty()
                error("TTS 请求失败 (${resp.code}): $errBody")
            }
            val contentType = resp.header("Content-Type").orEmpty().lowercase()
            val bytes = resp.body?.bytes() ?: error("TTS 返回音频为空")
            if (contentType.contains("json") || bytes.size <= 44) {
                val preview = runCatching { String(bytes, Charsets.UTF_8).take(160) }.getOrDefault("")
                error("TTS 未返回有效音频: $preview")
            }
            tmpFile.writeBytes(bytes)
        }
        if (cachedFile.exists()) cachedFile.delete()
        if (!tmpFile.renameTo(cachedFile)) {
            tmpFile.copyTo(cachedFile, overwrite = true)
            tmpFile.delete()
        }
        pruneTtsCache(ttsCacheDir, maxFiles = 80)
        cachedFile
    }

    private fun pruneTtsCache(dir: File, maxFiles: Int) {
        val files = dir.listFiles { f -> f.isFile && f.name.endsWith(".wav") } ?: return
        if (files.size <= maxFiles) return
        files.sortedBy { it.lastModified() }
            .take(files.size - maxFiles)
            .forEach { runCatching { it.delete() } }
    }

    private fun sha256Hex(input: String): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(input.toByteArray(Charsets.UTF_8))
        return digest.joinToString("") { "%02x".format(it) }
    }

    /**
     * DeepSeek 专用 ASR：POST /v1/tools/asr（超长录音自动分段上传并拼接）。
     * [onProgress] 在上传每一段之前回调（当前段序号从 1 开始，总段数），用于显示转写进度。
     */
    suspend fun transcribeAudio(
        profile: LlmProfile,
        wavFile: File,
        onProgress: ((Int, Int) -> Unit)? = null
    ): String = withContext(Dispatchers.IO) {
        require(profile.apiKey.isNotBlank()) { "请先在「模型设置」中配置 DeepSeek API Key" }
        val chunks = WavHeaderUtils.splitWavIfNeeded(wavFile, cacheDir)
        val url = ApiUrlUtils.deepSeekToolUrl(profile.baseUrl, "/tools/asr")
        val sb = StringBuilder()

        try {
            for ((idx, chunk) in chunks.withIndex()) {
                onProgress?.invoke(idx + 1, chunks.size)
                val body = MultipartBody.Builder()
                    .setType(MultipartBody.FORM)
                    .addFormDataPart(
                        "file",
                        chunk.name,
                        chunk.asRequestBody("audio/wav".toMediaType())
                    )
                    .build()

                val req = Request.Builder()
                    .url(url)
                    .header("Authorization", "Bearer ${profile.apiKey.trim()}")
                    .post(body)
                    .build()

                client.newCall(req).execute().use { resp ->
                    val raw = resp.body?.string()?.trim().orEmpty()
                    if (!resp.isSuccessful) error("ASR 请求失败 (${resp.code}): $raw")
                    val obj = json.parseToJsonElement(raw).jsonObject
                    val text = obj["text"]?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
                    if (text.isNotEmpty()) {
                        if (sb.isNotEmpty()) sb.append(' ')
                        sb.append(text)
                    }
                }
            }
        } finally {
            for (c in chunks) {
                if (c != wavFile) c.delete()
            }
        }
        sb.toString().trim()
    }

    /**
     * DeepSeek 专用 OCR：POST /v1/tools/ocr（支持图片与 PDF/Word/PPT，按页返回）
     */
    suspend fun recognizeFileOcr(profile: LlmProfile, file: File, purpose: String): OcrResult = withContext(Dispatchers.IO) {
        require(profile.apiKey.isNotBlank()) { "请先在「模型设置」中配置 DeepSeek API Key" }
        val url = ApiUrlUtils.deepSeekToolUrl(profile.baseUrl, "/tools/ocr")
        val safePurpose = if (purpose == "rich_layout_recognition") "rich_layout_recognition" else "text_recognition"
        val mime = guessMime(file.name)

        val body = MultipartBody.Builder()
            .setType(MultipartBody.FORM)
            .addFormDataPart("purpose", safePurpose)
            .addFormDataPart("file", file.name, file.asRequestBody(mime.toMediaType()))
            .build()

        val req = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer ${profile.apiKey.trim()}")
            .post(body)
            .build()

        client.newCall(req).execute().use { resp ->
            val raw = resp.body?.string()?.trim().orEmpty()
            if (!resp.isSuccessful) error("OCR 请求失败 (${resp.code}): $raw")
            val obj = json.parseToJsonElement(raw).jsonObject
            val pagesArr = obj["pages"]?.jsonArray ?: JsonArray(emptyList())
            val pages = pagesArr.mapNotNull { el ->
                el.jsonObject["text"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
            }
            OcrResult(pages = pages, fullText = pages.joinToString("\n\n"))
        }
    }

    suspend fun callChatText(
        profile: LlmProfile,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int = 1500
    ): String = withContext(Dispatchers.IO) {
        require(profile.apiKey.isNotBlank()) { "请先在「模型设置」中配置 ${profile.name} API Key" }
        val url = ApiUrlUtils.chatCompletionsUrl(profile.baseUrl)
        val model = profile.textModel.ifBlank { "deepseek-chat" }

        val payload = buildJsonObject {
            put("model", model)
            put("max_tokens", maxTokens)
            put("temperature", 0.2)
            put("messages", buildJsonArray {
                add(buildJsonObject { put("role", "system"); put("content", systemPrompt) })
                add(buildJsonObject { put("role", "user"); put("content", userPrompt) })
            })
        }

        executeChatRequest(url, profile.apiKey, payload.toString())
    }

    suspend fun callChatVision(
        profile: LlmProfile,
        imageFile: File,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int = 2500
    ): String = withContext(Dispatchers.IO) {
        require(profile.apiKey.isNotBlank()) { "请先在「模型设置」中配置 ${profile.name} API Key" }
        val url = ApiUrlUtils.chatCompletionsUrl(profile.baseUrl)
        val model = profile.visionModel.ifBlank { "deepseek-flash" }
        val b64 = Base64.encodeToString(imageFile.readBytes(), Base64.NO_WRAP)
        val dataUrl = "data:${guessMime(imageFile.name)};base64,$b64"

        val payload = buildJsonObject {
            put("model", model)
            put("max_tokens", maxTokens)
            put("temperature", 0.1)
            put("messages", buildJsonArray {
                add(buildJsonObject { put("role", "system"); put("content", systemPrompt) })
                add(buildJsonObject {
                    put("role", "user")
                    put("content", buildJsonArray {
                        add(buildJsonObject {
                            put("type", "image_url")
                            put("image_url", buildJsonObject { put("url", dataUrl) })
                        })
                        add(buildJsonObject {
                            put("type", "text")
                            put("text", userPrompt)
                        })
                    })
                })
            })
        }

        executeChatRequest(url, profile.apiKey, payload.toString())
    }

    private fun executeChatRequest(url: String, apiKey: String, jsonBody: String): String {
        val req = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer ${apiKey.trim()}")
            .header("Content-Type", "application/json")
            .post(jsonBody.toRequestBody("application/json; charset=utf-8".toMediaType()))
            .build()

        client.newCall(req).execute().use { resp ->
            val raw = resp.body?.string()?.trim().orEmpty()
            if (!resp.isSuccessful) error("模型请求失败 (${resp.code}): $raw")
            val root = json.parseToJsonElement(raw).jsonObject
            val choices = root["choices"]?.jsonArray
            val firstMsg = choices?.firstOrNull()?.jsonObject?.get("message")?.jsonObject
            return firstMsg?.get("content")?.jsonPrimitive?.contentOrNull?.trim().orEmpty()
        }
    }

    suspend fun extractArticleVision(profile: LlmProfile, imageFile: File): VisionArticleResult {
        val sys = "你是专业阅读学习助手。请准确识别图片中的文章正文，过滤页眉页码与噪点，仅返回合法 JSON。"
        val user = """请输出如下 JSON：{"title":"文章标题","lang":"ZH或EN或MIXED","content":"干净排版后的正文内容"}。不要输出额外说明。"""
        val raw = callChatVision(profile, imageFile, sys, user, 2500)
        return runCatching {
            val obj = json.parseToJsonElement(ApiUrlUtils.extractJsonBlock(raw)).jsonObject
            VisionArticleResult(
                title = obj.str("title", "拍照录入文章"),
                lang = obj.str("lang", "ZH"),
                content = obj.str("content", raw)
            )
        }.getOrElse {
            VisionArticleResult("拍照录入文章", "ZH", raw)
        }
    }

    suspend fun analyzeReadingErrors(
        profile: LlmProfile,
        expectedText: String,
        recognizedText: String,
        accuracy: Int
    ): String {
        val sys = "你是严谨温和的中英文阅读教练。请对比原文与录音转写文本，区分「可能是同音字/语音识别偏差」与「真实漏读/错读/多读」，用 3 条以内简明要点给出纠错与记忆提示。"
        val user = "【原文】\n$expectedText\n\n【录音转写】\n$recognizedText\n\n【本地比对准确度】$accuracy%\n请给出简洁点评："
        return callChatText(profile, sys, user, 800)
    }

    suspend fun gradeHomework(
        settings: AppSettings,
        imageFile: File,
        channel: String,
        subjectHint: String
    ): HomeworkGradeResult {
        val effectiveSubject = if (subjectHint == "自动识别") "综合学科" else subjectHint
        val schema = """请严格只返回纯 JSON 对象，不要包含 Markdown 代码块或任何额外说明；所有字段必须为纯文本字符串，数学符号请使用普通字符（如 ×、÷、√、²、1/2），不要使用未转义的 LaTeX 反斜杠。格式：{"subject":"学科名","title":"作业简短标题","summary":"总体评价与对错统计","items":[{"no":"第 1 题","question":"题干摘要","userAnswer":"学生手写答案","correctAnswer":"参考答案","status":"CORRECT或WRONG或PARTIAL","explanation":"清晰分步解析","knowledge":"知识点"}]}"""

        return if (channel == "ocr_reason") {
            val ocrRes = recognizeFileOcr(settings.deepseek, imageFile, "rich_layout_recognition")
            val textProfile = resolveProfile(settings, settings.routeText)
            val sys = "你是严谨耐心的全科作业批改老师。当前学科提示：$subjectHint。"
            val user = "以下是作业图片 OCR 识别出的内容，请逐题批改并指出错因：\n\n${ocrRes.fullText}\n\n$schema"
            val raw = callChatText(textProfile, sys, user, 4096)
            HomeworkJsonParser.parseHomeworkResult(raw, effectiveSubject, ocrRes.fullText, "DeepSeek OCR + ${textProfile.name}(${textProfile.textModel})")
        } else {
            val visionProfile = resolveProfile(settings, settings.routeVision)
            val sys = "你是严谨耐心的全科作业批改老师。请仔细查看作业图片中的印刷题干与手写答案，逐题判断对错。学科提示：$subjectHint。"
            val user = "请逐题批改图片中的作业并给出分步解析。$schema"
            val raw = callChatVision(visionProfile, imageFile, sys, user, 4096)
            HomeworkJsonParser.parseHomeworkResult(raw, effectiveSubject, "", "${visionProfile.name}(${visionProfile.visionModel})")
        }
    }

    suspend fun testConnection(profile: LlmProfile): Long {
        val t0 = System.currentTimeMillis()
        callChatText(profile, "Reply OK only.", "ping", 16)
        return System.currentTimeMillis() - t0
    }

    private fun JsonObject.str(key: String, defaultVal: String): String {
        val prim = this[key] as? JsonPrimitive
        return prim?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() } ?: defaultVal
    }

    private fun guessMime(name: String): String {
        val lower = name.lowercase()
        return when {
            lower.endsWith(".png") -> "image/png"
            lower.endsWith(".webp") -> "image/webp"
            lower.endsWith(".gif") -> "image/gif"
            lower.endsWith(".pdf") -> "application/pdf"
            lower.endsWith(".docx") -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            lower.endsWith(".doc") -> "application/msword"
            lower.endsWith(".pptx") -> "application/vnd.openxmlformats-officedocument.presentationml.presentation"
            else -> "image/jpeg"
        }
    }
}
