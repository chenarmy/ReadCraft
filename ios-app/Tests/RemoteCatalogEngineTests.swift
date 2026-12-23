import XCTest
@testable import ReadCraft

/**
 * 网络目录：GitHub 地址规范化、GitHub tree 页面解析、目录 JSON 解析、JSON 索引解析、大小文案、数据兼容、仓库层的请求和提示文案。
 * 与 Android 端 RemoteCatalogEngineTest 对应的几组用例断言相同，后面是 iOS 端补充的边界用例。
 * 夹具里的目录内容都是为测试现写的中性数据：App 不内置任何教材目录，这里也不放。
 */
final class RemoteCatalogEngineTests: XCTestCase {

    // MARK: 地址规范化（与 Android 断言一致）

    func testNormalizeSourceUrlKeepsGithubWebAndUsesHeadForRepoRoot() {
        // GitHub 网页目录保持原样：直接读网页里嵌入的目录数据，不再转成未登录只有 60 次/小时的 contents API
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版"),
            "https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo"),
            "https://github.com/owner/repo/tree/HEAD"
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
        // 目录地址原样保留：带 .git、末尾斜杠、多层中文、空格、多余的斜杠都不动，仓库和路径留到读网页时再从地址里取
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo.git/tree/main/docs"),
            "https://github.com/owner/repo.git/tree/main/docs"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo/tree/main/"),
            "https://github.com/owner/repo/tree/main/"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo/tree/main/小学/语文"),
            "https://github.com/owner/repo/tree/main/小学/语文"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo/tree/main//my folder/"),
            "https://github.com/owner/repo/tree/main//my folder/"
        )
        // 仓库根：带 .git 或末尾斜杠也算，去掉 .git 后转成默认分支的 tree/HEAD 页面
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo/"),
            "https://github.com/owner/repo/tree/HEAD"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo.git"),
            "https://github.com/owner/repo/tree/HEAD"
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

    // MARK: GitHub 网页目录的地址（iOS 端补充）

    func testParseGithubWebUrlSplitsOwnerRepoRefAndPath() {
        XCTAssertEqual(
            RemoteCatalogEngine.parseGithubWebUrl("https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版"),
            webRef("TapXWorld", "ChinaTextbook", "master", "小学/语文/统编版")
        )
        // 首尾的空白、路径首尾多余的斜杠都不算路径的一部分
        XCTAssertEqual(
            RemoteCatalogEngine.parseGithubWebUrl(" https://github.com/owner/repo/tree/main//docs/readme/ "),
            webRef("owner", "repo", "main", "docs/readme")
        )
        // 仓库根：HEAD、带 .git 的仓库、只写了分支
        XCTAssertEqual(RemoteCatalogEngine.parseGithubWebUrl("https://github.com/owner/repo/tree/HEAD"), webRef("owner", "repo", "HEAD", ""))
        XCTAssertEqual(RemoteCatalogEngine.parseGithubWebUrl("https://github.com/owner/repo.git/tree/main/"), webRef("owner", "repo", "main", ""))
        // 不是 tree 页面的地址
        XCTAssertNil(RemoteCatalogEngine.parseGithubWebUrl("https://github.com/owner/repo"))
        XCTAssertNil(RemoteCatalogEngine.parseGithubWebUrl("https://github.com/owner/repo/blob/main/a.pdf"))
        XCTAssertNil(RemoteCatalogEngine.parseGithubWebUrl("https://api.github.com/repos/owner/repo/contents/docs?ref=main"))
        XCTAssertNil(RemoteCatalogEngine.parseGithubWebUrl("https://example.com/index.json"))
    }

    func testIsGithubApiUrlRecognizesContentsApi() {
        XCTAssertTrue(RemoteCatalogEngine.isGithubApiUrl("https://api.github.com/repos/owner/repo/contents/docs?ref=main"))
        XCTAssertTrue(RemoteCatalogEngine.isGithubApiUrl(" https://api.github.com/repos/owner/repo/contents "))
        XCTAssertFalse(RemoteCatalogEngine.isGithubApiUrl("https://github.com/owner/repo/tree/main/docs"))
        XCTAssertFalse(RemoteCatalogEngine.isGithubApiUrl("https://api.github.com/repos/owner/repo/git/trees/main"))
        XCTAssertFalse(RemoteCatalogEngine.isGithubApiUrl("https://example.com/index.json"))
    }

    // MARK: GitHub tree 页面解析（与 Android 断言一致）

    func testParseGithubTreeHtmlReadsEmbeddedTreeAndBuildsRawUrls() {
        let html = #"""
        <html><body>
        <script type="application/json" data-target="react-app.embeddedData">{"payload":{"codeViewTreeRoute":{"path":"小学/语文/统编版","refInfo":{"name":"master","refType":"branch","currentOid":"abc123"},"tree":{"items":[{"name":"义务教育教科书·语文三年级上册.pdf","path":"小学/语文/统编版/义务教育教科书·语文三年级上册.pdf","contentType":"file"},{"name":"子目录","path":"小学/语文/统编版/子目录","contentType":"directory"}]}}}}</script>
        </body></html>
        """#
        let source = "https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版"
        let listing = RemoteCatalogEngine.parseGithubTreeHtml(html, sourceUrl: source)
        XCTAssertEqual(listing?.items.count, 2)
        XCTAssertEqual(listing?.items[0].kind, "pdf")
        XCTAssertEqual(listing?.items[0].name, "义务教育教科书·语文三年级上册.pdf")
        XCTAssertEqual(listing?.items[0].url.hasPrefix("https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/abc123/"), true)
        XCTAssertEqual(listing?.items[0].url.hasSuffix(".pdf"), true)
        XCTAssertEqual(listing?.items[1].kind, "dir")
        XCTAssertEqual(listing?.items[1].url.contains("/tree/abc123/"), true)
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml("<html></html>", sourceUrl: "https://github.com/o/r/tree/master"))

        // PDF 走 raw 地址、子目录走 tree 页面，都固定在页面给的提交上；中文路径逐段百分号编码，发出去的地址里没有汉字
        XCTAssertEqual(listing?.sourceUrl, source)
        XCTAssertEqual(
            URL(string: listing?.items[0].url ?? "")?.path,
            "/TapXWorld/ChinaTextbook/abc123/小学/语文/统编版/义务教育教科书·语文三年级上册.pdf"
        )
        XCTAssertEqual(listing?.items[0].url.contains("/%E7%BB%9F%E7%BC%96%E7%89%88/"), true)
        XCTAssertEqual(listing?.items[0].url.allSatisfy { $0.isASCII }, true)
        XCTAssertEqual(
            URL(string: listing?.items[1].url ?? "")?.path,
            "/TapXWorld/ChinaTextbook/tree/abc123/小学/语文/统编版/子目录"
        )
        // 网页里没有文件大小：size 为 0，界面不显示大小；标题取地址里路径的最后一段
        XCTAssertEqual(listing?.items.map { $0.size }, [0, 0])
        XCTAssertEqual(RemoteCatalogEngine.displaySize(listing?.items[0].size ?? 1), "")
        XCTAssertEqual(listing?.title, "统编版")
    }

    // MARK: GitHub tree 页面解析（iOS 端补充）

    func testParseGithubTreeHtmlPicksRefAndTitle() {
        let onePdf = #"{"payload":{"codeViewTreeRoute":{"path":"docs","refInfo":{"name":"main","refType":"branch"},"tree":{"items":[{"name":"a.pdf","path":"docs/a.pdf","contentType":"file"}]}}}}"#
        // 页面没给当前提交号：用 refInfo 里的分支名，地址里写的那个只作最后的备选
        let listing = RemoteCatalogEngine.parseGithubTreeHtml(treePage(onePdf), sourceUrl: "https://github.com/o/r/tree/old-name/docs")
        XCTAssertEqual(listing?.items.first?.url, "https://raw.githubusercontent.com/o/r/main/docs/a.pdf")
        XCTAssertEqual(listing?.title, "docs")

        // 标题取地址里路径的最后一段；地址是百分号编码的要还原，编码不完整的原样用
        XCTAssertEqual(RemoteCatalogEngine.parseGithubTreeHtml(treePage(onePdf), sourceUrl: "https://github.com/o/r/tree/main/%E7%BB%9F%E7%BC%96%E7%89%88")?.title, "统编版")
        XCTAssertEqual(RemoteCatalogEngine.parseGithubTreeHtml(treePage(onePdf), sourceUrl: "https://github.com/o/r/tree/main/my%20folder")?.title, "my folder")
        XCTAssertEqual(RemoteCatalogEngine.parseGithubTreeHtml(treePage(onePdf), sourceUrl: "https://github.com/o/r/tree/main/100%")?.title, "100%")

        // 仓库根没有路径：标题用 refInfo 里的名字（地址写的是 HEAD 时页面给的是提交号）
        let rootPage = #"{"payload":{"codeViewTreeRoute":{"path":"/","refInfo":{"name":"abc123","refType":"tree","currentOid":"abc123"},"tree":{"items":[{"name":"sub","path":"sub","contentType":"directory"}]}}}}"#
        let root = RemoteCatalogEngine.parseGithubTreeHtml(treePage(rootPage), sourceUrl: "https://github.com/o/r/tree/HEAD")
        XCTAssertEqual(root?.items.map { $0.url }, ["https://github.com/o/r/tree/abc123/sub"])
        XCTAssertEqual(root?.title, "abc123")

        // 页面里连 refInfo 都没有：用地址里的分支；没有路径也没有名字：用主机名。空目录是合法的
        let bare = #"{"payload":{"codeViewTreeRoute":{"path":"","tree":{"items":[{"name":"sub","path":"sub","contentType":"directory"}]}}}}"#
        XCTAssertEqual(RemoteCatalogEngine.parseGithubTreeHtml(treePage(bare), sourceUrl: "https://github.com/o/r/tree/master")?.items.map { $0.url }, ["https://github.com/o/r/tree/master/sub"])
        let empty = RemoteCatalogEngine.parseGithubTreeHtml(treePage(#"{"payload":{"codeViewTreeRoute":{"refInfo":{"name":"main"},"tree":{"items":[]}}}}"#), sourceUrl: "https://github.com/o/r/tree/HEAD")
        XCTAssertEqual(empty?.items.count, 0)
        XCTAssertEqual(empty?.title, "main")
        XCTAssertEqual(RemoteCatalogEngine.parseGithubTreeHtml(treePage(#"{"payload":{"codeViewTreeRoute":{"path":""}}}"#), sourceUrl: "https://github.com/o/r/tree/master")?.title, "github.com")
    }

    func testParseGithubTreeHtmlSkipsNonPdfEntriesAndEncodesPaths() {
        // 照着真实页面的样子：字段比设计文档多（listCacheKey、totalCount、hasSimplifiedPath…），条目里混着各种类型
        let embedded = #"{"payload":{"codeViewTreeRoute":{"path":"/","refInfo":{"name":"main","listCacheKey":"v0:1","canEdit":false,"refType":"branch","currentOid":"abc123"},"tree":{"items":[{"name":".cache","path":".cache","contentType":"directory"},{"name":"父目录/子目录","path":"parent/child","contentType":"directory","hasSimplifiedPath":true},{"name":"A B.pdf","path":"dir/A B.pdf","contentType":"file"},{"name":"A+B.pdf","path":"dir/A+B.pdf","contentType":"file"},{"name":"readme.md","path":"readme.md","contentType":"file"},{"name":"link","path":"link","contentType":"symlink"},{"name":"mod","path":"mod","contentType":"submodule"},{"name":" ","path":"blank-name.pdf","contentType":"file"},{"name":"blank-path.pdf","path":"  ","contentType":"file"},{"name":123,"path":"123","contentType":"directory"}],"totalCount":9,"showBranchInfobar":true}},"title":"owner / repo"},"appPayload":{},"meta":{}}"#
        let listing = RemoteCatalogEngine.parseGithubTreeHtml(treePage(embedded), sourceUrl: "https://github.com/owner/repo/tree/HEAD")
        // 只收子目录和 PDF：其他文件、软链接、子模块、没有名字或没有路径的条目都跳过；数字当名字也能读
        XCTAssertEqual(listing?.items.map { $0.name }, [".cache", "父目录/子目录", "A B.pdf", "A+B.pdf", "123"])
        XCTAssertEqual(listing?.items.map { $0.kind }, ["dir", "dir", "pdf", "pdf", "dir"])
        // 路径用条目自己的 path（不是 name），空格转成 %20，+ 转成 %2B，. 不动
        XCTAssertEqual(listing?.items.map { $0.url }, [
            "https://github.com/owner/repo/tree/abc123/.cache",
            "https://github.com/owner/repo/tree/abc123/parent/child",
            "https://raw.githubusercontent.com/owner/repo/abc123/dir/A%20B.pdf",
            "https://raw.githubusercontent.com/owner/repo/abc123/dir/A%2BB.pdf",
            "https://github.com/owner/repo/tree/abc123/123"
        ])
        XCTAssertEqual(listing?.items.map { $0.size }, [0, 0, 0, 0, 0])
        // 仓库根没有路径：标题用 refInfo 里的名字
        XCTAssertEqual(listing?.title, "main")
    }

    func testParseGithubTreeHtmlUnescapesHtmlEntities() {
        // 脚本块里的 JSON 被 HTML 转义过；属性的先后顺序也和常见的不一样
        let escaped = #"{&quot;payload&quot;:{&quot;codeViewTreeRoute&quot;:{&quot;refInfo&quot;:{&quot;name&quot;:&quot;main&quot;},&quot;tree&quot;:{&quot;items&quot;:[{&quot;name&quot;:&quot;A &amp;amp; B.pdf&quot;,&quot;path&quot;:&quot;a/A &amp;amp; B.pdf&quot;,&quot;contentType&quot;:&quot;file&quot;},{&quot;name&quot;:&quot;C &amp; D.pdf&quot;,&quot;path&quot;:&quot;a/C &amp; D.pdf&quot;,&quot;contentType&quot;:&quot;file&quot;},{&quot;name&quot;:&quot;E &lt;tag&gt;.pdf&quot;,&quot;path&quot;:&quot;a/E &lt;tag&gt;.pdf&quot;,&quot;contentType&quot;:&quot;file&quot;}]}}}}"#
        let html = treePage(escaped, scriptTag: "<script data-target=\"react-app.embeddedData\" type=\"application/json\">")
        let listing = RemoteCatalogEngine.parseGithubTreeHtml(html, sourceUrl: "https://github.com/o/r/tree/main")
        // &amp; 放在最后还原：文件名里本来就写着「&amp;」的保持原样
        XCTAssertEqual(listing?.items.map { $0.name }, ["A &amp; B.pdf", "C & D.pdf", "E <tag>.pdf"])
        XCTAssertEqual(listing?.items.map { $0.url }, [
            "https://raw.githubusercontent.com/o/r/main/a/A%20%26amp%3B%20B.pdf",
            "https://raw.githubusercontent.com/o/r/main/a/C%20%26%20D.pdf",
            "https://raw.githubusercontent.com/o/r/main/a/E%20%3Ctag%3E.pdf"
        ])
        XCTAssertEqual(listing?.title, "main")
    }

    func testParseGithubTreeHtmlReturnsNilWithoutUsableData() {
        let source = "https://github.com/o/r/tree/main"
        // 页面里没有嵌入数据的脚本块
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml("<html><body>请登录后查看</body></html>", sourceUrl: source))
        // 脚本块里不是 JSON，或者顶层不是对象
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml(treePage("not json"), sourceUrl: source))
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml(treePage(#"[1,2]"#), sourceUrl: source))
        // 没有 payload、没有 codeViewTreeRoute，或者它们不是对象
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml(treePage(#"{"title":"owner / repo"}"#), sourceUrl: source))
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml(treePage(#"{"payload":{}}"#), sourceUrl: source))
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml(treePage(#"{"payload":[]}"#), sourceUrl: source))
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml(treePage(#"{"payload":{"codeViewTreeRoute":null}}"#), sourceUrl: source))
        // 页面正常，但来源地址不是 GitHub 网页目录：没规范化的仓库根、API 地址、别的网站、不是地址
        let good = treePage(#"{"payload":{"codeViewTreeRoute":{"refInfo":{"name":"main"},"tree":{"items":[]}}}}"#)
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml(good, sourceUrl: "https://github.com/o/r"))
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml(good, sourceUrl: "https://api.github.com/repos/o/r/contents?ref=main"))
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml(good, sourceUrl: "https://example.com/index.json"))
        XCTAssertNil(RemoteCatalogEngine.parseGithubTreeHtml(good, sourceUrl: "not a url"))
    }

    // MARK: 目录 JSON 解析：GitHub contents API、JSON 索引（与 Android 断言一致）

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

    // MARK: 目录 JSON 解析（iOS 端补充的边界用例）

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

    // MARK: 仓库层的请求和提示文案

    func testRepositoryBuildsPageRequestForGithubWebAndJsonRequestForTheRest() {
        // GitHub 网页目录：按网页读，不走 contents API
        let page = RemoteCatalogRepository.listingRequest(for: "https://github.com/o/r/tree/main/docs", isGithubPage: true)
        XCTAssertEqual(page?.url?.absoluteString, "https://github.com/o/r/tree/main/docs")
        XCTAssertEqual(page?.httpMethod, "GET")
        XCTAssertEqual(page?.value(forHTTPHeaderField: "Accept"), "text/html")
        XCTAssertEqual(page?.value(forHTTPHeaderField: "User-Agent"), "ReadCraft")
        // GitHub contents API 和 JSON 索引：照旧按 JSON 读
        let api = RemoteCatalogRepository.listingRequest(for: "https://api.github.com/repos/o/r/contents/docs?ref=main", isGithubPage: false)
        XCTAssertEqual(api?.url?.absoluteString, "https://api.github.com/repos/o/r/contents/docs?ref=main")
        XCTAssertEqual(api?.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
        XCTAssertEqual(api?.value(forHTTPHeaderField: "User-Agent"), "ReadCraft")
        let index = RemoteCatalogRepository.listingRequest(for: "https://example.com/index.json", isGithubPage: false)
        XCTAssertEqual(index?.url?.absoluteString, "https://example.com/index.json")
        // 带中文的网页地址：iOS 17 起系统自动编码，iOS 16 靠补编码；两种系统下解码后的路径都一样，发出去的地址里没有汉字
        let chinese = RemoteCatalogRepository.listingRequest(for: "https://github.com/o/r/tree/main/小学/语文", isGithubPage: true)
        XCTAssertEqual(chinese?.url?.host, "github.com")
        XCTAssertEqual(chinese?.url?.path, "/o/r/tree/main/小学/语文")
        XCTAssertEqual(chinese?.url?.absoluteString.allSatisfy { $0.isASCII }, true)
        // 地址不合法（没有主机名）
        XCTAssertNil(RemoteCatalogRepository.listingRequest(for: "not a url", isGithubPage: true))
    }

    func testRepositoryGithubPageAlwaysUsesHttps() {
        // iOS 的安全策略默认拦明文 http；GitHub 网页目录一律按 https 请求。https 和其他地址原样不动
        XCTAssertEqual(RemoteCatalogRepository.httpsGithubUrl("http://github.com/o/r/tree/main/docs"), "https://github.com/o/r/tree/main/docs")
        XCTAssertEqual(RemoteCatalogRepository.httpsGithubUrl("https://github.com/o/r/tree/HEAD"), "https://github.com/o/r/tree/HEAD")
        XCTAssertEqual(RemoteCatalogRepository.httpsGithubUrl("https://example.com/index.json"), "https://example.com/index.json")
    }

    func testRepositoryTurnsHttpStatusIntoParentFriendlyMessages() {
        XCTAssertEqual(RemoteCatalogRepository.listingErrorMessage(status: 403), "GitHub 接口请求太频繁，请过一会儿再试。")
        XCTAssertEqual(RemoteCatalogRepository.listingErrorMessage(status: 404), "目录不存在，或者这个仓库不是公开的。")
        XCTAssertEqual(RemoteCatalogRepository.listingErrorMessage(status: 503), "目录服务暂时不可用，请稍后再试。")
        XCTAssertEqual(RemoteCatalogRepository.listingErrorMessage(status: 401), "读取目录失败（401），请检查地址。")
        XCTAssertEqual(RemoteCatalogRepository.downloadErrorMessage(status: 404), "下载失败（404），请稍后再试。")
        XCTAssertEqual(RemoteCatalogRepository.maxPdfBytes, 100 * 1024 * 1024)
    }

    func testRepositoryGithubPageTurnsHttpStatusIntoParentFriendlyMessages() {
        XCTAssertEqual(RemoteCatalogRepository.githubPageErrorMessage(status: 429), "GitHub 访问太频繁，请过一会儿再试。")
        XCTAssertEqual(RemoteCatalogRepository.githubPageErrorMessage(status: 404), "目录不存在，或者这个仓库不是公开的。")
        XCTAssertEqual(RemoteCatalogRepository.githubPageErrorMessage(status: 503), "目录服务暂时不可用，请稍后再试。")
        XCTAssertEqual(RemoteCatalogRepository.githubPageErrorMessage(status: 403), "读取目录失败（403），请检查地址。")
        XCTAssertEqual(RemoteCatalogRepository.githubPageErrorMessage(status: 0), "读取目录失败（0），请检查地址。")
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

    // MARK: 夹具

    private func webRef(_ owner: String, _ repo: String, _ ref: String, _ path: String) -> RemoteCatalogEngine.GithubWebRef {
        RemoteCatalogEngine.GithubWebRef(owner: owner, repo: repo, ref: ref, path: path)
    }

    /// 拼一个 GitHub tree 页面：页面骨架里放嵌入目录数据的脚本块
    private func treePage(_ embedded: String, scriptTag: String = "<script type=\"application/json\" data-target=\"react-app.embeddedData\">") -> String {
        "<!DOCTYPE html>\n<html><head></head><body>\n" + scriptTag + "\n" + embedded + "\n</script>\n</body></html>\n"
    }
}
