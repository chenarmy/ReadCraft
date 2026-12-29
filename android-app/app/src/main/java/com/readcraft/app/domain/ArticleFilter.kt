package com.readcraft.app.domain

import com.readcraft.app.model.ArticleItem

/**
 * 「我的篇目」的搜索和教材筛选（v1.10）：篇目多了以后只按状态筛不够用。
 * 纯逻辑，不依赖界面；iOS / uni-app x 端逐条对应（ArticleFilter），三端的测试断言相同。
 * 规则见 docs/design/v1.8-interactions.md 第 4 节。
 */
object ArticleFilter {
    data class TagCount(val tag: String, val count: Int)

    /** 没填标签的篇目归在这一类 */
    const val UNTAGGED = "未分类"

    /** 篇目的标签：去掉首尾空格；空标签归为「未分类」 */
    fun tagOf(article: ArticleItem): String = article.tag.trim().ifBlank { UNTAGGED }

    /** 搜索是否命中：标题包含输入的文字（不分大小写）；空 = 不限 */
    fun matchesSearch(article: ArticleItem, query: String): Boolean {
        val q = query.trim()
        return q.isEmpty() || article.title.contains(q, ignoreCase = true)
    }

    /** 当前搜索 + 教材范围内的篇目：两个条件是「并且」，不受状态筛选影响 */
    fun scoped(articles: List<ArticleItem>, query: String, tag: String): List<ArticleItem> =
        articles.filter { matchesSearch(it, query) && (tag.isEmpty() || tagOf(it) == tag) }

    /** 文库里的标签和篇数：整个文库的数量，不受搜索和状态筛选影响；篇数多的在前，篇数相同按名称排 */
    fun tagCounts(articles: List<ArticleItem>): List<TagCount> =
        articles.groupingBy { tagOf(it) }.eachCount()
            .map { (tag, count) -> TagCount(tag, count) }
            .sortedWith(compareByDescending<TagCount> { it.count }.thenBy { it.tag })

    /** 有效标签：文库里的标签不足 2 种、或选中的标签已经不在了 → ""（全部教材） */
    fun effectiveTag(tagCounts: List<TagCount>, selected: String): String =
        if (tagCounts.size >= 2 && tagCounts.any { it.tag == selected }) selected else ""

    /** 某一篇的状态（HomeAgenda.summarize 的 state）是否属于这个筛选标签 */
    fun matchesStatus(state: String, filterKey: String): Boolean = when (filterKey) {
        "archived" -> state == "archived"
        "practice" -> state == "practice"
        "review" -> state == "review"
        "passed" -> state == "passed"
        else -> state != "archived"
    }
}
