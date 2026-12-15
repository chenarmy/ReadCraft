package com.readcraft.app.network

import android.util.Base64
import com.readcraft.app.audio.WavHeaderUtils
import com.readcraft.app.model.AppSettings
import com.readcraft.app.model.HomeworkQuestionItem
import com.readcraft.app.model.LlmProfile
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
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
        if (text.startsWith("```json")) text = text.removePrefix("```json")
        else if (text.startsWith("```")) text = text.removePrefix("```")
        if (text.endsWith("```")) text = text.removeSuffix("```")
        text = text.trim()
        val first = text.indexOf('{')
        val last = text.lastIndexOf('}')
        return if (first >= 0 && last > first) text.substring(first, last + 1) else text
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
     * DeepSeek 专用 ASR：POST /v1/tools/asr（超长录音自动分段上传并拼接）
     */
    suspend fun transcribeAudio(profile: LlmProfile, wavFile: File): String = withContext(Dispatchers.IO) {
        require(profile.apiKey.isNotBlank()) { "请先在「模型设置」中配置 DeepSeek API Key" }
        val chunks = WavHeaderUtils.splitWavIfNeeded(wavFile, cacheDir)
        val url = ApiUrlUtils.deepSeekToolUrl(profile.baseUrl, "/tools/asr")
        val sb = StringBuilder()

        try {
            for (chunk in chunks) {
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
        val schema = """请严格返回合法 JSON：{"subject":"学科名","title":"作业简短标题","summary":"总体评价与对错统计","items":[{"no":"第 1 题","question":"题干摘要","userAnswer":"学生手写答案","correctAnswer":"参考答案","status":"CORRECT或WRONG或PARTIAL","explanation":"清晰分步解析","knowledge":"知识点"}]}。"""

        return if (channel == "ocr_reason") {
            val ocrRes = recognizeFileOcr(settings.deepseek, imageFile, "rich_layout_recognition")
            val textProfile = resolveProfile(settings, settings.routeText)
            val sys = "你是严谨耐心的全科作业批改老师。当前学科提示：$subjectHint。"
            val user = "以下是作业图片 OCR 识别出的内容，请逐题批改并指出错因：\n\n${ocrRes.fullText}\n\n$schema"
            val raw = callChatText(textProfile, sys, user, 3000)
            parseHomeworkResult(raw, effectiveSubject, ocrRes.fullText, "DeepSeek OCR + ${textProfile.name}(${textProfile.textModel})")
        } else {
            val visionProfile = resolveProfile(settings, settings.routeVision)
            val sys = "你是严谨耐心的全科作业批改老师。请仔细查看作业图片中的印刷题干与手写答案，逐题判断对错。学科提示：$subjectHint。"
            val user = "请逐题批改图片中的作业并给出分步解析。$schema"
            val raw = callChatVision(visionProfile, imageFile, sys, user, 3000)
            parseHomeworkResult(raw, effectiveSubject, "", "${visionProfile.name}(${visionProfile.visionModel})")
        }
    }

    suspend fun testConnection(profile: LlmProfile): Long {
        val t0 = System.currentTimeMillis()
        callChatText(profile, "Reply OK only.", "ping", 16)
        return System.currentTimeMillis() - t0
    }

    private fun parseHomeworkResult(
        raw: String,
        fallbackSubject: String,
        ocrText: String,
        modelUsed: String
    ): HomeworkGradeResult {
        val now = System.currentTimeMillis()
        val parsed = runCatching {
            val obj = json.parseToJsonElement(ApiUrlUtils.extractJsonBlock(raw)).jsonObject
            val subject = obj.str("subject", fallbackSubject)
            val title = obj.str("title", "${subject}作业批改")
            val summary = obj.str("summary", "批改完成，请逐题核对解析。")
            val itemsArr = obj["items"]?.jsonArray ?: JsonArray(emptyList())
            val items = itemsArr.mapIndexed { idx, el ->
                val it = el.jsonObject
                val st = it.str("status", "WRONG").uppercase().let { s ->
                    if (s == "CORRECT" || s == "PARTIAL") s else "WRONG"
                }
                HomeworkQuestionItem(
                    id = "hwi_${now}_$idx",
                    no = it.str("no", "第 ${idx + 1} 题"),
                    question = it.str("question", ""),
                    userAnswer = it.str("userAnswer", "未识别到作答"),
                    correctAnswer = it.str("correctAnswer", ""),
                    status = st,
                    explanation = it.str("explanation", ""),
                    knowledge = it.str("knowledge", subject)
                )
            }
            if (items.isNotEmpty()) HomeworkGradeResult(subject, title, summary, ocrText, modelUsed, items) else null
        }.getOrNull()

        return parsed ?: HomeworkGradeResult(
            subject = fallbackSubject,
            title = "${fallbackSubject}作业批改结果",
            summary = "已保留模型完整批改内容",
            ocrText = ocrText,
            modelUsed = modelUsed,
            items = listOf(
                HomeworkQuestionItem(
                    id = "hwi_${now}_0",
                    no = "完整批改报告",
                    question = "详见下方解析",
                    userAnswer = "-",
                    correctAnswer = "-",
                    status = "PARTIAL",
                    explanation = raw,
                    knowledge = fallbackSubject
                )
            )
        )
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
