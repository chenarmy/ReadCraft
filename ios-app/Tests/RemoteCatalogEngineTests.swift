import XCTest
@testable import ReadCraft

/**
 * 网络目录：GitHub 地址转换、目录 JSON 解析、JSON 索引解析、大小文案、数据兼容、仓库层的提示文案。
 * 前几组用例与 Android 端的 RemoteCatalogEngineTest 一一对应（断言相同），后面是 iOS 端补充的边界用例。
 * 夹具里的目录内容都是为测试现写的中性数据：App 不内置任何教材目录，这里也不放。
 */
final class RemoteCatalogEngineTests: XCTestCase {

    // MARK: 地址规范化（与 Android 断言一致）

    func testNormalizeSourceUrlConvertsGithubWebUrls() {
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/TapXWorld/ChinaTextbook/tree/master/小学"),
            "https://api.github.com/repos/TapXWorld/ChinaTextbook/contents/%E5%B0%8F%E5%AD%A6?ref=master"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo/tree/main"),
            "https://api.github.com/repos/owner/repo/contents/?ref=main"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo"),
            "https://api.github.com/repos/owner/repo/contents"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://api.github.com/repos/owner/repo/contents/docs?ref=main"),
            "https://api.github.com/repos/owner/repo/contents/docs?ref=main"
        )
        XCTAssertEqual(RemoteCatalogEngine.normalizeSourceUrl(" https://example.com/index.json "), "https://example.com/index.json")
        XCTAssertNil(RemoteCatalogEngine.normalizeSourceUrl("ftp://example.com/index.json"))
        XCTAssertNil(RemoteCatalogEngine.normalizeSourceUrl("not a url"))
    }

    func testNormalizeSourceUrlHandlesGitSuffixSlashesAndSpaces() {
        // 仓库地址带 .git 或末尾斜杠；目录地址末尾带斜杠时和「仓库根 + 分支」一样处理
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo.git/tree/main/docs"),
            "https://api.github.com/repos/owner/repo/contents/docs?ref=main"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo/"),
            "https://api.github.com/repos/owner/repo/contents"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo/tree/main/"),
            "https://api.github.com/repos/owner/repo/contents/?ref=main"
        )
        // 多层中文路径逐段编码；空格转成 %20；多余的斜杠去掉
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo/tree/main/小学/语文"),
            "https://api.github.com/repos/owner/repo/contents/%E5%B0%8F%E5%AD%A6/%E8%AF%AD%E6%96%87?ref=main"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo/tree/main//my folder/"),
            "https://api.github.com/repos/owner/repo/contents/my%20folder?ref=main"
        )
        // 不是 /tree/ 的 GitHub 页面（如文件页 /blob/）、大写域名：原样保留，交给后面的解析去判断
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo/blob/main/a.pdf"),
            "https://github.com/owner/repo/blob/main/a.pdf"
        )
        XCTAssertEqual(RemoteCatalogEngine.normalizeSourceUrl("HTTP://EXAMPLE.com/index.json"), "HTTP://EXAMPLE.com/index.json")
        XCTAssertNil(RemoteCatalogEngine.normalizeSourceUrl(""))
        XCTAssertNil(RemoteCatalogEngine.normalizeSourceUrl("   "))
        XCTAssertNil(RemoteCatalogEngine.normalizeSourceUrl("github.com/owner/repo"))
    }

    // MARK: 目录解析（与 Android 断言一致）

    func testParseListingReadsGithubContentsApi() {
        let json = #"""
        [
          {"name":"小学","path":"小学","type":"dir","url":"https://api.github.com/repos/o/r/contents/小学?ref=master"},
          {"name":"语文一年级上册.pdf","path":"语文一年级上册.pdf","type":"file","size":10926278,
           "url":"https://api.github.com/repos/o/r/contents/语文一年级上册.pdf?ref=master",
           "download_url":"https://raw.githubusercontent.com/o/r/master/语文一年级上册.pdf"},
          {"name":"README.md","path":"README.md","type":"file","size":100,"url":"https://api.github.com/...","download_url":"https://raw.../README.md"}
        ]
        """#
        let listing = RemoteCatalogEngine.parseListing(json, sourceUrl: "https://github.com/o/r")
        XCTAssertEqual(listing?.items.count, 2)
        XCTAssertEqual(listing?.items.first?.kind, "dir")
        XCTAssertEqual(listing?.items.first?.name, "小学")
        XCTAssertEqual(listing?.items.last?.kind, "pdf")
        XCTAssertEqual(listing?.items.last?.name, "语文一年级上册.pdf")
        XCTAssertEqual(listing?.items.last?.size, 10926278)
        XCTAssertEqual(listing?.items.last?.url.hasSuffix(".pdf"), true)
        // GitHub 目录没有名字：用来源地址的主机名当标题
        XCTAssertEqual(listing?.title, "github.com")
        XCTAssertEqual(listing?.sourceUrl, "https://github.com/o/r")
    }

    func testParseListingReadsJsonIndex() {
        let json = #"""
        {"name":"我的教材","items":[
          {"title":"语文一年级上册","url":"https://example.com/a.pdf","size":12345678},
          {"title":"不是PDF","url":"https://example.com/b.txt"}
        ]}
        """#
        let listing = RemoteCatalogEngine.parseListing(json, sourceUrl: "https://example.com/index.json")
        XCTAssertEqual(listing?.title, "我的教材")
        XCTAssertEqual(listing?.items.count, 1)
        XCTAssertEqual(listing?.items.first?.kind, "pdf")
        XCTAssertEqual(listing?.items.first?.size, 12345678)

        // 索引的数组形式（设计文档第 2 节）：这条断言与 Android 的单测相同
        let array = #"[{"title":"x","url":"https://e.com/x.pdf"}]"#
        XCTAssertEqual(RemoteCatalogEngine.parseListing(array, sourceUrl: "https://e.com")?.items.first?.name, "x")
        XCTAssertNil(RemoteCatalogEngine.parseListing("{}", "https://e.com"))
    }

    func testHelpersFormatSizeAndTag() {
        XCTAssertEqual(RemoteCatalogEngine.displaySize(10_926_278), "10.4 MB")
        XCTAssertEqual(RemoteCatalogEngine.displaySize(12_288), "12 KB")
        XCTAssertEqual(RemoteCatalogEngine.displaySize(500), "500 B")
        XCTAssertEqual(RemoteCatalogEngine.displaySize(0), "")
        XCTAssertEqual(RemoteCatalogEngine.tagFor(fileName: "义务教育教科书·语文一年级上册.pdf"), "语文·一年级上册")
    }

    // MARK: 目录解析（iOS 端补充的边界用例）

    func testParseListingSkipsIncompleteEntriesAndFallsBackToApiUrl() {
        let json = #"""
        [
          {"name":"没有地址","type":"dir"},
          {"name":"","type":"file","url":"https://api.github.com/repos/o/r/contents/x"},
          "不是对象的项",
          {"name":"没有下载地址.pdf","type":"file","size":"2048","url":"https://api.github.com/repos/o/r/contents/a.pdf"},
          {"name":"大小写.PDF","type":"file","size":1.5,"url":"https://api.github.com/...","download_url":"https://raw.githubusercontent.com/o/r/main/b.pdf"},
          {"name":"symlink","type":"symlink","url":"https://api.github.com/repos/o/r/contents/s"},
          {"name":123,"type":"dir","url":"https://api.github.com/repos/o/r/contents/123"}
        ]
        """#
        let listing = RemoteCatalogEngine.parseListing(json, sourceUrl: "https://api.github.com/repos/o/r/contents?ref=main")
        // 没地址的、没名字的、不是对象的、其他类型的条目都跳过；数字当名字也能读
        XCTAssertEqual(listing?.items.map { $0.name }, ["没有下载地址.pdf", "大小写.PDF", "123"])
        XCTAssertEqual(listing?.items.map { $0.kind }, ["pdf", "pdf", "dir"])
        // 没给 download_url 时用接口地址；size 写成字符串也能读；带小数的 size 当作没给（与 Android 一致）
        XCTAssertEqual(listing?.items[0].url, "https://api.github.com/repos/o/r/contents/a.pdf")
        XCTAssertEqual(listing?.items[0].size, 2048)
        XCTAssertEqual(listing?.items[1].size, 0)
        XCTAssertEqual(listing?.items[1].url, "https://raw.githubusercontent.com/o/r/main/b.pdf")
        XCTAssertEqual(listing?.title, "api.github.com")
    }

    func testParseListingReadsJsonIndexVariants() {
        // 没有 name 时用 title 当目录标题；条目没有 title 时用 name；扩展名不分大小写；没有标题和地址的条目跳过
        let titled = #"{"title":"班级书库","items":[{"name":"读本","url":"https://e.com/a.PDF","size":4096},{"title":"没地址"},{"url":"https://e.com/c.pdf"}]}"#
        let listing = RemoteCatalogEngine.parseListing(titled, sourceUrl: "https://e.com/index.json")
        XCTAssertEqual(listing?.title, "班级书库")
        XCTAssertEqual(listing?.items.map { $0.name }, ["读本"])
        XCTAssertEqual(listing?.items.first?.size, 4096)

        // 数组索引没有标题：用来源地址的主机名；空目录是合法的
        XCTAssertEqual(RemoteCatalogEngine.parseListing(#"[{"title":"x","url":"https://e.com/x.pdf"}]"#, sourceUrl: "https://e.com")?.title, "e.com")
        XCTAssertEqual(RemoteCatalogEngine.parseListing(#"{"items":[]}"#, sourceUrl: "https://e.com")?.items.count, 0)

        // 不是 JSON、顶层是数字或字符串、对象里没有 items：都返回 nil
        XCTAssertNil(RemoteCatalogEngine.parseListing("not json", sourceUrl: "https://e.com"))
        XCTAssertNil(RemoteCatalogEngine.parseListing("42", sourceUrl: "https://e.com"))
        XCTAssertNil(RemoteCatalogEngine.parseListing(#""text""#, sourceUrl: "https://e.com"))
        XCTAssertNil(RemoteCatalogEngine.parseListing(#"{"name":"没有条目"}"#, sourceUrl: "https://e.com"))
        XCTAssertNil(RemoteCatalogEngine.parseListing("", sourceUrl: "https://e.com"))
    }

    func testParseListingTellsGithubEntriesAndIndexEntriesApartInOneArray() {
        // 顶层数组里：带 type 的按 GitHub contents 读，不带 type 的按索引条目读。
        // Android 端目前把顶层数组一律当成 GitHub 的返回（它的单测因此过不了），iOS 这里按设计文档支持两种
        let json = #"[{"name":"sub","type":"dir","url":"https://api.github.com/repos/o/r/contents/sub"},{"title":"索引里的一本","url":"https://e.com/b.pdf","size":"3"},{"type":"file","name":"c.pdf","url":"https://api.github.com/x","download_url":null},{"title":"不是PDF","url":"https://e.com/d.txt"}]"#
        let listing = RemoteCatalogEngine.parseListing(json, sourceUrl: "https://e.com")
        XCTAssertEqual(listing?.items.map { $0.name }, ["sub", "索引里的一本", "c.pdf"])
        XCTAssertEqual(listing?.items.map { $0.kind }, ["dir", "pdf", "pdf"])
        XCTAssertEqual(listing?.items[1].size, 3)
        // download_url 为 null 时退回接口地址
        XCTAssertEqual(listing?.items[2].url, "https://api.github.com/x")
    }

    func testDisplaySizeRoundsAndHandlesBoundaries() {
        XCTAssertEqual(RemoteCatalogEngine.displaySize(1024 * 1024), "1.0 MB")
        // 不到 1 MB 时按整数 KB 向下取
        XCTAssertEqual(RemoteCatalogEngine.displaySize(1024 * 1024 - 1), "1023 KB")
        XCTAssertEqual(RemoteCatalogEngine.displaySize(1536), "1 KB")
        XCTAssertEqual(RemoteCatalogEngine.displaySize(52_428_800), "50.0 MB")
        XCTAssertEqual(RemoteCatalogEngine.displaySize(-5), "")
        XCTAssertEqual(RemoteCatalogEngine.tagFor(fileName: "我的课文合集.pdf"), "PDF导入")
    }

    func testHostOfReturnsHostOrEmpty() {
        XCTAssertEqual(RemoteCatalogEngine.hostOf("https://github.com/o/r/tree/main"), "github.com")
        XCTAssertEqual(RemoteCatalogEngine.hostOf("https://example.com:8443/index.json"), "example.com")
        XCTAssertEqual(RemoteCatalogEngine.hostOf("not a url"), "")
        XCTAssertEqual(RemoteCatalogEngine.hostOf(""), "")
    }

    // MARK: 数据兼容

    func testSnapshotWithoutRemoteCatalogsFieldDecodesAsEmpty() throws {
        let old = #"{"version":"1.0.0","articles":[],"homeworks":[],"settings":{}}"#
        let decoded = try JSONDecoder().decode(LocalDatabaseSnapshot.self, from: Data(old.utf8))
        XCTAssertTrue(decoded.remoteCatalogs.isEmpty)
    }

    func testRemoteCatalogSourceDecodesAndroidShapedJsonAndRoundTrips() throws {
        // Android 端写出的数据
        let full = #"{"id":"catalog_1","title":"我的教材","url":"https://github.com/o/r/tree/main","createdAt":1700000000000}"#
        let source = try JSONDecoder().decode(RemoteCatalogSource.self, from: Data(full.utf8))
        XCTAssertEqual(source.id, "catalog_1")
        XCTAssertEqual(source.title, "我的教材")
        XCTAssertEqual(source.url, "https://github.com/o/r/tree/main")
        XCTAssertEqual(source.createdAt, 1700000000000)

        // 缺省字段按默认值补上，不让解码失败
        let sparse = try JSONDecoder().decode(RemoteCatalogSource.self, from: Data(#"{"id":"catalog_2"}"#.utf8))
        XCTAssertEqual(sparse.title, "")
        XCTAssertEqual(sparse.url, "")
        XCTAssertEqual(sparse.createdAt, 0)

        // 进出整份快照不丢字段；字段名与 Android 一致（remoteCatalogs / id / title / url / createdAt）
        let snapshot = LocalDatabaseSnapshot(articles: [], homeworks: [], settings: AppSettings(), remoteCatalogs: [source])
        let data = try JSONEncoder().encode(snapshot)
        let text = String(data: data, encoding: .utf8) ?? ""
        XCTAssertTrue(text.contains(#""remoteCatalogs""#))
        XCTAssertTrue(text.contains(#""createdAt""#))
        let decoded = try JSONDecoder().decode(LocalDatabaseSnapshot.self, from: data)
        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.remoteCatalogs.first?.title, "我的教材")
    }

    // MARK: 仓库层的提示文案

    func testRepositoryTurnsHttpStatusIntoParentFriendlyMessages() {
        XCTAssertEqual(RemoteCatalogRepository.listingErrorMessage(status: 403), "GitHub 接口请求太频繁，请过一会儿再试。")
        XCTAssertEqual(RemoteCatalogRepository.listingErrorMessage(status: 404), "目录不存在，或者这个仓库不是公开的。")
        XCTAssertEqual(RemoteCatalogRepository.listingErrorMessage(status: 503), "目录服务暂时不可用，请稍后再试。")
        XCTAssertEqual(RemoteCatalogRepository.listingErrorMessage(status: 401), "读取目录失败（401），请检查地址。")
        XCTAssertEqual(RemoteCatalogRepository.downloadErrorMessage(status: 404), "下载失败（404），请稍后再试。")
        XCTAssertEqual(RemoteCatalogRepository.maxPdfBytes, 100 * 1024 * 1024)
    }

    func testRepositoryDescribeTurnsNetworkErrorsIntoMessages() {
        XCTAssertEqual(RemoteCatalogRepository.describe(RemoteCatalogError.message("目录地址不对")), "目录地址不对")
        XCTAssertEqual(RemoteCatalogRepository.describe(URLError(.notConnectedToInternet)), "网络没有连上，请检查网络后再试。")
        XCTAssertEqual(RemoteCatalogRepository.describe(URLError(.timedOut)), "连接太慢或超时了，请稍后再试。")
        XCTAssertEqual(RemoteCatalogRepository.describe(URLError(.cancelled)), "已取消")
    }

    func testRepositoryUrlKeepsEncodedAddressesAndEncodesChinese() {
        // 已经编码过的地址原样保留
        XCTAssertEqual(RemoteCatalogRepository.url(from: "https://example.com/a%20b.pdf")?.absoluteString, "https://example.com/a%20b.pdf")
        // 带中文的地址：iOS 17 起系统会自动编码，iOS 16 靠这里的补编码；两种系统下主机名和解码后的路径都一样
        let chinese = RemoteCatalogRepository.url(from: "https://example.com/目录/index.json")
        XCTAssertEqual(chinese?.host, "example.com")
        XCTAssertEqual(chinese?.path, "/目录/index.json")
        // 请求发出去的地址里不能带原始汉字
        XCTAssertEqual(chinese?.absoluteString.allSatisfy({ $0.isASCII }), true)
    }
}
