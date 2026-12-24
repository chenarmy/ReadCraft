import Foundation

/// 网络目录相关的错误：附带的文字就是给家长看的提示
enum RemoteCatalogError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

/**
 * 一次下载为什么失败：给家长看的原因，以及要不要自动重试。
 * 网络错误、超时、5xx、429 自动重试（最多再试 2 次）；4xx、空文件、超过 100 MB 不重试。与 Android 端一致。
 */
struct RemoteDownloadFailure: Equatable {
    let message: String
    let retryable: Bool

    static let network = RemoteDownloadFailure(message: "下载失败：网络连接中断，请检查网络后再试。", retryable: true)
    static let emptyFile = RemoteDownloadFailure(message: "下载到的文件是空的，请换一个试试。", retryable: false)
    static let tooLarge = RemoteDownloadFailure(message: "这个 PDF 超过 100 MB，识别服务一次处理不了，请换一份更小的。", retryable: false)
    /// 下载好了却没能放进 App 的目录（比如存储空间不够）
    static let notSaved = RemoteDownloadFailure(message: "下载的文件没能保存下来，请稍后再试。", retryable: false)
    /// 下载任务没带错误地结束，文件却没交到我们手里
    static let incomplete = RemoteDownloadFailure(message: "下载没有完成，请稍后再试。", retryable: false)
}

/**
 * 读取用户添加的网络目录，并把选中的 PDF 交给后台下载。
 * 地址不合法、网络失败、GitHub 限流都转成给家长看的提示。
 * 目录和文件都由第三方提供，App 不内置任何教材目录。
 * 下载本身在 RemotePdfDownloader（后台 URLSession）里做；这里只负责记录：开始下载（建记录）、重新下载（复用记录）、删除。
 */
final class RemoteCatalogRepository: @unchecked Sendable {
    static let shared = RemoteCatalogRepository()

    /// 识别服务一次处理不了的 PDF 大小上限；超过的不下载
    static let maxPdfBytes: Int64 = 100 * 1024 * 1024

    /// 地址里不用编码的字符：RFC 3986 的保留字、非保留字和 %（已经编码过的部分原样保留）
    private static let urlAllowedCharacters = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=%")

    /// 拉目录用的会话
    private let listingSession: URLSession

    private init() {
        let listingConfig = URLSessionConfiguration.default
        listingConfig.timeoutIntervalForRequest = 30
        listingConfig.timeoutIntervalForResource = 60
        self.listingSession = URLSession(configuration: listingConfig)
    }

