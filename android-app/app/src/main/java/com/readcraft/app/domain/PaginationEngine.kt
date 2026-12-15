package com.readcraft.app.domain

import com.readcraft.app.model.ArticlePageBlock
import com.readcraft.app.model.PageResult
import com.readcraft.app.model.PendingReadingError
import com.readcraft.app.model.ReadingSession
import com.readcraft.app.model.SegmentProgress
import kotlin.math.ceil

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

    fun buildArticlePages(
        content: String,
        explicitPages: List<String>,
        sentencesPerPage: Int
    ): List<ArticlePageBlock> {
        val perPage = sentencesPerPage.coerceAtLeast(1)
        if (explicitPages.size > 1) {
            val blocks = mutableListOf<ArticlePageBlock>()
            var cursor = 0
            for (raw in explicitPages) {
                val clean = raw.trim()
                if (clean.isEmpty()) continue
                val sents = ReadingDiffEngine.splitSentences(clean)
                blocks.add(
                    ArticlePageBlock(
                        pageIndex = blocks.size,
                        pageNumber = blocks.size + 1,
                        text = clean,
                        sentences = sents,
                        sentenceStartIndex = cursor
                    )
                )
                cursor += sents.size
            }
            if (blocks.isNotEmpty()) return blocks
        }

        val allSentences = ReadingDiffEngine.splitSentences(content)
        if (allSentences.isEmpty()) {
            return listOf(ArticlePageBlock(0, 1, content.trim(), emptyList(), 0))
        }

        val blocks = mutableListOf<ArticlePageBlock>()
        var idx = 0
        while (idx < allSentences.size) {
            val end = (idx + perPage).coerceAtMost(allSentences.size)
            val chunk = allSentences.subList(idx, end)
            blocks.add(
                ArticlePageBlock(
                    pageIndex = blocks.size,
                    pageNumber = blocks.size + 1,
                    text = chunk.joinToString(" "),
                    sentences = chunk,
                    sentenceStartIndex = idx
                )
            )
            idx = end
        }
        return blocks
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

    fun isDueForReview(lastPassedAt: Long, reviewStage: Int, nowMs: Long): Boolean {
        if (lastPassedAt <= 0L) return false
        val intervals = intArrayOf(1, 3, 7, 15, 30)
        val days = intervals[reviewStage.coerceIn(0, intervals.lastIndex)]
        return nowMs - lastPassedAt >= days * 24L * 3600L * 1000L
    }

    fun reviewLabel(lastPassedAt: Long, reviewStage: Int, nowMs: Long): String {
        if (lastPassedAt <= 0L) return "待完成首次通关"
        val intervals = intArrayOf(1, 3, 7, 15, 30)
        val days = intervals[reviewStage.coerceIn(0, intervals.lastIndex)]
        return if (isDueForReview(lastPassedAt, reviewStage, nowMs)) {
            "第 $days 天复习到期"
        } else {
            "已通关 · ${days}天后复测"
        }
    }
}
