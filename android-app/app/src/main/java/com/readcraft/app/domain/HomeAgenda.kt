package com.readcraft.app.domain

import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.AppSettings
import java.util.Calendar
import kotlin.math.ceil

/**
 * 今日页与朗读页用到的纯计算：今日任务、篇目状态、预计用时、结果结论、错句归类。
 * 规则见 docs/design/v1.4-spec.md 第 3 节，三端实现必须算出相同结果。
 */
object HomeAgenda {
    /** 今日任务卡最多画几条进度条 */
    const val MAX_TASKS_SHOWN = 3

    data class TodayTask(
        val article: ArticleItem,
        /** 到期复习的任务排在前面 */
        val reviewDue: Boolean,
        val doneToday: Boolean,
        val minutes: Int
    )

    data class ArticleSummary(
        /** archived | review | passed | practice */
        val state: String,
        val primary: String,
        val caption: String,
        val passedSegs: Int,
        val totalSegs: Int,
        val pendingErrors: Int
    )

    data class Verdict(val passed: Boolean, val title: String, val subtitle: String)

    fun startOfDay(nowMs: Long): Long {
        val cal = Calendar.getInstance()
        cal.timeInMillis = nowMs
        cal.set(Calendar.HOUR_OF_DAY, 0)
        cal.set(Calendar.MINUTE, 0)
        cal.set(Calendar.SECOND, 0)
        cal.set(Calendar.MILLISECOND, 0)
        return cal.timeInMillis
    }

    /** 这一篇还要读多久：未过关段落的预计朗读秒数之和，向上取整为分钟，至少 1 分钟 */
    fun estimateMinutes(article: ArticleItem, settings: AppSettings): Int {
        val pages = PaginationEngine.buildArticlePages(article.content, article.pages, settings.sentencesPerPage)
        val progress = PaginationEngine.computeSegmentProgressList(pages.size, article.sessions, article.pendingErrors, settings.passThreshold)
        var seconds = 0
        for (i in pages.indices) {
            if (!progress[i].passed) seconds += ReadingLoad.estimateSeconds(pages[i].text)
        }
        return if (seconds <= 0) 1 else ceil(seconds / 60.0).toInt().coerceAtLeast(1)
    }

    fun todayTasks(articles: List<ArticleItem>, settings: AppSettings, nowMs: Long): List<TodayTask> {
        val dayStart = startOfDay(nowMs)
        return articles.filter { !it.archived }.mapNotNull { a ->
            val due = PaginationEngine.isDueForReview(a.lastPassedAt, a.reviewStage, nowMs)
            val unfinished = a.status != "PASSED"
            // 今天刚过关的文章既未到期也不再是「未通关」，但仍要留在任务里，卡片才能显示进度
            val doneToday = !due && a.lastPassedAt >= dayStart
            if (!due && !unfinished && !doneToday) return@mapNotNull null
            TodayTask(
                article = a,
                reviewDue = due,
                doneToday = doneToday,
                minutes = estimateMinutes(a, settings)
            )
        }.sortedWith(
            // 到期复习在前；其余没完成的排在已完成的前面；同组内最近练过的在前
            compareByDescending<TodayTask> { it.reviewDue }
                .thenBy { it.doneToday }
                .thenByDescending { it.article.updatedAt }
        )
    }

    /** 首页任务卡标题里用的篇目名：去掉书名号后重新包一层 */
    fun displayTitle(article: ArticleItem): String {
        val t = article.title.trim()
        return if (t.startsWith("《") && t.contains("》")) "继续背$t" else "继续背「$t」"
    }

    /** 任务卡副标题：还有几句没读准，或还差几段 */
    fun taskSubtitle(article: ArticleItem, settings: AppSettings, minutes: Int, reviewDue: Boolean = false): String {
        // 到期复习的任务：「还差几段」会让人以为没背过，换成「复习一遍」
        if (reviewDue) return "今天复习一遍，大约 $minutes 分钟"
        val pending = article.pendingErrors.count { !it.resolved }
        if (pending > 0) return "还有 $pending 句没读准，大约 $minutes 分钟"
        val pages = PaginationEngine.buildArticlePages(article.content, article.pages, settings.sentencesPerPage)
        val progress = PaginationEngine.computeSegmentProgressList(pages.size, article.sessions, article.pendingErrors, settings.passThreshold)
        val left = progress.count { !it.passed }
        return "还差 $left 段，大约 $minutes 分钟"
    }

