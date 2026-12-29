import XCTest
@testable import ReadCraft

/**
 * 「我的篇目」的筛选：标签归类、标题搜索、标签计数、搜索 + 教材范围、有效标签、状态归类。
 * 六组用例与 Android 端的 ArticleFilterTest 一一对应（夹具和断言相同），最后是 iOS 端补充的边界用例。
 * 夹具只用到标题和标签，正文是为测试现写的占位文字，不包含任何教材课文。
 */
final class ArticleFilterTests: XCTestCase {

    /// 测试用的篇目（与 Android 测试的 article(...) 相同：正文是占位文字，时间戳都是 1）
    private func article(
        _ id: String,
        _ title: String,
        tag: String = "",
        status: String = "NEW",
        archived: Bool = false,
        lastPassedAt: Int64 = 0
    ) -> ArticleItem {
        ArticleItem(id: id, title: title, tag: tag, content: "正文", status: status, archived: archived, createdAt: 1, updatedAt: 1, lastPassedAt: lastPassedAt)
    }

    private func ids(_ articles: [ArticleItem]) -> [String] {
        articles.map { $0.id }
    }

    // MARK: 标签归类（与 Android 断言一致）

    func testTagOfBlankTagBecomesUntagged() {
        XCTAssertEqual(ArticleFilter.tagOf(article("a", "风", tag: "")), "未分类")
        XCTAssertEqual(ArticleFilter.tagOf(article("a", "风", tag: "   ")), "未分类")
        XCTAssertEqual(ArticleFilter.tagOf(article("a", "风", tag: " 语文·一年级上册 ")), "语文·一年级上册")
    }

    // MARK: 标题搜索（与 Android 断言一致）

    func testMatchesSearchTitleContainsIgnoringCaseAndSurroundingSpaces() {
        let jingye = article("a", "《静夜思》·李白", tag: "语文")
        let yonge = article("b", "《咏鹅》·骆宾王", tag: "语文")
        let sonnet = article("c", "Sonnet 18: Shall I compare thee to a summer's day?", tag: "英语")
        // 标题包含就算命中，忽略 query 首尾的空格
        XCTAssertTrue(ArticleFilter.matchesSearch(jingye, query: "  静夜 "))
        // 不分大小写
        XCTAssertTrue(ArticleFilter.matchesSearch(sonnet, query: "summer"))
        XCTAssertTrue(ArticleFilter.matchesSearch(sonnet, query: "SUMMER"))
        // 标题里没有的不命中
        XCTAssertFalse(ArticleFilter.matchesSearch(yonge, query: "静夜思》"))
        // 空 query（只有空格也算空）对任何篇目都返回 true
        XCTAssertTrue(ArticleFilter.matchesSearch(yonge, query: ""))
        XCTAssertTrue(ArticleFilter.matchesSearch(yonge, query: "   "))
        XCTAssertTrue(ArticleFilter.matchesSearch(jingye, query: ""))
        XCTAssertTrue(ArticleFilter.matchesSearch(sonnet, query: "   "))
    }

    // MARK: 标签计数（与 Android 断言一致）

    func testTagCountsWholeLibrarySortedByCountThenName() {
        let articles = [
            article("1", "篇目一", tag: "语文·一年级上册"), article("2", "篇目二", tag: "语文·一年级上册"), article("3", "篇目三", tag: "语文·一年级上册"),
            article("4", "篇目四", tag: "数学·三年级下册"), article("5", "篇目五", tag: "数学·三年级下册"),
            article("6", "篇目六", tag: "英语·基础"),
            article("7", "篇目七"), article("8", "篇目八", tag: " ")
        ]
        let counts = ArticleFilter.tagCounts(articles)
        // 先按 count 降序，再按 tag 字符串升序比较（<）：同为 2 篇时「数学·三年级下册」(数 U+6570)
        // 排在「未分类」(未 U+672A) 前面——与 Android 端 String 排序的结果相同
        XCTAssertEqual(counts, [
            ArticleFilter.TagCount(tag: "语文·一年级上册", count: 3),
            ArticleFilter.TagCount(tag: "数学·三年级下册", count: 2),
            ArticleFilter.TagCount(tag: "未分类", count: 2),
            ArticleFilter.TagCount(tag: "英语·基础", count: 1)
        ])
        XCTAssertEqual(counts.map { $0.tag }, ["语文·一年级上册", "数学·三年级下册", "未分类", "英语·基础"])
        XCTAssertEqual(counts.map { $0.count }, [3, 2, 2, 1])
    }

