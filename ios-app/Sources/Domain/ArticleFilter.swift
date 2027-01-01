import Foundation

/// 「我的篇目」列表的排序方式（筛选弹窗里「排序」一行的三个选项）。
/// 原值和 Android 端的 ArticleSort 相同：会写进 UserDefaults 里的 JSON（HomeListState）
enum ArticleSort: String, CaseIterable, Codable {
    /// 添加时间新的在前
    case `default` = "DEFAULT"
    /// 最近练过的在前，没练过的在最后
    case recentPracticed = "RECENT_PRACTICED"
    /// 标题升序
    case title = "TITLE"

    /// 界面上显示的名字
    var label: String {
        switch self {
        case .default: return "默认"
        case .recentPracticed: return "最近练过"
        case .title: return "标题"
        }
    }
}

/// 「我的篇目」的筛选条件（不含状态：状态是列表上方那排标签，和弹窗里的「状态」同步）。
/// 每一项都是默认值 = 不限；apply 时各项之间是「并且」。
/// 这里只放数据，规则都在 ArticleFilter 里。
/// 可以编解码：条件会连同滚动位置一起存在 UserDefaults 里（HomeListState，v1.12）
struct ArticleFilterOptions: Equatable, Codable {
    /// 搜索：标题包含就算命中；空 = 不限
    var query: String = ""
    /// 教材（tagOf 的结果）；空 = 全部教材
    var tags: Set<String> = []
    /// 语言："" | "ZH" | "EN" | "MIXED"；"" = 不限
    var lang: String = ""
    /// 来源（sourceType 的原值，空串表示「其它」）；空 = 全部来源
    var sources: Set<String> = []
    /// 只看还有没读准的句子的篇目
    var onlyWithErrors: Bool = false
    /// 只看练过的（有朗读记录）
    var onlyPracticed: Bool = false
    var sort: ArticleSort = .default
    /// 倒序（v1.12）：把当前排序的结果整个倒过来
    var reverse: Bool = false

    enum CodingKeys: String, CodingKey {
        case query, tags, lang, sources, onlyWithErrors, onlyPracticed, sort, reverse
    }

    init(
        query: String = "",
        tags: Set<String> = [],
        lang: String = "",
        sources: Set<String> = [],
        onlyWithErrors: Bool = false,
        onlyPracticed: Bool = false,
        sort: ArticleSort = .default,
        reverse: Bool = false
    ) {
        self.query = query
        self.tags = tags
        self.lang = lang
        self.sources = sources
        self.onlyWithErrors = onlyWithErrors
        self.onlyPracticed = onlyPracticed
        self.sort = sort
        self.reverse = reverse
    }

    /// 从存下来的 JSON 读：缺的字段（v1.11 存的没有 reverse）、认不出的排序方式都按默认值补上，其余条件照留
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        query = try c.decodeIfPresent(String.self, forKey: .query) ?? ""
        tags = try c.decodeIfPresent(Set<String>.self, forKey: .tags) ?? []
        lang = try c.decodeIfPresent(String.self, forKey: .lang) ?? ""
        sources = try c.decodeIfPresent(Set<String>.self, forKey: .sources) ?? []
        onlyWithErrors = try c.decodeIfPresent(Bool.self, forKey: .onlyWithErrors) ?? false
        onlyPracticed = try c.decodeIfPresent(Bool.self, forKey: .onlyPracticed) ?? false
        let sortRaw = try c.decodeIfPresent(String.self, forKey: .sort)
        sort = sortRaw.flatMap { ArticleSort(rawValue: $0) } ?? .default
        reverse = try c.decodeIfPresent(Bool.self, forKey: .reverse) ?? false
    }
}

/// 「我的篇目」的筛选（v1.11）：筛选弹窗里的搜索、教材、语言、来源、只看、排序，以及状态筛选的归类。
/// 规则见 docs/design/v1.8-interactions.md 第 4 节（4.4），三端实现必须算出相同结果；
/// 这里的每个函数都对应 Android 端 domain/ArticleFilter.kt 里的同名函数，测试断言也相同。
enum ArticleFilter {
    /// 没填标签的篇目归在这一类
    static let untagged = "未分类"

    /// 拍照 / 图片识别录入的篇目，存档里的来源写的是这个
    static let sourceCameraRaw = "DeepSeek OCR"
    static let sourceCameraLabel = "拍照识别"
    static let sourceOtherLabel = "其它"

    /// 文库里的一个标签和它的篇数
    struct TagCount: Equatable {
        let tag: String
        let count: Int
    }

    /// 一种可选的值（来源 / 语言）：value 是存档里的原值，label 是给家长看的
    struct OptionCount: Equatable {
        let value: String
        let label: String
        let count: Int
    }

