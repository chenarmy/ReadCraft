package com.readcraft.app.domain

import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.PdfImportLesson
import com.readcraft.app.model.PdfImportTask
import com.readcraft.app.network.ApiUrlUtils
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.intOrNull

/**
 * PDF 识别课文的纯逻辑：文件名 → 标签、按页分块、提示词、模型返回的 JSON → 课文、跨块合并、课文 → 文章。
 * 不依赖 Android，便于单元测试；iOS / uni-app x 端有同样的规则。
 */
object PdfImportEngine {
    const val SOURCE_TYPE = "PDF 识别"
    const val CHUNK_PAGES = 10

    val SYSTEM_PROMPT = "你是语文教材整理助手。只输出 JSON，不要输出任何解释或 Markdown 代码块。"

    fun buildUserPrompt(pages: List<String>, fromIndex: Int): String {
        val sb = StringBuilder()
        sb.append("下面是一本教材按页 OCR 得到的文字，页与页之间用【第N页】分隔。\n")
        sb.append("请找出其中适合朗读、背诵的课文篇目（现代文、古诗词、文言文、名句），忽略：目录、单元导语、生字表、拼音、注释、插图说明、课后练习、页眉页脚、页码。\n")
        sb.append("只输出 JSON 数组，每项格式：\n")
        sb.append("{\"title\":\"课文标题（不带课号）\",\"author\":\"作者，没有就空字符串\",\"startPage\":1,\"endPage\":2,\"text\":\"课文正文，保留原文标点和换行，去掉拼音\"}\n")
        sb.append("要求：\n")
        sb.append("1. 同一篇课文跨页时合并成一项，text 按原文顺序拼接。\n")
        sb.append("2. 不要把练习题、识字表、和大人一起读等算作课文。\n")
        sb.append("3. 如果这一段里没有课文，输出 []。\n\n")
        for (i in pages.indices) {
            val pageNo = fromIndex + i + 1
            sb.append("【第").append(pageNo).append("页】\n")
            sb.append(pages[i].trim()).append("\n\n")
        }
        return sb.toString().trim()
    }

    /** 把页按 [chunkSize] 页分块；最后一块可以短一些 */
    fun chunkRanges(pageCount: Int, chunkSize: Int = CHUNK_PAGES): List<IntRange> {
        if (pageCount <= 0) return emptyList()
        val size = chunkSize.coerceAtLeast(1)
        val out = mutableListOf<IntRange>()
        var start = 0
        while (start < pageCount) {
            val end = minOf(start + size, pageCount) - 1
            out.add(start..end)
            start = end + 1
        }
        return out
    }

