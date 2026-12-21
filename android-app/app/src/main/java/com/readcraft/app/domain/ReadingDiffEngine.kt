package com.readcraft.app.domain

import com.readcraft.app.model.DiffOpType
import com.readcraft.app.model.DiffToken
import com.readcraft.app.model.PendingReadingError
import com.readcraft.app.model.ReadingDiffResult
import kotlin.math.min
import kotlin.math.roundToInt

object ReadingDiffEngine {

    private data class Token(val raw: String, val norm: String, val isEn: Boolean)

    fun isCjk(ch: Char): Boolean {
        val code = ch.code
        return (code in 0x4E00..0x9FFF) || (code in 0x3400..0x4DBF)
    }

    private fun isWordChar(ch: Char): Boolean {
        return ch in 'A'..'Z' || ch in 'a'..'z' || ch in '0'..'9' || ch == '\'' || ch == '-'
    }

    fun detectLanguage(text: String): String {
        var cjk = 0
        var latin = 0
        for (ch in text) {
            if (isCjk(ch)) cjk++
            else if (ch in 'a'..'z' || ch in 'A'..'Z') latin++
        }
        return when {
            cjk > 0 && latin >= 6 -> "MIXED"
            cjk >= latin -> "ZH"
            else -> "EN"
        }
    }

    fun splitSentences(text: String): List<String> {
        val result = mutableListOf<String>()
        val sb = StringBuilder()
        var i = 0
        while (i < text.length) {
            val ch = text[i]
            if (ch == '\r') {
                i++
                continue
            }
            if (ch == '\n') {
                val trimmed = sb.toString().trim()
                if (trimmed.isNotEmpty()) result.add(trimmed)
                sb.clear()
                i++
                continue
            }
            sb.append(ch)
            if (ch == '。' || ch == '！' || ch == '？' || ch == '.' || ch == '!' || ch == '?') {
                val nextCh = if (i + 1 < text.length) text[i + 1] else ' '
                if (ch == '.' && nextCh in '0'..'9') {
                    i++
                    continue
                }
                val trimmed = sb.toString().trim()
                if (trimmed.isNotEmpty()) result.add(trimmed)
                sb.clear()
            }
            i++
        }
        val tail = sb.toString().trim()
        if (tail.isNotEmpty()) result.add(tail)
        return result
    }

    fun countTokens(text: String): Int = tokenize(text).size

    /** @return (汉字数, 英文/数字词数)，用于估算朗读负荷 */
    fun readingCounts(text: String): Pair<Int, Int> {
        val toks = tokenize(text)
        var cjk = 0
        var en = 0
        for (t in toks) if (t.isEn) en++ else cjk++
        return Pair(cjk, en)
    }

    /** 归一化 token -> 出现次数，用于把一段转写文本归位到最匹配的朗读段 */
    fun tokenNormCounts(text: String): Map<String, Int> {
        val counts = HashMap<String, Int>()
        for (t in tokenize(text)) counts[t.norm] = (counts[t.norm] ?: 0) + 1
        return counts
    }

    private fun tokenize(text: String): List<Token> {
        // 课本文本常用弯引号（it’s、‘hello’）和不换行连字符：先统一成直引号和普通连字符，否则会被判成读错
        val text = text.replace('\u2019', '\'').replace('\u2018', '\'').replace('\u201B', '\'')
            .replace('\u2011', '-').replace('\u2010', '-')
        val tokens = mutableListOf<Token>()
        var i = 0
        while (i < text.length) {
            val ch = text[i]
            if (isCjk(ch)) {
                val s = ch.toString()
                tokens.add(Token(s, s, false))
                i++
            } else if (isWordChar(ch) && ch != '-') {
                var j = i
                while (j < text.length && isWordChar(text[j])) j++
                val word = text.substring(i, j).trim('\'', '-')
                if (word.isNotEmpty()) {
                    tokens.add(Token(word, word.lowercase(), true))
                }
                i = j
            } else {
                i++
            }
        }
        return tokens
    }

    private fun isHomophoneToken(expTok: Token, actTok: Token): Boolean {
        if (expTok.isEn || actTok.isEn) return false
        if (expTok.norm.length != 1 || actTok.norm.length != 1) return false
        return ChinesePinyinHelper.isHomophoneChar(expTok.norm[0], actTok.norm[0])
    }

