import Foundation
import UIKit

/// 一次从网络目录发起的下载在内存里的状态。落盘的是任务记录本身（LocalStore 的任务列表），
/// 这里只有进程存活期间的进度、重试次数等；App 被结束后靠任务记录里的「下载中」状态恢复
private final class RemoteDownloadJob: @unchecked Sendable {
    let taskId: String
    let url: URL
    let filePath: String

    /// 第几次尝试：0 是第一次，最多到 RemotePdfDownloader.retryDelays.count（也就是再试 2 次）
    var attempt: Int = 0
    /// 上一次算出的百分比（总长度未知时为 -1）：变了才更新（每 1%）
    var lastPercent: Int = -1
    /// 这次尝试有没有开始收到数据
    var started: Bool = false
    /// didFinishDownloadingTo 里发现的问题（状态码不对、文件是空的或太大）；didCompleteWithError 据此决定重试还是判失败
    var failure: RemoteDownloadFailure? = nil
    var sessionTask: URLSessionDownloadTask? = nil
    var retryWorkItem: DispatchWorkItem? = nil

    init(taskId: String, url: URL, filePath: String) {
        self.taskId = taskId
        self.url = url
        self.filePath = filePath
    }
}

/// 上次停在「下载中」、启动时要接着下的任务
private struct PendingDownload: Sendable {
    let taskId: String
    let url: URL
    let filePath: String
}

/// 下载中的任务的实时进度（只在内存里）
struct RemoteDownloadProgress: Equatable {
    /// 0...99；服务器没给总长度、算不出百分比时为 -1
    let percent: Int
    /// 已经收到的字节数：大于 0 说明已经在下了（算不出百分比时据此显示「下载中…」，而不是「等待下载」）
    let bytesWritten: Int64
}

/**
 * 从网络目录下载教材 PDF：后台 URLSession（固定 identifier）。
 * App 退到后台或被挂起后由系统接着下，下完系统唤醒 App，把文件放进 pdf_imports/<taskId>.pdf 并标记「已下载」。
 *
 * 后台会话的限制（改动前先看）：
 * - 只能用 delegate 回调，不能用带 completionHandler 的便捷方法（后台会话上用了会崩）；
 * - 同一个 identifier 同一时刻只能有一个会话：所以是单例，惰性创建一次；
 * - didFinishDownloadingTo 返回前必须把临时文件搬走；
 * - delegate 回调在后台串行队列上：改 LocalStore 一律切回主线程；
 * - 任务与记录靠 downloadTask.taskDescription = task.id 对应。
 *
 * 每一步的容错（与 Android 端一致）：
 * - 下载失败自动重试，最多再试 2 次（间隔 2 秒、5 秒）；4xx、空文件、超过 100 MB 不重试；
 * - 失败不留下半截文件，记录标成 download_failed 并写明给家长看的原因；
 * - App 启动时检查「下载中」的任务：目标文件已经完整存在就直接当作下载成功，否则自动重新下载；
 * - 下载完成先标记 downloaded；用户点的是「下载并识别」时紧接着进入 pending，交给识别队列（回到前台后由它接着跑）。
 */
