import Foundation

/// 今日页与朗读页用到的纯计算：今日任务、篇目状态、预计用时、结果结论、错句归类。
/// 规则见 docs/design/v1.4-spec.md 第 3 节，三端实现必须算出相同结果；
/// 这里的每个函数都对应 Android 端 domain/HomeAgenda.kt 里的同名函数。
enum HomeAgenda {
    /// 今日任务卡最多画几条进度条
    static let maxTasksShown = 3

    /// 复习间隔（天）：首次通关后 1 天，之后 3 / 7 / 15 / 30 天
    private static let reviewIntervalDays: [Int] = [1, 3, 7, 15, 30]

    struct TodayTask {
        let article: ArticleItem
        /// 到期复习的任务排在前面
        let reviewDue: Bool
        let doneToday: Bool
        let minutes: Int
    }

    struct ArticleSummary {
        /// archived | review | passed | practice
        let state: String
        let primary: String
        let caption: String
        let passedSegs: Int
        let totalSegs: Int
        let pendingErrors: Int
    }

    struct Verdict {
        let passed: Bool
        let title: String
        let subtitle: String
    }

    /// 今日 0 点（毫秒，按本机时区）
    static func startOfDay(nowMs: Int64) -> Int64 {
        let date = Date(timeIntervalSince1970: Double(nowMs) / 1000.0)
        let start = Calendar.current.startOfDay(for: date)
        return Int64((start.timeIntervalSince1970 * 1000.0).rounded())
    }

    /// 这一篇还要读多久：未过关段落的预计朗读秒数之和，向上取整为分钟，至少 1 分钟
    static func estimateMinutes(article: ArticleItem, settings: AppSettings) -> Int {
        let pages = PaginationEngine.buildArticlePages(content: article.content, explicitPages: article.pages, sentencesPerPage: settings.sentencesPerPage)
        let progress = PaginationEngine.computeSegmentProgressList(pageCount: pages.count, sessions: article.sessions, pendingErrors: article.pendingErrors, passThreshold: settings.passThreshold)
        var seconds = 0
        for i in pages.indices where !progress[i].passed {
            seconds += ReadingLoad.estimateSeconds(pages[i].text)
        }
        if seconds <= 0 { return 1 }
        return max(1, Int((Double(seconds) / 60.0).rounded(.up)))
    }

    /// 今日任务：未归档文章里到期复习的、未通关的，以及今天刚过关的（卡片要显示进度）
    static func todayTasks(articles: [ArticleItem], settings: AppSettings, nowMs: Int64) -> [TodayTask] {
        let dayStart = startOfDay(nowMs: nowMs)
        var tasks: [(order: Int, task: TodayTask)] = []
        for (order, a) in articles.enumerated() where !a.archived {
            let due = PaginationEngine.isDueForReview(lastPassedAt: a.lastPassedAt, reviewStage: a.reviewStage, nowMs: nowMs)
            let unfinished = a.status != "PASSED"
            // 今天刚过关的文章既未到期也不再是「未通关」，但仍要留在任务里，卡片才能显示进度
            let doneToday = !due && a.lastPassedAt >= dayStart
            if !due && !unfinished && !doneToday { continue }
            tasks.append((order, TodayTask(
                article: a,
                reviewDue: due,
                doneToday: doneToday,
                minutes: estimateMinutes(article: a, settings: settings)
            )))
        }
        // 到期复习在前；其余没完成的排在已完成的前面；同组内最近练过的在前。
        // 最后一项用原始顺序兜底，保证与 Android 端的稳定排序结果一致
        let sorted = tasks.sorted { lhs, rhs in
            if lhs.task.reviewDue != rhs.task.reviewDue { return lhs.task.reviewDue }
            if lhs.task.doneToday != rhs.task.doneToday { return !lhs.task.doneToday }
            if lhs.task.article.updatedAt != rhs.task.article.updatedAt { return lhs.task.article.updatedAt > rhs.task.article.updatedAt }
            return lhs.order < rhs.order
        }
        return sorted.map { $0.task }
    }

    /// 任务卡标题里用的篇目名：已有书名号的直接用，否则用「」包起来
    static func displayTitle(article: ArticleItem) -> String {
        let t = article.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("《") && t.contains("》") { return "继续背\(t)" }
        return "继续背「\(t)」"
    }

    /// 任务卡副标题：到期复习说「复习一遍」，其余说还差几句或几段
    static func taskSubtitle(article: ArticleItem, settings: AppSettings, minutes: Int, reviewDue: Bool = false) -> String {
        // 到期复习的任务：「还差几段」会让人以为没背过，换成「复习一遍」
        if reviewDue { return "今天复习一遍，大约 \(minutes) 分钟" }
        let pending = article.pendingErrors.filter { !$0.resolved }.count
        if pending > 0 { return "还有 \(pending) 句没读准，大约 \(minutes) 分钟" }
        let pages = PaginationEngine.buildArticlePages(content: article.content, explicitPages: article.pages, sentencesPerPage: settings.sentencesPerPage)
        let progress = PaginationEngine.computeSegmentProgressList(pageCount: pages.count, sessions: article.sessions, pendingErrors: article.pendingErrors, passThreshold: settings.passThreshold)
        let left = progress.filter { !$0.passed }.count
        return "还差 \(left) 段，大约 \(minutes) 分钟"
    }

