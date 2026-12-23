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
 * 读取用户添加的网络目录，并把选中的 PDF 下载到本机。
 * 地址不合法、网络失败、GitHub 限流都转成给家长看的提示。
 * 目录和文件都由第三方提供，App 不内置任何教材目录。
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
    /// 下载用的会话：带代理，才能收到进度
    private let downloadObserver: DownloadObserver
    private let downloadSession: URLSession

    private init() {
        let listingConfig = URLSessionConfiguration.default
        listingConfig.timeoutIntervalForRequest = 30
        listingConfig.timeoutIntervalForResource = 60
        self.listingSession = URLSession(configuration: listingConfig)

        let observer = DownloadObserver()
        self.downloadObserver = observer
        let downloadConfig = URLSessionConfiguration.default
        downloadConfig.timeoutIntervalForRequest = 60
        // 整份文件最多下 30 分钟（每 60 秒内必须有数据进来）
        downloadConfig.timeoutIntervalForResource = 1800
        self.downloadSession = URLSession(configuration: downloadConfig, delegate: observer, delegateQueue: nil)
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

    /**
     * 下载 PDF 到临时文件，返回临时文件地址（调用方用完后删掉）。
     * onProgress 在后台线程回调：(已下载字节数, 总字节数)，总长未知时总字节数为 -1。
     * 下载一旦开始就跑完，不响应 Task 取消：界面已经说明可以离开页面，离开后下载照常完成。
     */
    func download(_ rawUrl: String, onProgress: (@Sendable (Int64, Int64) -> Void)? = nil) async throws -> URL {
        guard let url = Self.url(from: rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            throw RemoteCatalogError.message("下载地址不对，这个文件不是有效的 http(s) 地址。")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("ReadCraft", forHTTPHeaderField: "User-Agent")

        // 收尾的闭包会在任务结束时才被调用：只捕获局部常量，不捕获 self
        let session = downloadSession
        let observer = downloadObserver
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            // 每次下载一个标记，记在 taskDescription 里；进度回调按它登记和查找
            let token = UUID().uuidString
            let task = session.downloadTask(with: request) { location, response, error in
                observer.removeProgressHandler(token: token)
                continuation.resume(with: Self.finishDownload(location: location, response: response, error: error))
            }
            task.taskDescription = token
            if let onProgress = onProgress {
                observer.setProgressHandler(token: token, handler: onProgress)
            }
            task.resume()
        }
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

    static func downloadErrorMessage(status code: Int) -> String {
        "下载失败（\(code)），请稍后再试。"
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

    /// 下载请求结束：网络错误原样抛出；状态码不对、文件是空的或太大都转成提示；合格的挪到约定位置
    private static func finishDownload(location: URL?, response: URLResponse?, error: Error?) -> Result<URL, Error> {
        if let error = error {
            // 被取消的不算失败，界面不提示
            if let urlError = error as? URLError, urlError.code == .cancelled {
                return .failure(CancellationError())
            }
            return .failure(error)
        }
        guard let location = location else {
            return .failure(RemoteCatalogError.message("下载没有完成，请稍后再试。"))
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            return .failure(RemoteCatalogError.message(downloadErrorMessage(status: http.statusCode)))
        }
        let size = DownloadObserver.fileSize(location.path)
        if size <= 0 {
            return .failure(RemoteCatalogError.message("下载到的文件是空的，请换一个试试。"))
        }
        if size > maxPdfBytes {
            return .failure(RemoteCatalogError.message("这个 PDF 超过 100 MB，识别服务一次处理不了，请换一份更小的。"))
        }
        let destination = newTempFileUrl()
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            return .success(destination)
        } catch {
            return .failure(RemoteCatalogError.message("下载的文件没能保存下来，请稍后再试。"))
        }
    }

    private static func newTempFileUrl() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("remote_catalog_\(Int64(Date().timeIntervalSince1970 * 1000)).pdf")
    }
}

/// 下载进度回调（后台线程）：(已下载字节数, 总字节数)，总长未知时总字节数为 -1
private typealias ProgressHandler = @Sendable (Int64, Int64) -> Void

/**
 * 下载会话的代理：只负责把进度转给对应的下载（按 taskDescription 里登记的标记查找）。
 * 下载的收尾走的是每个任务自己的 completionHandler，这里不参与。
 */
private final class DownloadObserver: NSObject, URLSessionDownloadDelegate {
    private let lock = NSLock()
    private var progressHandlers: [String: ProgressHandler] = [:]

    func setProgressHandler(token: String, handler: @escaping ProgressHandler) {
        lock.lock()
        defer { lock.unlock() }
        progressHandlers[token] = handler
    }

    func removeProgressHandler(token: String) {
        lock.lock()
        defer { lock.unlock() }
        progressHandlers[token] = nil
    }

    private func progressHandler(token: String) -> ProgressHandler? {
        lock.lock()
        defer { lock.unlock() }
        return progressHandlers[token]
    }

    static func fileSize(_ path: String) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    // MARK: URLSessionDownloadDelegate

    /// 进度回调；收尾用的是每个任务自己的 completionHandler，不走这个方法
    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        // 使用 completionHandler 的下载任务不会走到这里；留空实现以满足协议要求
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let token = downloadTask.taskDescription else { return }
        progressHandler(token: token)?(totalBytesWritten, totalBytesExpectedToWrite)
    }
}
