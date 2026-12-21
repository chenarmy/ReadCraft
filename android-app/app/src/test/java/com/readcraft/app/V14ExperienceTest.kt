package com.readcraft.app

import com.readcraft.app.domain.HomeAgenda
import com.readcraft.app.domain.ReadingDiffEngine
import com.readcraft.app.model.AppSettings
import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.PendingReadingError
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * v1.4「让孩子能独立用」：今日任务、篇目状态、结果结论、错句归类、弯引号修复、设置兼容、界面文案不说技术词。
 * 计算规则见 docs/design/v1.4-spec.md 第 3 节。
 */
class V14ExperienceTest {

    private val dayMs = 24L * 3600_000L
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    private fun article(
        id: String,
        status: String = "PRACTICING",
        lastPassedAt: Long = 0L,
        stage: Int = 0,
        updatedAt: Long = 0L,
        archived: Boolean = false,
        errors: Int = 0
    ) = ArticleItem(
        id = id,
        title = "《$id》",
        content = "床前明月光，疑是地上霜。\n\n举头望明月，低头思故乡。",
        pages = listOf("床前明月光，疑是地上霜。", "举头望明月，低头思故乡。"),
        status = status,
        archived = archived,
        createdAt = 0,
        updatedAt = updatedAt,
        lastPassedAt = lastPassedAt,
        reviewStage = stage,
        pendingErrors = (0 until errors).map {
            PendingReadingError(sentenceIndex = it, pageIndex = 0, text = "床前明月光，疑是地上霜。", summary = "漏读「明月」")
        }
    )

    @Test
    fun todayTasks_listsDueFirstThenUnfinishedThenDoneToday() {
        val settings = AppSettings()
        val now = HomeAgenda.startOfDay(1_800_000_000_000L) + 12 * 3600_000L // 某一天的中午
        val due = article("due", status = "PASSED", lastPassedAt = now - 2 * dayMs, stage = 0, updatedAt = 1)
        val doneToday = article("today", status = "PASSED", lastPassedAt = now - 3600_000L, stage = 0, updatedAt = 5)
        val practicing = article("new", updatedAt = 9)
        val resting = article("rest", status = "PASSED", lastPassedAt = now - 10 * dayMs, stage = 3, updatedAt = 3)
        val archived = article("arch", archived = true, updatedAt = 100)

        val tasks = HomeAgenda.todayTasks(listOf(practicing, archived, resting, doneToday, due), settings, now)

        // 今天刚过关的仍留在任务里，卡片才能显示进度；未到期和已归档的不算任务
        assertEquals(listOf("due", "new", "today"), tasks.map { it.article.id })
        assertEquals(listOf(false, false, true), tasks.map { it.doneToday })
        assertTrue(tasks[0].reviewDue)
        assertFalse(tasks[1].reviewDue)
        assertTrue(tasks.all { it.minutes >= 1 })

        val allDone = HomeAgenda.todayTasks(listOf(doneToday), settings, now)
        assertTrue(allDone.single().doneToday)
        assertTrue(HomeAgenda.todayTasks(listOf(resting, archived), settings, now).isEmpty())
    }

    @Test
    fun taskSubtitle_mentionsPendingSentencesOrRemainingSegments() {
        val settings = AppSettings()
        val withErrors = article("e", errors = 2)
        assertEquals("还有 2 句没读准，大约 1 分钟", HomeAgenda.taskSubtitle(withErrors, settings, 1))
        val twoSegmentsLeft = article("s")
        assertEquals("还差 2 段，大约 1 分钟", HomeAgenda.taskSubtitle(twoSegmentsLeft, settings, 1))
        // 到期复习的任务不说「还差几段」
        assertEquals("今天复习一遍，大约 1 分钟", HomeAgenda.taskSubtitle(twoSegmentsLeft, settings, 1, reviewDue = true))
        assertEquals("继续背《静夜思》", HomeAgenda.displayTitle(article("静夜思")))
        assertEquals("继续背「Sonnet 18」", HomeAgenda.displayTitle(article("Sonnet 18").copy(title = "Sonnet 18")))
    }

