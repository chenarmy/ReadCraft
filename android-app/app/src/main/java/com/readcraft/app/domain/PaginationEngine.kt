package com.readcraft.app.domain

import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.ArticlePageBlock
import com.readcraft.app.model.PageResult
import com.readcraft.app.model.PendingReadingError
import com.readcraft.app.model.ReadingSession
import com.readcraft.app.model.SegmentProgress
import kotlin.math.ceil
import kotlin.math.roundToInt

/**
 * 朗读负荷估算：汉字按 3.2 字/秒、英文按 2.2 词/秒（中小学生朗读偏慢，取保守值）。
 * 1 个英文词折算 1.5 个负荷单位，单个朗读段不超过 [MAX_BLOCK_UNITS]（约 70 秒），
 * 这样正常语速下一段录音不会触及 DeepSeek ASR 单段 120 秒的上限。
 */
object ReadingLoad {
    const val MAX_BLOCK_UNITS = 220

    fun units(text: String): Int {
        val (cjk, en) = ReadingDiffEngine.readingCounts(text)
        return cjk + (en * 1.5).roundToInt()
    }

    fun estimateSeconds(text: String): Int {
        val (cjk, en) = ReadingDiffEngine.readingCounts(text)
        if (cjk == 0 && en == 0) return 0
        return (cjk / 3.2 + en / 2.2).roundToInt().coerceAtLeast(1)
    }
}

object PaginationEngine {

    fun <T> paginateList(
        items: List<T>,
        page: Int,
        pageSize: Int,
        cumulative: Boolean = true
    ): PageResult<T> {
        val safeSize = pageSize.coerceAtLeast(1)
        val total = items.size
        val totalPages = if (total == 0) 1 else ceil(total.toDouble() / safeSize).toInt()
        val safePage = page.coerceIn(1, totalPages)
        val start = if (cumulative) 0 else (safePage - 1) * safeSize
        val end = (safePage * safeSize).coerceAtMost(total)
        val sliced = if (start < end) items.subList(start, end) else emptyList()
        return PageResult(
            list = sliced,
            page = safePage,
            pageSize = safeSize,
            total = total,
            totalPages = totalPages,
            hasMore = end < total
        )
    }

    /**
     * 把文章切分成朗读段：
     * - 多页录入的文章以 OCR 原页为边界，原页内再按「每页句数」和朗读负荷上限继续切分，
     *   避免一整页书（300~700 字）成为一段、录音超过 ASR 单段上限；
     * - 单段/粘贴文本直接按句子切分。
     * sentenceStartIndex 始终是句子在全文中的全局序号，分段方式变化后仍可据此重新归位。
     */
    fun buildArticlePages(
        content: String,
        explicitPages: List<String>,
        sentencesPerPage: Int
    ): List<ArticlePageBlock> {
        val perPage = sentencesPerPage.coerceAtLeast(1)

        // 显式分段的文章（多页录入、背诵库导入）以原段为边界；只存了一个分段的也按原文保留诗行换行
        if (explicitPages.isNotEmpty()) {
            val groups = explicitPages.map { it.trim() }.filter { it.isNotEmpty() }
            val blocks = packSentenceGroups(groups, perPage, keepRawTextWhenSingle = true)
            if (blocks.isNotEmpty()) return blocks
        }

        val allSentences = ReadingDiffEngine.splitSentences(content)
        if (allSentences.isEmpty()) {
            return listOf(ArticlePageBlock(0, 1, content.trim(), emptyList(), 0))
        }

        return packSentenceGroups(listOf(content), perPage, keepRawTextWhenSingle = false)
    }

