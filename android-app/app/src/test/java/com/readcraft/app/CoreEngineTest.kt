package com.readcraft.app

import com.readcraft.app.audio.WavHeaderUtils
import com.readcraft.app.domain.PaginationEngine
import com.readcraft.app.domain.ReadingDiffEngine
import com.readcraft.app.media.CropMath
import com.readcraft.app.media.CropRectPct
import com.readcraft.app.model.PendingReadingError
import com.readcraft.app.model.ReadingSession
import com.readcraft.app.network.ApiUrlUtils
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CoreEngineTest {

    @Test
    fun bilingualDiffEngine_handlesChineseEnglishAndMixed() {
        val en = ReadingDiffEngine.computeDiff(
            "Deliberate reading is not merely moving your eyes.",
            "Deliberate reading is not moving your eyes."
        )
        assertEquals(1, en.miss)
        assertEquals(7, en.ok)
        assertEquals(0, en.sub)

        val zh = ReadingDiffEngine.computeDiff("浩浩汤汤，朝晖夕阴", "浩浩荡荡，朝晖夕阳")
        assertEquals(5, zh.ok)
        assertEquals(3, zh.sub)
        assertEquals(0, zh.miss)
        assertEquals(0, zh.extra)

        val mixed = ReadingDiffEngine.computeDiff(
            "深度阅读的核心是 Active Recall。",
            "深度阅读的核心是 active recall。"
        )
        assertEquals(100, mixed.accuracy)
        assertEquals("MIXED", ReadingDiffEngine.detectLanguage("深度阅读 Active Recall 主动回忆"))
    }

    @Test
    fun paginationEngine_handlesListsSegmentsAndMastery() {
        val list = (1..25).map { "item_$it" }
        val p1 = PaginationEngine.paginateList(list, 1, 10, cumulative = true)
        assertEquals(10, p1.list.size)
        assertEquals(3, p1.totalPages)
        assertTrue(p1.hasMore)

        val p3 = PaginationEngine.paginateList(list, 3, 10, cumulative = true)
        assertEquals(25, p3.list.size)
        assertFalse(p3.hasMore)

        val blocks = PaginationEngine.buildArticlePages("S1. S2. S3. S4. S5. S6. S7.", emptyList(), 3)
        assertEquals(3, blocks.size)
        assertEquals(6, blocks[2].sentenceStartIndex)

        val reordered = PaginationEngine.reorderSegments(listOf("A", "B", "C"), 2, -1)
        assertEquals(listOf("A", "C", "B"), reordered)

        val prog = PaginationEngine.computeSegmentProgressList(
            pageCount = 2,
            sessions = listOf(
                ReadingSession("s1", "a1", 0, "", "朗读", pageIndex = 0, recognizedText = "ok", accuracy = 98, errorCount = 0)
            ),
            pendingErrors = listOf(
                PendingReadingError(sentenceIndex = 2, pageIndex = 1, text = "x", summary = "err", resolved = false)
            ),
            passThreshold = 95
        )
        assertTrue(prog[0].passed)
        assertFalse(prog[1].passed)
        assertEquals(1, prog[1].pendingErrorCount)
    }

    @Test
    fun apiUrlsAndCropAndWavHeader_workCorrectly() {
        assertEquals(
            "https://open.bigmodel.cn/api/coding/paas/v4/chat/completions",
            ApiUrlUtils.chatCompletionsUrl("https://open.bigmodel.cn/api/coding/paas/v4/")
        )
        assertEquals(
            "https://api.deepseek.com/v1/chat/completions",
            ApiUrlUtils.chatCompletionsUrl("https://api.deepseek.com")
        )
        assertEquals(
            "https://api.deepseek.com/v1/tools/asr",
            ApiUrlUtils.deepSeekToolUrl("https://api.deepseek.com/", "/tools/asr")
        )
        assertEquals(
            """{"ok":true}""",
            ApiUrlUtils.extractJsonBlock("```json\n{\"ok\":true}\n```")
        )

        val norm = CropMath.normalize(CropRectPct(-0.2f, 0.96f, 0.01f, 1.4f))
        assertEquals(0f, norm.left, 0.001f)
        assertTrue(norm.right - norm.left >= 0.10f)
        assertEquals(1f, norm.bottom, 0.001f)

        val header = WavHeaderUtils.buildHeader(32000)
        assertEquals(44, header.size)
        assertEquals('R'.code.toByte(), header[0])
        assertEquals('W'.code.toByte(), header[8])
    }
}