    @Test
    fun isVerse_centresShortLinesButNotProse() {
        assertTrue(HomeAgenda.isVerse("床前明月光，疑是地上霜。\n举头望明月，低头思故乡。"))
        assertTrue(HomeAgenda.isVerse("Shall I compare thee to a summer's day?\nThou art more lovely and more temperate:"))
        // 只有一行的不算诗；有一行很长的散文靠左
        assertFalse(HomeAgenda.isVerse("只有一句。"))
        assertFalse(HomeAgenda.isVerse("短句。\n" + "很长".repeat(30) + "。"))
    }

    @Test
    fun summarize_describesEachArticleState() {
        val settings = AppSettings()
        val now = 1_800_000_000_000L
        assertEquals("archived", HomeAgenda.summarize(article("a", archived = true), settings, now).state)

        val due = HomeAgenda.summarize(article("b", status = "PASSED", lastPassedAt = now - 2 * dayMs), settings, now)
        assertEquals("review", due.state)
        assertEquals("今日复习", due.primary)

        val passed = HomeAgenda.summarize(article("c", status = "PASSED", lastPassedAt = now - 3600_000L, stage = 1), settings, now)
        assertEquals("passed", passed.state)
        assertEquals("3 天后再复习", passed.caption)
        assertEquals("复习计划已完成", HomeAgenda.summarize(article("c", status = "PASSED", lastPassedAt = now - 3600_000L, stage = 5), settings, now).caption)

        val practicing = HomeAgenda.summarize(article("d", errors = 2), settings, now)
        assertEquals("practice", practicing.state)
        assertEquals("已过 0/2 段", practicing.primary)
        assertEquals("待练 2 句", practicing.caption)
        assertEquals(2, practicing.totalSegs)
    }

    @Test
    fun verdict_saysPassedOrWhatIsMissing() {
        assertTrue(HomeAgenda.verdict(96, 95, 0, 1).passed)
        assertEquals("过关啦！", HomeAgenda.verdict(96, 95, 0, 1).title)
        assertEquals("读得很准", HomeAgenda.verdict(96, 95, 0, 1).subtitle)
        assertEquals("第 3 次就背下来了", HomeAgenda.verdict(96, 95, 0, 3).subtitle)
        val missing = HomeAgenda.verdict(96, 95, 2, 1)
        assertFalse(missing.passed)
        assertEquals("还差 2 句", missing.title)
        assertEquals("再读一次会更好", HomeAgenda.verdict(80, 95, 0, 1).title)
    }

    @Test
    fun errorHelpers_classifyCountAndHighlight() {
        assertEquals("漏读", HomeAgenda.errorKind("漏读「merely」"))
        assertEquals("读错", HomeAgenda.errorKind("误读「汤 → 荡」 · 误读「阴 → 阳」"))
        assertEquals("多读", HomeAgenda.errorKind("多读「the」"))
        assertEquals("读得不准", HomeAgenda.errorKind("验证通过（含 2 处同音转写自动放行）"))

        assertEquals(1, HomeAgenda.errorCount("漏读「merely」"))
        assertEquals(2, HomeAgenda.errorCount("误读「汤 → 荡」 · 误读「阴 → 阳」"))
        assertEquals(5, HomeAgenda.errorCount("漏读「a」 等5处"))
        assertEquals(1, HomeAgenda.errorCount("家长确认读对了"))

        assertEquals(listOf("merely"), HomeAgenda.expectedTokens("漏读「merely」"))
        assertEquals(listOf("汤", "阴"), HomeAgenda.expectedTokens("误读「汤 → 荡」 · 误读「阴 → 阳」"))
    }

