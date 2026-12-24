import Foundation

/// 网络目录里的一项：GitHub 子目录或 PDF 文件（其他文件在解析时就跳过，界面不显示）
struct RemoteCatalogItem: Equatable {
    let name: String
    let url: String
    /// dir | pdf
    let kind: String
    /// PDF 的字节数；目录和没给大小的文件为 0
    var size: Int64 = 0
}

/// 一个目录地址解析出来的内容：标题、来源地址、条目。只放在内存里，不落盘
struct RemoteCatalogListing: Equatable {
    let title: String
    let sourceUrl: String
    let items: [RemoteCatalogItem]
}

/**
 * 网络目录的纯逻辑：地址规范化、GitHub tree 页面里嵌入的目录数据 → 条目、目录 JSON → 条目、
 * 字节数 → 大小文案、文件名 → 标签。
 * 不依赖界面和网络，便于单元测试；规则与 Android 端的 RemoteCatalogEngine 一致
 * （唯一的有意差别在 parseListing 里：索引的数组形式按设计文档支持，Android 端的实现漏了这一种）。
 * App 不内置任何教材目录；目录由用户自己添加，内容只在本机使用。
 */
enum RemoteCatalogEngine {
    /// 子目录
    static let kindDir = "dir"
    /// PDF 文件
    static let kindPdf = "pdf"

    /// GitHub 网页目录（tree 页面）的地址拆出来的定位信息：仓库、分支或提交、目录路径
    struct GithubWebRef: Equatable {
        let owner: String
        let repo: String
        /// 地址里写的分支名、提交号或 HEAD
        let ref: String
        /// 仓库里的目录路径，去掉首尾斜杠；仓库根是空串
        let path: String
    }

    // GitHub 网页目录：https://github.com/owner/repo/tree/branch/path（branch 里不带斜杠，与 Android 一致）
    private static let githubTreePattern = "^https?://github\\.com/([^/]+)/([^/]+?)(?:\\.git)?/tree/([^/]+)(?:/(.*))?$"
    // GitHub 仓库根：https://github.com/owner/repo
    private static let githubRepoPattern = "^https?://github\\.com/([^/]+)/([^/]+?)(?:\\.git)?/?$"
    // GitHub contents API：https://api.github.com/repos/owner/repo/contents/…
    private static let githubApiPattern = "^https?://api\\.github\\.com/repos/([^/]+)/([^/]+)/contents(/.*)?$"
    // GitHub tree 页面里嵌入目录数据的脚本块（属性的先后顺序不固定，两边都留出余地）
    private static let githubEmbeddedPattern = "<script[^>]*data-target=\"react-app\\.embeddedData\"[^>]*>([\\s\\S]*?)</script>"

    /// 路径段做百分号编码时原样保留的字符：字母、数字和 - _ . *（与 Android 端的 java.net.URLEncoder 一致）。
    /// 不能用系统的 alphanumerics：它把汉字也算作字母，中文路径就不会被编码
    private static let pathSegmentAllowed = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_*.")

    /**
     * 把用户粘贴的地址规范化：
     * - GitHub 仓库根 → 默认分支的 tree/HEAD 页面；
     * - GitHub 网页目录保持网页地址（直接读网页里嵌入的目录数据，不走有限流的 API）；
     * - GitHub API 地址和其他 http(s) 地址原样保留；
     * - 不合法返回 nil
     */
    static func normalizeSourceUrl(_ raw: String) -> String? {
        let url = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = url.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return nil }

