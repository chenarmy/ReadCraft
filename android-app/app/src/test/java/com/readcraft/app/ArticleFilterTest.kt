package com.readcraft.app

import com.readcraft.app.domain.ArticleFilter
import com.readcraft.app.domain.ArticleFilterOptions
import com.readcraft.app.domain.ArticleSort
import com.readcraft.app.domain.HomeListMemory
import com.readcraft.app.domain.HomeListState
import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.PendingReadingError
import com.readcraft.app.model.ReadingSession
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 「我的篇目」筛选弹窗的规则：docs/design/v1.8-interactions.md 第 4 节。
 * iOS / uni-app x 端的测试断言与这里相同。
 */
class ArticleFilterTest {

    private fun session(createdAt: Long) = ReadingSession(
        id = "s$createdAt", articleId = "a", createdAt = createdAt, createdAtLabel = "", mode = "看原文朗读",
        recognizedText = "床前明月光", accuracy = 95, errorCount = 0
    )

    private fun pending(resolved: Boolean) = PendingReadingError(sentenceIndex = 0, text = "床前明月光", summary = "漏读", resolved = resolved)

    private fun a1() = ArticleItem(
        id = "a1", title = "《静夜思》·李白", tag = "语文·一年级上册", lang = "ZH", sourceType = "背诵库",
        content = "床前明月光", createdAt = 101L, updatedAt = 101L
    )

    private fun a2() = ArticleItem(
        id = "a2", title = "《咏鹅》·骆宾王", tag = "语文·一年级上册", lang = "ZH", sourceType = "PDF 识别",
        content = "鹅鹅鹅", createdAt = 102L, updatedAt = 102L, sessions = listOf(session(500L)), pendingErrors = listOf(pending(false))
    )

    private fun a3() = ArticleItem(
        id = "a3", title = "Sonnet 18", tag = "英语·基础", lang = "EN", sourceType = "DeepSeek OCR",
        content = "Shall I compare thee", createdAt = 103L, updatedAt = 103L, sessions = listOf(session(900L))
    )

    private fun a4() = ArticleItem(
        id = "a4", title = "江南", tag = "", lang = "ZH", sourceType = "",
        content = "江南可采莲", createdAt = 104L, updatedAt = 104L, pendingErrors = listOf(pending(true))
    )

    private fun fixture() = listOf(a1(), a2(), a3(), a4())

    private fun ids(articles: List<ArticleItem>) = articles.map { it.id }

    @Test
    fun labels_tagSourceAndLang() {
        assertEquals("未分类", ArticleFilter.tagOf(a4()))
        assertEquals("未分类", ArticleFilter.tagOf(a4().copy(tag = "   ")))
        assertEquals("语文·一年级上册", ArticleFilter.tagOf(a1().copy(tag = " 语文·一年级上册 ")))

        assertEquals("拍照识别", ArticleFilter.sourceLabel("DeepSeek OCR"))
        assertEquals("其它", ArticleFilter.sourceLabel(""))
        assertEquals("PDF 识别", ArticleFilter.sourceLabel("PDF 识别"))

        assertEquals("中文", ArticleFilter.langLabel("ZH"))
        assertEquals("英文", ArticleFilter.langLabel("EN"))
        assertEquals("中英混合", ArticleFilter.langLabel("MIXED"))
        assertEquals("中文", ArticleFilter.langLabel("XX"))
    }

    @Test
    fun matchesSearch_titleContainsIgnoringCaseAndSurroundingSpaces() {
        assertTrue(ArticleFilter.matchesSearch(a1(), "  静夜 "))
        assertTrue(ArticleFilter.matchesSearch(a3(), "sonnet"))
        assertTrue(ArticleFilter.matchesSearch(a3(), "SONNET"))
        assertFalse(ArticleFilter.matchesSearch(a1(), "咏鹅"))
        assertTrue(ArticleFilter.matchesSearch(a1(), ""))
    }