    /**
     * 每个分组内部再按「每页句数」和朗读负荷切分。
     * [keepRawTextWhenSingle] 为 true 时，只需一个朗读段的分组保留原文（包括诗行换行）。
     */
    private fun packSentenceGroups(
        groups: List<String>,
        perPage: Int,
        keepRawTextWhenSingle: Boolean
    ): List<ArticlePageBlock> {
        val blocks = mutableListOf<ArticlePageBlock>()
        var cursor = 0
        for (raw in groups) {
            val sents = ReadingDiffEngine.splitSentences(raw)
            if (sents.isEmpty()) continue
            val chunks = chunkSentencesByLoad(sents, perPage)
            for (chunk in chunks) {
                val text = if (keepRawTextWhenSingle && chunks.size == 1) raw.trim() else chunk.joinToString(" ")
                blocks.add(
                    ArticlePageBlock(
                        pageIndex = blocks.size,
                        pageNumber = blocks.size + 1,
                        text = text,
                        sentences = chunk,
                        sentenceStartIndex = cursor
                    )
                )
                cursor += chunk.size
            }
        }
        return blocks
    }

    private fun chunkSentencesByLoad(sents: List<String>, perPage: Int): List<List<String>> {
        val chunks = mutableListOf<List<String>>()
        var current = mutableListOf<String>()
        var currentUnits = 0
        for (s in sents) {
            val u = ReadingLoad.units(s)
            if (current.isNotEmpty() && (current.size >= perPage || currentUnits + u > ReadingLoad.MAX_BLOCK_UNITS)) {
                chunks.add(current)
                current = mutableListOf()
                currentUnits = 0
            }
            current.add(s)
            currentUnits += u
        }
        if (current.isNotEmpty()) chunks.add(current)
        return chunks
    }

    fun mergeSegments(segments: List<String>): String =
        segments.map { it.trim() }.filter { it.isNotEmpty() }.joinToString("\n\n")

    fun splitByBlankLine(content: String): List<String> {
        val normalized = content.replace("\r\n", "\n").trim()
        if (normalized.isEmpty()) return emptyList()
        val out = mutableListOf<String>()
        val cur = mutableListOf<String>()
        for (line in normalized.split('\n')) {
            val trimmed = line.trim()
            if (trimmed.isEmpty()) {
                if (cur.isNotEmpty()) {
                    out.add(cur.joinToString("\n"))
                    cur.clear()
                }
            } else {
                cur.add(trimmed)
            }
        }
        if (cur.isNotEmpty()) out.add(cur.joinToString("\n"))
        return out
    }

    fun reorderSegments(segments: List<String>, index: Int, direction: Int): List<String> {
        val target = index + direction
        if (index !in segments.indices || target !in segments.indices) return segments
        val copy = segments.toMutableList()
        val tmp = copy[index]
        copy[index] = copy[target]
        copy[target] = tmp
        return copy
    }

    fun computeSegmentProgressList(
        pageCount: Int,
        sessions: List<ReadingSession>,
        pendingErrors: List<PendingReadingError>,
        passThreshold: Int
    ): List<SegmentProgress> {
        val safeCount = pageCount.coerceAtLeast(1)
        return (0 until safeCount).map { p ->
            val pSessions = sessions.filter { it.pageIndex == p }
            val bestAcc = pSessions.maxOfOrNull { it.accuracy } ?: 0
            val pErrors = pendingErrors.filter { it.pageIndex == p }
            val pendingCnt = pErrors.count { !it.resolved }
            val hasResolved = pErrors.any { it.resolved }
            val passed = (pSessions.isNotEmpty() && bestAcc >= passThreshold && pendingCnt == 0) ||
                (hasResolved && pendingCnt == 0)
            SegmentProgress(
                pageIndex = p,
                pageNumber = p + 1,
                bestAccuracy = bestAcc,
                attemptCount = pSessions.size,
                pendingErrorCount = pendingCnt,
                passed = passed
            )
        }
    }

    private val REVIEW_INTERVAL_DAYS = intArrayOf(1, 3, 7, 15, 30)
    private const val DAY_MS = 24L * 3600L * 1000L

    /** 完成全部 5 个复习阶段（1/3/7/15/30 天）后不再安排复习 */
    fun isReviewGraduated(reviewStage: Int): Boolean = reviewStage >= REVIEW_INTERVAL_DAYS.size

