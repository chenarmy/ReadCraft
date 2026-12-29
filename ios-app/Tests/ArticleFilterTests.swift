import XCTest
@testable import ReadCraft

/**
 * 「我的篇目」筛选弹窗的规则：docs/design/v1.8-interactions.md 第 4 节（4.4）。
 * 夹具和断言与 Android 端的 ArticleFilterTest 一一相同（uni-app x 端也是），最后是 iOS 端补充的边界用例。
 * 夹具里的正文是为测试现写的占位文字，不包含任何教材课文。
 */
final class ArticleFilterTests: XCTestCase {

    // MARK: 夹具（与 Android 相同）

    private func session(_ createdAt: Int64) -> ReadingSession {
        ReadingSession(
            id: "s\(createdAt)", articleId: "a", createdAt: createdAt, createdAtLabel: "", mode: "看原文朗读",
            recognizedText: "床前明月光", accuracy: 95, errorCount: 0
        )
    }

    private func pending(resolved: Bool) -> PendingReadingError {
        PendingReadingError(sentenceIndex: 0, text: "床前明月光", summary: "漏读", resolved: resolved)
    }

    private func a1() -> ArticleItem {
        ArticleItem(id: "a1", title: "《静夜思》·李白", lang: "ZH", tag: "语文·一年级上册", sourceType: "背诵库", content: "床前明月光", createdAt: 101, updatedAt: 101)
    }

    private func a2() -> ArticleItem {
        ArticleItem(
            id: "a2", title: "《咏鹅》·骆宾王", lang: "ZH", tag: "语文·一年级上册", sourceType: "PDF 识别", content: "鹅鹅鹅",
            createdAt: 102, updatedAt: 102, sessions: [session(500)], pendingErrors: [pending(resolved: false)]
        )
    }

    private func a3() -> ArticleItem {
        ArticleItem(
            id: "a3", title: "Sonnet 18", lang: "EN", tag: "英语·基础", sourceType: "DeepSeek OCR", content: "Shall I compare thee",
            createdAt: 103, updatedAt: 103, sessions: [session(900)]
        )
    }

    private func a4() -> ArticleItem {
        ArticleItem(
            id: "a4", title: "江南", lang: "ZH", tag: "", sourceType: "", content: "江南可采莲",
            createdAt: 104, updatedAt: 104, pendingErrors: [pending(resolved: true)]
        )
    }

    private func fixture() -> [ArticleItem] {
        [a1(), a2(), a3(), a4()]
    }

    private func ids(_ articles: [ArticleItem]) -> [String] {
        articles.map { $0.id }
    }

    /// 只换标签的篇目（tagOf 用）
    private func tagged(_ tag: String) -> ArticleItem {
        ArticleItem(id: "t", title: "秋天", tag: tag, content: "秋风起", createdAt: 1, updatedAt: 1)
    }

    // MARK: 1. 名字（与 Android 断言一致）

    func testLabelsTagSourceAndLang() {
        XCTAssertEqual(ArticleFilter.tagOf(a4()), "未分类")
        XCTAssertEqual(ArticleFilter.tagOf(tagged("   ")), "未分类")
        XCTAssertEqual(ArticleFilter.tagOf(tagged(" 语文·一年级上册 ")), "语文·一年级上册")

        XCTAssertEqual(ArticleFilter.sourceLabel("DeepSeek OCR"), "拍照识别")
        XCTAssertEqual(ArticleFilter.sourceLabel(""), "其它")
        XCTAssertEqual(ArticleFilter.sourceLabel("PDF 识别"), "PDF 识别")

        XCTAssertEqual(ArticleFilter.langLabel("ZH"), "中文")
        XCTAssertEqual(ArticleFilter.langLabel("EN"), "英文")
        XCTAssertEqual(ArticleFilter.langLabel("MIXED"), "中英混合")
        XCTAssertEqual(ArticleFilter.langLabel("XX"), "中文")
    }

    // MARK: 2. 标题搜索（与 Android 断言一致）