final class RemotePdfDownloader: NSObject, ObservableObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = RemotePdfDownloader()

    /// 后台会话的 identifier；App 被系统因为下载事件唤醒时，按它认出是自己的下载
    static let sessionIdentifier = "com.readcraft.app.remote-pdf"

    /// 下载失败后自动再试的间隔：最多试 3 次（第一次 + 再试 2 次），与 Android 端一致
    static let retryDelays: [TimeInterval] = [2, 5]

    /// 落盘的进度间隔（百分比）。内存里的进度每 1% 更新；LocalStore 每次更新都整份落盘，所以写盘每 5% 一次
    static let persistPercentStep = 5

    /// 下载中的任务的实时进度（只在内存里，每 1% 更新）；任务结束（成功、失败、等着重试）时移除
    @Published private(set) var liveProgress: [String: RemoteDownloadProgress] = [:]

    private let lock = NSLock()
    private var session: URLSession? = nil
    private var jobs: [String: RemoteDownloadJob] = [:]
    /// didFinishDownloadingTo 已经把文件放好的任务 id，留给紧随其后的 didCompleteWithError 用
    private var placedTaskIds: Set<String> = []
    /// 这次运行里被删掉的任务：系统晚到的回调不再接文件
    private var retiredTaskIds: Set<String> = []
    /// 系统交下来的「下载事件处理完了」的回执，在 urlSessionDidFinishEvents 里调用
    private var backgroundCompletionHandler: (() -> Void)? = nil
    private weak var store: LocalStore? = nil

    private override init() {
        super.init()
    }

    // MARK: - 会话

    /// 后台会话：同一个 identifier 只能有一个，所以只创建一次
    private func ensureSession() -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        if let session = session { return session }
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.waitsForConnectivity = true
        // 60 秒内必须有数据进来；一份文件（含等网络恢复）最多 30 分钟
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 1800
        let created = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        session = created
        return created
    }

    /// 系统因为下载事件唤醒 App 时调用（主线程）：先记下 completionHandler，并确保会话已经建好——
    /// 会话建好之前系统不会把事件送过来，completionHandler 不调用 App 会被系统结束
    func handleBackgroundEvents(identifier: String, completionHandler: @escaping () -> Void) {
        guard identifier == Self.sessionIdentifier else {
            completionHandler()
            return
        }
        lock.lock()
        backgroundCompletionHandler = completionHandler
        lock.unlock()
        _ = ensureSession()
    }

    /// 系统的事件都送完了：回到主线程把回执交还，系统才会让 App 继续休眠
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        guard session.configuration.identifier == Self.sessionIdentifier else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let handler = self.backgroundCompletionHandler
            self.backgroundCompletionHandler = nil
            self.lock.unlock()
            handler?()
        }
    }

    // MARK: - 接入本地数据、启动时恢复

    /// App 启动时接入本地数据，并处理上次停在「下载中」的任务。可以重复调用（再做一次对账没有副作用）
    @MainActor
    func install(store: LocalStore) {
        self.store = store
        restoreDownloads()
    }

    /**
     * 上次停在「下载中」的任务：
     * - 目标文件已经完整存在（下完了只是没来得及标记）：直接当作下载成功；
     * - 没有可用的下载地址：标记失败，让家长删掉后重新下载；
     * - 其余：先看后台会话里是不是还在下（App 被结束后系统可能还留着任务），有的接着下，没有的重新下载（从头下）。
     */
    @MainActor
    private func restoreDownloads() {
        guard let store = store else { return }
        var pending: [PendingDownload] = []
        for var task in store.snapshot.pdfImports where task.status == "downloading" {
            // 换过设备（恢复了备份）时记录里的路径可能已经不对：一律放回这台设备的 pdf_imports
            let canonicalPath = RemoteCatalogRepository.pdfPath(in: store.pdfImportDir, taskId: task.id)
            if task.filePath != canonicalPath {
                store.updatePdfImportTask(task.id) { $0.filePath = canonicalPath }
                task.filePath = canonicalPath
            }
            if RemoteCatalogRepository.pdfFileExists(atPath: task.filePath) {
                markFinished(taskId: task.id)
                continue
            }
            guard let url = RemoteCatalogRepository.downloadUrl(from: task.sourceUrl) else {
                markFailed(taskId: task.id, message: "这条记录没有下载地址，请删除后重新下载。")
                continue
            }
            pending.append(PendingDownload(taskId: task.id, url: url, filePath: task.filePath))
        }
        // 只有确实有没下完的任务时才去建后台会话：没用过网络目录的用户不会白白建一个
        guard !pending.isEmpty else { return }
        ensureSession().getAllTasks { [weak self] urlTasks in
            guard let self = self else { return }
            var seen = Set<String>()
            for case let downloadTask as URLSessionDownloadTask in urlTasks {
                guard let taskId = downloadTask.taskDescription, !taskId.isEmpty else {
                    downloadTask.cancel()
                    continue
                }
                guard let record = pending.first(where: { $0.taskId == taskId }) else {
                    // 记录已经删了，或者已经不在下载这一步：停掉这次下载，别留下没人认领的文件
                    downloadTask.cancel()
                    continue
                }
                seen.insert(taskId)
                self.attach(downloadTask: downloadTask, to: record)
            }
            for record in pending where !seen.contains(record.taskId) {
                self.start(taskId: record.taskId, url: record.url, filePath: record.filePath)
            }
        }
    }

    // MARK: - 开始、取消

    /// 开始（或接着）下载一项任务。已经在下载、或在等自动重试的，不重复建
    func start(taskId: String, url: URL, filePath: String) {
        lock.lock()
        if jobs[taskId] != nil {
            lock.unlock()
            return
        }
        let job = RemoteDownloadJob(taskId: taskId, url: url, filePath: filePath)
        jobs[taskId] = job
        retiredTaskIds.remove(taskId)
        lock.unlock()
        enqueueSessionTask(for: job)
    }

    /// 停掉一项下载（删除记录时用）：登记、等着重试的和会话里的下载任务都停掉。
    /// 之后系统晚到的回调不会再动文件，也不会再改记录
    func cancel(taskId: String) {
        lock.lock()
        let job = jobs.removeValue(forKey: taskId)
        job?.retryWorkItem?.cancel()
        job?.sessionTask?.cancel()
        retiredTaskIds.insert(taskId)
        placedTaskIds.remove(taskId)
        let session = self.session
        lock.unlock()
        Task { @MainActor [weak self] in
            self?.liveProgress[taskId] = nil
        }
        // App 刚被系统唤醒时事件可能先到、还没来得及登记：会话里同一个任务的下载一并停掉
        session?.getAllTasks { urlTasks in
            for case let downloadTask as URLSessionDownloadTask in urlTasks where downloadTask.taskDescription == taskId {
                downloadTask.cancel()
            }
        }
    }

    /// 会话里已经有这项下载：登记上，不重复建
    private func attach(downloadTask: URLSessionDownloadTask, to record: PendingDownload) {
        lock.lock()
        defer { lock.unlock() }
        if let job = jobs[record.taskId] {
            // 登记过，却还排着一次自动重试：会话里的任务还活着，这次重试不需要了
            job.retryWorkItem?.cancel()
            job.retryWorkItem = nil
            job.sessionTask = downloadTask
            return
        }
        let job = RemoteDownloadJob(taskId: record.taskId, url: record.url, filePath: record.filePath)
        job.sessionTask = downloadTask
        jobs[record.taskId] = job
        retiredTaskIds.remove(record.taskId)
    }

    /// 在后台会话上建一个下载任务并开始。只能用 delegate 回调的形式，不能用带 completionHandler 的便捷方法
    private func enqueueSessionTask(for job: RemoteDownloadJob) {
        let session = ensureSession()
        var request = URLRequest(url: job.url)
        request.httpMethod = "GET"
        request.setValue("ReadCraft", forHTTPHeaderField: "User-Agent")
        let task = session.downloadTask(with: request)
        // 任务与记录靠它对应
        task.taskDescription = job.taskId
        lock.lock()
        job.sessionTask = task
        lock.unlock()
        task.resume()
    }

    /// 自动重试：重新建一个下载任务（从头下）。记录已经被删掉的就不再试
    private func retry(_ job: RemoteDownloadJob) {
        lock.lock()
        guard jobs[job.taskId] === job else {
            lock.unlock()
            return
        }
        job.retryWorkItem = nil
        // 从头下：进度和「已经开始收到数据」都从头算
        job.lastPercent = -1
        job.started = false
        lock.unlock()
        enqueueSessionTask(for: job)
    }

    // MARK: URLSessionDownloadDelegate（都在会话的后台串行队列上回调）

    /// 进度：内存里每 1% 更新，写盘每 5% 一次；总长度未知时只记「已经开始收到数据」
    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let taskId = downloadTask.taskDescription, !taskId.isEmpty else { return }
        // 响应头给的长度已经超过上限：不用等下完，立刻停
        if totalBytesExpectedToWrite > RemoteCatalogRepository.maxPdfBytes {
            lock.lock()
            if jobs[taskId]?.failure == nil {
                jobs[taskId]?.failure = .tooLarge
            }
            lock.unlock()
            downloadTask.cancel()
            return
        }
        // 下完之前最多显示 99%（下完是成功那一步写的 100）；总长度未知时算不出百分比
        let percent = totalBytesExpectedToWrite > 0
            ? Int(min(max(totalBytesWritten * 100 / totalBytesExpectedToWrite, 0), 99))
            : -1
        let started = totalBytesWritten > 0
        lock.lock()
        guard let job = jobs[taskId], percent != job.lastPercent || started != job.started else {
            lock.unlock()
            return
        }
        job.lastPercent = percent
        job.started = started
        lock.unlock()
        let persist = percent >= 0 && percent % Self.persistPercentStep == 0
        Task { @MainActor [weak self] in
            self?.handleProgress(taskId: job.taskId, percent: percent, bytesWritten: totalBytesWritten, persist: persist)
        }
    }

    /// 文件下完了。返回前必须把临时文件搬走，否则系统直接删掉。
    /// 只有通过全部检查（2xx、不是空的、不超过 100 MB、没收缺）的文件才会放到任务的 filePath，
    /// 所以 filePath 上一旦有文件就是完整的
    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let taskId = downloadTask.taskDescription, !taskId.isEmpty else { return }
        lock.lock()
        let job = jobs[taskId]
        let retired = job == nil && retiredTaskIds.contains(taskId)
        lock.unlock()
        // 记录已经删掉了：不接这个文件（临时文件在方法返回后由系统清掉）
        guard !retired else { return }
        // 保存位置只由任务 id 决定：App 被系统唤醒时事件可能先于本地数据到达，这时也能把文件放对位置
        let filePath = job?.filePath ?? RemoteCatalogRepository.canonicalPdfPath(taskId: taskId)
        let http = downloadTask.response as? HTTPURLResponse
        var failure: RemoteDownloadFailure? = nil
        if let http = http, !(200..<300).contains(http.statusCode) {
            failure = RemoteCatalogRepository.downloadFailure(status: http.statusCode)
        } else {
            let size = Self.fileSize(location.path)
            if size <= 0 {
                failure = .emptyFile
            } else if size > RemoteCatalogRepository.maxPdfBytes {
                failure = .tooLarge
            } else if let http = http, http.expectedContentLength > size {
                // 没收全就结束了
                failure = .network
            }
        }
        if let failure = failure {
            lock.lock()
            jobs[taskId]?.failure = failure
            lock.unlock()
            return
        }
        let placed = Self.placeFile(at: location, filePath: filePath)
        lock.lock()
        if placed {
            placedTaskIds.insert(taskId)
        } else {
            jobs[taskId]?.failure = .notSaved
        }
        lock.unlock()
    }

    /// 下载任务结束：没带错误、文件也已经放好才算成功；否则按重试规则决定再试一次还是判失败
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let taskId = task.taskDescription, !taskId.isEmpty else { return }
        lock.lock()
        let job = jobs[taskId]
        let placed = placedTaskIds.remove(taskId) != nil
        lock.unlock()
        // 这次启动还没登记这项下载（App 被系统唤醒时事件先到）：文件已经放好，记录等接入本地数据时对账
        guard let job = job else { return }
        if error == nil, placed, job.failure == nil {
            lock.lock()
            jobs[taskId] = nil
            lock.unlock()
            // 同一个任务不该还有别的下载在跑（启动恢复时，已完成的事件先到、还没来得及登记的话会多建一个）：一并停掉
            let finishedTask = ObjectIdentifier(task)
            session.getAllTasks { urlTasks in
                for case let other as URLSessionDownloadTask in urlTasks where other.taskDescription == taskId {
                    if ObjectIdentifier(other) != finishedTask {
                        other.cancel()
                    }
                }
            }
            Task { @MainActor [weak self] in
                self?.markFinished(taskId: job.taskId)
            }
            return
        }
        let failure = job.failure ?? RemoteCatalogRepository.downloadFailure(for: error)
        // 失败不留半截文件：文件已经搬到位、任务却带着错误结束的，那个文件也可能是截断的，不能让它下次启动时被当成下载成功
        if placed {
            try? FileManager.default.removeItem(atPath: job.filePath)
        }
        try? FileManager.default.removeItem(atPath: job.filePath + ".part")
        // 记录仍是下载中的取消（比如用户手动划掉 App 后系统补送的回调）、网络错误、5xx、429：按重试规则重新入队
        if failure.retryable, job.attempt < Self.retryDelays.count {
            let delay = Self.retryDelays[job.attempt]
            job.attempt += 1
            let work = DispatchWorkItem { [weak self] in
                self?.retry(job)
            }
            lock.lock()
            job.retryWorkItem = work
            lock.unlock()
            // 等着重试的这段时间界面先回到「等待下载」
            Task { @MainActor [weak self] in
                self?.handleRetrying(taskId: job.taskId)
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            lock.lock()
            jobs[taskId] = nil
            lock.unlock()
            Task { @MainActor [weak self] in
                self?.markFailed(taskId: job.taskId, message: failure.message)
            }
        }
    }

    // MARK: - 改记录（都在主线程）

    @MainActor
    private func handleProgress(taskId: String, percent: Int, bytesWritten: Int64, persist: Bool) {
        // 更新排在主线程上：晚到一步时这项下载可能已经被删掉了，就不再显示它的进度
        lock.lock()
        let active = jobs[taskId] != nil
        lock.unlock()
        guard active else { return }
        liveProgress[taskId] = RemoteDownloadProgress(percent: percent, bytesWritten: bytesWritten)
        guard persist, let store = store else { return }
        store.updatePdfImportTask(taskId) { task in
            guard task.status == "downloading" else { return }
            task.progressCurrent = percent
            task.progressTotal = 100
        }
    }

    /// 等着自动重试：实时进度清掉，落盘的进度回到 0，界面显示「等待下载」
    @MainActor
    private func handleRetrying(taskId: String) {
        liveProgress[taskId] = nil
        guard let store = store else { return }
        store.updatePdfImportTask(taskId) { task in
            guard task.status == "downloading" else { return }
            task.progressCurrent = 0
        }
    }

    /// 下载成功：先标记 downloaded；用户点的是「下载并识别」就紧接着交给识别队列（回到前台后由它接着跑）
    @MainActor
    private func markFinished(taskId: String) {
        liveProgress[taskId] = nil
        guard let store = store else { return }
        store.updatePdfImportTask(taskId) { task in
            guard task.status == "downloading" else { return }
            task.progressCurrent = 100
            task.progressTotal = 100
            task.error = ""
            if task.startAfterDownload {
                task.status = "pending"
                task.stageLabel = "等待识别…"
            } else {
                task.status = "downloaded"
                task.stageLabel = "下载成功"
            }
        }
        PdfImportQueue.shared.kick()
        flushIfNeeded(store)
    }

    /// 重试用完了，或者这类失败不重试：记录标成下载失败，写明给家长看的原因
    @MainActor
    private func markFailed(taskId: String, message: String) {
        liveProgress[taskId] = nil
        guard let store = store else { return }
        store.updatePdfImportTask(taskId) { task in
            guard task.status == "downloading" else { return }
            task.status = "download_failed"
            task.error = message
            task.stageLabel = "下载失败"
            task.progressCurrent = 0
        }
        flushIfNeeded(store)
    }

    /// App 在后台（被系统唤醒处理下载事件）时没有「退到后台」那一次落盘，系统随时可能挂起我们：立刻写盘
    @MainActor
    private func flushIfNeeded(_ store: LocalStore) {
        if UIApplication.shared.applicationState != .active {
            store.flushToDiskNow()
        }
    }

    // MARK: - 文件

    /// 把下载好的临时文件搬到目标位置（先删掉旧的）；目录不在就先建。搬不成返回 false
    private static func placeFile(at location: URL, filePath: String) -> Bool {
        let fm = FileManager.default
        let destination = URL(fileURLWithPath: filePath)
        do {
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: destination)
            try fm.moveItem(at: location, to: destination)
            return true
        } catch {
            return false
        }
    }

    private static func fileSize(_ path: String) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }
}
