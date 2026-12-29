package com.readcraft.app

import com.readcraft.app.domain.ArticleFilter
import com.readcraft.app.model.ArticleItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 「我的篇目」的搜索和教材筛选：规则见 docs/design/v1.8-interactions.md 第 4 节；iOS / uni-app x 的测试断言相同 */
class ArticleFilterTest {

    private fun article(id: String, title: String, tag: String = "") =
        ArticleItem(id = id, title = title, tag = tag, content = "正文", createdAt = 1L, updatedAt = 1L)

    @Test
    fun tagOf_blankTagBecomesUntagged() {
        assertEquals("未分类", ArticleFilter.tagOf(article("a", "风", tag = "")))
        assertEquals("未分类", ArticleFilter.tagOf(article("a", "风", tag = "   ")))
        assertEquals("语文·一年级上册", ArticleFilter.tagOf(article("a", "风", tag = " 语文·一年级上册 ")))
    }

    @Test
    fun matchesSearch_titleContainsIgnoringCaseAndSurroundingSpaces() {
        val jingye = article("a", "《静夜思》·李白", tag = "语文")
        val yonge = article("b", "《咏鹅》·骆宾王", tag = "语文")
        val sonnet = article("c", "Sonnet 18: Shall I compare thee to a summer's day?", tag = "英语")
        assertTrue(ArticleFilter.matchesSearch(jingye, "  静夜 "))
        assertTrue(ArticleFilter.matchesSearch(sonnet, "summer"))
        assertTrue(ArticleFilter.matchesSearch(sonnet, "SUMMER"))
        assertFalse(ArticleFilter.matchesSearch(yonge, "静夜思》"))
        assertTrue(ArticleFilter.matchesSearch(yonge, ""))
        assertTrue(ArticleFilter.matchesSearch(yonge, "   "))
    }

    @Test
    fun tagCounts_wholeLibrarySortedByCountThenName() {
        val articles = listOf(
            article("1", "秋天", "语文·一年级上册"), article("2", "小小的船", "语文·一年级上册"), article("3", "江南", "语文·一年级上册"),
            article("4", "枣核", "数学·三年级下册"), article("5", "漏", "数学·三年级下册"),
            article("6", "Sonnet", "英语·基础"),
            article("7", "风"), article("8", "雨", tag = " ")
        )
        val counts = ArticleFilter.tagCounts(articles)
        assertEquals(
            listOf("语文·一年级上册" to 3, "数学·三年级下册" to 2, "未分类" to 2, "英语·基础" to 1),
            counts.map { it.tag to it.count }
        )
    }

    @Test
    fun scoped_searchAndTagAreBothApplied() {
        val articles = listOf(
            article("1", "《静夜思》·李白", "语文·一年级上册"),
            article("2", "《咏鹅》·骆宾王", "语文·一年级上册"),
            article("3", "Sonnet 18", "英语·基础"),
            article("4", "静夜曲", "英语·基础")
        )
        // 「静夜」同时命中《静夜思》和《静夜曲》
        assertEquals(listOf("1", "4"), ArticleFilter.scoped(articles, "静夜", "").map { it.id })
        assertEquals(listOf("1", "2"), ArticleFilter.scoped(articles, "", "语文·一年级上册").map { it.id })
        assertEquals(listOf("4"), ArticleFilter.scoped(articles, "静夜", "英语·基础").map { it.id })
        assertEquals(listOf("1", "2", "3", "4"), ArticleFilter.scoped(articles, " ", "").map { it.id })
    }

    @Test
    fun effectiveTag_fallsBackToAllWhenFewTagsOrTagGone() {
        val counts = ArticleFilter.tagCounts(listOf(article("1", "秋天", "语文·一年级上册")))
        assertEquals("", ArticleFilter.effectiveTag(counts, "语文·一年级上册"))
        val many = ArticleFilter.tagCounts(listOf(article("1", "秋天", "语文·一年级上册"), article("2", "Sonnet", "英语·基础")))
        assertEquals("英语·基础", ArticleFilter.effectiveTag(many, "英语·基础"))
        assertEquals("", ArticleFilter.effectiveTag(many, "数学·三年级下册"))
        assertEquals("", ArticleFilter.effectiveTag(many, ""))
    }

    @Test
    fun matchesStatus_followsTheFilterChips() {
        assertTrue(ArticleFilter.matchesStatus("practice", "all"))
        assertTrue(ArticleFilter.matchesStatus("passed", "all"))
        assertFalse(ArticleFilter.matchesStatus("archived", "all"))
        assertTrue(ArticleFilter.matchesStatus("archived", "archived"))
        assertTrue(ArticleFilter.matchesStatus("review", "review"))
        assertFalse(ArticleFilter.matchesStatus("review", "passed"))
    }
}