    fun computeDiff(
        expectedText: String,
        actualText: String,
        homophoneTolerance: Boolean = false
    ): ReadingDiffResult {
        val exp = tokenize(expectedText)
        val act = tokenize(actualText)
        val m = exp.size
        val n = act.size

        // 精确字匹配权重 100，同音字容错匹配权重 99，确保精确匹配始终优先于同音匹配
        val dp = Array(m + 1) { IntArray(n + 1) }
        for (i in m - 1 downTo 0) {
            for (j in n - 1 downTo 0) {
                val skipBest = maxOf(dp[i + 1][j], dp[i][j + 1])
                dp[i][j] = when {
                    exp[i].norm == act[j].norm -> maxOf(dp[i + 1][j + 1] + 100, skipBest)
                    homophoneTolerance && isHomophoneToken(exp[i], act[j]) -> maxOf(dp[i + 1][j + 1] + 99, skipBest)
                    else -> skipBest
                }
            }
        }

        val rawOps = mutableListOf<DiffToken>()
        var i = 0
        var j = 0
        while (i < m && j < n) {
            val isExact = exp[i].norm == act[j].norm
            val isHomo = !isExact && homophoneTolerance && isHomophoneToken(exp[i], act[j])
            when {
                isExact && dp[i][j] == dp[i + 1][j + 1] + 100 -> {
                    rawOps.add(DiffToken(DiffOpType.OK, exp[i].raw, act[j].raw, exp[i].isEn))
                    i++; j++
                }
                isHomo && dp[i][j] == dp[i + 1][j + 1] + 99 -> {
                    rawOps.add(DiffToken(DiffOpType.HOMOPHONE, exp[i].raw, act[j].raw, exp[i].isEn))
                    i++; j++
                }
                dp[i + 1][j] >= dp[i][j + 1] -> {
                    rawOps.add(DiffToken(DiffOpType.MISS, exp[i].raw, "", exp[i].isEn))
                    i++
                }
                else -> {
                    rawOps.add(DiffToken(DiffOpType.EXTRA, "", act[j].raw, act[j].isEn))
                    j++
                }
            }
        }
        while (i < m) {
            rawOps.add(DiffToken(DiffOpType.MISS, exp[i].raw, "", exp[i].isEn))
            i++
        }
        while (j < n) {
            rawOps.add(DiffToken(DiffOpType.EXTRA, "", act[j].raw, act[j].isEn))
            j++
        }

        val ops = mutableListOf<DiffToken>()
        var k = 0
        while (k < rawOps.size) {
            if (rawOps[k].type == DiffOpType.OK || rawOps[k].type == DiffOpType.HOMOPHONE) {
                ops.add(rawOps[k])
                k++
                continue
            }
            val misses = mutableListOf<DiffToken>()
            val extras = mutableListOf<DiffToken>()
            while (k < rawOps.size && rawOps[k].type != DiffOpType.OK && rawOps[k].type != DiffOpType.HOMOPHONE) {
                if (rawOps[k].type == DiffOpType.MISS) misses.add(rawOps[k])
                else extras.add(rawOps[k])
                k++
            }
            val pairs = min(misses.size, extras.size)
            for (p in 0 until pairs) {
                ops.add(DiffToken(DiffOpType.SUB, misses[p].expected, extras[p].actual, misses[p].isEn))
            }
            for (p in pairs until misses.size) ops.add(misses[p])
            for (p in pairs until extras.size) ops.add(extras[p])
        }

        val exactOk = ops.count { it.type == DiffOpType.OK }
        val homophoneCnt = ops.count { it.type == DiffOpType.HOMOPHONE }
        val ok = exactOk + homophoneCnt
        val miss = ops.count { it.type == DiffOpType.MISS }
        val sub = ops.count { it.type == DiffOpType.SUB }
        val extra = ops.count { it.type == DiffOpType.EXTRA }
        val denom = (m + extra).coerceAtLeast(1)
        val accuracy = ((ok * 100.0) / denom).roundToInt().coerceIn(0, 100)
        val completeness = if (m == 0) 100 else (((ok + sub) * 100.0) / m).roundToInt().coerceIn(0, 100)

        return ReadingDiffResult(
            ops = ops,
            ok = ok,
            miss = miss,
            sub = sub,
            extra = extra,
            totalExpected = m,
            accuracy = accuracy,
            completeness = completeness,
            homophone = homophoneCnt
        )
    }

    fun summarizeDiffErrors(diff: ReadingDiffResult, maxItems: Int = 5): String {
        val parts = mutableListOf<String>()
        for (op in diff.ops) {
            when (op.type) {
                DiffOpType.MISS -> parts.add("漏读「${op.expected}」")
                DiffOpType.SUB -> parts.add("误读「${op.expected} → ${op.actual}」")
                DiffOpType.EXTRA -> parts.add("多读「${op.actual}」")
                DiffOpType.OK, DiffOpType.HOMOPHONE -> Unit
            }
        }
        if (parts.isEmpty()) return "发音基本准确，可再放慢语速巩固"
        val head = parts.take(maxItems).joinToString(" · ")
        return if (parts.size > maxItems) "$head 等${parts.size}处" else head
    }

    fun detectErrorSentences(
        expectedText: String,
        actualText: String,
        pageIndex: Int,
        sentenceOffset: Int,
        homophoneTolerance: Boolean = false
    ): List<PendingReadingError> {
        val sentences = splitSentences(expectedText)
        if (sentences.isEmpty()) return emptyList()

        val diff = computeDiff(expectedText, actualText, homophoneTolerance = homophoneTolerance)
        val tokenSentMap = mutableListOf<Int>()
        sentences.forEachIndexed { idx, sent ->
            repeat(tokenize(sent).size) { tokenSentMap.add(idx) }
        }

        val details = List(sentences.size) { mutableListOf<String>() }
        var expCursor = 0
        val maxCursor = (tokenSentMap.size - 1).coerceAtLeast(0)

        for (op in diff.ops) {
            val sIdx = if (tokenSentMap.isNotEmpty()) tokenSentMap[expCursor.coerceAtMost(maxCursor)] else 0
            when (op.type) {
                DiffOpType.OK, DiffOpType.HOMOPHONE -> expCursor++
                DiffOpType.MISS -> {
                    details[sIdx].add("漏读「${op.expected}」")
                    expCursor++
                }
                DiffOpType.SUB -> {
                    details[sIdx].add("误读「${op.expected} → ${op.actual}」")
                    expCursor++
                }
                DiffOpType.EXTRA -> details[sIdx].add("多读「${op.actual}」")
            }
        }

        return sentences.mapIndexedNotNull { idx, sent ->
            val list = details[idx]
            if (list.isEmpty()) null
            else {
                val head = list.take(3).joinToString(" · ")
                val suffix = if (list.size > 3) " 等${list.size}处" else ""
                PendingReadingError(
                    sentenceIndex = sentenceOffset + idx,
                    pageIndex = pageIndex,
                    text = sent,
                    summary = head + suffix,
                    resolved = false,
                    lastVerifyAccuracy = 0
                )
            }
        }
    }
}
