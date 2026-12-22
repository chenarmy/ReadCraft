package com.readcraft.app.domain

import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.LibraryItem
import com.readcraft.app.model.RecitationItem

/**
 * 背诵库：内置包（古诗文 + 英语名篇）与自建文库共用同一套浏览、搜索与导入逻辑。
 * 纯函数，不依赖 Android，便于单元测试。
 *
 * 文本约定：段落/诗节之间空一行，诗节内的诗行用单个换行分隔。
 */
object RecitationLibrary {
    const val STAGE_PERSONAL = "我的文库"
    const val SOURCE_BUILT_IN = "背诵库"
    const val SOURCE_PERSONAL = "我的文库"
    const val SOURCE_AUDIO = "音频转写"

    val BUILT_IN_STAGES = listOf("小学", "初中", "高中", "课外", "英语")
    private val CN_NUM = listOf("一", "二", "三", "四", "五", "六", "七", "八", "九")

    fun stageLabel(stage: String): String = if (stage == "课外") "课外拓展" else stage

    fun gradeOptions(stage: String): List<Int> = when (stage) {
        "小学" -> (1..6).toList()
        "初中" -> (7..9).toList()
        else -> emptyList()
    }

    fun gradeLabel(level: Int): String = CN_NUM.getOrNull(level - 1)?.let { "${it}年级" } ?: ""

    fun countChars(text: String): Int = text.count { !it.isWhitespace() }

    /** 导入后文章的标签：学段 + 册次 / 英语难度 / 自建文库的分类 */
    fun tagOf(item: RecitationItem): String = when (item.stage) {
        STAGE_PERSONAL -> item.category.ifBlank { SOURCE_PERSONAL }
        "课外" -> "课外拓展"
        "英语" -> "英语·" + item.volume.ifBlank { "名篇" }
        else -> listOf(item.stage, item.volume).filter { it.isNotBlank() }.joinToString("·")
    }

    /** 列表中显示的标题：中文篇目用《》并带作者，英语篇目为「标题 · 作者」，自建文库沿用用户填的标题 */
    fun displayTitle(item: RecitationItem, keyLinesOnly: Boolean = false): String = when {
        item.stage == STAGE_PERSONAL -> item.title
        item.lang == "EN" ->
            item.title + (if (keyLinesOnly) "（名句）" else "") + (if (item.author.isNotBlank()) " · ${item.author}" else "")
        else ->
            "《${item.title}》" + (if (keyLinesOnly) "名句" else "") + (if (item.author.isNotBlank()) "·${item.author}" else "")
    }

    fun subtitleOf(item: RecitationItem): String {
        val parts = mutableListOf<String>()
        if (item.author.isNotBlank()) parts.add(item.author)
        if (item.dynasty.isNotBlank()) parts.add(item.dynasty)
        val where = if (item.stage == STAGE_PERSONAL) item.volume else item.volume.ifBlank { item.category }
        if (where.isNotBlank() && where !in parts) parts.add(where)
        parts.add("${countChars(item.text)}字")
        return parts.joinToString(" · ")
    }

    private fun plain(s: String): String =
        s.lowercase().replace(Regex("[\\s\\p{P}\\u3000-\\u303f\\uff00-\\uffef]+"), "")

    /** 把搜索词归一化（去空白、标点，忽略大小写），与 [searchKey] 的归一化规则一致 */
    fun normalizeQuery(query: String): String = plain(query)

    /** 开头（用于「按开头搜索」）：取正文前 60 个字符，不含换行 */
    fun firstLine(item: RecitationItem): String = item.text.trim().replace('\n', ' ').take(60)

    /**
     * 搜索索引键：标题、作者、朝代、册次、分类与首行拼接后再归一化（去空白、标点，忽略大小写）。
     * 列表界面预先算好，避免每次输入都重新扫描全文。
     */
    fun searchKey(item: RecitationItem): String =
        plain(listOf(item.title, item.author, item.dynasty, item.volume, item.category, firstLine(item)).joinToString("|"))

    fun matches(entryKey: String, normalizedQuery: String): Boolean = normalizedQuery.isEmpty() || entryKey.contains(normalizedQuery)

    fun search(items: List<RecitationItem>, query: String): List<RecitationItem> {
        val q = plain(query)
        if (q.isEmpty()) return items
        return items.filter { matches(searchKey(it), q) }
    }

    /** 高中册次、课外专题、英语难度的显示顺序（小学 / 初中的册次由 [volumeRank] 按年级与上下册推出） */
    private val VOLUME_ORDER = listOf(
        "必修上册", "必修下册", "选择性必修上册", "选择性必修中册", "选择性必修下册", "选修（2026起默写）",
        "现代散文", "名著选读", "作文范文",
        "诗经楚辞", "汉魏六朝", "唐诗", "宋词", "元曲", "明清诗文",
        "基础", "进阶"
    )

    /** 册次的显示顺序：必修在选择性必修之前，上册在下册之前，课外诵读排在同学期教材之后 */
    fun volumeRank(volume: String): Int {
        val idx = VOLUME_ORDER.indexOf(volume)
        if (idx >= 0) return idx
        val semester = when {
            volume.contains("上册") -> 0
            volume.contains("全册") -> 1
            volume.contains("下册") -> 2
            else -> 3
        }
        val extra = if (volume.contains("课外")) 1 else 0
        return VOLUME_ORDER.size + semester + extra
    }

