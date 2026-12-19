package com.readcraft.app

import com.readcraft.app.audio.ChinesePolyphoneNormalizer
import com.readcraft.app.audio.WavHeaderUtils
import com.readcraft.app.domain.PaginationEngine
import com.readcraft.app.domain.ReadingDiffEngine
import com.readcraft.app.domain.ReadingLoad
import com.readcraft.app.media.CropMath
import com.readcraft.app.media.CropRectPct
import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.PendingReadingError
import com.readcraft.app.model.ReadingSession
import com.readcraft.app.network.ApiUrlUtils
import com.readcraft.app.network.HomeworkJsonParser
import com.readcraft.app.network.VersionUtils
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class CoreEngineTest {

    private val dayMs = 24L * 3600_000L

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

    @Test
    fun pagination_splitsLongOcrPagesAndKeepsGlobalSentenceIndex() {
        // 多页录入：OCR 原页内继续按「每页句数」切分，长页不再整页成为一段
        val pageA = (1..7).joinToString("") { "第${it}句内容。" }
        val pageB = (8..9).joinToString("") { "第${it}句内容。" }
        val blocks = PaginationEngine.buildArticlePages("合并全文", listOf(pageA, pageB), 3)
        assertEquals(4, blocks.size)
        assertEquals(listOf(0, 3, 6, 7), blocks.map { it.sentenceStartIndex })
        assertEquals("第1句内容。 第2句内容。 第3句内容。", blocks[0].text)
        assertEquals(pageB, blocks[3].text) // 未被切分的原页保留原始文本

        // 单段文本：句子数量没超，但朗读负荷超限时也要再切（每句 150 单位，两句已超过 220）
        val longSentence = "字".repeat(150) + "。"
        val longBlocks = PaginationEngine.buildArticlePages(List(4) { longSentence }.joinToString(" "), emptyList(), 5)
        assertEquals(4, longBlocks.size)
        assertEquals(150, ReadingLoad.units(longSentence))
        assertEquals(100, ReadingLoad.estimateSeconds("字".repeat(320)))
        assertEquals(10, ReadingLoad.estimateSeconds(List(22) { "word" }.joinToString(" ")))
        assertEquals(0, ReadingLoad.estimateSeconds("……"))

        // 没有任何句子的文本仍保留为单独一段
        val blank = PaginationEngine.buildArticlePages("", emptyList(), 5)
        assertEquals(1, blank.size)
        assertEquals("", blank[0].text)
    }

    @Test
    fun passResult_keepsReviewScheduleConsistentAcrossPaths() {
        fun article(lastPassedAt: Long, stage: Int, status: String = "PASSED") = ArticleItem(
            id = "a", title = "t", content = "c", status = status,
            createdAt = 0, updatedAt = 0, lastPassedAt = lastPassedAt, reviewStage = stage
        )
        val now = 1_000_000_000_000L

        // 首次通关：从今天起算第 1 阶段，1 天后复习
        val first = PaginationEngine.applyPassResult(article(0, 0, "PRACTICING"), allPassed = true, nowMs = now)
        assertEquals("PASSED", first.status)
        assertEquals(now, first.lastPassedAt)
        assertEquals(0, first.reviewStage)
        assertTrue(PaginationEngine.isDueForReview(first.lastPassedAt, first.reviewStage, now + dayMs))

        // 同日重复通关（如重测）：不推进复习阶段，也不重置复习日期
        val sameDay = PaginationEngine.applyPassResult(article(now, 0), allPassed = true, nowMs = now + 3600_000L)
        assertEquals(now, sameDay.lastPassedAt)
        assertEquals(0, sameDay.reviewStage)

        // 到期复习通过：进入下一阶段（3 天）
        val due = PaginationEngine.applyPassResult(article(now, 0), allPassed = true, nowMs = now + 2 * dayMs)
        assertEquals(now + 2 * dayMs, due.lastPassedAt)
        assertEquals(1, due.reviewStage)
        assertFalse(PaginationEngine.isDueForReview(due.lastPassedAt, due.reviewStage, now + 3 * dayMs))

        // 未全部通过：回到练习中，复习计划不动
        val failed = PaginationEngine.applyPassResult(article(now, 1), allPassed = false, nowMs = now + dayMs)
        assertEquals("PRACTICING", failed.status)
        assertEquals(now, failed.lastPassedAt)
        assertEquals(1, failed.reviewStage)

        // 完成最后一个阶段（30 天）后毕业，不再提醒
        val last = PaginationEngine.applyPassResult(article(now, 4), allPassed = true, nowMs = now + 31 * dayMs)
        assertEquals(5, last.reviewStage)
        assertFalse(PaginationEngine.isDueForReview(last.lastPassedAt, last.reviewStage, now + 400 * dayMs))
        assertEquals(
            "已通关 · 复习计划已完成",
            PaginationEngine.reviewLabel(last.lastPassedAt, last.reviewStage, now + 400 * dayMs)
        )
    }

    @Test
    fun reconcile_remapsErrorsAndSessionsAfterPaginationChanges() {
        val s1 = "春风又绿江南岸。"
        val s2 = "明月何时照我还。"
        val s3 = "欲穷千里目。"
        val s4 = "更上一层楼。"
        val content = listOf(s1, s2, s3, s4).joinToString(" ")
        val base = ArticleItem(
            id = "a", title = "t", content = content, status = "PRACTICING", createdAt = 0, updatedAt = 0,
            sessions = listOf(
                // 旧数据没有句序号，且页码是按旧分段记录的（这里故意记错）
                ReadingSession("old", "a", 0, "", "朗读", pageIndex = 1, recognizedText = s1 + s2, accuracy = 100, errorCount = 0),
                ReadingSession("new", "a", 0, "", "朗读", pageIndex = 1, recognizedText = s1 + s2, accuracy = 100, errorCount = 0,
                    sentenceStartIndex = 2, sentenceCount = 2)
            ),
            pendingErrors = listOf(
                PendingReadingError(sentenceIndex = 2, pageIndex = 0, text = s3, summary = "漏读"),
                PendingReadingError(sentenceIndex = 0, pageIndex = 0, text = s1, summary = "漏读")
            )
        )
        // 每页句数从 4 改成 2：第 2、3 句现在属于第 1 段
        val pages = PaginationEngine.buildArticlePages(content, emptyList(), 2)
        val fixed = PaginationEngine.reconcileArticle(base, pages)

        assertEquals(1, fixed.pendingErrors[0].pageIndex)
        assertEquals(0, fixed.pendingErrors[1].pageIndex)
        assertEquals(0, fixed.sessions[0].pageIndex) // 历史记录按转写文本归位到第 0 段
        assertEquals(1, fixed.sessions[1].pageIndex) // 新记录按全局句序号归位到第 1 段

        // 已经一致的数据原样返回，不会产生多余写入
        assertTrue(PaginationEngine.reconcileArticle(fixed, pages) === fixed)
    }

    @Test
    fun applyEditedContent_relocatesErrorsAndDropsStaleOnes() {
        val s1 = "学而时习之。"
        val s2 = "不亦说乎。"
        val s3 = "有朋自远方来。"
        val base = ArticleItem(
            id = "a", title = "旧标题", content = listOf(s1, s2, s3).joinToString(" "), status = "PASSED",
            createdAt = 0, updatedAt = 0, lastPassedAt = 10, reviewStage = 1,
            sessions = listOf(
                ReadingSession("s", "a", 0, "", "朗读", pageIndex = 0, recognizedText = s1 + s2, accuracy = 100, errorCount = 0,
                    sentenceStartIndex = 0, sentenceCount = 2)
            ),
            pendingErrors = listOf(
                PendingReadingError(sentenceIndex = 1, pageIndex = 0, text = s2, summary = "误读"),
                PendingReadingError(sentenceIndex = 2, pageIndex = 1, text = s3, summary = "漏读", resolved = true)
            )
        )

        // 在开头插入两句：原句仍在，错句按文字重新定位到新的句序号，朗读记录按转写文本归位到新的第 1 段
        val inserted = PaginationEngine.applyEditedContent(
            article = base, segments = listOf("新句甲。 新句乙。 $s1 $s2 $s3"), sentencesPerPage = 2,
            passThreshold = 95, newTitle = "新标题", nowMs = 42
        )
        assertNotNull(inserted)
        inserted!!
        assertEquals("新标题", inserted.title)
        assertEquals("新句甲。 新句乙。 学而时习之。 不亦说乎。 有朋自远方来。", inserted.content)
        assertEquals(listOf(3, 4), inserted.pendingErrors.map { it.sentenceIndex })
        assertEquals(listOf(1, 2), inserted.pendingErrors.map { it.pageIndex })
        assertEquals(-1, inserted.sessions[0].sentenceStartIndex)
        assertEquals(1, inserted.sessions[0].pageIndex)
        // 新增的两句还没读过，不算通关；复习计划保持不动
        assertEquals("PRACTICING", inserted.status)
        assertEquals(10, inserted.lastPassedAt)
        assertEquals(1, inserted.reviewStage)

        // 删除/改写了出错的句子：对应错句一并移除；只剩无效内容时返回 null
        val removed = PaginationEngine.applyEditedContent(
            article = base, segments = listOf(s1, "改写后的句子。"), sentencesPerPage = 5,
            passThreshold = 95, newTitle = "旧标题", nowMs = 42
        )
        assertNotNull(removed)
        assertTrue(removed!!.pendingErrors.isEmpty())

        assertNull(
            PaginationEngine.applyEditedContent(
                article = base, segments = listOf("  ", ""), sentencesPerPage = 5,
                passThreshold = 95, newTitle = "旧标题", nowMs = 42
            )
        )
    }

    @Test
    fun wavSplit_cutsAtPauseInsteadOfFixedBoundary() {
        val bps = WavHeaderUtils.BYTES_PER_SECOND
        val totalSec = 125
        val pcm = ByteArray(totalSec * bps)
        fun fillLoud(fromSec: Int, toSec: Int) {
            var i = fromSec * bps
            var sampleIndex = 0
            while (i < toSec * bps) {
                val s = if (sampleIndex % 2 == 0) 8000 else -8000
                pcm[i] = (s and 0xFF).toByte()
                pcm[i + 1] = ((s shr 8) and 0xFF).toByte()
                i += 2
                sampleIndex++
            }
        }
        // 0~104s 有声，104~106s 停顿，106~125s 有声
        fillLoud(0, 104)
        fillLoud(106, totalSec)

        val dir = File(System.getProperty("java.io.tmpdir"), "rc_wav_test_${System.currentTimeMillis()}").apply { mkdirs() }
        try {
            val src = File(dir, "source.wav")
            src.writeBytes(WavHeaderUtils.buildHeader(pcm.size) + pcm)

            val chunks = WavHeaderUtils.splitWavIfNeeded(src, dir)
            assertEquals(2, chunks.size)
            val firstData = chunks[0].length() - 44
            val secondData = chunks[1].length() - 44
            // 切点落在 104s 的停顿处，而不是固定的 110s
            assertEquals(104 * bps.toLong(), firstData)
            assertEquals(21 * bps.toLong(), secondData)

            // 不超过上限的录音不会被切分
            val short = File(dir, "short.wav")
            short.writeBytes(WavHeaderUtils.buildHeader(bps) + ByteArray(bps))
            assertEquals(listOf(short), WavHeaderUtils.splitWavIfNeeded(short, dir))
        } finally {
            dir.deleteRecursively()
        }
    }
}
