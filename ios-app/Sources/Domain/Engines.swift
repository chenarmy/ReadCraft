import Foundation
import UIKit

enum ChinesePinyinHelper {
    private static let extraReadings: [Character: Set<String>] = [
        "雹": ["bao"], "暴": ["bao", "pu"], "薄": ["bao", "bo"], "瀑": ["pu", "bao"],
        "汤": ["tang", "shang"], "商": ["shang"], "殇": ["shang"], "伤": ["shang"],
        "予": ["yu"], "于": ["yu"], "余": ["yu"], "夫": ["fu"], "扶": ["fu"],
        "朝": ["zhao", "chao"], "招": ["zhao"], "晖": ["hui"], "辉": ["hui"],
        "说": ["shuo", "yue"], "悦": ["yue"], "乐": ["le", "yue", "yao"], "要": ["yao"],
        "重": ["zhong", "chong"], "崇": ["chong"], "长": ["chang", "zhang"], "掌": ["zhang"],
        "扁": ["bian", "pian"], "篇": ["pian"], "属": ["shu", "zhu"], "嘱": ["zhu"],
        "数": ["shu", "shuo"], "见": ["jian", "xian"], "现": ["xian"],
        "龟": ["gui", "jun"], "军": ["jun"], "行": ["xing", "hang"],
        "还": ["hai", "huan"], "藏": ["cang", "zang"], "传": ["chuan", "zhuan"],
        "的": ["de", "di"], "地": ["di", "de"], "得": ["de", "dei"], "着": ["zhe", "zhuo", "zhao"],
        "了": ["le", "liao"], "盛": ["sheng", "cheng"]
    ]

    private static let lock = NSLock()
    private static var cache: [Character: Set<String>] = [:]

    static func syllablesOf(_ ch: Character) -> Set<String> {
        lock.lock()
        if let cached = cache[ch] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        var out: Set<String> = extraReadings[ch] ?? []
        if let latin = String(ch).applyingTransform(.toLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false)?
            .lowercased() {
            let cleaned = String(latin.unicodeScalars.filter { $0.value >= 97 && $0.value <= 122 })
            if !cleaned.isEmpty {
                out.insert(cleaned)
            }
        }

        lock.lock()
        if cache.count < 4096 {
            cache[ch] = out
        }
        lock.unlock()
        return out
    }

    static func isHomophoneChar(_ a: Character, _ b: Character) -> Bool {
        if a == b { return true }
        guard ReadingDiffEngine.isCjk(a), ReadingDiffEngine.isCjk(b) else { return false }
        let sa = syllablesOf(a)
        if sa.isEmpty { return false }
        let sb = syllablesOf(b)
        if sb.isEmpty { return false }
        return !sa.isDisjoint(with: sb)
    }
}

enum ReadingDiffEngine {
    private struct Token {
        let raw: String
        let norm: String
        let isEn: Bool
    }

    static func isCjk(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        let v = scalar.value
        return (v >= 0x4E00 && v <= 0x9FFF) || (v >= 0x3400 && v <= 0x4DBF)
    }

    private static func isWordChar(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        let v = scalar.value
        return (v >= 65 && v <= 90) || (v >= 97 && v <= 122) || (v >= 48 && v <= 57) || ch == "'" || ch == "-"
    }

    static func detectLanguage(_ text: String) -> String {
        var cjk = 0
        var latin = 0
        for ch in text {
            if isCjk(ch) {
                cjk += 1
            } else if let s = ch.unicodeScalars.first, (s.value >= 65 && s.value <= 90) || (s.value >= 97 && s.value <= 122) {
                latin += 1
            }
        }
        if cjk > 0 && latin >= 6 { return "MIXED" }
        return cjk >= latin ? "ZH" : "EN"
    }