    fun summarize(article: ArticleItem, settings: AppSettings, nowMs: Long): ArticleSummary {
        val pages = PaginationEngine.buildArticlePages(article.content, article.pages, settings.sentencesPerPage)
        val progress = PaginationEngine.computeSegmentProgressList(pages.size, article.sessions, article.pendingErrors, settings.passThreshold)
        val passed = progress.count { it.passed }
        val pending = article.pendingErrors.count { !it.resolved }
        val last = article.sessions.lastOrNull()
        val lastLabel = if (last != null) "上次 ${last.accuracy}%" else ""
        return when {
            article.archived -> ArticleSummary("archived", "已归档", lastLabel, passed, pages.size, pending)
            PaginationEngine.isDueForReview(article.lastPassedAt, article.reviewStage, nowMs) ->
                ArticleSummary("review", "今日复习", lastLabel, passed, pages.size, pending)
            article.status == "PASSED" -> {
                val caption = if (PaginationEngine.isReviewGraduated(article.reviewStage)) {
                    "复习计划已完成"
                } else {
                    val days = listOf(1, 3, 7, 15, 30)[article.reviewStage.coerceIn(0, 4)]
                    "${days} 天后再复习"
                }
                ArticleSummary("passed", "已过关", caption, passed, pages.size, pending)
            }
            else -> ArticleSummary(
                "practice",
                if (pages.size > 1) "已过 $passed/${pages.size} 段" else "练习中",
                if (pending > 0) "待练 $pending 句" else lastLabel,
                passed, pages.size, pending
            )
        }
    }

    /** 一次分段朗读之后的结论 */
    fun verdict(accuracy: Int, threshold: Int, pendingErrors: Int, attempt: Int): Verdict {
        if (accuracy >= threshold && pendingErrors == 0) {
            val sub = if (attempt <= 1) "读得很准" else "第 $attempt 次就背下来了"
            return Verdict(true, "过关啦！", sub)
        }
        if (pendingErrors > 0) return Verdict(false, "还差 $pendingErrors 句", "把这几句再读一遍就过关了")
        return Verdict(false, "再读一次会更好", "准确度 $accuracy%，离 $threshold% 差一点")
    }

    /** 错句类型：按摘要前缀归类 */
    fun errorKind(summary: String): String = when {
        summary.startsWith("漏读") -> "漏读"
        summary.startsWith("误读") -> "读错"
        summary.startsWith("多读") -> "多读"
        else -> "读得不准"
    }

    /** 摘要里提到几处错误；没有具体条目时记 1 处 */
    fun errorCount(summary: String): Int {
        val m = Regex("等(\\d+)处").find(summary)
        if (m != null) return m.groupValues[1].toIntOrNull() ?: 1
        val n = summary.count { it == '「' }
        return n.coerceAtLeast(1)
    }

    /** 需要用荧光笔标出来的期望字词：漏读「x」取 x，误读「x → y」取 x */
    fun expectedTokens(summary: String): List<String> =
        Regex("「([^」]+)」").findAll(summary).mapNotNull { m ->
            m.groupValues[1].split("→").firstOrNull()?.trim()?.takeIf { it.isNotEmpty() }
        }.toList()

    /** 遮盖按钮循环：看原文 → 遮住原文（全遮）→ 看首字 → 看原文 */
    fun maskActionLabel(maskMode: Int): String = when (maskMode % 3) {
        0 -> "遮住原文"
        1 -> "看首字"
        else -> "看原文"
    }

    /**
     * 遮盖状态下每个句子的显示。maskMode：0 看原文；1 全遮；2 首字提示。
     * 遮住的部分用横线「▁」表示，界面把它们排成浅色，像课本上的填空线；全遮时横线长度和原句大致相当。
     * 和 [maskActionLabel] 的循环严格对应：按下「遮住原文」进入 1，按下「看首字」进入 2，按下「看原文」回到 0。
     */
    fun maskedSentence(sentence: String, maskMode: Int): String = when (maskMode % 3) {
        1 -> BLANK_CHAR.repeat(sentence.length.coerceIn(6, 24))
        2 -> sentence.take(2) + " " + BLANK_CHAR.repeat((sentence.length - 2).coerceAtLeast(4))
        else -> sentence
    }

    /** 填空线用的字符（下八分之一块，连起来是一条横线） */
    const val BLANK_CHAR = "▁"

    /**
     * 是不是诗：不止一行，且每一行都不长（不超过 40 个字）。诗按行居中排，像课本；长句散文靠左。
     */
    fun isVerse(text: String): Boolean {
        val lines = text.lines().map { it.trim() }.filter { it.isNotEmpty() }
        return lines.size >= 2 && lines.all { it.length <= 40 }
    }

    /** 篇目副标题里的语种名 */
    fun langLabel(lang: String): String = when (lang) {
        "EN" -> "英文"
        "MIXED" -> "中英混合"
        else -> "中文"
    }
}