    fun isDueForReview(lastPassedAt: Long, reviewStage: Int, nowMs: Long): Boolean {
        if (lastPassedAt <= 0L) return false
        if (isReviewGraduated(reviewStage)) return false
        val days = REVIEW_INTERVAL_DAYS[reviewStage.coerceIn(0, REVIEW_INTERVAL_DAYS.lastIndex)]
        return nowMs - lastPassedAt >= days * DAY_MS
    }

    fun reviewLabel(lastPassedAt: Long, reviewStage: Int, nowMs: Long): String {
        if (lastPassedAt <= 0L) return "待完成首次通关"
        if (isReviewGraduated(reviewStage)) return "已通关 · 复习计划已完成"
        val days = REVIEW_INTERVAL_DAYS[reviewStage.coerceIn(0, REVIEW_INTERVAL_DAYS.lastIndex)]
        return if (isDueForReview(lastPassedAt, reviewStage, nowMs)) {
            "第 $days 天复习到期"
        } else {
            "已通关 · ${days}天后复测"
        }
    }

    data class PassStateUpdate(val status: String, val lastPassedAt: Long, val reviewStage: Int)

    /**
     * 统一计算一次朗读/验证之后的通关与复习状态（三条路径共用，避免各自加一轮复习周期）：
     * - 未全部通过：回到练习中，复习计划不动；
     * - 首次通关：从今天起算第 1 阶段（1 天后复习）；
     * - 已通关且「到期复习」再次通过：进入下一阶段；
     * - 已通关但未到期的重复朗读（如同日重测）：不改变复习计划。
     */
    fun applyPassResult(article: ArticleItem, allPassed: Boolean, nowMs: Long): PassStateUpdate {
        if (!allPassed) return PassStateUpdate("PRACTICING", article.lastPassedAt, article.reviewStage)
        if (article.lastPassedAt <= 0L) return PassStateUpdate("PASSED", nowMs, 0)
        if (isDueForReview(article.lastPassedAt, article.reviewStage, nowMs)) {
            return PassStateUpdate("PASSED", nowMs, article.reviewStage + 1)
        }
        return PassStateUpdate("PASSED", article.lastPassedAt, article.reviewStage)
    }

    /** 全局句子序号落在哪个朗读段；不在任何段内返回 -1 */
    fun pageIndexOfSentence(pages: List<ArticlePageBlock>, sentenceIndex: Int): Int {
        if (sentenceIndex < 0) return -1
        for (b in pages) {
            if (sentenceIndex >= b.sentenceStartIndex && sentenceIndex < b.sentenceStartIndex + b.sentences.size) {
                return b.pageIndex
            }
        }
        return -1
    }

    /**
     * 没有句序号信息的历史朗读记录：按转写文本与各段原文的 token 重合度（覆盖率）推断它属于哪一段。
     * 最佳覆盖率不足 50% 时返回 -1，交回调用方沿用原记录的页码。
     */
    fun guessPageIndexFromTranscript(pages: List<ArticlePageBlock>, recognizedText: String): Int {
        val recCounts = ReadingDiffEngine.tokenNormCounts(recognizedText)
        if (recCounts.isEmpty()) return -1
        var bestPage = -1
        var bestScore = 0.0
        for (b in pages) {
            val blockCounts = ReadingDiffEngine.tokenNormCounts(b.text)
            val total = blockCounts.values.sum()
            if (total == 0) continue
            var hit = 0
            for ((norm, cnt) in blockCounts) hit += minOf(cnt, recCounts[norm] ?: 0)
            val score = hit.toDouble() / total
            if (score > bestScore) {
                bestScore = score
                bestPage = b.pageIndex
            }
        }
        return if (bestScore >= 0.5) bestPage else -1
    }

