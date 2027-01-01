package com.readcraft.app.domain

import com.readcraft.app.model.ArticleItem
import kotlinx.serialization.Serializable

/** 列表的排序方式（筛选弹窗里单选） */
@Serializable
enum class ArticleSort(val label: String) {
    DEFAULT("默认"),
    RECENT_PRACTICED("最近练过"),
    TITLE("标题")
}

/** 「我的篇目」的筛选条件（状态筛选不在这里，它和列表上方的状态标签是同一个值） */
@Serializable
data class ArticleFilterOptions(
    val query: String = "",
    // 教材（篇目的标签）；空 = 全部教材
    val tags: Set<String> = emptySet(),
    // "" = 全部；ZH | EN | MIXED
    val lang: String = "",
    // 来源（sourceType 的原值）；空 = 全部来源
    val sources: Set<String> = emptySet(),
    val onlyWithErrors: Boolean = false,
    val onlyPracticed: Boolean = false,
    val sort: ArticleSort = ArticleSort.DEFAULT,
    // 倒序：把当前排序的结果整个倒过来
    val reverse: Boolean = false
)

/**
 * 「我的篇目」的筛选（v1.11）：筛选弹窗里的搜索、教材、语言、来源、只看、排序。
 * 纯逻辑，不依赖界面；iOS / uni-app x 端逐条对应（ArticleFilter），三端的测试断言相同。
 * 规则见 docs/design/v1.8-interactions.md 第 4 节。
 */
object ArticleFilter {
    data class TagCount(val tag: String, val count: Int)

    /** 一种可选的值（来源 / 语言）：value 是存档里的原值，label 是给家长看的 */
    data class OptionCount(val value: String, val label: String, val count: Int)

    /** 没填标签的篇目归在这一类 */
    const val UNTAGGED = "未分类"

    /** 拍照 / 图片识别录入的篇目，存档里的来源写的是这个 */
    const val SOURCE_CAMERA_RAW = "DeepSeek OCR"
    const val SOURCE_CAMERA_LABEL = "拍照识别"
    const val SOURCE_OTHER_LABEL = "其它"

    /** 篇目的标签：去掉首尾空格；空标签归为「未分类」 */
    fun tagOf(article: ArticleItem): String = article.tag.trim().ifBlank { UNTAGGED }

    /** 来源给家长看的说法 */
    fun sourceLabel(sourceType: String): String = when {
        sourceType.isBlank() -> SOURCE_OTHER_LABEL
        sourceType == SOURCE_CAMERA_RAW -> SOURCE_CAMERA_LABEL
        else -> sourceType
    }

    fun langLabel(lang: String): String = HomeAgenda.langLabel(lang)

    /** 搜索是否命中：标题包含输入的文字（不分大小写）；空 = 不限 */
    fun matchesSearch(article: ArticleItem, query: String): Boolean {
        val q = query.trim()
        return q.isEmpty() || article.title.contains(q, ignoreCase = true)
    }

    /** 文库里的标签和篇数：先按篇数从多到少，篇数相同按名称排 */
    fun tagCounts(articles: List<ArticleItem>): List<TagCount> =
        countBy(articles, { tagOf(it) }, { it }).map { TagCount(it.value, it.count) }

    fun sourceCounts(articles: List<ArticleItem>): List<OptionCount> =
        countBy(articles, { it.sourceType }, { sourceLabel(it) })

    fun langCounts(articles: List<ArticleItem>): List<OptionCount> =
        countBy(articles, { it.lang }, { langLabel(it) })

    private fun countBy(
        articles: List<ArticleItem>,
        valueOf: (ArticleItem) -> String,
        labelOf: (String) -> String
    ): List<OptionCount> =
        articles.groupingBy { valueOf(it) }.eachCount()
            .map { (value, count) -> OptionCount(value, labelOf(value), count) }
            .sortedWith(compareByDescending<OptionCount> { it.count }.thenBy { it.value })

    /** 最近一次朗读是什么时候；没练过为 0 */
    fun lastPracticedAt(article: ArticleItem): Long = article.sessions.maxOfOrNull { it.createdAt } ?: 0L