    static func splitSentences(_ text: String) -> [String] {
        let chars = Array(text)
        var result: [String] = []
        var cur = ""
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\r" { i += 1; continue }
            if ch == "\n" {
                let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { result.append(t) }
                cur = ""
                i += 1
                continue
            }
            cur.append(ch)
            if ch == "。" || ch == "！" || ch == "？" || ch == "." || ch == "!" || ch == "?" {
                if ch == ".", i + 1 < chars.count, chars[i + 1].isNumber {
                    i += 1
                    continue
                }
                let t = cur.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { result.append(t) }
                cur = ""
            }
            i += 1
        }
        let tail = cur.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { result.append(tail) }
        return result
    }

    static func countTokens(_ text: String) -> Int {
        tokenize(text).count
    }

    /// (汉字数, 英文/数字词数)，用于估算朗读负荷
    static func readingCounts(_ text: String) -> (cjk: Int, en: Int) {
        let toks = tokenize(text)
        var cjk = 0
        var en = 0
        for t in toks {
            if t.isEn { en += 1 } else { cjk += 1 }
        }
        return (cjk, en)
    }

    /// 归一化 token -> 出现次数，用于把一段转写文本归位到最匹配的朗读段
    static func tokenNormCounts(_ text: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        for t in tokenize(text) {
            counts[t.norm, default: 0] += 1
        }
        return counts
    }

    /// 课本文本常用弯引号（it’s、‘hello’）和不换行连字符：分词前统一成直引号和普通连字符，
    /// 否则同一个词会因为引号写法不同被判成读错（与 Android 端 tokenize 的处理一致）
    private static func normalizeQuotes(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2019}", with: "'") // ’
            .replacingOccurrences(of: "\u{2018}", with: "'") // ‘
            .replacingOccurrences(of: "\u{201B}", with: "'") // ‛
            .replacingOccurrences(of: "\u{FF40}", with: "'") // ｀
            .replacingOccurrences(of: "\u{2011}", with: "-") // ‑
            .replacingOccurrences(of: "\u{2010}", with: "-") // ‐
    }

    private static func tokenize(_ text: String) -> [Token] {
        let chars = Array(normalizeQuotes(text))
        var tokens: [Token] = []
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if isCjk(ch) {
                let s = String(ch)
                tokens.append(Token(raw: s, norm: s, isEn: false))
                i += 1
            } else if isWordChar(ch) && ch != "-" {
                var j = i
                while j < chars.count && isWordChar(chars[j]) { j += 1 }
                let word = String(chars[i..<j]).trimmingCharacters(in: CharacterSet(charactersIn: "'-"))
                if !word.isEmpty {
                    tokens.append(Token(raw: word, norm: word.lowercased(), isEn: true))
                }
                i = j
            } else {
                i += 1
            }
        }
        return tokens
    }

    private static func isHomophoneToken(_ expTok: Token, _ actTok: Token) -> Bool {
        guard !expTok.isEn, !actTok.isEn, expTok.norm.count == 1, actTok.norm.count == 1,
              let a = expTok.norm.first, let b = actTok.norm.first else {
            return false
        }
        return ChinesePinyinHelper.isHomophoneChar(a, b)
    }

    static func computeDiff(expectedText: String, actualText: String, homophoneTolerance: Bool = false) -> ReadingDiffResult {
        let exp = tokenize(expectedText)
        let act = tokenize(actualText)
        let m = exp.count
        let n = act.count

        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        if m > 0 && n > 0 {
            for i in stride(from: m - 1, through: 0, by: -1) {
                for j in stride(from: n - 1, through: 0, by: -1) {
                    let skipBest = max(dp[i + 1][j], dp[i][j + 1])
                    if exp[i].norm == act[j].norm {
                        dp[i][j] = max(dp[i + 1][j + 1] + 100, skipBest)
                    } else if homophoneTolerance && isHomophoneToken(exp[i], act[j]) {
                        dp[i][j] = max(dp[i + 1][j + 1] + 99, skipBest)
                    } else {
                        dp[i][j] = skipBest
                    }
                }
            }
        }

        var rawOps: [DiffToken] = []
        var i = 0
        var j = 0
        while i < m && j < n {
            let isExact = exp[i].norm == act[j].norm
            let isHomo = !isExact && homophoneTolerance && isHomophoneToken(exp[i], act[j])
            if isExact && dp[i][j] == dp[i + 1][j + 1] + 100 {
                rawOps.append(DiffToken(type: .ok, expected: exp[i].raw, actual: act[j].raw, isEn: exp[i].isEn))
                i += 1; j += 1
            } else if isHomo && dp[i][j] == dp[i + 1][j + 1] + 99 {
                rawOps.append(DiffToken(type: .homophone, expected: exp[i].raw, actual: act[j].raw, isEn: exp[i].isEn))
                i += 1; j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                rawOps.append(DiffToken(type: .miss, expected: exp[i].raw, actual: "", isEn: exp[i].isEn))
                i += 1
            } else {
                rawOps.append(DiffToken(type: .extra, expected: "", actual: act[j].raw, isEn: act[j].isEn))
                j += 1
            }
        }
        while i < m {
            rawOps.append(DiffToken(type: .miss, expected: exp[i].raw, actual: "", isEn: exp[i].isEn))
            i += 1
        }
        while j < n {
            rawOps.append(DiffToken(type: .extra, expected: "", actual: act[j].raw, isEn: act[j].isEn))
            j += 1
        }

        var ops: [DiffToken] = []
        var k = 0
        while k < rawOps.count {
            if rawOps[k].type == .ok || rawOps[k].type == .homophone {
                ops.append(rawOps[k])
                k += 1
                continue
            }
            var misses: [DiffToken] = []
            var extras: [DiffToken] = []
            while k < rawOps.count && rawOps[k].type != .ok && rawOps[k].type != .homophone {
                if rawOps[k].type == .miss { misses.append(rawOps[k]) }
                else { extras.append(rawOps[k]) }
                k += 1
            }
            let pairs = min(misses.count, extras.count)
            for p in 0..<pairs {
                ops.append(DiffToken(type: .sub, expected: misses[p].expected, actual: extras[p].actual, isEn: misses[p].isEn))
            }
            if pairs < misses.count { ops.append(contentsOf: misses[pairs...]) }
            if pairs < extras.count { ops.append(contentsOf: extras[pairs...]) }
        }

        let exactOk = ops.filter { $0.type == .ok }.count
        let homoCnt = ops.filter { $0.type == .homophone }.count
        let ok = exactOk + homoCnt
        let miss = ops.filter { $0.type == .miss }.count
        let sub = ops.filter { $0.type == .sub }.count
        let extra = ops.filter { $0.type == .extra }.count
        let denom = max(1, m + extra)
        let accuracy = min(100, max(0, Int(round(Double(ok * 100) / Double(denom)))))
        let completeness = m == 0 ? 100 : min(100, max(0, Int(round(Double((ok + sub) * 100) / Double(m)))))

        return ReadingDiffResult(
            ops: ops, ok: ok, miss: miss, sub: sub, extra: extra,
            totalExpected: m, accuracy: accuracy, completeness: completeness, homophone: homoCnt
        )
    }

    static func summarizeDiffErrors(_ diff: ReadingDiffResult, maxItems: Int = 5) -> String {
        var parts: [String] = []
        for op in diff.ops {
            switch op.type {
            case .miss: parts.append("漏读「\(op.expected)」")
            case .sub: parts.append("误读「\(op.expected) → \(op.actual)」")
            case .extra: parts.append("多读「\(op.actual)」")
            case .ok, .homophone: break
            }
        }
        if parts.isEmpty { return "发音基本准确，可再放慢语速巩固" }
        let head = parts.prefix(maxItems).joined(separator: " · ")
        return parts.count > maxItems ? "\(head) 等\(parts.count)处" : head
    }

    static func detectErrorSentences(
        expectedText: String,
        actualText: String,
        pageIndex: Int,
        sentenceOffset: Int,
        homophoneTolerance: Bool = false
    ) -> [PendingReadingError] {
        let sentences = splitSentences(expectedText)
        if sentences.isEmpty { return [] }
        let diff = computeDiff(expectedText: expectedText, actualText: actualText, homophoneTolerance: homophoneTolerance)
        var tokenSentMap: [Int] = []
        for (idx, s) in sentences.enumerated() {
            for _ in 0..<tokenize(s).count { tokenSentMap.append(idx) }
        }
        var details: [[String]] = Array(repeating: [], count: sentences.count)
        var expCursor = 0
        let maxCursor = max(0, tokenSentMap.count - 1)
        for op in diff.ops {
            let sIdx = tokenSentMap.isEmpty ? 0 : tokenSentMap[min(expCursor, maxCursor)]
            switch op.type {
            case .ok, .homophone: expCursor += 1
            case .miss:
                details[sIdx].append("漏读「\(op.expected)」")
                expCursor += 1
            case .sub:
                details[sIdx].append("误读「\(op.expected) → \(op.actual)」")
                expCursor += 1
            case .extra:
                details[sIdx].append("多读「\(op.actual)」")
            }
        }
        var out: [PendingReadingError] = []
        for (idx, sent) in sentences.enumerated() {
            let list = details[idx]
            if !list.isEmpty {
                let head = list.prefix(3).joined(separator: " · ")
                let suffix = list.count > 3 ? " 等\(list.count)处" : ""
                out.append(PendingReadingError(
                    sentenceIndex: sentenceOffset + idx,
                    pageIndex: pageIndex,
                    text: sent,
                    summary: head + suffix,
                    resolved: false,
                    lastVerifyAccuracy: 0
                ))
            }
        }
        return out
    }
}