    /**
     * 学段内的二级筛选项：小学/初中按年级，高中/课外/英语按册次（或专题、难度），我的文库按标签。
     * 只看属于该学段的条目，册次按教学顺序排列。
     */
    fun subFilters(items: List<RecitationItem>, stage: String): List<String> {
        if (stage in listOf("小学", "初中")) return gradeOptions(stage).map { gradeLabel(it) }
        val seen = LinkedHashSet<String>()
        for (item in items) {
            if (item.stage != stage) continue
            val key = if (stage == STAGE_PERSONAL) item.category.ifBlank { SOURCE_PERSONAL } else item.volume
            if (key.isNotBlank()) seen.add(key)
        }
        return seen.sortedBy { volumeRank(it) }
    }

    /**
     * stage 为空串表示全部学段（保持数据包顺序）；sub 为空串表示不限制。
     * 指定学段时结果按年级、册次排序（稳定排序，同册内保持数据包顺序）。
     */
    fun filter(items: List<RecitationItem>, stage: String, sub: String = ""): List<RecitationItem> {
        val matched = items.filter { item ->
            val stageOk = stage.isBlank() || item.stage == stage
            val subOk = sub.isBlank() || when (item.stage) {
                "小学", "初中" -> gradeLabel(item.level) == sub
                STAGE_PERSONAL -> item.category.ifBlank { SOURCE_PERSONAL } == sub
                else -> item.volume == sub
            }
            stageOk && subOk
        }
        if (stage.isBlank()) return matched
        return matched.sortedWith(compareBy<RecitationItem> { it.level }.thenBy { volumeRank(it.volume) })
    }

    /**
     * 把正文按空行切成朗读段：一个诗节或一个自然段为一段；
     * 单节超过 [maxLines] 行的（如 14 行的十四行诗、6 行诗节）均分成几段，
     * 每段不超过 [maxLines] 行，保证朗读时整段显示、不被再切，也不会切出孤零零的一两行。
     */
    fun toSegments(text: String, maxLines: Int = 5): List<String> {
        val cap = maxLines.coerceIn(2, 20)
        val blocks = text.split(Regex("\\n[ \\t]*\\n")).map { it.trim() }.filter { it.isNotEmpty() }
        val out = mutableListOf<String>()
        for (block in blocks) {
            val lines = block.split('\n').map { it.trim() }.filter { it.isNotEmpty() }
            if (lines.isEmpty()) continue
            if (lines.size <= cap) {
                out.add(lines.joinToString("\n"))
                continue
            }
            val parts = (lines.size + cap - 1) / cap
            val base = lines.size / parts
            val extra = lines.size % parts
            var start = 0
            for (p in 0 until parts) {
                val len = base + if (p < extra) 1 else 0
                out.add(lines.subList(start, start + len).joinToString("\n"))
                start += len
            }
        }
        return out
    }

    /** 课标只要求背名句的文言文：仅导入名句，每个名句一段 */
    fun textForImport(item: RecitationItem, keyLinesOnly: Boolean): String =
        if (keyLinesOnly && item.keyLines.isNotEmpty()) item.keyLines.joinToString("\n\n") else item.text

    fun toArticle(
        item: RecitationItem,
        now: Long,
        keyLinesOnly: Boolean = false,
        sourceType: String = SOURCE_BUILT_IN,
        maxLines: Int = 5
    ): ArticleItem {
        val useKeyLines = keyLinesOnly && item.keyLines.isNotEmpty()
        val segments = toSegments(textForImport(item, keyLinesOnly), maxLines)
        return ArticleItem(
            id = "art_$now",
            title = displayTitle(item, useKeyLines),
            lang = item.lang,
            tag = tagOf(item),
            sourceType = sourceType,
            content = PaginationEngine.mergeSegments(segments),
            // 始终保存分段（哪怕只有一段）：朗读页按原文显示，保留诗行换行
            pages = segments,
            status = "NEW",
            createdAt = now,
            updatedAt = now
        )
    }

    fun toRecitationItem(lib: LibraryItem): RecitationItem = RecitationItem(
        id = "lib:${lib.id}",
        stage = STAGE_PERSONAL,
        lang = lib.lang,
        level = 0,
        category = lib.tag,
        title = lib.title,
        author = "",
        dynasty = "",
        volume = lib.sourceType,
        recite = "full",
        text = lib.text
    )

    fun toLibraryItem(
        title: String,
        lang: String,
        tag: String,
        text: String,
        sourceType: String,
        now: Long,
        id: String = "lib_$now"
    ): LibraryItem = LibraryItem(
        id = id,
        title = title.trim(),
        lang = lang,
        tag = tag.trim().ifBlank { "日常精读" },
        text = normalizeText(text),
        sourceType = sourceType,
        createdAt = now,
        updatedAt = now
    )

    /** 统一文本格式：去掉行首行尾空格，连续空行压成一个空行 */
    fun normalizeText(text: String): String {
        val lines = text.replace("\r\n", "\n").replace('\r', '\n').split('\n').map { it.trim() }
        val out = mutableListOf<String>()
        for (line in lines) {
            if (line.isEmpty()) {
                if (out.isNotEmpty() && out.last() != "") out.add("")
            } else out.add(line)
        }
        while (out.isNotEmpty() && out.last() == "") out.removeAt(out.lastIndex)
        return out.joinToString("\n")
    }

    private val CJK_SPACE = Regex("(?<=[\\u3400-\\u9fff\\u3000-\\u303f\\uff00-\\uffef])[ \\t]+(?=[\\u3400-\\u9fff\\u3000-\\u303f\\uff00-\\uffef])")

    /**
     * 整理语音转写结果：压缩多余空行；去掉汉字之间被 ASR 插入的空格
     * （超长音频按停顿分段上传后，各段转写之间会用空格拼接），英文单词之间的空格保留。
     */
    fun cleanTranscript(text: String): String = normalizeText(text).replace(CJK_SPACE, "")
}
