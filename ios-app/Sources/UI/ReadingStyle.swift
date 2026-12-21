import SwiftUI

/// 朗读页共用的文字样式：逐字对照的富文本、错句的荧光笔标注、时间格式。
enum RcText {
    /// 时间格式 mm:ss
    static func clock(_ sec: Int) -> String {
        String(format: "%02d:%02d", sec / 60, sec % 60)
    }

    /// 篇目标题放进书名号里；已经以《开头的原样返回，避免出现双层书名号
    static func bookTitle(_ title: String) -> String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("《") ? t : "《\(t)》"
    }

    /// 逐字对照全文。图例与配色一一对应：
    /// 绿=读对　黄底=要注意（读音相近）　红删除线=漏读　橙=读错　蓝=多读
    ///
    /// 分词时标点和换行被丢掉了，直接把词拼起来会变成「床前明月光疑是地上霜」，
    /// 所以传入 source（原文）时，按顺序把每个词前面的标点、空格、换行原样抄回来，读起来和原文一样。
    static func diffAttributed(_ diff: ReadingDiffResult, source: String? = nil) -> AttributedString {
        var result = AttributedString()
        let src = source ?? ""
        var cursor = src.startIndex
        for op in diff.ops {
            if !src.isEmpty && !op.expected.isEmpty,
               let r = src.range(of: op.expected, range: cursor..<src.endIndex) {
                if r.lowerBound > cursor {
                    result.append(AttributedString(String(src[cursor..<r.lowerBound])))
                }
                cursor = r.upperBound
            }
            // 没有原文可抄时，英文词之间补一个空格，汉字之间不加
            let sp = (op.isEn && src.isEmpty) ? " " : ""
            var seg: AttributedString
            switch op.type {
            case .ok:
                seg = AttributedString(op.expected + sp)
                seg.foregroundColor = Color(red: 0 / 255.0, green: 122 / 255.0, blue: 28 / 255.0)
            case .homophone:
                seg = AttributedString("\(op.expected)(≈\(op.actual))" + sp)
                seg.foregroundColor = Arco.warningDeep
                seg.backgroundColor = Arco.highlight
            case .miss:
                seg = AttributedString(op.expected + sp)
                seg.foregroundColor = Arco.danger
                seg.backgroundColor = Arco.dangerLight
                seg.strikethroughStyle = .single
            case .sub:
                seg = AttributedString("\(op.expected)→\(op.actual)" + sp)
                seg.foregroundColor = Arco.warning
                seg.backgroundColor = Arco.warningLight
            case .extra:
                seg = AttributedString("+\(op.actual)" + sp)
                seg.foregroundColor = Arco.review
                seg.backgroundColor = Arco.reviewLight
            }
            result.append(seg)
        }
        // 最后一个词后面的标点、换行也原样保留
        if cursor < src.endIndex {
            result.append(AttributedString(String(src[cursor...])))
        }
        return result
    }

    /// 把摘要里提到的期望字词用荧光笔标出来。
    /// 与 Android 的 buildSentenceAnnotated 一致：每次取全文中最早出现的一个字词（同样靠前时取更长的），
    /// 标出后从它之后继续找，最多 50 轮，避免异常摘要导致死循环。
    static func highlighted(_ text: String, tokens: [String]) -> AttributedString {
        var result = AttributedString()
        var rest = text
        var sorted: [String] = []
        for t in tokens where !t.isEmpty && !sorted.contains(t) {
            sorted.append(t)
        }
        sorted.sort { $0.count > $1.count }

        var rounds = 0
        while !rest.isEmpty && rounds < 50 {
            rounds += 1
            var hitToken: String? = nil
            var hitIndex: Int? = nil
            for t in sorted {
                guard let r = rest.range(of: t) else { continue }
                let idx = rest.distance(from: rest.startIndex, to: r.lowerBound)
                if hitIndex == nil || idx < hitIndex! {
                    hitToken = t
                    hitIndex = idx
                }
            }
            guard let token = hitToken, let idx = hitIndex else {
                result.append(AttributedString(rest))
                break
            }
            let start = rest.index(rest.startIndex, offsetBy: idx)
            if start > rest.startIndex {
                result.append(AttributedString(String(rest[rest.startIndex..<start])))
            }
            var seg = AttributedString(token)
            seg.backgroundColor = Arco.highlight
            result.append(seg)
            let after = rest.index(start, offsetBy: token.count)
            rest = after < rest.endIndex ? String(rest[after...]) : ""
        }
        return result
    }
}
/// 遮盖用的填空线排成浅色：原文是墨色，「▁」连成的横线是浅色，像课本上的填空，而不是一排黑色色块。
enum MaskedText {
    static func tinted(_ text: String) -> AttributedString {
        var result = AttributedString()
        var run = ""
        var runIsBlank = false
        func flush() {
            guard !run.isEmpty else { return }
            var part = AttributedString(run)
            if runIsBlank { part.foregroundColor = Arco.borderStrong }
            result.append(part)
            run = ""
        }
        for ch in text {
            let isBlank = ch == "▁"
            if isBlank != runIsBlank { flush() }
            runIsBlank = isBlank
            run.append(ch)
        }
        flush()
        return result
    }
}