/**
 * 朗读负荷估算：汉字按 3.2 字/秒、英文按 2.2 词/秒（中小学生朗读偏慢，取保守值）。
 * 1 个英文词折算 1.5 个负荷单位，单个朗读段不超过 maxBlockUnits（约 70 秒），
 * 这样正常语速下一段录音不会触及 DeepSeek ASR 单段 120 秒的上限。
 */
enum ReadingLoad {
    static let maxBlockUnits = 220

    static func units(_ text: String) -> Int {
        let (cjk, en) = ReadingDiffEngine.readingCounts(text)
        return cjk + Int((Double(en) * 1.5).rounded())
    }

    static func estimateSeconds(_ text: String) -> Int {
        let (cjk, en) = ReadingDiffEngine.readingCounts(text)
        if cjk == 0 && en == 0 { return 0 }
        return max(1, Int((Double(cjk) / 3.2 + Double(en) / 2.2).rounded()))
    }
}

enum PaginationEngine {
    static func paginateList<T>(_ items: [T], page: Int, pageSize: Int, cumulative: Bool = true) -> PageResult<T> {
        let safeSize = max(1, pageSize)
        let total = items.count
        let totalPages = total == 0 ? 1 : Int(ceil(Double(total) / Double(safeSize)))
        let safePage = min(max(1, page), totalPages)
        let start = cumulative ? 0 : (safePage - 1) * safeSize
        let end = min(safePage * safeSize, total)
        let slice = start < end ? Array(items[start..<end]) : []
        return PageResult(list: slice, page: safePage, pageSize: safeSize, total: total, totalPages: totalPages, hasMore: end < total)
    }