    /** 从模型输出里解析课文；兼容 ```json 代码块、前后多余说明、{"lessons":[...]} 包装 */
    fun parseLessons(raw: String, pageCount: Int): List<PdfImportLesson> {
        val block = ApiUrlUtils.extractJsonBlock(raw)
        if (block.isBlank()) return emptyList()
        val element = runCatching { Json.parseToJsonElement(block) }.getOrNull() ?: return emptyList()
        val array = when (element) {
            is JsonArray -> element
            is JsonObject -> element["lessons"] as? JsonArray ?: return emptyList()
            else -> return emptyList()
        }
        val out = mutableListOf<PdfImportLesson>()
        array.forEach { el ->
            val obj = el as? JsonObject ?: return@forEach
            val title = normalizeTitle((obj["title"] as? JsonPrimitive)?.contentOrNull.orEmpty())
            val text = (obj["text"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            if (title.isBlank() || text.length < 8) return@forEach
            val author = (obj["author"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            val startRaw = (obj["startPage"] as? JsonPrimitive)?.intOrNull ?: 0
            val endRaw = (obj["endPage"] as? JsonPrimitive)?.intOrNull ?: startRaw
            val start = startRaw.coerceIn(0, pageCount)
            val end = endRaw.coerceIn(start, pageCount)
            out.add(
                PdfImportLesson(
                    id = "lesson_${start}_${title.hashCode()}",
                    title = title,
                    author = author,
                    text = text,
                    startPage = start,
                    endPage = end
                )
            )
        }
        return out
    }

    /** 去掉课号、「课文」前缀和书名号，标题里不留多余空白 */
    fun normalizeTitle(raw: String): String {
        var t = raw.trim()
        t = t.replace(Regex("^[第\\s]*[一二三四五六七八九十百零\\d]+\\s*[课节讲单元]\\s*"), "")
        t = t.replace(Regex("^课文\\s*[一二三四五六七八九十百零\\d]*\\s*"), "")
        t = t.replace(Regex("^\\d+\\s+"), "")
        t = t.replace(Regex("^[\\s\\d一二三四五六七八九十]+[、.．·]\\s*"), "")
        t = t.trim('《', '》', '「', '」', '“', '”', '"', ' ')
        return t.replace(Regex("\\s+"), " ").trim().take(40)
    }

    /**
     * 合并分块结果：同一标题且页码相接/重叠的篇目拼成一篇；其余按起始页排序。
     * 模型在分块边界偶尔会把一篇课文切成两段，这里按标题和页码把它们接回来。
     */
    fun mergeLessons(lessons: List<PdfImportLesson>, pageCount: Int): List<PdfImportLesson> {
        val sorted = lessons.sortedWith(compareBy<PdfImportLesson> { if (it.startPage <= 0) Int.MAX_VALUE else it.startPage }.thenBy { it.endPage })
        val out = mutableListOf<PdfImportLesson>()
        for (lesson in sorted) {
            val last = out.lastOrNull()
            val sameTitle = last != null && normalizeTitle(last.title) == normalizeTitle(lesson.title)
            val adjacent = last != null && (
                lesson.startPage <= 0 || last.endPage <= 0 ||
                    lesson.startPage <= last.endPage + 1
                )
            if (last != null && sameTitle && adjacent) {
                val mergedText = if (last.text.contains(lesson.text) || lesson.text.contains(last.text)) {
                    if (lesson.text.length > last.text.length) lesson.text else last.text
                } else {
                    last.text.trimEnd() + "\n\n" + lesson.text.trimStart()
                }
                out[out.lastIndex] = last.copy(
                    text = mergedText,
                    endPage = maxOf(last.endPage, lesson.endPage).let { if (pageCount > 0) it.coerceAtMost(pageCount) else it },
                    author = last.author.ifBlank { lesson.author }
                )
            } else {
                out.add(lesson)
            }
        }
        return out
    }

    /** 课文 → 文章：正文按空行切成朗读段，语言自动判断，标签用教材名（如「语文·一年级上册」） */
    fun toArticle(lesson: PdfImportLesson, tag: String, now: Long): ArticleItem {
        val content = lesson.text.trim()
        val pages = if (content.contains("\n\n")) PaginationEngine.splitByBlankLine(content) else emptyList()
        return ArticleItem(
            id = "art_${now}_${lesson.id}",
            title = lesson.title.trim().ifBlank { content.take(18) },
            lang = ReadingDiffEngine.detectLanguage(content),
            tag = tag.trim().ifBlank { "PDF导入" },
            sourceType = SOURCE_TYPE,
            content = content,
            pages = pages,
            status = "NEW",
            createdAt = now,
            updatedAt = now
        )
    }

    /** 文件名 → 文章标签：语文/数学/英语 + 年级册次；认不出时用「PDF导入」 */
    fun tagFromFileName(rawName: String): String {
        var name = rawName.trim()
        name = name.replace(Regex("\\.pdf(?:\\.\\d+)?$", RegexOption.IGNORE_CASE), "")
        name = name.replace(Regex("\\.(docx?|pptx?)$", RegexOption.IGNORE_CASE), "")
        for (prefix in listOf("义务教育教科书", "普通高中教科书", "教科书", "部编版", "统编版")) {
            name = name.replace(prefix, "", ignoreCase = true)
        }
        name = name.trim(' ', '·', '-', '_', '—')
        val grade = Regex("([一二三四五六七八九]年级[上下]册|[七八九]年级[上下]册|[一二三四五六七八九]年级)").find(name)?.value
        val subject = when {
            name.contains("语文") -> "语文"
            name.contains("英语") -> "英语"
            name.contains("数学") -> "数学"
            else -> ""
        }
        return when {
            subject.isNotBlank() && grade != null -> "$subject·$grade"
            subject.isNotBlank() -> subject
            grade != null -> "教材·$grade"
            name.isNotBlank() -> "PDF导入"
            else -> "PDF导入"
        }
    }

    fun taskStatusLabel(task: PdfImportTask): String = when (task.status) {
        "downloading" -> if (task.progressCurrent > 0) "正在下载 ${task.progressCurrent}%" else "正在下载…"
        "downloaded" -> "已下载，还没有识别课文"
        "download_failed" -> "下载失败"
        "pending" -> "等待识别"
        "ocr" -> "正在识别文字…"
        "splitting" -> if (task.progressTotal > 0) "正在拆分课文 ${task.progressCurrent}/${task.progressTotal}" else "正在拆分课文…"
        "ready" -> "找到 ${task.lessons.size} 篇课文"
        "importing" -> "正在导入…"
        "done" -> "已导入 ${task.lessons.count { it.importedArticleId.isNotBlank() }} 篇"
        "failed" -> "识别失败"
        "cancelled" -> "已取消"
        else -> task.stageLabel
    }
}