    // MARK: 搜索 + 教材范围（与 Android 断言一致）

    func testScopedSearchAndTagAreBothApplied() {
        let articles = [
            article("1", "《静夜思》·李白", tag: "语文·一年级上册"),
            article("2", "《咏鹅》·骆宾王", tag: "语文·一年级上册"),
            article("3", "Sonnet 18", tag: "英语·基础"),
            article("4", "静夜曲", tag: "英语·基础")
        ]
        // 只给搜索：标题含「静夜」的有《静夜思》和「静夜曲》两篇（标签不限）
        XCTAssertEqual(ids(ArticleFilter.scoped(articles, query: "静夜", tag: "")), ["1", "4"])
        // 只给教材：只按它筛
        XCTAssertEqual(ids(ArticleFilter.scoped(articles, query: "", tag: "语文·一年级上册")), ["1", "2"])
        // 同时给：并且（英语里含「静夜」的只有「静夜曲」）
        XCTAssertEqual(ids(ArticleFilter.scoped(articles, query: "静夜", tag: "英语·基础")), ["4"])
        // 都不限：全部篇目，顺序不变；只有空格的 query 算空
        XCTAssertEqual(ids(ArticleFilter.scoped(articles, query: " ", tag: "")), ["1", "2", "3", "4"])
    }

    // MARK: 有效标签（与 Android 断言一致）

    func testEffectiveTagFallsBackToAllWhenFewTagsOrTagGone() {
        // 文库里只有一种标签：即使选中的标签还在，也回到「全部教材」
        let counts = ArticleFilter.tagCounts([article("1", "秋天", tag: "语文·一年级上册")])
        XCTAssertEqual(ArticleFilter.effectiveTag(counts, selected: "语文·一年级上册"), "")
        let many = ArticleFilter.tagCounts([
            article("1", "秋天", tag: "语文·一年级上册"),
            article("2", "Sonnet", tag: "英语·基础")
        ])
        // 列表里有：原样返回
        XCTAssertEqual(ArticleFilter.effectiveTag(many, selected: "英语·基础"), "英语·基础")
        // 选中的标签不在列表里 → ""
        XCTAssertEqual(ArticleFilter.effectiveTag(many, selected: "数学·三年级下册"), "")
        // 本来就是「全部教材」
        XCTAssertEqual(ArticleFilter.effectiveTag(many, selected: ""), "")
    }

    // MARK: 状态归类（与 Android 断言一致）

    func testMatchesStatusFollowsTheFilterChips() {
        XCTAssertTrue(ArticleFilter.matchesStatus("practice", filterKey: "all"))
        XCTAssertTrue(ArticleFilter.matchesStatus("passed", filterKey: "all"))
        XCTAssertFalse(ArticleFilter.matchesStatus("archived", filterKey: "all"))
        XCTAssertTrue(ArticleFilter.matchesStatus("archived", filterKey: "archived"))
        XCTAssertTrue(ArticleFilter.matchesStatus("review", filterKey: "review"))
        XCTAssertFalse(ArticleFilter.matchesStatus("review", filterKey: "passed"))
    }

    // MARK: iOS 端补充的边界用例

    func testMatchesStatusCoversEveryChipAndUnknownKeys() {
        for key in ["all", "practice", "review", "passed", "archived", "unknown"] {
            for state in ["practice", "review", "passed", "archived"] {
                // 四个具体状态一一对应；「全部」和认不出的 key 都不含已归档的
                let expected = ["practice", "review", "passed", "archived"].contains(key) ? state == key : state != "archived"
                XCTAssertEqual(ArticleFilter.matchesStatus(state, filterKey: key), expected, "\(state) / \(key)")
            }
        }
    }