    // MARK: 名字

    /// 篇目的标签：去掉首尾空格；空标签归为「未分类」
    static func tagOf(_ article: ArticleItem) -> String {
        let tag = article.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        return tag.isEmpty ? untagged : tag
    }

    /// 来源给家长看的说法：拍照识别（DeepSeek OCR）/ 其它（空）/ 其余原样
    static func sourceLabel(_ sourceType: String) -> String {
        if sourceType.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return sourceOtherLabel }
        if sourceType == sourceCameraRaw { return sourceCameraLabel }
        return sourceType
    }

    /// 语言给家长看的说法：中文 / 英文 / 中英混合；认不出的按中文（与 HomeAgenda.langLabel 相同）
    static func langLabel(_ lang: String) -> String {
        switch lang {
        case "EN": return "英文"
        case "MIXED": return "中英混合"
        default: return "中文"
        }
    }

    // MARK: 条件

    /// 搜索是否命中：标题包含输入的文字（不分大小写，忽略 query 的首尾空格）；空 = 不限
    static func matchesSearch(_ article: ArticleItem, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty || article.title.range(of: q, options: .caseInsensitive) != nil
    }

    /// 最近一次朗读是什么时候：朗读记录里最晚的 createdAt；没练过为 0
    static func lastPracticedAt(_ article: ArticleItem) -> Int64 {
        article.sessions.map(\.createdAt).max() ?? 0
    }

    // MARK: 计数（整个文库的数量，不受条件和状态筛选影响）

    /// 文库里的标签和篇数：篇数多的在前，篇数相同按名称排
    /// （先 count 降序，再按 tag 字符串升序比较，与 Android 的 String 排序结果一致）
    static func tagCounts(_ articles: [ArticleItem]) -> [TagCount] {
        var counts: [String: Int] = [:]
        for article in articles {
            counts[tagOf(article), default: 0] += 1
        }
        return counts
            .map { TagCount(tag: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.tag < rhs.tag
            }
    }

    /// 文库里出现过的来源和篇数（按 sourceType 原值）：先 count 降序，再按 value 升序
    static func sourceCounts(_ articles: [ArticleItem]) -> [OptionCount] {
        countBy(articles, valueOf: { $0.sourceType }, labelOf: sourceLabel)
    }

    /// 文库里出现过的语言和篇数（按 lang 原值）：先 count 降序，再按 value 升序
    static func langCounts(_ articles: [ArticleItem]) -> [OptionCount] {
        countBy(articles, valueOf: { $0.lang }, labelOf: langLabel)
    }

    /// 把篇目按 valueOf 归类计数，排成 OptionCount：先 count 降序，再按 value 字符串升序
    private static func countBy(
        _ articles: [ArticleItem],
        valueOf: (ArticleItem) -> String,
        labelOf: (String) -> String
    ) -> [OptionCount] {
        var counts: [String: Int] = [:]
        for article in articles {
            counts[valueOf(article), default: 0] += 1
        }
        return counts
            .map { OptionCount(value: $0.key, label: labelOf($0.key), count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.value < rhs.value
            }
    }

    // MARK: 应用

    /// 选中的教材 / 来源 / 语言在文库里已经不存在时当作没选，免得选了却一篇都看不到：
    /// 把不在文库里的选项丢掉，其余原样
    static func sanitized(
        _ options: ArticleFilterOptions,
        tagCounts: [TagCount],
        sourceCounts: [OptionCount],
        langCounts: [OptionCount]
    ) -> ArticleFilterOptions {
        var out = options
        out.tags = options.tags.intersection(Set(tagCounts.map { $0.tag }))
        out.sources = options.sources.intersection(Set(sourceCounts.map { $0.value }))
        if !langCounts.contains(where: { $0.value == options.lang }) { out.lang = "" }
        return out
    }

    /// 同时满足所有条件（搜索 ∧ 教材 ∧ 语言 ∧ 来源 ∧ 两个开关）的篇目，再按 options.sort 排序；
    /// 开了倒序（options.reverse）就把排好的结果整个倒过来。
    /// 不受状态筛选影响（状态在界面上另行过滤）。排序是稳定的：都比不出先后时保持原来的顺序。
    ///   DEFAULT          添加时间新的在前（createdAt 降序）
    ///   RECENT_PRACTICED  lastPracticedAt 降序（没练过的在最后），相同再按 createdAt 降序
    ///   TITLE             标题升序，相同再按 createdAt 降序
    static func apply(_ articles: [ArticleItem], _ options: ArticleFilterOptions) -> [ArticleItem] {
        let sorted = articles.enumerated()
            .filter { matches($0.element, options) }
            .sorted { lhs, rhs in isOrderedBefore(lhs, rhs, sort: options.sort) }
            .map { $0.element }
        return options.reverse ? Array(sorted.reversed()) : sorted
    }

    /// 某一篇是否满足所有条件（并且）
    private static func matches(_ article: ArticleItem, _ options: ArticleFilterOptions) -> Bool {
        guard matchesSearch(article, query: options.query) else { return false }
        if !options.tags.isEmpty && !options.tags.contains(tagOf(article)) { return false }
        if !options.lang.isEmpty && article.lang != options.lang { return false }
        if !options.sources.isEmpty && !options.sources.contains(article.sourceType) { return false }
        if options.onlyWithErrors && !article.pendingErrors.contains(where: { !$0.resolved }) { return false }
        if options.onlyPracticed && article.sessions.isEmpty { return false }
        return true
    }

    /// 排序比较：lhs 是否排在 rhs 前面。排序键相同时按 createdAt 降序，再按原来的下标（稳定）
    private static func isOrderedBefore(
        _ lhs: (offset: Int, element: ArticleItem),
        _ rhs: (offset: Int, element: ArticleItem),
        sort: ArticleSort
    ) -> Bool {
        switch sort {
        case .default:
            break
        case .recentPracticed:
            let l = lastPracticedAt(lhs.element)
            let r = lastPracticedAt(rhs.element)
            if l != r { return l > r }
        case .title:
            if lhs.element.title != rhs.element.title { return lhs.element.title < rhs.element.title }
        }
        if lhs.element.createdAt != rhs.element.createdAt { return lhs.element.createdAt > rhs.element.createdAt }
        return lhs.offset < rhs.offset
    }

    /// 生效条件的个数（筛选图标上的小圆标，不含状态）：搜索非空、教材、语言、来源、两个开关、排序不是默认、倒序，各算 1
    static func activeCount(_ options: ArticleFilterOptions) -> Int {
        var n = 0
        if !options.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { n += 1 }
        if !options.tags.isEmpty { n += 1 }
        if !options.lang.isEmpty { n += 1 }
        if !options.sources.isEmpty { n += 1 }
        if options.onlyWithErrors { n += 1 }
        if options.onlyPracticed { n += 1 }
        if options.sort != .default { n += 1 }
        if options.reverse { n += 1 }
        return n
    }

    // MARK: 摘要

    /// 筛选摘要的文字：各项用「 · 」连起来；没有条件时是空串。
    /// - 搜索 →「关键词」；教材 → 标签名；语言 → 语言名；来源 → 来源名；开关 →「还有错句」「练过的」；
    ///   排序 →「按最近练过」「按标题」（默认排序不写）；倒序 →「倒序」，跟在排序后面（「按标题 · 倒序」）。
    /// - 教材 / 来源最多列 3 个，再多写成「A、B、C 等 5 个」。名字按 tagOrder / sourceOrder（原值）的顺序列，
    ///   不在这两个顺序里的（文库里已经没有的）不写进摘要。
    static func describe(_ options: ArticleFilterOptions, tagOrder: [String], sourceOrder: [String]) -> String {
        var parts: [String] = []
        let query = options.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty { parts.append("「\(query)」") }

        let tagNames = tagOrder.filter { options.tags.contains($0) }
        if !tagNames.isEmpty { parts.append(joinNames(tagNames)) }

        if !options.lang.isEmpty { parts.append(langLabel(options.lang)) }

        let sourceNames = sourceOrder.filter { options.sources.contains($0) }.map(sourceLabel)
        if !sourceNames.isEmpty { parts.append(joinNames(sourceNames)) }

        if options.onlyWithErrors { parts.append("还有错句") }
        if options.onlyPracticed { parts.append("练过的") }
        if options.sort != .default { parts.append("按\(options.sort.label)") }
        if options.reverse { parts.append("倒序") }
        return parts.joined(separator: " · ")
    }

    /// 最多列 3 个名字，再多写成「A、B、C 等 N 个」
    private static func joinNames(_ names: [String]) -> String {
        if names.count > 3 { return names.prefix(3).joined(separator: "、") + " 等 \(names.count) 个" }
        return names.joined(separator: "、")
    }

    // MARK: 状态

    /// 某一篇的状态（HomeAgenda.summarize 的 state）是否属于这个筛选标签：「全部」不含已归档的，其余一一对应
    static func matchesStatus(_ state: String, filterKey: String) -> Bool {
        switch filterKey {
        case "archived": return state == "archived"
        case "practice": return state == "practice"
        case "review": return state == "review"
        case "passed": return state == "passed"
        default: return state != "archived"
        }
    }
}