    /** 选中的教材 / 来源 / 语言在文库里已经不存在时当作没选，免得选了却一篇都看不到 */
    fun sanitized(
        options: ArticleFilterOptions,
        tagCounts: List<TagCount>,
        sourceCounts: List<OptionCount>,
        langCounts: List<OptionCount>
    ): ArticleFilterOptions = options.copy(
        tags = options.tags.intersect(tagCounts.map { it.tag }.toSet()),
        sources = options.sources.intersect(sourceCounts.map { it.value }.toSet()),
        lang = if (langCounts.any { it.value == options.lang }) options.lang else ""
    )

    /** 同时满足所有条件的篇目（并且），再按排序方式排；开了倒序就把结果整个倒过来 */
    fun apply(articles: List<ArticleItem>, options: ArticleFilterOptions): List<ArticleItem> {
        val kept = articles.filter { matches(it, options) }
        val sorted = when (options.sort) {
            ArticleSort.DEFAULT -> kept.sortedByDescending { it.createdAt }
            ArticleSort.RECENT_PRACTICED -> kept.sortedWith(
                compareByDescending<ArticleItem> { lastPracticedAt(it) }.thenByDescending { it.createdAt }
            )
            ArticleSort.TITLE -> kept.sortedWith(
                compareBy<ArticleItem> { it.title }.thenByDescending { it.createdAt }
            )
        }
        return if (options.reverse) sorted.reversed() else sorted
    }

    private fun matches(article: ArticleItem, options: ArticleFilterOptions): Boolean =
        matchesSearch(article, options.query) &&
            (options.tags.isEmpty() || tagOf(article) in options.tags) &&
            (options.lang.isEmpty() || article.lang == options.lang) &&
            (options.sources.isEmpty() || article.sourceType in options.sources) &&
            (!options.onlyWithErrors || article.pendingErrors.any { !it.resolved }) &&
            (!options.onlyPracticed || article.sessions.isNotEmpty())

    /** 生效条件的个数（筛选图标上的小圆标）：搜索、教材、语言、来源、两个开关、排序、倒序各算 1 */
    fun activeCount(options: ArticleFilterOptions): Int = listOf(
        options.query.isNotBlank(),
        options.tags.isNotEmpty(),
        options.lang.isNotEmpty(),
        options.sources.isNotEmpty(),
        options.onlyWithErrors,
        options.onlyPracticed,
        options.sort != ArticleSort.DEFAULT,
        options.reverse
    ).count { it }

    /** 筛选摘要的文字：各条件用「 · 」连起来；没有条件时是空串 */
    fun describe(options: ArticleFilterOptions, tagOrder: List<String>, sourceOrder: List<String>): String {
        val parts = mutableListOf<String>()
        options.query.trim().takeIf { it.isNotEmpty() }?.let { parts.add("「$it」") }
        // 名字按文库里的顺序列；选中的都不在文库里时这一段不写
        tagOrder.filter { it in options.tags }.takeIf { it.isNotEmpty() }?.let { parts.add(joinNames(it)) }
        if (options.lang.isNotEmpty()) parts.add(langLabel(options.lang))
        sourceOrder.filter { it in options.sources }.takeIf { it.isNotEmpty() }?.let { names ->
            parts.add(joinNames(names.map { sourceLabel(it) }))
        }
        if (options.onlyWithErrors) parts.add("还有错句")
        if (options.onlyPracticed) parts.add("练过的")
        if (options.sort != ArticleSort.DEFAULT) parts.add("按${options.sort.label}")
        if (options.reverse) parts.add("倒序")
        return parts.joinToString(" · ")
    }

    /** 最多列 3 个名字，再多写成「A、B、C 等 N 个」 */
    private fun joinNames(names: List<String>): String =
        if (names.size > 3) names.take(3).joinToString("、") + " 等 ${names.size} 个" else names.joinToString("、")

    /** 某一篇的状态（HomeAgenda.summarize 的 state）是否属于这个筛选标签：「全部」不含已归档的 */
    fun matchesStatus(state: String, filterKey: String): Boolean = when (filterKey) {
        "archived" -> state == "archived"
        "practice" -> state == "practice"
        "review" -> state == "review"
        "passed" -> state == "passed"
        else -> state != "archived"
    }
}
