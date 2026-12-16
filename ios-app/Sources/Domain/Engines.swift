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

    private static func tokenize(_ text: String) -> [Token] {
        let chars = Array(text)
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

    static func buildArticlePages(content: String, explicitPages: [String], sentencesPerPage: Int) -> [ArticlePageBlock] {
        let perPage = max(1, sentencesPerPage)
        if explicitPages.count > 1 {
            var blocks: [ArticlePageBlock] = []
            var cursor = 0
            for raw in explicitPages {
                let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if clean.isEmpty { continue }
                let sents = ReadingDiffEngine.splitSentences(clean)
                blocks.append(ArticlePageBlock(pageIndex: blocks.count, pageNumber: blocks.count + 1, text: clean, sentences: sents, sentenceStartIndex: cursor))
                cursor += sents.count
            }
            if !blocks.isEmpty { return blocks }
        }
        let allSentences = ReadingDiffEngine.splitSentences(content)
        if allSentences.isEmpty {
            return [ArticlePageBlock(pageIndex: 0, pageNumber: 1, text: content.trimmingCharacters(in: .whitespacesAndNewlines), sentences: [], sentenceStartIndex: 0)]
        }
        var blocks: [ArticlePageBlock] = []
        var idx = 0
        while idx < allSentences.count {
            let end = min(idx + perPage, allSentences.count)
            let chunk = Array(allSentences[idx..<end])
            blocks.append(ArticlePageBlock(pageIndex: blocks.count, pageNumber: blocks.count + 1, text: chunk.joined(separator: " "), sentences: chunk, sentenceStartIndex: idx))
            idx = end
        }
        return blocks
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

    static func isDueForReview(lastPassedAt: Int64, reviewStage: Int, nowMs: Int64) -> Bool {
        if lastPassedAt <= 0 { return false }
        let intervals: [Int64] = [1, 3, 7, 15, 30]
        let days = intervals[min(max(0, reviewStage), intervals.count - 1)]
        return nowMs - lastPassedAt >= days * 24 * 3600 * 1000
    }

    static func reviewLabel(lastPassedAt: Int64, reviewStage: Int, nowMs: Int64) -> String {
        if lastPassedAt <= 0 { return "待完成首次通关" }
        let intervals: [Int64] = [1, 3, 7, 15, 30]
        let days = intervals[min(max(0, reviewStage), intervals.count - 1)]
        return isDueForReview(lastPassedAt: lastPassedAt, reviewStage: reviewStage, nowMs: nowMs)
            ? "第 \(days) 天复习到期"
            : "已通关 · \(days)天后复测"
    }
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