    @Test
    fun counts_sortedByCountDescThenValueAsc() {
        assertEquals(
            listOf(ArticleFilter.TagCount("语文·一年级上册", 2), ArticleFilter.TagCount("未分类", 1), ArticleFilter.TagCount("英语·基础", 1)),
            ArticleFilter.tagCounts(fixture())
        )
        assertEquals(
            listOf(
                ArticleFilter.OptionCount("", "其它", 1),
                ArticleFilter.OptionCount("DeepSeek OCR", "拍照识别", 1),
                ArticleFilter.OptionCount("PDF 识别", "PDF 识别", 1),
                ArticleFilter.OptionCount("背诵库", "背诵库", 1)
            ),
            ArticleFilter.sourceCounts(fixture())
        )
        assertEquals(
            listOf(ArticleFilter.OptionCount("ZH", "中文", 3), ArticleFilter.OptionCount("EN", "英文", 1)),
            ArticleFilter.langCounts(fixture())
        )
    }

    @Test
    fun lastPracticedAt_latestSessionOrZero() {
        assertEquals(500L, ArticleFilter.lastPracticedAt(a2()))
        assertEquals(0L, ArticleFilter.lastPracticedAt(a1()))
    }

    @Test
    fun apply_sortOrders() {
        assertEquals(listOf("a4", "a3", "a2", "a1"), ids(ArticleFilter.apply(fixture(), ArticleFilterOptions())))
        assertEquals(listOf("a3", "a2", "a1", "a4"), ids(ArticleFilter.apply(fixture(), ArticleFilterOptions(sort = ArticleSort.TITLE))))
        assertEquals(
            listOf("a3", "a2", "a4", "a1"),
            ids(ArticleFilter.apply(fixture(), ArticleFilterOptions(sort = ArticleSort.RECENT_PRACTICED)))
        )
    }

    @Test
    fun apply_reverseFlipsTheWholeOrder() {
        val all = fixture()
        assertEquals(listOf("a1", "a2", "a3", "a4"), ids(ArticleFilter.apply(all, ArticleFilterOptions(reverse = true))))
        assertEquals(listOf("a4", "a1", "a2", "a3"), ids(ArticleFilter.apply(all, ArticleFilterOptions(sort = ArticleSort.TITLE, reverse = true))))
        assertEquals(
            listOf("a1", "a4", "a2", "a3"),
            ids(ArticleFilter.apply(all, ArticleFilterOptions(sort = ArticleSort.RECENT_PRACTICED, reverse = true)))
        )
    }

    @Test
    fun apply_conditionsAreCombinedWithAnd() {
        val all = fixture()
        assertEquals(listOf("a2", "a1"), ids(ArticleFilter.apply(all, ArticleFilterOptions(tags = setOf("语文·一年级上册")))))
        assertEquals(listOf("a3"), ids(ArticleFilter.apply(all, ArticleFilterOptions(lang = "EN"))))
        assertEquals(listOf("a3"), ids(ArticleFilter.apply(all, ArticleFilterOptions(sources = setOf("DeepSeek OCR")))))
        assertEquals(listOf("a4"), ids(ArticleFilter.apply(all, ArticleFilterOptions(sources = setOf("")))))
        assertEquals(listOf("a2"), ids(ArticleFilter.apply(all, ArticleFilterOptions(onlyWithErrors = true))))
        assertEquals(listOf("a3", "a2"), ids(ArticleFilter.apply(all, ArticleFilterOptions(onlyPracticed = true))))
        assertEquals(
            listOf("a2"),
            ids(ArticleFilter.apply(all, ArticleFilterOptions(tags = setOf("语文·一年级上册"), onlyPracticed = true)))
        )
        assertEquals(listOf("a1"), ids(ArticleFilter.apply(all, ArticleFilterOptions(query = "静夜"))))
    }