    /// 篇目状态：已归档 / 今日复习 / 已过关 / 练习中
    static func summarize(article: ArticleItem, settings: AppSettings, nowMs: Int64) -> ArticleSummary {
        let pages = PaginationEngine.buildArticlePages(content: article.content, explicitPages: article.pages, sentencesPerPage: settings.sentencesPerPage)
        let progress = PaginationEngine.computeSegmentProgressList(pageCount: pages.count, sessions: article.sessions, pendingErrors: article.pendingErrors, passThreshold: settings.passThreshold)
        let passed = progress.filter { $0.passed }.count
        let pending = article.pendingErrors.filter { !$0.resolved }.count
        let lastLabel = article.sessions.last.map { "上次 \($0.accuracy)%" } ?? ""

        if article.archived {
            return ArticleSummary(state: "archived", primary: "已归档", caption: lastLabel, passedSegs: passed, totalSegs: pages.count, pendingErrors: pending)
        }
        if PaginationEngine.isDueForReview(lastPassedAt: article.lastPassedAt, reviewStage: article.reviewStage, nowMs: nowMs) {
            return ArticleSummary(state: "review", primary: "今日复习", caption: lastLabel, passedSegs: passed, totalSegs: pages.count, pendingErrors: pending)
        }
        if article.status == "PASSED" {
            let caption: String
            if PaginationEngine.isReviewGraduated(article.reviewStage) {
                caption = "复习计划已完成"
            } else {
                let days = reviewIntervalDays[min(max(0, article.reviewStage), reviewIntervalDays.count - 1)]
                caption = "\(days) 天后再复习"
            }
            return ArticleSummary(state: "passed", primary: "已过关", caption: caption, passedSegs: passed, totalSegs: pages.count, pendingErrors: pending)
        }
        return ArticleSummary(
            state: "practice",
            primary: pages.count > 1 ? "已过 \(passed)/\(pages.count) 段" : "练习中",
            caption: pending > 0 ? "待练 \(pending) 句" : lastLabel,
            passedSegs: passed,
            totalSegs: pages.count,
            pendingErrors: pending
        )
    }

    /// 一次分段朗读之后的结论：先说过的没过，再说差在哪
    static func verdict(accuracy: Int, threshold: Int, pendingErrors: Int, attempt: Int) -> Verdict {
        if accuracy >= threshold && pendingErrors == 0 {
            let sub = attempt <= 1 ? "读得很准" : "第 \(attempt) 次就背下来了"
            return Verdict(passed: true, title: "过关啦！", subtitle: sub)
        }
        if pendingErrors > 0 {
            return Verdict(passed: false, title: "还差 \(pendingErrors) 句", subtitle: "把这几句再读一遍就过关了")
        }
        return Verdict(passed: false, title: "再读一次会更好", subtitle: "准确度 \(accuracy)%，离 \(threshold)% 差一点")
    }

    /// 错句类型：按摘要前缀归类
    static func errorKind(summary: String) -> String {
        if summary.hasPrefix("漏读") { return "漏读" }
        if summary.hasPrefix("误读") { return "读错" }
        if summary.hasPrefix("多读") { return "多读" }
        return "读得不准"
    }

    /// 摘要里提到几处错误；没有具体条目时记 1 处
    static func errorCount(summary: String) -> Int {
        if let m = regexMatches("等(\\d+)处", in: summary).first, let n = Int(m) { return n }
        let n = summary.filter { $0 == "「" }.count
        return max(1, n)
    }

    /// 需要用荧光笔标出来的期望字词：漏读「x」取 x，误读「x → y」取 x
    static func expectedTokens(summary: String) -> [String] {
        regexMatches("「([^」]+)」", in: summary).compactMap { m in
            let head = m.components(separatedBy: "→").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return head.isEmpty ? nil : head
        }
    }

    /// 遮盖按钮循环：看原文 → 遮住原文 → 看首字 → 看原文
    static func maskActionLabel(maskMode: Int) -> String {
        switch ((maskMode % 3) + 3) % 3 {
        case 0: return "遮住原文"
        case 1: return "看首字"
        default: return "看原文"
        }
    }

    /// 填空线用的字符（下八分之一块，连起来是一条横线）
    static let blankChar = "▁"

    /// 遮盖状态下每个句子的显示：0 看原文；1 全遮（与原句大致等长的填空线，6–24 格）；2 首字提示（前两个字 + 填空线）。
    /// 与 Android 端 HomeAgenda.maskedSentence 逐字一致。
    static func maskedSentence(_ sentence: String, maskMode: Int) -> String {
        func pad(_ n: Int) -> String { String(repeating: blankChar, count: n) }
        let count = sentence.count
        switch ((maskMode % 3) + 3) % 3 {
        case 1: return pad(min(max(count, 6), 24))
        case 2: return sentence.prefix(2) + " " + pad(max(count - 2, 4))
        default: return sentence
        }
    }

    /// 篇目副标题里的语种名
    static func langLabel(lang: String) -> String {
        switch lang {
        case "EN": return "英文"
        case "MIXED": return "中英混合"
        default: return "中文"
        }
    }

    /// 是不是诗：不止一行，且每一行都不长（不超过 40 个字）。诗按行居中排，像课本；长句散文靠左。
    static func isVerse(_ text: String) -> Bool {
        let lines = text
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.count >= 2 && lines.allSatisfy { $0.count <= 40 }
    }

    /// 正则第 1 个捕获组；不用 String.Index 与 NSRange 互转，避免中文被截断
    private static func regexMatches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return [] }
        let nsText = text as NSString
        let results = regex.matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length))
        return results.compactMap { $0.numberOfRanges > 1 ? nsText.substring(with: $0.range(at: 1)) : nil }
    }
}