    func testTagCountsIgnoresInputOrderAndHandlesEmptyLibrary() {
        let articles = [
            article("1", "篇目一", tag: "语文·一年级上册"),
            article("2", "篇目二", tag: "英语·基础"),
            article("3", "篇目三", tag: "数学·三年级下册"),
            article("4", "篇目四", tag: "英语·基础")
        ]
        XCTAssertEqual(ArticleFilter.tagCounts(Array(articles.reversed())), ArticleFilter.tagCounts(articles))
        XCTAssertTrue(ArticleFilter.tagCounts([]).isEmpty)
        XCTAssertEqual(ArticleFilter.effectiveTag([], selected: "语文·一年级上册"), "")
    }

    func testScopedComparesTrimmedTagsAndTreatsUntaggedAsItsOwnTag() {
        let articles = [
            article("a", "《静夜思》·李白", tag: " 语文·一年级上册 "),
            article("b", "《咏鹅》·骆宾王", tag: "语文·一年级上册"),
            article("c", "《春晓》·孟浩然")
        ]
        // 标签首尾的空格不算：和「语文·一年级上册」是同一个标签
        XCTAssertEqual(ids(ArticleFilter.scoped(articles, query: "", tag: "语文·一年级上册")), ["a", "b"])
        // 「未分类」只收空标签的篇目
        XCTAssertEqual(ids(ArticleFilter.scoped(articles, query: "", tag: "未分类")), ["c"])
        XCTAssertEqual(ArticleFilter.tagCounts(articles).map { $0.tag }, ["语文·一年级上册", "未分类"])
        // 「未分类」是一个可以选中的标签
        XCTAssertEqual(ArticleFilter.effectiveTag(ArticleFilter.tagCounts(articles), selected: "未分类"), "未分类")
    }

    func testStatusCountsFollowTheSearchAndTagScope() {
        // 状态用真实的 HomeAgenda.summarize 算：1 练习中，2 已过关（今天刚过关、未到复习期），3 已归档
        let now: Int64 = 1_700_000_000_000
        let settings = AppSettings()
        let articles = [
            article("1", "《静夜思》·李白", tag: "语文·一年级上册"),
            article("2", "《静夜曲》·佚名", tag: "英语·基础", status: "PASSED", lastPassedAt: now),
            article("3", "《咏鹅》·骆宾王", tag: "语文·一年级上册", archived: true)
        ]
        XCTAssertEqual(articles.map { HomeAgenda.summarize(article: $0, settings: settings, nowMs: now).state }, ["practice", "passed", "archived"])

        /// 界面上每个状态标签的数字：范围内各状态的篇数（「全部」不含已归档）
        func counts(_ scoped: [ArticleItem]) -> [String: Int] {
            var out: [String: Int] = [:]
            for key in ["all", "practice", "review", "passed", "archived"] {
                let states = scoped.map { HomeAgenda.summarize(article: $0, settings: settings, nowMs: now).state }
                out[key] = states.filter { ArticleFilter.matchesStatus($0, filterKey: key) }.count
            }
            return out
        }

        // 整个文库：全部 2（不含已归档）、练习中 1、已过关 1、已归档 1
        XCTAssertEqual(counts(articles), ["all": 2, "practice": 1, "review": 0, "passed": 1, "archived": 1])
        // 搜索「静夜」的范围里没有已归档的：数字随之变成 练习中 1、已过关 1、已归档 0
        XCTAssertEqual(
            counts(ArticleFilter.scoped(articles, query: "静夜", tag: "")),
            ["all": 2, "practice": 1, "review": 0, "passed": 1, "archived": 0]
        )
        // 教材「语文·一年级上册」的范围：全部 1、已归档 1
        XCTAssertEqual(
            counts(ArticleFilter.scoped(articles, query: "", tag: "语文·一年级上册")),
            ["all": 1, "practice": 1, "review": 0, "passed": 0, "archived": 1]
        )
        // 搜索 + 教材是「并且」：只剩已过关的那一篇
        XCTAssertEqual(
            counts(ArticleFilter.scoped(articles, query: "静夜", tag: "英语·基础")),
            ["all": 1, "practice": 0, "review": 0, "passed": 1, "archived": 0]
        )
        // 搜索 + 教材没有交集：全是 0（纯函数层面；界面里「数学·三年级下册」不是文库里的标签，会被 effectiveTag 归成「全部教材」）
        XCTAssertEqual(
            counts(ArticleFilter.scoped(articles, query: "静夜", tag: "数学·三年级下册")),
            ["all": 0, "practice": 0, "review": 0, "passed": 0, "archived": 0]
        )
    }
}