        if let groups = matchGroups(githubRepoPattern, url), groups.count >= 3 {
            return "https://github.com/\(groups[1])/\(groups[2])/tree/HEAD"
        }
        return url
    }

    /// 是不是 GitHub 网页目录（tree 页面）；是的话返回仓库、分支和路径
    static func parseGithubWebUrl(_ url: String) -> GithubWebRef? {
        guard let groups = matchGroups(githubTreePattern, url.trimmingCharacters(in: .whitespacesAndNewlines)),
              groups.count >= 4 else { return nil }
        let rawPath = groups.count > 4 ? groups[4] : ""
        return GithubWebRef(
            owner: groups[1],
            repo: groups[2],
            ref: groups[3],
            path: rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        )
    }

    /// 是不是 GitHub contents API 的地址（api.github.com/repos/…/contents/…）
    static func isGithubApiUrl(_ url: String) -> Bool {
        matchGroups(githubApiPattern, url.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
    }

    /**
     * 解析 GitHub tree 页面里嵌入的目录数据（data-target="react-app.embeddedData" 的脚本块里的 JSON）。
     * 子目录的网页地址和 PDF 的下载地址用「仓库 + 当前提交」拼出来：之后逐层进入、下载都固定在同一个提交上。
     * 网页里没有文件大小，所以 size 为 0（界面不显示大小）。
     * 页面里没有这段数据、数据读不出来，或 sourceUrl 不是 GitHub 网页目录时返回 nil
     */
    static func parseGithubTreeHtml(_ html: String, sourceUrl: String) -> RemoteCatalogListing? {
        guard let webRef = parseGithubWebUrl(sourceUrl) else { return nil }
        guard let groups = matchGroups(githubEmbeddedPattern, html), groups.count > 1,
              let root = jsonObject(fromJsonText: htmlUnescape(groups[1])) else { return nil }
        guard let payload = root["payload"] as? [String: Any],
              let route = payload["codeViewTreeRoute"] as? [String: Any] else { return nil }

        // 分支/提交：优先用页面给的当前提交号，其次 refInfo 里的名字，最后地址里写的那一个
        let refInfo = route["refInfo"] as? [String: Any]
        let ref = optionalString(refInfo?["currentOid"]) ?? optionalString(refInfo?["name"]) ?? webRef.ref

        var items: [RemoteCatalogItem] = []
        let tree = route["tree"] as? [String: Any]
        for element in (tree?["items"] as? [Any]) ?? [] {
            guard let obj = element as? [String: Any] else { continue }
            let name = stringField(obj["name"])
            let path = stringField(obj["path"])
            let type = stringField(obj["contentType"])
            if name.isEmpty || path.isEmpty { continue }
            let encodedPath = encodePath(path)
            if type == "directory" {
                items.append(RemoteCatalogItem(
                    name: name,
                    url: "https://github.com/\(webRef.owner)/\(webRef.repo)/tree/\(ref)/\(encodedPath)",
                    kind: kindDir
                ))
            } else if type == "file", name.lowercased().hasSuffix(".pdf") {
                items.append(RemoteCatalogItem(
                    name: name,
                    url: "https://raw.githubusercontent.com/\(webRef.owner)/\(webRef.repo)/\(ref)/\(encodedPath)",
                    kind: kindPdf
                ))
            }
        }

        // 标题：地址里路径的最后一段 → refInfo 里的名字（仓库根没有路径；tree/HEAD 的 40 位提交号不当标题）→ 主机名
        let refName = optionalString(refInfo?["name"]) ?? ""
        let cleanRefName = refName.range(of: "^[0-9a-fA-F]{40}$", options: .regularExpression) != nil ? "" : refName
        let title = lastPathSegment(webRef.path) ?? (cleanRefName.isEmpty ? nil : cleanRefName) ?? hostOf(sourceUrl)
        return RemoteCatalogListing(title: title, sourceUrl: sourceUrl, items: items)
    }

    /// 解析目录 JSON：GitHub contents API 返回的数组，或 JSON 索引（{"name": "...", "items": [...]}，或直接的数组 [...]）。
    /// GitHub 网页目录不在这里解析，见 parseGithubTreeHtml；不是这些格式时返回 nil
    static func parseListing(_ json: String, sourceUrl: String) -> RemoteCatalogListing? {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var items: [RemoteCatalogItem] = []
        var title = ""
        if let array = root as? [Any] {
            // 顶层数组有两种：GitHub contents API 的返回（每一项都带 type），或 JSON 索引的数组形式（title / name + url）。
            // 按每一项有没有 type 来区分。
            // 注意：Android 端目前把顶层数组一律当成 GitHub 的返回，索引的数组形式会被整组跳过，
            // 与设计文档第 2 节和它自己的单测不符；这里按设计文档来
            for element in array {
                guard let obj = element as? [String: Any] else { continue }
                let type = stringField(obj["type"])
                if type.isEmpty {
                    if let item = indexItem(obj) {
                        items.append(item)
                    }
                    continue
                }
                let name = stringField(obj["name"])
                let url = stringField(obj["url"])
                if name.isEmpty || url.isEmpty { continue }
                if type == kindDir {
                    items.append(RemoteCatalogItem(name: name, url: url, kind: kindDir))
                } else if type == "file", name.lowercased().hasSuffix(".pdf") {
                    // 下载地址没给（null、空串）时退回接口地址
                    let download = stringField(obj["download_url"])
                    items.append(RemoteCatalogItem(
                        name: name,
                        url: download.isEmpty ? url : download,
                        kind: kindPdf,
                        size: longField(obj["size"])
                    ))
                }
            }
        } else if let obj = root as? [String: Any] {
            title = optionalString(obj["name"]) ?? optionalString(obj["title"]) ?? ""
            guard let array = obj["items"] as? [Any] else { return nil }
            for element in array {
                if let row = element as? [String: Any], let item = indexItem(row) {
                    items.append(item)
                }
            }
        } else {
            return nil
        }
        // 索引没写名字：用来源地址的主机名
        return RemoteCatalogListing(
            title: title.isEmpty ? hostOf(sourceUrl) : title,
            sourceUrl: sourceUrl,
            items: items
        )
    }

    /// 地址里的主机名；地址不合法时为空串
    static func hostOf(_ url: String) -> String {
        guard let host = URL(string: url)?.host, !host.isEmpty else { return "" }
        return host
    }

    /// 文件大小：1 MB 起显示一位小数，1 KB 起显示整数 KB，再小的显示字节数，0 或未知不显示
    static func displaySize(_ bytes: Int64) -> String {
        if bytes >= 1024 * 1024 {
            // 不跟随系统语言的小数点（Android 测试断言的也是「10.4 MB」）
            return String(format: "%.1f MB", Double(bytes) / 1024.0 / 1024.0)
        }
        if bytes >= 1024 {
            return "\(bytes / 1024) KB"
        }
        if bytes > 0 {
            return "\(bytes) B"
        }
        return ""
    }

    /// 文件名 → 文章标签（与从「文档」选 PDF 用的是同一套规则）
    static func tagFor(fileName: String) -> String {
        PdfImportEngine.tagFromFileName(fileName)
    }

    // MARK: - 下载与识别的每一步：下载过一次的 PDF 不再下载第二次
    // 规则与 Android 端的 RemoteCatalogEngine 逐条对应（isSameRemoteFile / findItemTask / itemState / isDownloaded），
    // 两边的测试断言相同。

    /// GitHub 的文件下载地址：raw.githubusercontent.com/owner/repo/<分支或提交号>/路径
    private static let githubRawPattern = "^https?://raw\\.githubusercontent\\.com/([^/]+)/([^/]+)(?:/(.*))?$"

    /// GitHub raw 地址拆出来的部分：path 已经去掉提交号、逐段解码
    private struct GithubRawFile: Equatable {
        let owner: String
        let repo: String
        let path: String
        let pinnedByCommit: Bool
    }

    /**
     * 两个地址是不是同一份远程文件。
     * - 都是 GitHub raw 地址：只看仓库和路径。按提交号固定的地址（目录页面给的都是这种）去掉提交号再比；
     *   另一边是分支名（接口或 JSON 索引给的）时，分支名只占一段，去掉这一段再比；
     * - 其他地址：去掉 # 后面部分后完全相同才算同一个；任一为空则不是。
     */
    static func isSameRemoteFile(_ a: String, _ b: String) -> Bool {
        let ua = a.trimmingCharacters(in: .whitespacesAndNewlines)
        let ub = b.trimmingCharacters(in: .whitespacesAndNewlines)
        if ua.isEmpty || ub.isEmpty { return false }
        let fileA = githubRawFile(ua)
        let fileB = githubRawFile(ub)
        if let first = fileA, let second = fileB {
            // 仓库相同（owner、repo 不分大小写）
            if first.owner.caseInsensitiveCompare(second.owner) != .orderedSame { return false }
            if first.repo.caseInsensitiveCompare(second.repo) != .orderedSame { return false }
            if first.path == second.path { return true }
            // 路径不同：只有一边带提交号时，去掉另一边的分支名再比
            if first.pinnedByCommit == second.pinnedByCommit { return false }
            let pinned = first.pinnedByCommit ? first : second
            let branched = first.pinnedByCommit ? second : first
            return textAfterFirstSlash(branched.path) == pinned.path
        }
        if fileA != nil || fileB != nil { return false }
        return textBeforeHash(ua) == textBeforeHash(ub)
    }

    private static func githubRawFile(_ url: String) -> GithubRawFile? {
        guard let groups = matchGroups(githubRawPattern, url), groups.count >= 3 else { return nil }
        let rest = groups.count > 3 ? groups[3] : ""
        let segments = rest.split(separator: "/").filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // 接口或 JSON 索引给的地址第一段是分支名；目录页面给的按 40 位提交号固定
        let pinned = segments.first.map { isCommitSha(String($0)) } ?? false
        let pathSegments = pinned ? segments.dropFirst() : segments[...]
        let path = pathSegments.map { decodePathSegment(String($0)) }.joined(separator: "/")
        return GithubRawFile(owner: groups[1], repo: groups[2], path: path, pinnedByCommit: pinned)
    }

    /// 是不是 40 位提交号
    private static func isCommitSha(_ text: String) -> Bool {
        text.range(of: "^[0-9a-fA-F]{40}$", options: .regularExpression) != nil
    }

    /// 路径段做百分号解码；解码不了的原样用。地址里的 + 是字面的加号，不是空格，所以原样保留
    private static func decodePathSegment(_ segment: String) -> String {
        segment.removingPercentEncoding ?? segment
    }

    /**
     * 目录里的这一项对应的识别任务（一份 PDF 一条，重新下载、重试都复用它），列表里新的在前：
     * 先按下载地址找；旧版本建的任务（和本机选的文件）没记地址，找不到再按文件名找
     */
    static func findItemTask(tasks: [PdfImportTask], item: RemoteCatalogItem) -> PdfImportTask? {
        let byUrl = tasks.first { task in
            !task.sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && isSameRemoteFile(task.sourceUrl, item.url)
        }
        if let byUrl = byUrl { return byUrl }
        return tasks.first { task in
            task.sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && task.fileName == item.name
        }
    }

    /** 目录里一项处在哪一步（与 Android 的 NOT_DOWNLOADED / DOWNLOADING / … 一一对应） */
    enum ItemState: Equatable {
        case notDownloaded
        case downloading
        case downloaded
        case recognizing
        case recognized
        case recognizeFailed
        case downloadFailed
        case fileMissing
    }

    /**
     * 一项现在处在哪一步。fileExists：任务的 PDF 还在不在（存在且不是空的）。
     * 识别失败且 PDF 不在了、又有下载地址时是 fileMissing（要重新下载）；
     * 本机选的文件没有下载地址，只能删除记录，按识别失败处理。
     */
    static func itemState(task: PdfImportTask?, fileExists: Bool) -> ItemState {
        guard let task = task else { return .notDownloaded }
        switch task.status {
        case "downloading": return .downloading
        case "download_failed": return .downloadFailed
        case "failed" where !fileExists && !task.sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            return .fileMissing
        case "pending", "ocr", "splitting", "importing": return .recognizing
        case "ready", "done": return .recognized
        case "failed": return .recognizeFailed
        default: return .downloaded
        }
    }

    /// PDF 已经在这台设备上（之后识别的每一步都算已下载）；数「已下载 N/M」用
    static func isDownloaded(_ state: ItemState) -> Bool {
        [.downloaded, .recognizing, .recognized, .recognizeFailed].contains(state)
    }

    /// 识别失败的原因：有些原因本身已经写着「识别没有完成：」，标题就是这句话时把它去掉，免得重复两遍
    static func recognizeFailureReason(_ error: String) -> String {
        error.hasPrefix("识别没有完成：") ? String(error.dropFirst("识别没有完成：".count)) : error
    }

    /// 目录弹窗里对识别失败的完整说法：原因里没有「识别没有完成」时补上
    static func recognizeFailureDetail(_ error: String) -> String {
        let text = error.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("识别没有完成") { return text }
        return "识别没有完成：" + (text.isEmpty ? "请再试一次。" : text)
    }

    // MARK: - 目录列表的显示内容（纯逻辑，与 Android 端的 RemoteCatalogScreen 一致）

    /// 目录列表里一项的显示内容与可做的操作
    struct ItemPresentation: Equatable {
        /// 右侧标记的样式：plain 是主色文字（与 Android 一致，不带底色）
        enum BadgeStyle: Equatable { case plain, success, danger }
        /// 点开后能做的操作（都不含「取消」）
        enum Action: Hashable {
            case downloadOnly, downloadAndRecognize, view, startRecognize, retryRecognize, redownload, delete
        }
        /// 右侧标记的文字
        let badge: String
        let badgeStyle: BadgeStyle
        /// 点开后弹窗的标题
        let dialogTitle: String
        let actions: [Action]
    }

    /** 右侧标记、弹窗标题和操作。标记是自动的：没下载过「下载」→「下载中 45%」/「等待下载」→ 绿色「已下载」，失败是红色。
     * started：已经开始收到数据。排队时（刚点下载、等着自动重试）是「等待下载」；已经开始了但还算不出百分比的
     * （服务器没给总长度）是「下载中…」，免得整个下载过程都显示成在排队 */
    static func itemPresentation(state: ItemState, percent: Int, started: Bool = false) -> ItemPresentation {
        switch state {
        case .notDownloaded:
            return ItemPresentation(badge: "下载", badgeStyle: .plain, dialogTitle: "下载教材", actions: [.downloadOnly, .downloadAndRecognize])
        case .downloading:
            let badge = percent > 0 ? "下载中 \(percent)%" : (started ? "下载中…" : "等待下载")
            return ItemPresentation(badge: badge, badgeStyle: .plain, dialogTitle: "正在下载", actions: [.view])
        case .downloaded:
            return ItemPresentation(badge: "已下载", badgeStyle: .success, dialogTitle: "已经下载过", actions: [.startRecognize])
        case .recognizing:
            return ItemPresentation(badge: "已下载", badgeStyle: .success, dialogTitle: "正在识别", actions: [.view])
        case .recognized:
            return ItemPresentation(badge: "已下载", badgeStyle: .success, dialogTitle: "已经识别过", actions: [.view])
        case .recognizeFailed:
            return ItemPresentation(badge: "已下载", badgeStyle: .success, dialogTitle: "识别没有完成", actions: [.retryRecognize])
        case .downloadFailed:
            return ItemPresentation(badge: "下载失败", badgeStyle: .danger, dialogTitle: "下载没有完成", actions: [.redownload, .delete])
        case .fileMissing:
            return ItemPresentation(badge: "需重新下载", badgeStyle: .danger, dialogTitle: "PDF 文件不在了", actions: [.redownload, .delete])
        }
    }

    /**
     * 列表每一行的第二行：大小 + 这一步的说明，用「 · 」连起来（没有的不显示）。
     * 目录没给大小（size 为 0）、但已经下载过的，用本机文件的大小 localBytes
     */
    static func itemDetail(
        size: Int64,
        localBytes: Int64,
        state: ItemState,
        task: PdfImportTask?,
        percent: Int,
        started: Bool = false
    ) -> String {
        let bytes = size > 0 ? size : ((task != nil && state != .notDownloaded && state != .downloading) ? localBytes : 0)
        let status: String
        switch state {
        case .notDownloaded:
            status = ""
        case .downloading:
            status = percent > 0 ? "正在下载… \(percent)%" : (started ? "正在下载…" : "等待下载…")
        case .downloadFailed, .recognizeFailed:
            status = task?.error ?? ""
        default:
            status = task.map { PdfImportEngine.taskStatusLabel($0) } ?? ""
        }
        return [displaySize(bytes), status].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// `#` 前面的部分；没有 `#` 就是整段
    private static func textBeforeHash(_ text: String) -> String {
        guard let hash = text.firstIndex(of: "#") else { return text }
        return String(text[..<hash])
    }

    /// 第一个 `/` 后面的部分；没有 `/` 就是空串
    private static func textAfterFirstSlash(_ text: String) -> String {
        guard let slash = text.firstIndex(of: "/") else { return "" }
        return String(text[text.index(after: slash)...])
    }

    // MARK: - 内部工具

    /// JSON 索引里的一个条目：title（或 name）+ url，只收 PDF。缺标题、缺地址或不是 PDF 的返回 nil
    private static func indexItem(_ row: [String: Any]) -> RemoteCatalogItem? {
        guard let name = optionalString(row["title"]) ?? optionalString(row["name"]),
              let url = optionalString(row["url"]),
              url.lowercased().hasSuffix(".pdf") else { return nil }
        return RemoteCatalogItem(name: name, url: url, kind: kindPdf, size: longField(row["size"]))
    }

    /// JSON 文本 → 对象；不是合法 JSON，或者顶层不是对象时返回 nil
    private static func jsonObject(fromJsonText text: String) -> [String: Any]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return root as? [String: Any]
    }

    /// 网页脚本块里的 HTML 实体还原成字符：脚本块是嵌在网页里的，写成 &quot; 这类实体时先还原才能当 JSON 读
    /// （与 Android 端的处理和顺序一致）。&amp; 放在最后还原：文件名里本来就写着「&amp;」这类文字时不会被重复还原
    private static func htmlUnescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    /// 仓库里的目录/文件路径 → 地址里的写法：逐段做百分号编码，空的段去掉（与 Android 端的 URLEncoder 一致）
    private static func encodePath(_ path: String) -> String {
        path.split(separator: "/", omittingEmptySubsequences: true)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { String($0).addingPercentEncoding(withAllowedCharacters: pathSegmentAllowed) ?? String($0) }
            .joined(separator: "/")
    }

    /// 目录路径的最后一段（还原百分号编码）；仓库根没有路径时返回 nil
    private static func lastPathSegment(_ path: String) -> String? {
        guard let last = path.split(separator: "/", omittingEmptySubsequences: true).last else { return nil }
        let text = String(last).removingPercentEncoding ?? String(last)
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    /// 用正则匹配整段文本，返回各个捕获组（第 0 组是整段）；没匹配到返回 nil。
    /// 没参与匹配的组按空串处理，与 Kotlin 的 groupValues 一致
    private static func matchGroups(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)
        guard let match = regex.firstMatch(in: text, options: [], range: range) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            let groupRange = match.range(at: index)
            return groupRange.location == NSNotFound ? "" : nsText.substring(with: groupRange)
        }
    }

    /// JSON 字段的「字面文本」：字符串原样返回；数字、布尔返回它们在 JSON 里的写法；
    /// null、对象、数组、没给 → nil（与 kotlinx 的 JsonPrimitive.contentOrNull 一致）
    private static func literalText(_ value: Any?) -> String? {
        if let text = value as? String { return text }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        return nil
    }

    /// 按文本读取字段并去掉首尾空白
    private static func stringField(_ value: Any?) -> String {
        (literalText(value) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 按文本读取字段：空白的当作没给
    private static func optionalString(_ value: Any?) -> String? {
        let text = stringField(value)
        return text.isEmpty ? nil : text
    }

    /// 按整数读取字段：数字或整数字符串都行；小数、布尔、null、没给一律当作 0
    private static func longField(_ value: Any?) -> Int64 {
        guard let text = literalText(value) else { return 0 }
        return Int64(text) ?? 0
    }
}
