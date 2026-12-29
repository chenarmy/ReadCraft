import Foundation

/// 「今日 → 我的篇目」的筛选：搜索标题、按教材标签筛，以及状态筛选的归类。
/// 规则见 docs/design/v1.8-interactions.md 第 4 节，三端实现必须算出相同结果；
/// 这里的每个函数都对应 Android 端 domain/ArticleFilter.kt 里的同名函数，测试断言也相同。
enum ArticleFilter {
    /// 没填标签的篇目归在这一类
    static let untagged = "未分类"

    /// 文库里的一个标签和它的篇数
    struct TagCount: Equatable {
        let tag: String
        let count: Int
    }

    /// 篇目的标签：去掉首尾空格；空标签归为「未分类」
    static func tagOf(_ article: ArticleItem) -> String {
        let tag = article.tag.trimmingCharacters(in: .whitespacesAndNewlines)
        return tag.isEmpty ? untagged : tag
    }

    /// 搜索是否命中：标题包含输入的文字（不分大小写，忽略 query 的首尾空格）；空 = 不限
    static func matchesSearch(_ article: ArticleItem, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty || article.title.range(of: q, options: .caseInsensitive) != nil
    }

    /// 当前搜索 + 教材范围内的篇目：两个条件是「并且」，不受状态筛选影响
    static func scoped(_ articles: [ArticleItem], query: String, tag: String) -> [ArticleItem] {
        articles.filter { matchesSearch($0, query: query) && (tag.isEmpty || tagOf($0) == tag) }
    }

    /// 文库里的标签和篇数：整个文库的数量，不受搜索和状态筛选影响；篇数多的在前，篇数相同按名称排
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

    /// 有效标签：文库里的标签不足 2 种、或选中的标签已经不在了 → ""（全部教材）。
    /// 标签永远不会是空串（空的归「未分类」），所以 selected 为 "" 时自然找不到
    static func effectiveTag(_ tagCounts: [TagCount], selected: String) -> String {
        guard tagCounts.count >= 2, tagCounts.contains(where: { $0.tag == selected }) else { return "" }
        return selected
    }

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
