package com.readcraft.app

import com.readcraft.app.audio.ChinesePolyphoneNormalizer
import com.readcraft.app.audio.WavHeaderUtils
import com.readcraft.app.domain.PaginationEngine
import com.readcraft.app.domain.ReadingDiffEngine
import com.readcraft.app.media.CropMath
import com.readcraft.app.media.CropRectPct
import com.readcraft.app.model.PendingReadingError
import com.readcraft.app.model.ReadingSession
import com.readcraft.app.network.ApiUrlUtils
import com.readcraft.app.network.HomeworkJsonParser
import com.readcraft.app.network.VersionUtils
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
            "https://api.deepseek.com/v1/tools/tts",
            ApiUrlUtils.deepSeekToolUrl("https://api.deepseek.com/", "/tools/tts")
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

    @Test
    fun homeworkJsonParser_handlesLatexTruncationAndNeverLeaksRawJson() {
        val rawWithLatex = """
            好的，这是批改结果：
            ```json
            {
              "subject": "数学",
              "title": "分数乘法练习",
              "summary": "共 2 题，对 1 题",
              "items": [
                {
                  "no": 1,
                  "question": "计算 \frac{1}{2} \times 4",
                  "userAnswer": 3,
                  "correctAnswer": 2,
                  "status": "WRONG",
                  "explanation": ["分子相乘得 4", "4 除以 2 等于 2"],
                  "knowledge": "分数乘法"
                },
                {
                  "no": "第 2 题",
                  "question": "3 + 5 = ?",
                  "userAnswer": "8",
                  "correctAnswer": "8",
                  "status": "CORRECT",
                  "explanation": "计算正确",
                  "knowledge": "加法"
                }
              ]
            }
            ```
        """.trimIndent()
        val res = HomeworkJsonParser.parseHomeworkResult(rawWithLatex, "数学", "", "deepseek")
        assertEquals("数学", res.subject)
        assertEquals(2, res.items.size)
        assertEquals("2", res.items[0].correctAnswer)
        assertTrue(res.items[0].explanation.contains("分子相乘得 4"))
        assertFalse(res.items[0].explanation.contains("\"items\""))

        // Truncated JSON recovery
        val truncated = """{"subject":"英语","title":"语法练习","summary":"共2题","items":[{"no":"第1题","question":"He ___ to school.","userAnswer":"go","correctAnswer":"goes","status":"WRONG","explanation":"第三人称单数动词加es","knowledge":"一般现在时"},{"no":"第2题","question":"She"""
        val salvaged = HomeworkJsonParser.parseHomeworkResult(truncated, "英语", "", "deepseek")
        assertEquals(1, salvaged.items.size)
        assertEquals("goes", salvaged.items[0].correctAnswer)
        assertFalse(salvaged.items[0].explanation.contains("{"))

        // Diff error summary
        val diff = ReadingDiffEngine.computeDiff("Deliberate reading is not merely moving", "Deliberate reading is not movie")
        val summary = ReadingDiffEngine.summarizeDiffErrors(diff)
        assertTrue(summary.contains("merely"))
        assertTrue(summary.contains("moving"))

        // Serverless updater version comparison & proxy prefix
        assertTrue(VersionUtils.isNewerVersion("v1.3.0", "1.2.0"))
        assertTrue(VersionUtils.isNewerVersion("1.10.0", "1.2.9"))
        assertFalse(VersionUtils.isNewerVersion("1.2.0", "1.2.0"))
        assertFalse(VersionUtils.isNewerVersion("1.1.9", "1.2.0"))
        assertEquals(
            "https://ghfast.top/https://github.com/chenarmy/ReadCraft/releases/latest/download/version.json",
            VersionUtils.applyProxyPrefix(VersionUtils.VERSION_MANIFEST_URL, "https://ghfast.top")
        )
    }

    @Test
    fun chinesePolyphoneNormalizer_fixesYueyangloujiAndClassicalPhrases() {
        val sample = "予观夫巴陵胜状，在洞庭一湖。衔远山，吞长江，浩浩汤汤，横无际涯，朝晖夕阴，气象万千。"
        val normalized = ChinesePolyphoneNormalizer.normalizeForTts(sample)
        assertTrue(normalized.contains("于观扶"))
        assertTrue(normalized.contains("浩浩商商"))
        assertTrue(normalized.contains("招晖夕阴"))
        assertFalse(normalized.contains("浩浩汤汤"))

        assertEquals("一叶篇舟，不亦悦乎", ChinesePolyphoneNormalizer.normalizeForTts("一叶扁舟，不亦说乎"))
        assertEquals("Deliberate reading is great.", ChinesePolyphoneNormalizer.normalizeForTts("Deliberate reading is great."))
    }

    @Test
    fun homophoneTolerance_acceptsAsrHomophonesWhileStillCatchingRealErrors() {
        // “雹雨交加”被 ASR 转成“暴雨交加”：开启同音容错后应自动放行
        val tolerated = ReadingDiffEngine.computeDiff("雹雨交加", "暴雨交加", homophoneTolerance = true)
        assertEquals(100, tolerated.accuracy)
        assertEquals(1, tolerated.homophone)
        assertEquals(0, tolerated.sub)
        assertTrue(ReadingDiffEngine.detectErrorSentences("雹雨交加。", "暴雨交加。", 0, 0, homophoneTolerance = true).isEmpty())

        // 关闭同音容错时仍按严格字面判错
        val strict = ReadingDiffEngine.computeDiff("雹雨交加", "暴雨交加", homophoneTolerance = false)
        assertEquals(75, strict.accuracy)
        assertEquals(1, strict.sub)

        // 古文“浩浩汤汤(shāng shāng)”若被 ASR 转成“浩浩商商”应放行，但读成“浩浩荡荡”仍须判错
        val shangOk = ReadingDiffEngine.computeDiff("浩浩汤汤", "浩浩商商", homophoneTolerance = true)
        assertEquals(100, shangOk.accuracy)
        assertEquals(2, shangOk.homophone)

        val realErr = ReadingDiffEngine.computeDiff("浩浩汤汤，朝晖夕阴", "浩浩荡荡，朝晖夕阳", homophoneTolerance = true)
        assertEquals(3, realErr.sub)
        assertEquals(0, realErr.homophone)

        // 精确字匹配优先于同音匹配
        val exactPriority = ReadingDiffEngine.computeDiff("雹暴", "暴", homophoneTolerance = true)
        assertEquals(0, exactPriority.homophone)
        assertEquals(1, exactPriority.ok)
        assertEquals(1, exactPriority.miss)
    }
}