    /**
     * 拉取一个目录地址：进入已保存的目录、添加目录时校验、进入子目录，都走这里。
     * fallbackTitle 非空时作为这一层的标题（面包屑用）；为空时用索引里的 name / title，再不行用主机名。
     */
    func fetchUrl(_ rawUrl: String, fallbackTitle: String = "") async throws -> RemoteCatalogListing {
        let input = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let normalized = RemoteCatalogEngine.normalizeSourceUrl(input) else {
            throw RemoteCatalogError.message("目录地址不对，请粘贴完整的 http(s) 地址。")
        }
        // GitHub 网页目录：直接读 tree 页面里嵌入的目录数据，不走未登录只有 60 次/小时的 contents API；
        // 其他地址（GitHub contents API、JSON 索引）照旧按 JSON 读
        let isGithubPage = RemoteCatalogEngine.parseGithubWebUrl(normalized) != nil
        let address = isGithubPage ? Self.httpsGithubUrl(normalized) : normalized
        guard let request = Self.listingRequest(for: address, isGithubPage: isGithubPage) else {
            throw RemoteCatalogError.message("目录地址不对，请检查有没有多余的字或符号。")
        }

        let (data, response) = try await listingSession.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let message = isGithubPage ? Self.githubPageErrorMessage(status: code) : Self.listingErrorMessage(status: code)
            throw RemoteCatalogError.message(message)
        }
        guard let body = String(data: data, encoding: .utf8) else {
            throw RemoteCatalogError.message("读取目录失败：返回的内容不是文字。")
        }
        // 网页目录按实际请求的地址记来源（仓库根已经换成 tree/HEAD 页面）；JSON 索引记用户填写的那一个
        let parsed = isGithubPage
            ? RemoteCatalogEngine.parseGithubTreeHtml(body, sourceUrl: address)
            : RemoteCatalogEngine.parseListing(body, sourceUrl: input)
        guard let listing = parsed else {
            let message = isGithubPage
                ? "这个 GitHub 页面里没有读到目录数据，请确认地址是 tree 目录页。"
                : "这个地址不是 GitHub 目录，也不是我们支持的 JSON 索引。"
            throw RemoteCatalogError.message(message)
        }
        let fallback = fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if fallback.isEmpty {
            return listing
        }
        return RemoteCatalogListing(title: fallback, sourceUrl: listing.sourceUrl, items: listing.items)
    }

    // MARK: - 下载：记录先落地，再联网（联网、重试、文件搬动都在 RemotePdfDownloader）

    /**
     * 从目录里下载一份 PDF：先写一条「下载中」的任务（带下载地址、保存路径、是否下载后自动识别），再交给后台下载。
     * startAfterDownload 为 true（用户点的「下载并识别」）时，下载完自动开始识别。
     * 这份 PDF 已经有记录时复用它，不另建：下载失败过、识别失败后文件不在了的接着用那一条；
     * 已经在这台设备上、或正在下载的不再下载，直接把那条记录返回。
     * 目录里已知大小超过 100 MB 的当场拒绝，不建记录。
     */
    @MainActor
    @discardableResult
    func startDownload(item: RemoteCatalogItem, startAfterDownload: Bool, store: LocalStore) throws -> PdfImportTask {
        let address = item.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.downloadUrl(from: address) != nil else {
            throw RemoteCatalogError.message("下载地址不对，这个文件不是有效的 http(s) 地址。")
        }
        if item.size > Self.maxPdfBytes {
            throw RemoteCatalogError.message(RemoteDownloadFailure.tooLarge.message)
        }
        if let existing = RemoteCatalogEngine.findItemTask(tasks: store.snapshot.pdfImports, item: item) {
            let state = RemoteCatalogEngine.itemState(task: existing, fileExists: Self.pdfFileExists(atPath: existing.filePath))
            switch state {
            case .downloadFailed, .fileMissing:
                return try redownload(record: existing, store: store, startAfterDownload: startAfterDownload || existing.startAfterDownload)
            case .downloading:
                // 正在下载：不重复建；内存里已经没有这项下载的（比如被系统结束后刚恢复）就补上
                Self.launch(existing)
                return existing
            default:
                // 已经在这台设备上：不再下载
                return existing
            }
        }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let taskId = Self.newTaskId(taken: store.snapshot.pdfImports.map { $0.id }, now: now)
        let task = PdfImportTask(
            id: taskId,
            fileName: item.name.isEmpty ? "教材.pdf" : item.name,
            filePath: Self.pdfPath(in: store.pdfImportDir, taskId: taskId),
            tag: RemoteCatalogEngine.tagFor(fileName: item.name),
            sourceUrl: address,
            startAfterDownload: startAfterDownload,
            status: "downloading",
            progressCurrent: 0,
            progressTotal: 100,
            stageLabel: "正在下载…",
            createdAt: now,
            updatedAt: now
        )
        store.upsertPdfImportTask(task)
        Self.launch(task)
        return task
    }

    /**
     * 重新下载一条已有的任务（下载失败后重试、识别失败后 PDF 不在了），复用同一条记录。
     * 之前已经开始过识别的（识别失败），下完自动接着识别；「下载并识别」的下载失败后重试也一样。
     */
    @MainActor
    @discardableResult
    func redownload(taskId: String, store: LocalStore) throws -> PdfImportTask {
        guard let record = store.snapshot.pdfImports.first(where: { $0.id == taskId }) else {
            throw RemoteCatalogError.message("这条记录已经不在了。")
        }
        let recognitionStarted = ["failed", "pending", "ocr", "splitting"].contains(record.status)
        return try redownload(record: record, store: store, startAfterDownload: record.startAfterDownload || recognitionStarted)
    }

    /// 删除一条任务和它的 PDF；还在下载的先停掉。识别进行中的记录，界面不给出删除入口
    @MainActor
    func deleteTask(taskId: String, store: LocalStore) {
        RemotePdfDownloader.shared.cancel(taskId: taskId)
        store.deletePdfImportTask(taskId)
    }

    /// 正在下载的记录不重复下载；没有可用下载地址的给出提示
    @MainActor
    private func redownload(record: PdfImportTask, store: LocalStore, startAfterDownload: Bool) throws -> PdfImportTask {
        if record.status == "downloading" { return record }
        guard let url = Self.downloadUrl(from: record.sourceUrl) else {
            throw RemoteCatalogError.message("这条记录没有可用的下载地址，请删除后到网络目录里重新下载。")
        }
        var next = record
        next.status = "downloading"
        next.progressCurrent = 0
        next.progressTotal = 100
        next.stageLabel = "正在下载…"
        next.error = ""
        next.startAfterDownload = startAfterDownload
        // 换过设备（恢复了备份）时记录里的路径可能已经不对：一律放回这台设备的 pdf_imports
        next.filePath = Self.pdfPath(in: store.pdfImportDir, taskId: record.id)
        next.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        store.upsertPdfImportTask(next)
        Self.launch(next, url: url)
        return next
    }

    /// 把一条「下载中」的记录交给后台下载
    private static func launch(_ task: PdfImportTask, url explicitUrl: URL? = nil) {
        let url = explicitUrl ?? downloadUrl(from: task.sourceUrl)
        guard let url = url else { return }
        RemotePdfDownloader.shared.start(taskId: task.id, url: url, filePath: task.filePath)
    }

    // MARK: - 提示文案

    /// 目录接口（GitHub contents API、JSON 索引）返回非 2xx 时的提示（与 Android 端一致）
    static func listingErrorMessage(status code: Int) -> String {
        switch code {
        case 403: return "GitHub 接口请求太频繁，请过一会儿再试。"
        case 404: return "目录不存在，或者这个仓库不是公开的。"
        case 500...599: return "目录服务暂时不可用，请稍后再试。"
        default: return "读取目录失败（\(code)），请检查地址。"
        }
    }

    /// GitHub 网页目录（tree 页面）返回非 2xx 时的提示（与 Android 端一致）
    static func githubPageErrorMessage(status code: Int) -> String {
        switch code {
        case 429: return "GitHub 访问太频繁，请过一会儿再试。"
        case 404: return "目录不存在，或者这个仓库不是公开的。"
        case 500...599: return "目录服务暂时不可用，请稍后再试。"
        default: return "读取目录失败（\(code)），请检查地址。"
        }
    }

    /// 下载时服务器返回的状态码对应的提示（与 Android 端一致）
    static func downloadErrorMessage(status code: Int) -> String {
        switch code {
        case 404: return "文件不存在（404），可能已经从目录里移走了。"
        case 403: return "没有权限下载这个文件（403）。"
        case 500...599: return "下载服务暂时不可用（\(code)），请稍后再试。"
        default: return "下载失败（\(code)），请稍后再试。"
        }
    }

    /// 状态码对应的失败：5xx 和 429 自动重试，其余 4xx 不重试
    static func downloadFailure(status code: Int) -> RemoteDownloadFailure {
        RemoteDownloadFailure(message: downloadErrorMessage(status: code), retryable: shouldRetry(status: code))
    }

    /// 服务器状态码要不要自动重试：5xx 和 429 重试，其余（4xx 等）不重试
    static func shouldRetry(status code: Int) -> Bool {
        code >= 500 || code == 429
    }

    /**
     * 下载任务带着错误结束时的原因。网络错误、超时、被系统取消（比如用户手动划掉 App）都是 URLError：
     * 统一成给家长看的话，并标成可以重试。地址本身不对的（ATS 拦下的明文 http、地址非法）不重试
     */
    static func downloadFailure(for error: Error?) -> RemoteDownloadFailure {
        guard let error = error else { return .incomplete }
        if let urlError = error as? URLError {
            if urlError.code == .badURL || urlError.code == .unsupportedURL || urlError.code.rawValue == -1022 {
                return RemoteDownloadFailure(message: networkMessage(urlError.code), retryable: false)
            }
            return .network
        }
        return RemoteDownloadFailure(message: describe(error), retryable: false)
    }

    /// GitHub 网页目录一律按 https 访问：GitHub 本身只提供 https；
    /// 而 iOS 的安全策略默认不允许 App 发不加密的 http 请求，照原样请求会被系统直接拦下
    static func httpsGithubUrl(_ address: String) -> String {
        guard address.lowercased().hasPrefix("http://") else { return address }
        return "https://" + String(address.dropFirst("http://".count))
    }

    /**
     * 读取目录用的请求。isGithubPage 为 true 时按网页读 GitHub 的 tree 页面，
     * 否则按 JSON 读（GitHub contents API 或 JSON 索引）。地址不合法时返回 nil
     */
    static func listingRequest(for address: String, isGithubPage: Bool) -> URLRequest? {
        guard let url = Self.url(from: address), let host = url.host, !host.isEmpty else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if isGithubPage {
            request.setValue("text/html", forHTTPHeaderField: "Accept")
        } else {
            // GitHub 接口要求带 User-Agent，并建议带这个 Accept；对普通的 JSON 索引没有影响
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        }
        request.setValue("ReadCraft", forHTTPHeaderField: "User-Agent")
        return request
    }

    /// 错误原因：优先用本模块给出的中文说明；系统的网络错误换成家长能看懂的话
    static func describe(_ error: Error) -> String {
        if let catalogError = error as? RemoteCatalogError {
            return catalogError.errorDescription ?? ""
        }
        if let urlError = error as? URLError {
            return networkMessage(urlError.code)
        }
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "网络或目录服务暂时不可用，请稍后再试。"
        }
        return text
    }

    private static func networkMessage(_ code: URLError.Code) -> String {
        switch code {
        case .cancelled:
            return "已取消"
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            return "网络没有连上，请检查网络后再试。"
        case .timedOut:
            return "连接太慢或超时了，请稍后再试。"
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
            return "连不上目录所在的服务器，请检查地址和网络。"
        case let value where value.rawValue == -1022:
            // 系统的安全策略（App Transport Security）拦下了不加密的 http 地址
            return "系统不允许连接不加密的 http 地址，请换一个 https 的地址。"
        default:
            return "网络出了点问题，请稍后再试。"
        }
    }

    // MARK: - 内部工具

    /// 地址文本 → URL。带中文、空格等字符的地址先做百分号编码
    /// （iOS 17 起系统的 URL(string:) 会自动编码非 ASCII 字符，iOS 16 及更早会直接返回 nil）
    static func url(from raw: String) -> URL? {
        if let direct = URL(string: raw) { return direct }
        guard let encoded = raw.addingPercentEncoding(withAllowedCharacters: urlAllowedCharacters) else { return nil }
        return URL(string: encoded)
    }

    /// 可以下载的地址：只认 http(s)，而且要有主机名；不合法返回 nil
    static func downloadUrl(from raw: String) -> URL? {
        guard let url = url(from: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        guard let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    /// 任务的 PDF 在这台设备上的位置：与从「文档」选 PDF 建的任务是同一套约定（<pdf_imports>/<任务 id>.pdf）
    static func pdfPath(in directory: URL, taskId: String) -> String {
        directory.appendingPathComponent("\(taskId).pdf").path
    }

    /// 只凭任务 id 算出的保存位置。App 被系统因为下载事件唤醒时，事件可能先于本地数据到达，
    /// 这时也要能把文件放到正确的位置，之后接入本地数据时按「文件已经完整存在」补上标记
    static func canonicalPdfPath(taskId: String) -> String {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        return pdfPath(in: support.appendingPathComponent("pdf_imports", isDirectory: true), taskId: taskId)
    }

    /// 任务的 PDF 还在不在（存在且不是空的）
    static func pdfFileExists(atPath path: String) -> Bool {
        pdfFileSize(atPath: path) > 0
    }

    /// 文件的字节数；不存在或读不出来为 0
    static func pdfFileSize(atPath path: String) -> Int64 {
        guard !path.isEmpty,
              let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    /// 新任务的 id：pdf_<毫秒时间戳>；同一毫秒里已经有任务用过的话顺延 1 毫秒，保证不重复
    static func newTaskId(taken: [String], now: Int64) -> String {
        var stamp = now
        var id = "pdf_\(stamp)"
        while taken.contains(id) {
            stamp += 1
            id = "pdf_\(stamp)"
        }
        return id
    }
}