    /**
     * 把文章切分成朗读段：
     * - 多页录入的文章以 OCR 原页为边界，原页内再按「每页句数」和朗读负荷上限继续切分，
     *   避免一整页书（300~700 字）成为一段、录音超过 ASR 单段上限；
     * - 单段/粘贴文本直接按句子切分。
     * sentenceStartIndex 始终是句子在全文中的全局序号，分段方式变化后仍可据此重新归位。
     */
    static func buildArticlePages(content: String, explicitPages: [String], sentencesPerPage: Int) -> [ArticlePageBlock] {
        let perPage = max(1, sentencesPerPage)

        // 显式分段的文章（多页录入、背诵库导入）以原段为边界；只存了一个分段的也按原文保留诗行换行
        if !explicitPages.isEmpty {
            let groups = explicitPages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let blocks = packSentenceGroups(groups, perPage: perPage, keepRawTextWhenSingle: true)
            if !blocks.isEmpty { return blocks }
        }

        let allSentences = ReadingDiffEngine.splitSentences(content)
        if allSentences.isEmpty {
            return [ArticlePageBlock(pageIndex: 0, pageNumber: 1, text: content.trimmingCharacters(in: .whitespacesAndNewlines), sentences: [], sentenceStartIndex: 0)]
        }
        return packSentenceGroups([content], perPage: perPage, keepRawTextWhenSingle: false)
    }