    @Test
    fun maskAction_cyclesThroughThreeStates() {
        assertEquals("遮住原文", HomeAgenda.maskActionLabel(0))
        assertEquals("看首字", HomeAgenda.maskActionLabel(1))
        assertEquals("看原文", HomeAgenda.maskActionLabel(2))
        assertEquals("遮住原文", HomeAgenda.maskActionLabel(3))

        // 按钮文案和显示状态严格对应：按下「遮住原文」后是全遮，按下「看首字」后是首字提示，按下「看原文」回到原文
        val line = "举头望明月，低头思故乡。"
        assertEquals(line, HomeAgenda.maskedSentence(line, 0))
        // 全遮：和原句等长的填空线；过短的句子也至少留 6 格，过长的最多 24 格
        assertEquals(HomeAgenda.BLANK_CHAR.repeat(line.length), HomeAgenda.maskedSentence(line, 1))
        assertEquals(HomeAgenda.BLANK_CHAR.repeat(6), HomeAgenda.maskedSentence("鹅。", 1))
        assertEquals(HomeAgenda.BLANK_CHAR.repeat(24), HomeAgenda.maskedSentence("长".repeat(60), 1))
        // 首字提示：前两个字 + 填空线
        assertEquals("举头 " + HomeAgenda.BLANK_CHAR.repeat(line.length - 2), HomeAgenda.maskedSentence(line, 2))
        assertEquals(HomeAgenda.maskedSentence(line, 1), HomeAgenda.maskedSentence(line, 4))
    }

    @Test
    fun curlyApostrophes_areNotReportedAsMisread() {
        val same = ReadingDiffEngine.computeDiff("It’s Sam’s ‘little’ book.", "It's Sam's 'little' book.")
        assertEquals(100, same.accuracy)
        assertEquals(0, same.sub)
        assertEquals(0, same.miss)
        // 真读错的字仍然判错
        val real = ReadingDiffEngine.computeDiff("It’s a cat.", "It’s a dog.")
        assertEquals(1, real.sub)
    }

    @Test
    fun settings_keepOldBackupsReadableAndRememberNewFields() {
        val fromEmpty = json.decodeFromString<AppSettings>("{}")
        assertFalse(fromEmpty.onboardingDone)
        assertEquals(20, fromEmpty.readingFontSize)

        val updated = fromEmpty.copy(onboardingDone = true, readingFontSize = 26, sentencesPerPage = 4)
        val roundTrip = json.decodeFromString<AppSettings>(json.encodeToString(updated))
        assertEquals(updated, roundTrip)

        // v1.3.7 的备份没有这两个字段：按默认值补上，其余设置原样保留
        val oldBackup = json.encodeToString(fromEmpty.copy(sentencesPerPage = 6))
            .replace(Regex(",\\s*\"onboardingDone\":(true|false)"), "")
            .replace(Regex(",\\s*\"readingFontSize\":\\d+"), "")
        val migrated = json.decodeFromString<AppSettings>(oldBackup)
        assertEquals(6, migrated.sentencesPerPage)
        assertFalse(migrated.onboardingDone)
        assertEquals(20, migrated.readingFontSize)
    }

    @Test
    fun userVisibleCopy_hasNoTechnicalTerms() {
        val candidates = listOf(
            File("src/main/java/com/readcraft/app/ui"),
            File("app/src/main/java/com/readcraft/app/ui"),
            File("android-app/app/src/main/java/com/readcraft/app/ui")
        )
        val dir = candidates.firstOrNull { it.exists() } ?: error("找不到 ui 目录：${System.getProperty("user.dir")}")
        val banned = listOf(
            "POST /v1", "PCM", "rich_layout", "text_recognition", "重算 Diff",
            "销项", "复读验证", "待复读", "引擎通道", "deepseek-", "Coding Plan", "本地 JSON"
        )
        val offenders = mutableListOf<String>()
        dir.walkTopDown().filter { it.extension == "kt" }.forEach { f ->
            Regex("\"([^\"\\r\\n]*)\"").findAll(f.readText()).forEach { m ->
                val literal = m.groupValues[1]
                // 只查含中文的字符串：那是给用户看的文案
                if (literal.any { it.code in 0x4E00..0x9FFF } && banned.any { literal.contains(it) }) {
                    offenders += "${f.name}: $literal"
                }
            }
        }
        assertEquals("界面文案里还有技术词", emptyList<String>(), offenders)
    }
}
