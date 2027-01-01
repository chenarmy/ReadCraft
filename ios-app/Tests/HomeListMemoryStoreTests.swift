import XCTest
@testable import ReadCraft

/**
 * 「我的篇目」记住的筛选条件和位置存在 UserDefaults 里（HomeListMemoryStore，4.6）：
 * 存了能原样读回来；没存过、存坏了、格式不对，都当没有（全部默认）。
 * 用独立的 suite 测，不碰 App 真实用的那一份。
 */
final class HomeListMemoryStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var store: HomeListMemoryStore!

    override func setUp() {
        super.setUp()
        suiteName = "readcraft.tests.homeList.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        store = HomeListMemoryStore(defaults: defaults)
    }

    override func tearDown() {
        if let suiteName = suiteName {
            UserDefaults.standard.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        store = nil
        suiteName = nil
        super.tearDown()
    }

    func testKeyMatchesAndroid() {
        XCTAssertEqual(HomeListMemoryStore.key, "readcraft_home_list_state")
    }

    func testLoadWithoutSavedStateIsDefault() {
        XCTAssertEqual(store.load(), HomeListState())
        // 空白字符串也当没有
        defaults.set("   ", forKey: HomeListMemoryStore.key)
        XCTAssertEqual(store.load(), HomeListState())
    }

    func testSaveThenLoadRoundTrips() {
        let state = HomeListState(
            options: ArticleFilterOptions(query: "风", tags: ["语文·一年级上册"], lang: "ZH", onlyPracticed: true, sort: .title, reverse: true),
            filter: "review", anchorId: "a2", anchorIndex: 2, anchorOffset: 30
        )
        store.save(state)
        XCTAssertEqual(store.load(), state)
        // 换一个实例（同一个 suite）也读得到：App 重启后就是这样的
        XCTAssertEqual(HomeListMemoryStore(defaults: defaults).load(), state)
        // 再存一份就覆盖上一份
        store.save(HomeListState())
        XCTAssertEqual(store.load(), HomeListState())
    }

    func testSavedValueIsJSONOfHomeListState() throws {
        store.save(HomeListState(filter: "practice", anchorId: "a2", anchorIndex: 2, anchorOffset: 30))
        let data = try XCTUnwrap(defaults.data(forKey: HomeListMemoryStore.key))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["filter"] as? String, "practice")
        XCTAssertEqual(object["anchorId"] as? String, "a2")
        XCTAssertEqual(object["anchorIndex"] as? Int, 2)
        XCTAssertEqual(object["anchorOffset"] as? Int, 30)
        // options 里的 reverse 也在：和规格 4.6 写的 JSON 是同一个样子
        let options = try XCTUnwrap(object["options"] as? [String: Any])
        XCTAssertEqual(options["reverse"] as? Bool, false)
        XCTAssertEqual(options["sort"] as? String, "DEFAULT")
    }

    func testGarbageFallsBackToDefault() {
        defaults.set(Data("not json".utf8), forKey: HomeListMemoryStore.key)
        XCTAssertEqual(store.load(), HomeListState())
        defaults.set(Data("{\"filter\":5}".utf8), forKey: HomeListMemoryStore.key)
        XCTAssertEqual(store.load(), HomeListState())
        defaults.set([1, 2, 3], forKey: HomeListMemoryStore.key)
        XCTAssertEqual(store.load(), HomeListState())
        defaults.set(42, forKey: HomeListMemoryStore.key)
        XCTAssertEqual(store.load(), HomeListState())
    }

    func testJSONStringFormIsAcceptedToo() throws {
        let state = HomeListState(options: ArticleFilterOptions(reverse: true), filter: "passed", anchorId: "a4", anchorIndex: 0, anchorOffset: 12)
        let text = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
        defaults.set(text, forKey: HomeListMemoryStore.key)
        XCTAssertEqual(store.load(), state)
    }

    func testOlderSavedStateKeepsConditionsAndDropsMissingFields() {
        // v1.11 存的：只有条件和状态，没有位置，也没有 reverse
        let old = "{\"options\":{\"query\":\"风\",\"tags\":[],\"lang\":\"\",\"sources\":[],\"onlyWithErrors\":false,\"onlyPracticed\":false,\"sort\":\"TITLE\"},\"filter\":\"review\"}"
        defaults.set(Data(old.utf8), forKey: HomeListMemoryStore.key)
        XCTAssertEqual(
            store.load(),
            HomeListState(options: ArticleFilterOptions(query: "风", sort: .title), filter: "review")
        )
    }
}
