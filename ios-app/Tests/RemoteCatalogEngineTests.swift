import XCTest
@testable import ReadCraft

/**
 * 网络目录：GitHub 地址规范化、GitHub tree 页面解析、目录 JSON 解析、JSON 索引解析、大小文案、
 * 同一份文件 / 一项对应的任务 / 一项的状态、列表的显示内容、数据兼容、仓库层的请求和提示文案。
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

    // MARK: 同一份文件、一项对应的任务、一项的状态（与 Android 的 RemoteCatalogEngineTest 断言一致）

    /// 与 Android 测试相同的夹具
    private var remoteSha: String { "e2b3f62213c77bb8c33c5be355f97625ea1b8b61" }
    private var remoteOtherSha: String { "0000000000000000000000000000000000000000" }
    private var pinnedUrl: String {
        "https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/\(remoteSha)/%E5%B0%8F%E5%AD%A6/%E8%AF%AD%E6%96%87/a.pdf"
    }

    /// 测试用的任务（与 Android 测试的 task(...) 相同）
    private func remoteTask(
        _ id: String,
        fileName: String = "语文一年级上册.pdf",
        sourceUrl: String = "",
        status: String = "downloaded",
        error: String = "",
        progress: Int = 0,
        lessons: Int = 0
    ) -> PdfImportTask {
        PdfImportTask(
            id: id,
            fileName: fileName,
            filePath: "/pdf_imports/\(id).pdf",
            sourceUrl: sourceUrl,
            status: status,
            progressCurrent: progress,
            progressTotal: status == "downloading" ? 100 : 0,
            error: error,
            lessons: (0..<lessons).map { PdfImportLesson(id: "l\($0)", title: "篇目\($0)", text: "正文内容") },
            createdAt: 1,
            updatedAt: 1
        )
    }

    func testIsSameRemoteFileIgnoresCommitAndDecodesPath() {
        let pinnedAgain = "https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/\(remoteOtherSha)/%E5%B0%8F%E5%AD%A6/%E8%AF%AD%E6%96%87/a.pdf"
        let byBranch = "https://raw.githubusercontent.com/tapxworld/chinatextbook/master/小学/语文/a.pdf"
        let otherFile = "https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/\(remoteSha)/%E5%B0%8F%E5%AD%A6/%E6%95%B0%E5%AD%A6/a.pdf"
        let otherRepo = "https://raw.githubusercontent.com/other/ChinaTextbook/\(remoteSha)/%E5%B0%8F%E5%AD%A6/%E8%AF%AD%E6%96%87/a.pdf"
        // 仓库一更新提交号就变：同一个文件按仓库 + 路径认
        XCTAssertTrue(RemoteCatalogEngine.isSameRemoteFile(pinnedUrl, pinnedAgain))
        // 一边按提交号固定、一边是分支名：分支名只占一段，去掉再比（接口给的是没编码的中文）
        XCTAssertTrue(RemoteCatalogEngine.isSameRemoteFile(pinnedUrl, byBranch))
        XCTAssertTrue(RemoteCatalogEngine.isSameRemoteFile(byBranch, pinnedUrl))
        XCTAssertFalse(RemoteCatalogEngine.isSameRemoteFile(pinnedUrl, otherFile))
        XCTAssertFalse(RemoteCatalogEngine.isSameRemoteFile(pinnedUrl, otherRepo))
        // 其他地址：去掉 # 后面部分后完全相同才算同一个
        XCTAssertTrue(RemoteCatalogEngine.isSameRemoteFile("https://example.com/a.pdf#top", "https://example.com/a.pdf"))
        XCTAssertFalse(RemoteCatalogEngine.isSameRemoteFile("https://example.com/a.pdf", "https://example.com/b.pdf"))
        XCTAssertFalse(RemoteCatalogEngine.isSameRemoteFile("", "https://example.com/a.pdf"))
        XCTAssertFalse(RemoteCatalogEngine.isSameRemoteFile("https://example.com/a.pdf", ""))
        XCTAssertFalse(RemoteCatalogEngine.isSameRemoteFile(pinnedUrl, "https://example.com/a.pdf"))
    }

    // iOS 端补充的边界用例
    func testIsSameRemoteFileEdgeCases() {
        XCTAssertTrue(RemoteCatalogEngine.isSameRemoteFile(pinnedUrl, pinnedUrl))
        // 两边都是分支名：分支不同就不是同一份
        XCTAssertFalse(RemoteCatalogEngine.isSameRemoteFile(
            "https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/master/小学/语文/a.pdf",
            "https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/main/小学/语文/a.pdf"
        ))
        // 地址里的 + 是字面的加号，不是空格：%2B 和 + 是同一个路径
        XCTAssertTrue(RemoteCatalogEngine.isSameRemoteFile(
            "https://raw.githubusercontent.com/o/r/main/a+b.pdf",
            "https://raw.githubusercontent.com/o/r/main/a%2Bb.pdf"
        ))
        // 解码不了的编码原样比较
        XCTAssertTrue(RemoteCatalogEngine.isSameRemoteFile(
            "https://raw.githubusercontent.com/o/r/\(remoteSha)/a%zz.pdf",
            "https://raw.githubusercontent.com/o/r/\(remoteOtherSha)/a%zz.pdf"
        ))
        // 首尾空白不算
        XCTAssertTrue(RemoteCatalogEngine.isSameRemoteFile(" https://example.com/a.pdf ", "https://example.com/a.pdf"))
        // # 以外的部分必须完全相同
        XCTAssertFalse(RemoteCatalogEngine.isSameRemoteFile("https://example.com/a.pdf?x=1", "https://example.com/a.pdf"))
        XCTAssertFalse(RemoteCatalogEngine.isSameRemoteFile("https://example.com/a.pdf", "https://example.org/a.pdf"))
        XCTAssertFalse(RemoteCatalogEngine.isSameRemoteFile("", ""))
        XCTAssertFalse(RemoteCatalogEngine.isSameRemoteFile("   ", "https://example.com/a.pdf"))
    }

    func testFindItemTaskPrefersSourceUrlThenLegacyFileName() {
        let item = RemoteCatalogItem(name: "语文三年级上册.pdf", url: pinnedUrl, kind: "pdf")
        let byUrl = remoteTask(
            "t_url",
            fileName: "随便叫什么.pdf",
            sourceUrl: "https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/\(remoteOtherSha)/%E5%B0%8F%E5%AD%A6/%E8%AF%AD%E6%96%87/a.pdf"
        )
        let legacy = remoteTask("t_legacy", fileName: "语文三年级上册.pdf", status: "ready")
        let unrelated = remoteTask("t_other", fileName: "数学.pdf", sourceUrl: "https://example.com/math.pdf", status: "ready")
        // 先按下载地址找；找不到再按文件名找（v1.6.1 及更早建的任务没记下载地址）
        XCTAssertEqual(RemoteCatalogEngine.findItemTask(tasks: [unrelated, legacy, byUrl], item: item)?.id, "t_url")
        XCTAssertEqual(RemoteCatalogEngine.findItemTask(tasks: [unrelated, legacy], item: item)?.id, "t_legacy")
        XCTAssertNil(RemoteCatalogEngine.findItemTask(tasks: [unrelated], item: item))
        XCTAssertNil(RemoteCatalogEngine.findItemTask(tasks: [], item: item))
        // 记了别的地址的任务，即使文件名相同也不算
        let sameNameOtherUrl = remoteTask("t_x", fileName: "语文三年级上册.pdf", sourceUrl: "https://example.com/语文三年级上册.pdf")
        XCTAssertNil(RemoteCatalogEngine.findItemTask(tasks: [sameNameOtherUrl], item: item))
    }

    func testItemStateCoversEveryStep() {
        typealias State = RemoteCatalogEngine.ItemState
        XCTAssertEqual(RemoteCatalogEngine.itemState(task: nil, fileExists: false), State.notDownloaded)
        let expectations: [(String, State)] = [
            ("downloading", .downloading),
            ("download_failed", .downloadFailed),
            ("pending", .recognizing),
            ("ocr", .recognizing),
            ("splitting", .recognizing),
            ("importing", .recognizing),
            ("ready", .recognized),
            ("done", .recognized),
            ("failed", .recognizeFailed),
            ("downloaded", .downloaded),
            ("cancelled", .downloaded)
        ]
        for (status, expected) in expectations {
            let task = remoteTask("t", sourceUrl: "https://example.com/a.pdf", status: status)
            // 课文已经存在任务里：ready / done 时 PDF 不在了也算已识别
            let fileExists = status != "ready" && status != "done"
            XCTAssertEqual(RemoteCatalogEngine.itemState(task: task, fileExists: fileExists), expected, status)
        }
        // 识别失败、PDF 不在了、又有下载地址：要重新下载
        let failed = remoteTask("t", sourceUrl: "https://example.com/a.pdf", status: "failed")
        XCTAssertEqual(RemoteCatalogEngine.itemState(task: failed, fileExists: false), State.fileMissing)
        // 识别失败但 PDF 还在：识别失败（重试识别用本机的 PDF）
        XCTAssertEqual(RemoteCatalogEngine.itemState(task: failed, fileExists: true), State.recognizeFailed)
        // 本机选的文件没有下载地址，PDF 不在了也只能按识别失败处理
        XCTAssertEqual(RemoteCatalogEngine.itemState(task: remoteTask("t", status: "failed"), fileExists: false), State.recognizeFailed)
        XCTAssertEqual(
            RemoteCatalogEngine.itemState(task: remoteTask("t", sourceUrl: "  ", status: "failed"), fileExists: false),
            State.recognizeFailed
        )
    }

    func testIsDownloadedCountsEveryStepAfterDownload() {
        typealias State = RemoteCatalogEngine.ItemState
        for state in [State.downloaded, .recognizing, .recognized, .recognizeFailed] {
            XCTAssertTrue(RemoteCatalogEngine.isDownloaded(state), "\(state)")
        }
        for state in [State.notDownloaded, .downloading, .downloadFailed, .fileMissing] {
            XCTAssertFalse(RemoteCatalogEngine.isDownloaded(state), "\(state)")
        }
    }

    // MARK: 目录列表的显示内容（与 Android 端的 RemoteCatalogScreen 一致）

    func testItemPresentationMatchesAndroidWording() {
        typealias State = RemoteCatalogEngine.ItemState

        let fresh = RemoteCatalogEngine.itemPresentation(state: .notDownloaded, percent: 0)
        XCTAssertEqual(fresh.badge, "下载")
        XCTAssertEqual(fresh.badgeStyle, .plain)
        XCTAssertEqual(fresh.dialogTitle, "下载教材")
        XCTAssertEqual(fresh.actions, [.downloadOnly, .downloadAndRecognize])

        XCTAssertEqual(RemoteCatalogEngine.itemPresentation(state: .downloading, percent: 0).badge, "等待下载")
        // 已经开始收到数据、但算不出百分比的（服务器没给总长度）：「下载中…」，不算排队
        XCTAssertEqual(RemoteCatalogEngine.itemPresentation(state: .downloading, percent: 0, started: true).badge, "下载中…")
        XCTAssertEqual(RemoteCatalogEngine.itemPresentation(state: .downloading, percent: 45, started: true).badge, "下载中 45%")
        let downloading = RemoteCatalogEngine.itemPresentation(state: .downloading, percent: 45)
        XCTAssertEqual(downloading.badge, "下载中 45%")
        XCTAssertEqual(downloading.badgeStyle, .plain)
        XCTAssertEqual(downloading.dialogTitle, "正在下载")
        XCTAssertEqual(downloading.actions, [.view])

        // 下载完成之后，识别的每一步都一直显示「已下载」
        let downloaded = RemoteCatalogEngine.itemPresentation(state: .downloaded, percent: 100)
        XCTAssertEqual(downloaded.badge, "已下载")
        XCTAssertEqual(downloaded.badgeStyle, .success)
        XCTAssertEqual(downloaded.dialogTitle, "已经下载过")
        XCTAssertEqual(downloaded.actions, [.startRecognize])

        let recognizing = RemoteCatalogEngine.itemPresentation(state: .recognizing, percent: 100)
        XCTAssertEqual(recognizing.badge, "已下载")
        XCTAssertEqual(recognizing.badgeStyle, .success)
        XCTAssertEqual(recognizing.dialogTitle, "正在识别")
        XCTAssertEqual(recognizing.actions, [.view])

        let recognized = RemoteCatalogEngine.itemPresentation(state: .recognized, percent: 100)
        XCTAssertEqual(recognized.badge, "已下载")
        XCTAssertEqual(recognized.dialogTitle, "已经识别过")
        XCTAssertEqual(recognized.actions, [.view])

        let recognizeFailed = RemoteCatalogEngine.itemPresentation(state: .recognizeFailed, percent: 100)
        XCTAssertEqual(recognizeFailed.badge, "已下载")
        XCTAssertEqual(recognizeFailed.badgeStyle, .success)
        XCTAssertEqual(recognizeFailed.dialogTitle, "识别没有完成")
        XCTAssertEqual(recognizeFailed.actions, [.retryRecognize])

        let downloadFailed = RemoteCatalogEngine.itemPresentation(state: .downloadFailed, percent: 0)
        XCTAssertEqual(downloadFailed.badge, "下载失败")
        XCTAssertEqual(downloadFailed.badgeStyle, .danger)
        XCTAssertEqual(downloadFailed.dialogTitle, "下载没有完成")
        XCTAssertEqual(downloadFailed.actions, [.redownload, .delete])

        let fileMissing = RemoteCatalogEngine.itemPresentation(state: .fileMissing, percent: 0)
        XCTAssertEqual(fileMissing.badge, "需重新下载")
        XCTAssertEqual(fileMissing.badgeStyle, .danger)
        XCTAssertEqual(fileMissing.dialogTitle, "PDF 文件不在了")
        XCTAssertEqual(fileMissing.actions, [.redownload, .delete])

        // 下载中的标记：百分之几
        XCTAssertEqual(RemoteCatalogEngine.itemPresentation(state: State.downloading, percent: 100).badge, "下载中 100%")
    }

    func testItemDetailJoinsSizeAndStepDescription() {
        typealias State = RemoteCatalogEngine.ItemState
        // 没下载过：只有大小
        XCTAssertEqual(
            RemoteCatalogEngine.itemDetail(size: 10_926_278, localBytes: 0, state: .notDownloaded, task: nil, percent: 0),
            "10.4 MB"
        )
        XCTAssertEqual(RemoteCatalogEngine.itemDetail(size: 0, localBytes: 0, state: .notDownloaded, task: nil, percent: 0), "")
        // 下载中：等待 / 正在下载
        let downloading = remoteTask("d", sourceUrl: "https://example.com/a.pdf", status: "downloading")
        XCTAssertEqual(
            RemoteCatalogEngine.itemDetail(size: 10_926_278, localBytes: 500, state: .downloading, task: downloading, percent: 0),
            "10.4 MB · 等待下载…"
        )
        // 已经开始收到数据、但算不出百分比的：「正在下载…」
        XCTAssertEqual(
            RemoteCatalogEngine.itemDetail(size: 10_926_278, localBytes: 500, state: .downloading, task: downloading, percent: 0, started: true),
            "10.4 MB · 正在下载…"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.itemDetail(size: 10_926_278, localBytes: 500, state: .downloading, task: downloading, percent: 45),
            "10.4 MB · 正在下载… 45%"
        )
        // 目录没给大小、已经下载过的：用本机文件的大小
        let downloaded = remoteTask("o", sourceUrl: "https://example.com/a.pdf", status: "downloaded", progress: 100)
        XCTAssertEqual(
            RemoteCatalogEngine.itemDetail(size: 0, localBytes: 2_048_000, state: .downloaded, task: downloaded, percent: 100),
            "2.0 MB · 已下载，还没有识别课文"
        )
        let recognizing = remoteTask("r", sourceUrl: "https://example.com/a.pdf", status: "ocr")
        XCTAssertEqual(
            RemoteCatalogEngine.itemDetail(size: 0, localBytes: 2_048_000, state: .recognizing, task: recognizing, percent: 100),
            "2.0 MB · 正在识别文字…"
        )
        let recognized = remoteTask("k", sourceUrl: "https://example.com/a.pdf", status: "ready", lessons: 2)
        XCTAssertEqual(
            RemoteCatalogEngine.itemDetail(size: 0, localBytes: 2_048_000, state: .recognized, task: recognized, percent: 100),
            "2.0 MB · 找到 2 篇课文"
        )
        // 失败：给家长看的原因
        let downloadFailed = remoteTask(
            "f", sourceUrl: "https://example.com/a.pdf", status: "download_failed", error: "文件不存在（404），可能已经从目录里移走了。"
        )
        XCTAssertEqual(
            RemoteCatalogEngine.itemDetail(size: 10_926_278, localBytes: 0, state: .downloadFailed, task: downloadFailed, percent: 0),
            "10.4 MB · 文件不存在（404），可能已经从目录里移走了。"
        )
        let recognizeFailed = remoteTask("g", sourceUrl: "https://example.com/a.pdf", status: "failed", error: "识别没有完成：网络超时")
        XCTAssertEqual(
            RemoteCatalogEngine.itemDetail(size: 0, localBytes: 2_048_000, state: .recognizeFailed, task: recognizeFailed, percent: 0),
            "2.0 MB · 识别没有完成：网络超时"
        )
        // 识别失败且 PDF 不在了：第二行是这一步的说明（标记是「需重新下载」），原因在弹窗里
        XCTAssertEqual(
            RemoteCatalogEngine.itemDetail(size: 0, localBytes: 0, state: State.fileMissing, task: recognizeFailed, percent: 0),
            "识别失败"
        )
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
        XCTAssertEqual(RemoteCatalogRepository.maxPdfBytes, 100 * 1024 * 1024)
    }

    // MARK: 下载的提示文案与重试规则（与 Android 端一致）

    func testRepositoryDownloadMessagesMatchAndroidWording() {
        XCTAssertEqual(RemoteCatalogRepository.downloadErrorMessage(status: 404), "文件不存在（404），可能已经从目录里移走了。")
        XCTAssertEqual(RemoteCatalogRepository.downloadErrorMessage(status: 403), "没有权限下载这个文件（403）。")
        XCTAssertEqual(RemoteCatalogRepository.downloadErrorMessage(status: 418), "下载失败（418），请稍后再试。")
        XCTAssertEqual(RemoteCatalogRepository.downloadErrorMessage(status: 500), "下载服务暂时不可用（500），请稍后再试。")
        XCTAssertEqual(RemoteCatalogRepository.downloadErrorMessage(status: 503), "下载服务暂时不可用（503），请稍后再试。")

        // 网络错误、超时、5xx、429 自动重试；4xx、空文件、超过 100 MB 不重试
        XCTAssertTrue(RemoteCatalogRepository.shouldRetry(status: 500))
        XCTAssertTrue(RemoteCatalogRepository.shouldRetry(status: 503))
        XCTAssertTrue(RemoteCatalogRepository.shouldRetry(status: 429))
        XCTAssertFalse(RemoteCatalogRepository.shouldRetry(status: 404))
        XCTAssertFalse(RemoteCatalogRepository.shouldRetry(status: 403))
        XCTAssertFalse(RemoteCatalogRepository.shouldRetry(status: 418))
        XCTAssertFalse(RemoteCatalogRepository.shouldRetry(status: 302))

        XCTAssertEqual(
            RemoteCatalogRepository.downloadFailure(status: 503),
            RemoteDownloadFailure(message: "下载服务暂时不可用（503），请稍后再试。", retryable: true)
        )
        XCTAssertEqual(RemoteCatalogRepository.downloadFailure(status: 429).retryable, true)
        XCTAssertEqual(
            RemoteCatalogRepository.downloadFailure(status: 404),
            RemoteDownloadFailure(message: "文件不存在（404），可能已经从目录里移走了。", retryable: false)
        )

        XCTAssertEqual(RemoteDownloadFailure.network.message, "下载失败：网络连接中断，请检查网络后再试。")
        XCTAssertTrue(RemoteDownloadFailure.network.retryable)
        XCTAssertEqual(RemoteDownloadFailure.emptyFile.message, "下载到的文件是空的，请换一个试试。")
        XCTAssertFalse(RemoteDownloadFailure.emptyFile.retryable)
        XCTAssertEqual(RemoteDownloadFailure.tooLarge.message, "这个 PDF 超过 100 MB，识别服务一次处理不了，请换一份更小的。")
        XCTAssertFalse(RemoteDownloadFailure.tooLarge.retryable)
    }

    func testRepositoryTurnsDownloadErrorsIntoFailures() {
        // 网络错误、超时、被取消（用户手动划掉 App 后系统补送的回调）：都是可以重试的网络失败
        XCTAssertEqual(RemoteCatalogRepository.downloadFailure(for: URLError(.networkConnectionLost)), .network)
        XCTAssertEqual(RemoteCatalogRepository.downloadFailure(for: URLError(.timedOut)), .network)
        XCTAssertEqual(RemoteCatalogRepository.downloadFailure(for: URLError(.cancelled)), .network)
        XCTAssertEqual(RemoteCatalogRepository.downloadFailure(for: URLError(.notConnectedToInternet)), .network)
        XCTAssertEqual(RemoteCatalogRepository.downloadFailure(for: URLError(.cannotConnectToHost)), .network)
        // 没带错误却也没拿到文件
        XCTAssertEqual(RemoteCatalogRepository.downloadFailure(for: nil), .incomplete)
        // 地址本身不对的：说明原因，不重试
        XCTAssertEqual(
            RemoteCatalogRepository.downloadFailure(for: URLError(.appTransportSecurityRequiresSecureConnection)),
            RemoteDownloadFailure(message: "系统不允许连接不加密的 http 地址，请换一个 https 的地址。", retryable: false)
        )
        XCTAssertEqual(
            RemoteCatalogRepository.downloadFailure(for: RemoteCatalogError.message("下载目录不对")),
            RemoteDownloadFailure(message: "下载目录不对", retryable: false)
        )
        // 读取目录用的说明不受影响
        XCTAssertEqual(RemoteCatalogRepository.describe(URLError(.cancelled)), "已取消")
    }

    func testRepositoryDownloadUrlOnlyAcceptsHttpWithHost() {
        XCTAssertEqual(RemoteCatalogRepository.downloadUrl(from: " https://example.com/a.pdf ")?.absoluteString, "https://example.com/a.pdf")
        XCTAssertEqual(RemoteCatalogRepository.downloadUrl(from: "http://example.com/a.pdf")?.scheme, "http")
        // 带中文的地址：补百分号编码
        XCTAssertEqual(RemoteCatalogRepository.downloadUrl(from: "https://example.com/目录/a.pdf")?.path, "/目录/a.pdf")
        XCTAssertNil(RemoteCatalogRepository.downloadUrl(from: "ftp://example.com/a.pdf"))
        XCTAssertNil(RemoteCatalogRepository.downloadUrl(from: "example.com/a.pdf"))
        XCTAssertNil(RemoteCatalogRepository.downloadUrl(from: "https:///a.pdf"))
        XCTAssertNil(RemoteCatalogRepository.downloadUrl(from: ""))
        XCTAssertNil(RemoteCatalogRepository.downloadUrl(from: "   "))
    }

    func testRepositoryBuildsUniqueTaskIdsAndCanonicalPdfPath() {
        XCTAssertEqual(RemoteCatalogRepository.newTaskId(taken: [], now: 100), "pdf_100")
        XCTAssertEqual(RemoteCatalogRepository.newTaskId(taken: ["pdf_100"], now: 100), "pdf_101")
        XCTAssertEqual(RemoteCatalogRepository.newTaskId(taken: ["pdf_100", "pdf_101"], now: 100), "pdf_102")
        XCTAssertEqual(RemoteCatalogRepository.newTaskId(taken: ["pdf_99"], now: 100), "pdf_100")
        // 保存位置与从「文档」选 PDF 建的任务同一套约定：<pdf_imports>/<任务 id>.pdf
        XCTAssertEqual(RemoteCatalogRepository.canonicalPdfPath(taskId: "pdf_7").hasSuffix("/pdf_imports/pdf_7.pdf"), true)
        XCTAssertEqual(
            RemoteCatalogRepository.pdfPath(in: URL(fileURLWithPath: "/tmp", isDirectory: true), taskId: "pdf_7"),
            "/tmp/pdf_7.pdf"
        )
        // 不存在的文件、空路径都算「不在」
        XCTAssertFalse(RemoteCatalogRepository.pdfFileExists(atPath: ""))
        XCTAssertFalse(RemoteCatalogRepository.pdfFileExists(atPath: "/no/such/readcraft/file.pdf"))
        XCTAssertEqual(RemoteCatalogRepository.pdfFileSize(atPath: ""), 0)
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