    func testMatchesSearchTitleContainsIgnoringCaseAndSurroundingSpaces() {
        XCTAssertTrue(ArticleFilter.matchesSearch(a1(), query: "  静夜 "))
        XCTAssertTrue(ArticleFilter.matchesSearch(a3(), query: "sonnet"))
        XCTAssertTrue(ArticleFilter.matchesSearch(a3(), query: "SONNET"))
        XCTAssertFalse(ArticleFilter.matchesSearch(a1(), query: "咏鹅"))
        XCTAssertTrue(ArticleFilter.matchesSearch(a1(), query: ""))
    }

    // MARK: 3. 计数（与 Android 断言一致）

    func testCountsSortedByCountDescThenValueAsc() {
        XCTAssertEqual(
            ArticleFilter.tagCounts(fixture()),
            [
                ArticleFilter.TagCount(tag: "语文·一年级上册", count: 2),
                ArticleFilter.TagCount(tag: "未分类", count: 1),
                ArticleFilter.TagCount(tag: "英语·基础", count: 1)
            ]
        )
        // 篇数相同时按 value 升序："" < "DeepSeek OCR" < "PDF 识别" < "背诵库"
        XCTAssertEqual(
            ArticleFilter.sourceCounts(fixture()),
            [
                ArticleFilter.OptionCount(value: "", label: "其它", count: 1),
                ArticleFilter.OptionCount(value: "DeepSeek OCR", label: "拍照识别", count: 1),
                ArticleFilter.OptionCount(value: "PDF 识别", label: "PDF 识别", count: 1),
                ArticleFilter.OptionCount(value: "背诵库", label: "背诵库", count: 1)
            ]
        )
        XCTAssertEqual(
            ArticleFilter.langCounts(fixture()),
            [
                ArticleFilter.OptionCount(value: "ZH", label: "中文", count: 3),
                ArticleFilter.OptionCount(value: "EN", label: "英文", count: 1)
            ]
        )
    }

    // MARK: 4. 最近练过的时间（与 Android 断言一致）

    func testLastPracticedAtLatestSessionOrZero() {
        XCTAssertEqual(ArticleFilter.lastPracticedAt(a2()), 500)
        XCTAssertEqual(ArticleFilter.lastPracticedAt(a1()), 0)
    }

    // MARK: 5. apply：排序（与 Android 断言一致）

    func testApplySortOrders() {
        XCTAssertEqual(ids(ArticleFilter.apply(fixture(), ArticleFilterOptions())), ["a4", "a3", "a2", "a1"])
        XCTAssertEqual(ids(ArticleFilter.apply(fixture(), ArticleFilterOptions(sort: .title))), ["a3", "a2", "a1", "a4"])
        XCTAssertEqual(ids(ArticleFilter.apply(fixture(), ArticleFilterOptions(sort: .recentPracticed))), ["a3", "a2", "a4", "a1"])
    }

    // MARK: 6. apply：各条件是「并且」（与 Android 断言一致）