    private fun reconcileSession(session: ReadingSession, pages: List<ArticlePageBlock>): ReadingSession {
        val total = pages.sumOf { it.sentences.size }
        val derived = if (session.sentenceStartIndex in 0 until total) {
            pageIndexOfSentence(pages, session.sentenceStartIndex)
        } else {
            guessPageIndexFromTranscript(pages, session.recognizedText)
        }
        val target = if (derived >= 0) derived else session.pageIndex.coerceIn(0, pages.lastIndex)
        return if (target == session.pageIndex) session else session.copy(pageIndex = target)
    }

    /**
     * 分段方式变化（每页句数调整、长页再切分、内容修改）后，把依赖页码的数据重新归位：
     * 错句按全局句序号归位；朗读记录优先按句序号、否则按转写文本归位。
     */
    fun reconcileArticle(article: ArticleItem, pages: List<ArticlePageBlock>): ArticleItem {
        if (pages.isEmpty()) return article
        val total = pages.sumOf { it.sentences.size }
        val errors = article.pendingErrors.map { e ->
            val derived = if (e.sentenceIndex in 0 until total) pageIndexOfSentence(pages, e.sentenceIndex) else -1
            val target = if (derived >= 0) derived else e.pageIndex.coerceIn(0, pages.lastIndex)
            if (target == e.pageIndex) e else e.copy(pageIndex = target)
        }
        val sessions = article.sessions.map { reconcileSession(it, pages) }
        return if (errors == article.pendingErrors && sessions == article.sessions) {
            article
        } else {
            article.copy(pendingErrors = errors, sessions = sessions)
        }
    }

    /**
     * 文章内容被人工修改后，同步修正依赖句子序号的数据：
     * - 错句：按原句文字重新定位全局句序号；原句被改写或删除的错句一并移除；
     * - 朗读记录：保留，但清除句序号标记，由 [reconcileArticle] 按转写文本重新归位；
     * - 通关/复习状态：按新的分段进度重新计算（未到期的重复通关不改动复习计划）。
     *
     * @return 没有任何有效段落时返回 null
     */
    fun applyEditedContent(
        article: ArticleItem,
        segments: List<String>,
        sentencesPerPage: Int,
        passThreshold: Int,
        newTitle: String,
        nowMs: Long
    ): ArticleItem? {
        val cleanSegs = segments.map { it.trim() }.filter { it.isNotEmpty() }
        if (cleanSegs.isEmpty()) return null
        val content = mergeSegments(cleanSegs)
        // 始终保存分段：与 buildArticlePages 的规则一致，单段文章也按原文保留诗行换行
        val explicit = cleanSegs
        val pages = buildArticlePages(content, explicit, sentencesPerPage)
        val allSentences = pages.flatMap { it.sentences }

        val used = BooleanArray(allSentences.size)
        val keptErrors = mutableListOf<PendingReadingError>()
        for (e in article.pendingErrors) {
            var found = -1
            for (i in allSentences.indices) {
                if (!used[i] && allSentences[i] == e.text) {
                    found = i
                    break
                }
            }
            if (found < 0) continue
            used[found] = true
            val page = pageIndexOfSentence(pages, found).coerceAtLeast(0)
            keptErrors.add(if (found == e.sentenceIndex && page == e.pageIndex) e else e.copy(sentenceIndex = found, pageIndex = page))
        }

        val sessions = article.sessions.map { s ->
            reconcileSession(s.copy(sentenceStartIndex = -1, sentenceCount = 0), pages)
        }
        val segProgress = computeSegmentProgressList(pages.size, sessions, keptErrors, passThreshold)
        val allPassed = segProgress.isNotEmpty() && segProgress.all { it.passed }
        val pass = applyPassResult(article, allPassed, nowMs)

        val base = article.copy(
            title = newTitle.trim().ifBlank { article.title },
            content = content,
            pages = explicit,
            lang = ReadingDiffEngine.detectLanguage(content),
            sessions = sessions,
            pendingErrors = keptErrors,
            status = pass.status,
            lastPassedAt = pass.lastPassedAt,
            reviewStage = pass.reviewStage,
            updatedAt = nowMs
        )
        return reconcileArticle(base, pages)
    }
}