    private static func packSentenceGroups(_ groups: [String], perPage: Int, keepRawTextWhenSingle: Bool) -> [ArticlePageBlock] {
        var blocks: [ArticlePageBlock] = []
        var cursor = 0
        for raw in groups {
            let sents = ReadingDiffEngine.splitSentences(raw)
            if sents.isEmpty { continue }
            let chunks = chunkSentencesByLoad(sents, perPage: perPage)
            for chunk in chunks {
                let text = (keepRawTextWhenSingle && chunks.count == 1) ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : chunk.joined(separator: " ")
                blocks.append(ArticlePageBlock(pageIndex: blocks.count, pageNumber: blocks.count + 1, text: text, sentences: chunk, sentenceStartIndex: cursor))
                cursor += chunk.count
            }
        }
        return blocks
    }

    private static func chunkSentencesByLoad(_ sents: [String], perPage: Int) -> [[String]] {
        var chunks: [[String]] = []
        var current: [String] = []
        var currentUnits = 0
        for s in sents {
            let u = ReadingLoad.units(s)
            if !current.isEmpty && (current.count >= perPage || currentUnits + u > ReadingLoad.maxBlockUnits) {
                chunks.append(current)
                current = []
                currentUnits = 0
            }
            current.append(s)
            currentUnits += u
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    static func mergeSegments(_ segments: [String]) -> String {
        segments.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func splitByBlankLine(_ content: String) -> [String] {
        let norm = content.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if norm.isEmpty { return [] }
        var out: [String] = []
        var cur: [String] = []
        for line in norm.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty {
                if !cur.isEmpty { out.append(cur.joined(separator: "\n")); cur.removeAll() }
            } else {
                cur.append(t)
            }
        }
        if !cur.isEmpty { out.append(cur.joined(separator: "\n")) }
        return out
    }

    static func reorderSegments(_ segments: [String], index: Int, direction: Int) -> [String] {
        let target = index + direction
        guard index >= 0 && index < segments.count && target >= 0 && target < segments.count else { return segments }
        var copy = segments
        copy.swapAt(index, target)
        return copy
    }

    static func computeSegmentProgressList(
        pageCount: Int,
        sessions: [ReadingSession],
        pendingErrors: [PendingReadingError],
        passThreshold: Int
    ) -> [SegmentProgress] {
        let safeCount = max(1, pageCount)
        return (0..<safeCount).map { p in
            let pSessions = sessions.filter { $0.pageIndex == p }
            let bestAcc = pSessions.map { $0.accuracy }.max() ?? 0
            let pErrors = pendingErrors.filter { $0.pageIndex == p }
            let pendingCnt = pErrors.filter { !$0.resolved }.count
            let hasResolved = pErrors.contains { $0.resolved }
            let passed = (!pSessions.isEmpty && bestAcc >= passThreshold && pendingCnt == 0) || (hasResolved && pendingCnt == 0)
            return SegmentProgress(pageIndex: p, pageNumber: p + 1, bestAccuracy: bestAcc, attemptCount: pSessions.count, pendingErrorCount: pendingCnt, passed: passed)
        }
    }

    private static let reviewIntervalDays: [Int64] = [1, 3, 7, 15, 30]
    private static let dayMs: Int64 = 24 * 3600 * 1000

    /// 完成全部 5 个复习阶段（1/3/7/15/30 天）后不再安排复习
    static func isReviewGraduated(_ reviewStage: Int) -> Bool {
        reviewStage >= reviewIntervalDays.count
    }

    static func isDueForReview(lastPassedAt: Int64, reviewStage: Int, nowMs: Int64) -> Bool {
        if lastPassedAt <= 0 { return false }
        if isReviewGraduated(reviewStage) { return false }
        let days = reviewIntervalDays[min(max(0, reviewStage), reviewIntervalDays.count - 1)]
        return nowMs - lastPassedAt >= days * dayMs
    }

    static func reviewLabel(lastPassedAt: Int64, reviewStage: Int, nowMs: Int64) -> String {
        if lastPassedAt <= 0 { return "待完成首次通关" }
        if isReviewGraduated(reviewStage) { return "已通关 · 复习计划已完成" }
        let days = reviewIntervalDays[min(max(0, reviewStage), reviewIntervalDays.count - 1)]
        return isDueForReview(lastPassedAt: lastPassedAt, reviewStage: reviewStage, nowMs: nowMs)
            ? "第 \(days) 天复习到期"
            : "已通关 · \(days)天后复测"
    }

    /// 统一计算一次朗读/验证之后的通关与复习状态（三条路径共用，避免各自加一轮复习周期）：
    /// - 未全部通过：回到练习中，复习计划不动；
    /// - 首次通关：从今天起算第 1 阶段（1 天后复习）；
    /// - 已通关且「到期复习」再次通过：进入下一阶段；
    /// - 已通关但未到期的重复朗读（如同日重测）：不改变复习计划。
    static func applyPassResult(article: ArticleItem, allPassed: Bool, nowMs: Int64) -> PassStateUpdate {
        if !allPassed {
            return PassStateUpdate(status: "PRACTICING", lastPassedAt: article.lastPassedAt, reviewStage: article.reviewStage)
        }
        if article.lastPassedAt <= 0 {
            return PassStateUpdate(status: "PASSED", lastPassedAt: nowMs, reviewStage: 0)
        }
        if isDueForReview(lastPassedAt: article.lastPassedAt, reviewStage: article.reviewStage, nowMs: nowMs) {
            return PassStateUpdate(status: "PASSED", lastPassedAt: nowMs, reviewStage: article.reviewStage + 1)
        }
        return PassStateUpdate(status: "PASSED", lastPassedAt: article.lastPassedAt, reviewStage: article.reviewStage)
    }

    /// 全局句子序号落在哪个朗读段；不在任何段内返回 -1
    static func pageIndexOfSentence(_ pages: [ArticlePageBlock], sentenceIndex: Int) -> Int {
        if sentenceIndex < 0 { return -1 }
        for b in pages where sentenceIndex >= b.sentenceStartIndex && sentenceIndex < b.sentenceStartIndex + b.sentences.count {
            return b.pageIndex
        }
        return -1
    }

    /// 没有句序号信息的历史朗读记录：按转写文本与各段原文的 token 重合度（覆盖率）推断它属于哪一段。
    /// 最佳覆盖率不足 50% 时返回 -1，交回调用方沿用原记录的页码。
    static func guessPageIndexFromTranscript(_ pages: [ArticlePageBlock], recognizedText: String) -> Int {
        let recCounts = ReadingDiffEngine.tokenNormCounts(recognizedText)
        if recCounts.isEmpty { return -1 }
        var bestPage = -1
        var bestScore = 0.0
        for b in pages {
            let blockCounts = ReadingDiffEngine.tokenNormCounts(b.text)
            let total = blockCounts.values.reduce(0, +)
            if total == 0 { continue }
            var hit = 0
            for (norm, cnt) in blockCounts {
                hit += min(cnt, recCounts[norm] ?? 0)
            }
            let score = Double(hit) / Double(total)
            if score > bestScore {
                bestScore = score
                bestPage = b.pageIndex
            }
        }
        return bestScore >= 0.5 ? bestPage : -1
    }

    private static func reconcileSession(_ session: ReadingSession, pages: [ArticlePageBlock]) -> ReadingSession {
        var out = session
        let total = pages.reduce(0) { $0 + $1.sentences.count }
        let derived: Int
        if out.sentenceStartIndex >= 0 && out.sentenceStartIndex < total {
            derived = pageIndexOfSentence(pages, sentenceIndex: out.sentenceStartIndex)
        } else {
            derived = guessPageIndexFromTranscript(pages, recognizedText: out.recognizedText)
        }
        out.pageIndex = derived >= 0 ? derived : min(max(0, out.pageIndex), pages.count - 1)
        return out
    }

    /// 分段方式变化（每页句数调整、长页再切分、内容修改）后，把依赖页码的数据重新归位：
    /// 错句按全局句序号归位；朗读记录优先按句序号、否则按转写文本归位。
    static func reconcileArticle(_ article: ArticleItem, pages: [ArticlePageBlock]) -> ArticleItem {
        guard !pages.isEmpty else { return article }
        let total = pages.reduce(0) { $0 + $1.sentences.count }
        var out = article
        out.pendingErrors = article.pendingErrors.map { e in
            var err = e
            let derived = (e.sentenceIndex >= 0 && e.sentenceIndex < total) ? pageIndexOfSentence(pages, sentenceIndex: e.sentenceIndex) : -1
            err.pageIndex = derived >= 0 ? derived : min(max(0, e.pageIndex), pages.count - 1)
            return err
        }
        out.sessions = article.sessions.map { reconcileSession($0, pages: pages) }
        return out
    }

    /// 文章内容被人工修改后，同步修正依赖句子序号的数据：
    /// - 错句：按原句文字重新定位全局句序号；原句被改写或删除的错句一并移除；
    /// - 朗读记录：保留，但清除句序号标记，由 reconcileArticle 按转写文本重新归位；
    /// - 通关/复习状态：按新的分段进度重新计算（未到期的重复通关不改动复习计划）。
    /// - Returns: 没有任何有效段落时返回 nil
    static func applyEditedContent(
        article: ArticleItem,
        segments: [String],
        sentencesPerPage: Int,
        passThreshold: Int,
        newTitle: String,
        nowMs: Int64
    ) -> ArticleItem? {
        let cleanSegs = segments.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleanSegs.isEmpty else { return nil }
        let content = mergeSegments(cleanSegs)
        // 始终保存分段：与 buildArticlePages 的规则一致，单段文章也按原文保留诗行换行
        let explicit = cleanSegs
        let pages = buildArticlePages(content: content, explicitPages: explicit, sentencesPerPage: sentencesPerPage)
        let allSentences = pages.flatMap { $0.sentences }

        var used = [Bool](repeating: false, count: allSentences.count)
        var keptErrors: [PendingReadingError] = []
        for e in article.pendingErrors {
            var found = -1
            for i in allSentences.indices where !used[i] && allSentences[i] == e.text {
                found = i
                break
            }
            if found < 0 { continue }
            used[found] = true
            var err = e
            err.sentenceIndex = found
            err.pageIndex = max(0, pageIndexOfSentence(pages, sentenceIndex: found))
            keptErrors.append(err)
        }

        let sessions = article.sessions.map { s -> ReadingSession in
            var cleared = s
            cleared.sentenceStartIndex = -1
            cleared.sentenceCount = 0
            return reconcileSession(cleared, pages: pages)
        }
        let segProgress = computeSegmentProgressList(pageCount: pages.count, sessions: sessions, pendingErrors: keptErrors, passThreshold: passThreshold)
        let allPassed = !segProgress.isEmpty && segProgress.allSatisfy { $0.passed }
        let pass = applyPassResult(article: article, allPassed: allPassed, nowMs: nowMs)

        var base = article
        let trimmedTitle = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        base.title = trimmedTitle.isEmpty ? article.title : trimmedTitle
        base.content = content
        base.pages = explicit
        base.lang = ReadingDiffEngine.detectLanguage(content)
        base.sessions = sessions
        base.pendingErrors = keptErrors
        base.status = pass.status
        base.lastPassedAt = pass.lastPassedAt
        base.reviewStage = pass.reviewStage
        base.updatedAt = nowMs
        return reconcileArticle(base, pages: pages)
    }
}

struct PassStateUpdate {
    let status: String
    let lastPassedAt: Int64
    let reviewStage: Int
}

struct CropRectPct: Equatable {
    var left: CGFloat = 0.06
    var top: CGFloat = 0.10
    var right: CGFloat = 0.94
    var bottom: CGFloat = 0.84

    static func normalized(_ r: CropRectPct) -> CropRectPct {
        let minSpan: CGFloat = 0.10
        var l = min(max(r.left, 0), 1)
        var t = min(max(r.top, 0), 1)
        var ri = min(max(r.right, 0), 1)
        var b = min(max(r.bottom, 0), 1)
        if ri - l < minSpan {
            if l + minSpan <= 1 { ri = l + minSpan } else { l = 1 - minSpan; ri = 1 }
        }
        if b - t < minSpan {
            if t + minSpan <= 1 { b = t + minSpan } else { t = 1 - minSpan; b = 1 }
        }
        return CropRectPct(left: l, top: t, right: ri, bottom: b)
    }

    static func preset(_ name: String) -> CropRectPct {
        switch name {
        case "full": return CropRectPct(left: 0, top: 0, right: 1, bottom: 1)
        case "topHalf": return CropRectPct(left: 0.03, top: 0.03, right: 0.97, bottom: 0.52)
        case "bottomHalf": return CropRectPct(left: 0.03, top: 0.48, right: 0.97, bottom: 0.97)
        case "centerBand": return CropRectPct(left: 0.05, top: 0.25, right: 0.95, bottom: 0.75)
        default: return CropRectPct(left: 0.06, top: 0.10, right: 0.94, bottom: 0.84)
        }
    }
}

extension UIImage {
    func normalizedUpright(maxDim: CGFloat = 1800) -> UIImage {
        let maxSide = max(size.width, size.height)
        let scaleFactor = maxSide > maxDim ? (maxDim / maxSide) : 1.0
        let targetSize = CGSize(width: max(1, round(size.width * scaleFactor)), height: max(1, round(size.height * scaleFactor)))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            self.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    func cropped(to rectPct: CropRectPct) -> UIImage {
        let norm = CropRectPct.normalized(rectPct)
        if norm.left <= 0.01 && norm.top <= 0.01 && norm.right >= 0.99 && norm.bottom >= 0.99 {
            return self
        }
        let upright = self.normalizedUpright(maxDim: 2000)
        guard let cg = upright.cgImage else { return upright }
        let w = CGFloat(cg.width)
        let h = CGFloat(cg.height)
        let cropRect = CGRect(
            x: round(w * norm.left),
            y: round(h * norm.top),
            width: max(16, round(w * (norm.right - norm.left))),
            height: max(16, round(h * (norm.bottom - norm.top)))
        )
        guard let croppedCg = cg.cropping(to: cropRect) else { return upright }
        return UIImage(cgImage: croppedCg)
    }
}