    func testApplyConditionsAreCombinedWithAnd() {
        let all = fixture()
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(tags: ["语文·一年级上册"]))), ["a2", "a1"])
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(lang: "EN"))), ["a3"])
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(sources: ["DeepSeek OCR"]))), ["a3"])
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(sources: [""]))), ["a4"])
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(onlyWithErrors: true))), ["a2"])
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(onlyPracticed: true))), ["a3", "a2"])
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(tags: ["语文·一年级上册"], onlyPracticed: true))), ["a2"])
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(query: "静夜"))), ["a1"])
    }

    // MARK: 7. activeCount（与 Android 断言一致）

    func testActiveCountEachKindOfConditionCountsOnce() {
        XCTAssertEqual(ArticleFilter.activeCount(ArticleFilterOptions()), 0)
        XCTAssertEqual(ArticleFilter.activeCount(ArticleFilterOptions(query: "x")), 1)
        XCTAssertEqual(ArticleFilter.activeCount(ArticleFilterOptions(tags: ["A", "B"])), 1)
        XCTAssertEqual(ArticleFilter.activeCount(ArticleFilterOptions(lang: "EN")), 1)
        XCTAssertEqual(ArticleFilter.activeCount(ArticleFilterOptions(sources: ["背诵库"])), 1)
        XCTAssertEqual(ArticleFilter.activeCount(ArticleFilterOptions(onlyWithErrors: true)), 1)
        XCTAssertEqual(ArticleFilter.activeCount(ArticleFilterOptions(onlyPracticed: true)), 1)
        XCTAssertEqual(ArticleFilter.activeCount(ArticleFilterOptions(sort: .title)), 1)
        XCTAssertEqual(
            ArticleFilter.activeCount(ArticleFilterOptions(
                query: "x", tags: ["A"], lang: "EN", sources: ["背诵库"],
                onlyWithErrors: true, onlyPracticed: true, sort: .title
            )),
            7
        )
    }

    // MARK: 8. describe：筛选摘要（与 Android 断言一致）

    func testDescribeSummaryTextOfActiveConditions() {
        let tagOrder = ArticleFilter.tagCounts(fixture()).map { $0.tag }
        let sourceOrder = ArticleFilter.sourceCounts(fixture()).map { $0.value }

        XCTAssertEqual(ArticleFilter.describe(ArticleFilterOptions(), tagOrder: tagOrder, sourceOrder: sourceOrder), "")
        XCTAssertEqual(ArticleFilter.describe(ArticleFilterOptions(query: " 风 "), tagOrder: tagOrder, sourceOrder: sourceOrder), "「风」")
        XCTAssertEqual(
            ArticleFilter.describe(ArticleFilterOptions(tags: ["未分类", "语文·一年级上册"]), tagOrder: tagOrder, sourceOrder: sourceOrder),
            "语文·一年级上册、未分类"
        )
        let five = ["A", "B", "C", "D", "E"]
        XCTAssertEqual(ArticleFilter.describe(ArticleFilterOptions(tags: Set(five)), tagOrder: five, sourceOrder: sourceOrder), "A、B、C 等 5 个")
        XCTAssertEqual(ArticleFilter.describe(ArticleFilterOptions(tags: ["A", "B", "C"]), tagOrder: five, sourceOrder: sourceOrder), "A、B、C")
        XCTAssertEqual(ArticleFilter.describe(ArticleFilterOptions(lang: "EN"), tagOrder: tagOrder, sourceOrder: sourceOrder), "英文")
        XCTAssertEqual(
            ArticleFilter.describe(ArticleFilterOptions(sources: ["DeepSeek OCR", "背诵库"]), tagOrder: tagOrder, sourceOrder: sourceOrder),
            "拍照识别、背诵库"
        )
        XCTAssertEqual(ArticleFilter.describe(ArticleFilterOptions(onlyWithErrors: true), tagOrder: tagOrder, sourceOrder: sourceOrder), "还有错句")
        XCTAssertEqual(ArticleFilter.describe(ArticleFilterOptions(onlyPracticed: true), tagOrder: tagOrder, sourceOrder: sourceOrder), "练过的")
        XCTAssertEqual(
            ArticleFilter.describe(ArticleFilterOptions(sort: .recentPracticed), tagOrder: tagOrder, sourceOrder: sourceOrder),
            "按最近练过"
        )
        XCTAssertEqual(ArticleFilter.describe(ArticleFilterOptions(sort: .title), tagOrder: tagOrder, sourceOrder: sourceOrder), "按标题")
        XCTAssertEqual(
            ArticleFilter.describe(
                ArticleFilterOptions(query: "风", tags: ["语文·一年级上册"], onlyWithErrors: true, sort: .title),
                tagOrder: tagOrder, sourceOrder: sourceOrder
            ),
            "「风」 · 语文·一年级上册 · 还有错句 · 按标题"
        )
        // 已经不在文库里的教材不写进摘要
        XCTAssertEqual(
            ArticleFilter.describe(ArticleFilterOptions(tags: ["语文·一年级上册", "不见了"]), tagOrder: tagOrder, sourceOrder: sourceOrder),
            "语文·一年级上册"
        )
        // 来源同理：不在 sourceOrder 里的不写；超过 3 个也写成「等 N 个」
        let manySources = ["s1", "s2", "s3", "s4"]
        XCTAssertEqual(
            ArticleFilter.describe(ArticleFilterOptions(sources: Set(manySources)), tagOrder: tagOrder, sourceOrder: manySources),
            "s1、s2、s3 等 4 个"
        )
        XCTAssertEqual(
            ArticleFilter.describe(ArticleFilterOptions(sources: ["没了"]), tagOrder: tagOrder, sourceOrder: sourceOrder),
            ""
        )
    }

    // MARK: 9. sanitized：选中的值不在文库里了当作没选（与 Android 断言一致）

    func testSanitizedDropsOptionsThatNoLongerExist() {
        let tags = ArticleFilter.tagCounts(fixture())
        let sources = ArticleFilter.sourceCounts(fixture())
        let langs = ArticleFilter.langCounts(fixture())
        let cleaned = ArticleFilter.sanitized(
            ArticleFilterOptions(tags: ["语文·一年级上册", "不见了"], sources: ["背诵库", "没了"], lang: "MIXED"),
            tagCounts: tags, sourceCounts: sources, langCounts: langs
        )
        XCTAssertEqual(cleaned.tags, ["语文·一年级上册"])
        XCTAssertEqual(cleaned.sources, ["背诵库"])
        XCTAssertEqual(cleaned.lang, "")
    }

    // MARK: 10. 状态归类（与 Android 断言一致）

    func testMatchesStatusFollowsTheFilterChips() {
        XCTAssertTrue(ArticleFilter.matchesStatus("practice", filterKey: "all"))
        XCTAssertTrue(ArticleFilter.matchesStatus("practice", filterKey: "practice"))
        XCTAssertFalse(ArticleFilter.matchesStatus("archived", filterKey: "all"))
        XCTAssertTrue(ArticleFilter.matchesStatus("archived", filterKey: "archived"))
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

    func testMatchesSearchWhitespaceOnlyQueryMatchesEverything() {
        XCTAssertTrue(ArticleFilter.matchesSearch(a2(), query: "   "))
        XCTAssertTrue(ArticleFilter.matchesSearch(a3(), query: " \n"))
        // 大小写不分是对 query 和标题两边都成立
        XCTAssertTrue(ArticleFilter.matchesSearch(a1(), query: "静夜"))
        XCTAssertFalse(ArticleFilter.matchesSearch(a4(), query: "静夜"))
    }

    func testCountsIgnoreInputOrderAndHandleEmptyLibrary() {
        XCTAssertEqual(ArticleFilter.tagCounts(Array(fixture().reversed())), ArticleFilter.tagCounts(fixture()))
        XCTAssertEqual(ArticleFilter.sourceCounts(Array(fixture().reversed())), ArticleFilter.sourceCounts(fixture()))
        XCTAssertEqual(ArticleFilter.langCounts(Array(fixture().reversed())), ArticleFilter.langCounts(fixture()))
        XCTAssertTrue(ArticleFilter.tagCounts([]).isEmpty)
        XCTAssertTrue(ArticleFilter.sourceCounts([]).isEmpty)
        XCTAssertTrue(ArticleFilter.langCounts([]).isEmpty)
        XCTAssertEqual(ArticleFilter.apply([], ArticleFilterOptions()), [])
    }

    func testTagCountsComparesTrimmedTagsAndSortsEqualCountsByName() {
        let articles = [
            ArticleItem(id: "1", title: "篇目一", tag: "语文·一年级上册", content: "", createdAt: 1, updatedAt: 1),
            ArticleItem(id: "2", title: "篇目二", tag: "语文·一年级上册", content: "", createdAt: 2, updatedAt: 2),
            ArticleItem(id: "3", title: "篇目三", tag: "数学·三年级下册", content: "", createdAt: 3, updatedAt: 3),
            ArticleItem(id: "4", title: "篇目四", tag: "数学·三年级下册", content: "", createdAt: 4, updatedAt: 4),
            ArticleItem(id: "5", title: "篇目五", tag: "英语·基础", content: "", createdAt: 5, updatedAt: 5),
            ArticleItem(id: "6", title: "篇目六", tag: " ", content: "", createdAt: 6, updatedAt: 6),
            ArticleItem(id: "7", title: "篇目七", tag: " 语文·一年级上册 ", content: "", createdAt: 7, updatedAt: 7)
        ]
        let counts = ArticleFilter.tagCounts(articles)
        // 先按 count 降序，再按 tag 字符串升序比较（<）：同为 2 篇时「数学·三年级下册」(数 U+6570)
        // 排在「未分类」(未 U+672A) 前面——与 Android 端 String 排序的结果相同
        XCTAssertEqual(counts.map { $0.tag }, ["语文·一年级上册", "数学·三年级下册", "未分类", "英语·基础"])
        XCTAssertEqual(counts.map { $0.count }, [3, 2, 1, 1])
        // 标签首尾的空格不算：按 trim 后的标签筛，带空格的也能选中
        XCTAssertEqual(ids(ArticleFilter.apply(articles, ArticleFilterOptions(tags: ["语文·一年级上册"]))), ["7", "2", "1"])
        XCTAssertEqual(ids(ArticleFilter.apply(articles, ArticleFilterOptions(tags: ["未分类"]))), ["6"])
    }

    func testApplyCombinesSearchWithOtherConditions() {
        let all = fixture()
        // 搜索 + 教材是「并且」
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(query: "静夜", tags: ["英语·基础"]))), [])
        // 教材多选是「或」
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(tags: ["未分类", "英语·基础"]))), ["a4", "a3"])
        // 来源多选是「或」；已解决的错句不算「还有没读准的句子」
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(sources: ["PDF 识别", "DeepSeek OCR"]))), ["a3", "a2"])
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(onlyWithErrors: true, lang: "EN"))), [])
        // 「练过的」看的是有没有朗读记录
        XCTAssertEqual(ids(ArticleFilter.apply(all, ArticleFilterOptions(onlyPracticed: true, sources: [""]))), [])
    }

    func testApplyIsStableAndUsesCreatedAtAsTieBreaker() {
        func item(_ id: String, _ title: String, createdAt: Int64, practiced: Int64? = nil) -> ArticleItem {
            ArticleItem(
                id: id, title: title, content: "", createdAt: createdAt, updatedAt: createdAt,
                sessions: practiced.map { [session($0)] } ?? []
            )
        }
        // 添加时间相同：保持输入顺序（稳定排序）
        let sameTime = [item("x", "甲", createdAt: 10), item("y", "乙", createdAt: 10), item("z", "丙", createdAt: 10)]
        XCTAssertEqual(ids(ArticleFilter.apply(sameTime, ArticleFilterOptions())), ["x", "y", "z"])
        XCTAssertEqual(ids(ArticleFilter.apply(Array(sameTime.reversed()), ArticleFilterOptions())), ["z", "y", "x"])
        // 标题相同：再按 createdAt 降序
        let sameTitle = [item("old", "江南", createdAt: 1), item("new", "江南", createdAt: 9)]
        XCTAssertEqual(ids(ArticleFilter.apply(sameTitle, ArticleFilterOptions(sort: .title))), ["new", "old"])
        // 最近练过的时间相同：再按 createdAt 降序；没练过的都在最后，也按 createdAt 降序
        let samePractice = [
            item("p1", "甲", createdAt: 1, practiced: 100), item("p2", "乙", createdAt: 2, practiced: 100),
            item("n1", "丙", createdAt: 3), item("n2", "丁", createdAt: 4)
        ]
        XCTAssertEqual(ids(ArticleFilter.apply(samePractice, ArticleFilterOptions(sort: .recentPracticed))), ["p2", "p1", "n2", "n1"])
        // 取朗读记录里最晚的一次
        let twice = ArticleItem(id: "twice", title: "戊", content: "", createdAt: 1, updatedAt: 1, sessions: [session(300), session(800), session(500)])
        XCTAssertEqual(ArticleFilter.lastPracticedAt(twice), 800)
    }

    func testSanitizedKeepsValidOptionsAndIgnoresEmptySelections() {
        let tags = ArticleFilter.tagCounts(fixture())
        let sources = ArticleFilter.sourceCounts(fixture())
        let langs = ArticleFilter.langCounts(fixture())
        // 都还在文库里：原样
        let options = ArticleFilterOptions(query: " 风 ", tags: ["语文·一年级上册"], lang: "ZH", sources: [""], onlyPracticed: true, sort: .title)
        XCTAssertEqual(ArticleFilter.sanitized(options, tagCounts: tags, sourceCounts: sources, langCounts: langs), options)
        // 空文库：选过的全部丢掉；搜索、开关、排序不动
        let cleaned = ArticleFilter.sanitized(options, tagCounts: [], sourceCounts: [], langCounts: [])
        XCTAssertEqual(cleaned, ArticleFilterOptions(query: " 风 ", onlyPracticed: true, sort: .title))
        // 「其它」是一个可以选中的来源（空串）
        XCTAssertEqual(ArticleFilter.sanitized(ArticleFilterOptions(sources: [""]), tagCounts: tags, sourceCounts: sources, langCounts: langs).sources, [""])
    }

    func testActiveCountIgnoresWhitespaceOnlyQuery() {
        XCTAssertEqual(ArticleFilter.activeCount(ArticleFilterOptions(query: "   ")), 0)
        XCTAssertEqual(ArticleFilter.describe(ArticleFilterOptions(query: "   "), tagOrder: [], sourceOrder: []), "")
    }

    func testSortOptionsInSheetOrderWithLabels() {
        XCTAssertEqual(ArticleSort.allCases.map { $0.label }, ["默认", "最近练过", "标题"])
        XCTAssertEqual(ArticleSort.default.label, "默认")
        XCTAssertEqual(ArticleSort.recentPracticed.label, "最近练过")
        XCTAssertEqual(ArticleSort.title.label, "标题")
    }

    func testStatusCountsFollowTheFilterScope() {
        // 状态用真实的 HomeAgenda.summarize 算：1 练习中，2 已过关（今天刚过关、未到复习期），3 已归档
        let now: Int64 = 1_700_000_000_000
        let settings = AppSettings()
        let articles = [
            ArticleItem(id: "1", title: "《静夜思》·李白", tag: "语文·一年级上册", content: "床前明月光", createdAt: 1, updatedAt: 1),
            ArticleItem(id: "2", title: "《静夜曲》·佚名", lang: "EN", tag: "英语·基础", content: "静夜曲", status: "PASSED", createdAt: 2, updatedAt: 2, lastPassedAt: now),
            ArticleItem(id: "3", title: "《咏鹅》·骆宾王", tag: "语文·一年级上册", content: "鹅鹅鹅", archived: true, createdAt: 3, updatedAt: 3)
        ]
        let summaries = Dictionary(
            articles.map { ($0.id, HomeAgenda.summarize(article: $0, settings: settings, nowMs: now)) },
            uniquingKeysWith: { first, _ in first }
        )
        XCTAssertEqual(articles.map { summaries[$0.id]?.state }, ["practice", "passed", "archived"])

        /// 界面上每个状态标签的数字：范围内各状态的篇数（「全部」不含已归档）
        func counts(_ options: ArticleFilterOptions) -> [String: Int] {
            var out: [String: Int] = [:]
            for key in ["all", "practice", "review", "passed", "archived"] {
                let states = ArticleFilter.apply(articles, options).map { summaries[$0.id]?.state ?? "practice" }
                out[key] = states.filter { ArticleFilter.matchesStatus($0, filterKey: key) }.count
            }
            return out
        }

        // 整个文库：全部 2（不含已归档）、练习中 1、已过关 1、已归档 1
        XCTAssertEqual(counts(ArticleFilterOptions()), ["all": 2, "practice": 1, "review": 0, "passed": 1, "archived": 1])
        // 搜索「静夜」的范围里没有已归档的：数字随之变成 练习中 1、已过关 1、已归档 0
        XCTAssertEqual(
            counts(ArticleFilterOptions(query: "静夜")),
            ["all": 2, "practice": 1, "review": 0, "passed": 1, "archived": 0]
        )
        // 教材「语文·一年级上册」的范围：全部 1、已归档 1
        XCTAssertEqual(
            counts(ArticleFilterOptions(tags: ["语文·一年级上册"])),
            ["all": 1, "practice": 1, "review": 0, "passed": 0, "archived": 1]
        )
        // 搜索 + 教材是「并且」：只剩已过关的那一篇
        XCTAssertEqual(
            counts(ArticleFilterOptions(query: "静夜", tags: ["英语·基础"])),
            ["all": 1, "practice": 0, "review": 0, "passed": 1, "archived": 0]
        )
        // 搜索 + 教材没有交集：全是 0（纯函数层面；界面里不在文库的标签会被 sanitized 丢掉）
        XCTAssertEqual(
            counts(ArticleFilterOptions(query: "静夜", tags: ["数学·三年级下册"])),
            ["all": 0, "practice": 0, "review": 0, "passed": 0, "archived": 0]
        )
        // 语言「英文」：只剩已过关的那一篇
        XCTAssertEqual(counts(ArticleFilterOptions(lang: "EN")), ["all": 1, "practice": 0, "review": 0, "passed": 1, "archived": 0])
    }
}