    @Test
    fun activeCount_eachKindOfConditionCountsOnce() {
        assertEquals(0, ArticleFilter.activeCount(ArticleFilterOptions()))
        assertEquals(1, ArticleFilter.activeCount(ArticleFilterOptions(query = "x")))
        assertEquals(1, ArticleFilter.activeCount(ArticleFilterOptions(tags = setOf("A", "B"))))
        assertEquals(1, ArticleFilter.activeCount(ArticleFilterOptions(lang = "EN")))
        assertEquals(1, ArticleFilter.activeCount(ArticleFilterOptions(sources = setOf("背诵库"))))
        assertEquals(1, ArticleFilter.activeCount(ArticleFilterOptions(onlyWithErrors = true)))
        assertEquals(1, ArticleFilter.activeCount(ArticleFilterOptions(onlyPracticed = true)))
        assertEquals(1, ArticleFilter.activeCount(ArticleFilterOptions(sort = ArticleSort.TITLE)))
        assertEquals(1, ArticleFilter.activeCount(ArticleFilterOptions(reverse = true)))
        assertEquals(
            8,
            ArticleFilter.activeCount(
                ArticleFilterOptions(
                    query = "x", tags = setOf("A"), lang = "EN", sources = setOf("背诵库"),
                    onlyWithErrors = true, onlyPracticed = true, sort = ArticleSort.TITLE, reverse = true
                )
            )
        )
    }

    @Test
    fun describe_summaryTextOfActiveConditions() {
        val tagOrder = ArticleFilter.tagCounts(fixture()).map { it.tag }
        val sourceOrder = ArticleFilter.sourceCounts(fixture()).map { it.value }

        assertEquals("", ArticleFilter.describe(ArticleFilterOptions(), tagOrder, sourceOrder))
        assertEquals("「风」", ArticleFilter.describe(ArticleFilterOptions(query = " 风 "), tagOrder, sourceOrder))
        assertEquals(
            "语文·一年级上册、未分类",
            ArticleFilter.describe(ArticleFilterOptions(tags = setOf("未分类", "语文·一年级上册")), tagOrder, sourceOrder)
        )
        val five = listOf("A", "B", "C", "D", "E")
        assertEquals("A、B、C 等 5 个", ArticleFilter.describe(ArticleFilterOptions(tags = five.toSet()), five, sourceOrder))
        assertEquals("A、B、C", ArticleFilter.describe(ArticleFilterOptions(tags = setOf("A", "B", "C")), five, sourceOrder))
        assertEquals("英文", ArticleFilter.describe(ArticleFilterOptions(lang = "EN"), tagOrder, sourceOrder))
        assertEquals(
            "拍照识别、背诵库",
            ArticleFilter.describe(ArticleFilterOptions(sources = setOf("DeepSeek OCR", "背诵库")), tagOrder, sourceOrder)
        )
        assertEquals("还有错句", ArticleFilter.describe(ArticleFilterOptions(onlyWithErrors = true), tagOrder, sourceOrder))
        assertEquals("练过的", ArticleFilter.describe(ArticleFilterOptions(onlyPracticed = true), tagOrder, sourceOrder))
        assertEquals(
            "按最近练过",
            ArticleFilter.describe(ArticleFilterOptions(sort = ArticleSort.RECENT_PRACTICED), tagOrder, sourceOrder)
        )
        assertEquals("按标题", ArticleFilter.describe(ArticleFilterOptions(sort = ArticleSort.TITLE), tagOrder, sourceOrder))
        assertEquals("倒序", ArticleFilter.describe(ArticleFilterOptions(reverse = true), tagOrder, sourceOrder))
        assertEquals(
            "按标题 · 倒序",
            ArticleFilter.describe(ArticleFilterOptions(sort = ArticleSort.TITLE, reverse = true), tagOrder, sourceOrder)
        )
        assertEquals(
            "「风」 · 语文·一年级上册 · 还有错句 · 按标题",
            ArticleFilter.describe(
                ArticleFilterOptions(query = "风", tags = setOf("语文·一年级上册"), onlyWithErrors = true, sort = ArticleSort.TITLE),
                tagOrder, sourceOrder
            )
        )
        // 已经不在文库里的教材不写进摘要
        assertEquals("语文·一年级上册", ArticleFilter.describe(ArticleFilterOptions(tags = setOf("语文·一年级上册", "不见了")), tagOrder, sourceOrder))
    }

    @Test
    fun sanitized_dropsOptionsThatNoLongerExist() {
        val tags = ArticleFilter.tagCounts(fixture())
        val sources = ArticleFilter.sourceCounts(fixture())
        val langs = ArticleFilter.langCounts(fixture())
        val cleaned = ArticleFilter.sanitized(
            ArticleFilterOptions(tags = setOf("语文·一年级上册", "不见了"), sources = setOf("背诵库", "没了"), lang = "MIXED"),
            tags, sources, langs
        )
        assertEquals(setOf("语文·一年级上册"), cleaned.tags)
        assertEquals(setOf("背诵库"), cleaned.sources)
        assertEquals("", cleaned.lang)
    }

    @Test
    fun matchesStatus_followsTheFilterChips() {
        assertTrue(ArticleFilter.matchesStatus("practice", "all"))
        assertTrue(ArticleFilter.matchesStatus("practice", "practice"))
        assertFalse(ArticleFilter.matchesStatus("archived", "all"))
        assertTrue(ArticleFilter.matchesStatus("archived", "archived"))
        assertFalse(ArticleFilter.matchesStatus("review", "passed"))
    }

    // ---------- 记住筛选条件和位置（4.6） ----------

    @Test
    fun homeListMemory_restoreIndexAndPageNeeded() {
        val keys = listOf("all", "practice", "review", "passed", "archived")
        assertEquals("review", HomeListMemory.validFilter("review", keys))
        assertEquals("all", HomeListMemory.validFilter("bogus", keys))
        assertEquals("all", HomeListMemory.validFilter("", keys))

        val ids = listOf("a4", "a3", "a2", "a1")
        // 没有记位置：回到最上面
        assertNull(HomeListMemory.restoreIndex(HomeListState(), ids))
        assertFalse(HomeListMemory.hasPosition(HomeListState()))
        // 那一篇还在：回到它
        assertTrue(HomeListMemory.hasPosition(HomeListState(anchorId = "a2", anchorIndex = 2, anchorOffset = 30)))
        assertEquals(2, HomeListMemory.restoreIndex(HomeListState(anchorId = "a2", anchorIndex = 9), ids))
        // 不在了：按原来的序号回去，不超过列表长度
        assertEquals(2, HomeListMemory.restoreIndex(HomeListState(anchorId = "gone", anchorIndex = 2), ids))
        assertEquals(3, HomeListMemory.restoreIndex(HomeListState(anchorId = "gone", anchorIndex = 99), ids))
        // 现在一篇都没有：回到最上面
        assertNull(HomeListMemory.restoreIndex(HomeListState(anchorId = "a2", anchorIndex = 2), emptyList()))

        assertEquals(1, HomeListMemory.pageNeeded(null, 10))
        assertEquals(1, HomeListMemory.pageNeeded(0, 10))
        assertEquals(1, HomeListMemory.pageNeeded(9, 10))
        assertEquals(2, HomeListMemory.pageNeeded(10, 10))
        assertEquals(3, HomeListMemory.pageNeeded(23, 10))
        assertEquals(24, HomeListMemory.pageNeeded(23, 0))
    }

    @Test
    fun homeListState_jsonRoundTrip() {
        val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
        val state = HomeListState(
            options = ArticleFilterOptions(query = "风", tags = setOf("语文·一年级上册", "未分类"), lang = "ZH", sources = setOf("背诵库"),
                onlyWithErrors = true, onlyPracticed = false, sort = ArticleSort.TITLE, reverse = true),
            filter = "practice", anchorId = "a2", anchorIndex = 2, anchorOffset = 30
        )
        assertEquals(state, json.decodeFromString(HomeListState.serializer(), json.encodeToString(state)))
        // 默认值的那一份也能来回
        assertEquals(HomeListState(), json.decodeFromString(HomeListState.serializer(), json.encodeToString(HomeListState())))
        // 少了字段（旧版本存的）也能读出来
        assertEquals(HomeListState(filter = "review"), json.decodeFromString(HomeListState.serializer(), """{"filter":"review"}"""))
    }
}
