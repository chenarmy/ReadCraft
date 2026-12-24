import Foundation
import Combine
import UIKit

/**
 * PDF 识别课文的任务队列：一次只跑一个任务（整本识别 → 分块拆课文），其余排队。
 * 任务和进度都写进本地数据（LocalStore 的快照），离开页面不影响它；App 被结束后下次启动接着跑。
 * iOS 没有系统级后台：App 退到后台时暂停，回到前台继续。
 */
@MainActor
final class PdfImportQueue: ObservableObject {
    static let shared = PdfImportQueue()

    /// App 退到后台时置为 true：处理循环在每一步之前等待，回到前台后继续
    @Published private(set) var paused: Bool = false
    /// 正在处理的任务 id；没有任务在跑时为 nil
    @Published private(set) var activeTaskId: String? = nil

    private var store: LocalStore? = nil
    private var aiClient: AiClient? = nil
    private var installed: Bool = false
    private var worker: Task<Void, Never>? = nil
    /// 此刻是否有识别请求在路上。退到后台时正好有请求在路上，系统挂起 App 多半会把它打断
    private var requestInFlight: Bool = false
    private var requestInterruptedByPause: Bool = false

    private init() {}

    /// App 启动时接入本地数据与识别客户端；上次没做完的任务接着跑
    func install(store: LocalStore, aiClient: AiClient) {
        guard !installed else { return }
        self.store = store
        self.aiClient = aiClient
        installed = true
        restoreInterruptedTasks()
        // 上次没下完的 PDF 接着下；下完只是没来得及标记「已下载」的补上标记（选了「下载并识别」的会因此进入排队）
        RemotePdfDownloader.shared.install(store: store)
        kick()
    }

    /// 选了一份 PDF：复制到 App 自己的目录，建一条排队中的任务并开始处理。
    /// 文件可能有几十 MB，复制放在后台线程做，不卡界面
    func enqueuePdf(from pickedURL: URL, fileName: String) async -> PdfImportTask? {
        guard let store = store else { return nil }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let taskId = "pdf_\(now)"
        let dest = store.pdfImportDir.appendingPathComponent("\(taskId).pdf")
        let copied = await Task.detached(priority: .userInitiated) { () -> Bool in
            let fm = FileManager.default
            do {
                if fm.fileExists(atPath: dest.path) {
                    try fm.removeItem(at: dest)
                }
                try fm.copyItem(at: pickedURL, to: dest)
            } catch {
                return false
            }
            return PdfImportQueue.fileSize(dest.path) > 0
        }.value
        guard copied else {
            try? FileManager.default.removeItem(at: dest)
            return nil
        }
        let task = PdfImportTask(
            id: taskId,
            fileName: fileName.isEmpty ? "教材.pdf" : fileName,
            filePath: dest.path,
            tag: PdfImportEngine.tagFromFileName(fileName),
            status: "pending",
            createdAt: now,
            updatedAt: now
        )
        store.upsertPdfImportTask(task)
        kick()
        return task
    }

    /// 有待处理的任务就开始跑；已经在跑时，新任务排在后面，当前任务结束后自动轮到
    func kick() {
        guard worker == nil else { return }
        worker = Task { @MainActor in
            // 每条任务结束时状态一定会离开排队/识别/拆分；这里的上限只是保险，防止意外情况下空转
            var handled = 0
            while let task = self.nextTask(), handled < 100 {
                handled += 1
                await self.process(task.id)
            }
            self.worker = nil
        }
    }

    /// 失败后重试：已经识别过文字（上次在拆分阶段失败）就不再重复上传，直接回到拆分课文
    func retry(taskId: String) {
        store?.updatePdfImportTask(taskId) {
            $0.status = $0.pages.isEmpty ? "pending" : "splitting"
            $0.stageLabel = ""
            $0.error = ""
            $0.lessons = []
            $0.progressCurrent = 0
            $0.progressTotal = 0
        }
        kick()
    }

    /// 已下载的 PDF 开始识别课文（网络目录里点「识别课文」、任务详情页点「识别课文」）。
    /// 没填 API Key 时不动记录、返回 false：界面提示去家长中心填写，PDF 留在本机，填好后随时能开始。
    /// 任务已经不在了、或已经不在「已下载」这一步时也返回 false
    @discardableResult
    func startRecognizing(taskId: String) -> Bool {
        guard let store = store else { return false }
        guard store.snapshot.pdfImports.contains(where: { $0.id == taskId && $0.status == "downloaded" }) else { return false }
        guard !store.snapshot.settings.deepseek.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        store.updatePdfImportTask(taskId) {
            $0.status = "pending"
            $0.stageLabel = "等待识别…"
            $0.error = ""
            $0.progressCurrent = 0
            $0.progressTotal = 0
        }
        kick()
        return true
    }

    /// App 退到后台时暂停，回到前台后继续
    func setPaused(_ newPaused: Bool) {
        if newPaused && requestInFlight {
            requestInterruptedByPause = true
        }
        paused = newPaused
    }

    // MARK: - 内部

    /// 上次退出时正在进行的任务：整本识别是一次请求，没法从中途续上，回到排队状态重传；
    /// 拆分课文的任务保留已识别的文字，启动后不再重复上传（见 process 里对 pages 的复用）
    private func restoreInterruptedTasks() {
        guard let store = store else { return }
        for task in store.snapshot.pdfImports {
            switch task.status {
            case "ocr":
                store.updatePdfImportTask(task.id) {
                    $0.status = "pending"
                    $0.stageLabel = ""
                    $0.progressCurrent = 0
                    $0.progressTotal = 0
                }
            case "importing":
                // 导入是同步完成的，停在「正在导入」只可能是中途被结束：回到待勾选，已导入的篇目有标记、不会重复导入
                store.updatePdfImportTask(task.id) {
                    $0.status = "ready"
                    $0.stageLabel = "找到 \($0.lessons.count) 篇课文"
                }
            default:
                break
            }
        }
    }

    private func nextTask() -> PdfImportTask? {
        store?.snapshot.pdfImports.first { PdfImportEngine.activeStatuses.contains($0.status) }
    }

    private func waitWhilePaused() async {
        // paused：退到后台时由 scenePhase 置上的。
        // App 的状态本身是后台：App 被系统在后台唤醒（比如处理教材 PDF 的下载事件）时 scenePhase 的变化还没通知到，
        // 这时从网络目录下载完、选了「下载并识别」的任务会进入排队，要等回到前台再开始识别
        while paused || UIApplication.shared.applicationState == .background {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /// 发一次识别请求。请求途中退到后台时，iOS 会挂起 App、请求多半被中断；
    /// 这时不把任务判成失败，等回到前台后把同一次请求重发（最多 2 次），不用手动点「再试一次」。
    private func request<T>(_ work: () async throws -> T) async throws -> T {
        var retries = 0
        while true {
            await waitWhilePaused()
            requestInFlight = true
            do {
                let value = try await work()
                requestInFlight = false
                requestInterruptedByPause = false
                return value
            } catch {
                requestInFlight = false
                let interrupted = requestInterruptedByPause
                requestInterruptedByPause = false
                if interrupted, retries < 2 {
                    retries += 1
                    continue
                }
                throw error
            }
        }
    }

    private func process(_ taskId: String) async {
        guard let store = store, let aiClient = aiClient,
              let task = store.snapshot.pdfImports.first(where: { $0.id == taskId }) else { return }
        let settings = store.snapshot.settings
        // 从网络目录下载的 PDF 已经在本机：没填 Key、文件不在了都说明该怎么办（与 Android 文案一致）
        let fromCatalog = !task.sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if settings.deepseek.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            fail(taskId, fromCatalog
                ? "请先在「家长中心」里填好识别服务的 API Key，再点「重试识别」。PDF 已经下载好了，不用重新下载。"
                : "请先在「家长中心」里填好识别服务的 API Key，再重新识别。")
            return
        }
        let fileURL = URL(fileURLWithPath: task.filePath)
        let fileSize = Self.fileSize(task.filePath)
        if fileSize <= 0 {
            fail(taskId, fromCatalog
                ? "PDF 文件不在了（可能被系统清理了）。重新下载后可以接着识别，不用再识别整本文字。"
                : "PDF 文件不在了，请重新选择一次。")
            return
        }
        if fileSize > 100 * 1024 * 1024 {
            fail(taskId, "PDF 超过 100 MB，识别服务一次处理不了。请先把它拆成几份再导入。")
            return
        }

        activeTaskId = taskId
        defer { activeTaskId = nil }
        do {
            // 已经识别过文字（上次在拆分阶段被打断或失败）就不再重复上传，直接接着拆课文
            var pages = task.pages
            if pages.isEmpty {
                store.updatePdfImportTask(taskId) {
                    $0.status = "ocr"
                    $0.stageLabel = "正在识别文字…"
                    $0.progressCurrent = 0
                    $0.progressTotal = 0
                    $0.error = ""
                }
                let ocr = try await request {
                    try await aiClient.recognizeFileOcr(profile: settings.deepseek, fileURL: fileURL, purpose: "text_recognition")
                }
                pages = ocr.pages.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                if pages.isEmpty {
                    fail(taskId, "没有从 PDF 里识别到文字，可能是扫描件太模糊，或者这份文件不是教材。")
                    return
                }
                if pages.count == 1, let only = pages.first, Self.isServicePayload(only) {
                    fail(taskId, "识别没有完成：认字服务没有返回识别结果（\(String(only.prefix(160)))）")
                    return
                }
                store.updatePdfImportTask(taskId) {
                    $0.pages = pages
                    $0.pageCount = pages.count
                }
            }

            let ranges = PdfImportEngine.chunkRanges(pageCount: pages.count)
            store.updatePdfImportTask(taskId) {
                $0.status = "splitting"
                $0.stageLabel = "正在拆分课文…"
                $0.progressCurrent = 0
                $0.progressTotal = ranges.count
                $0.error = ""
            }
            let profile = aiClient.resolveProfile(settings: settings, routeKey: settings.routeText)
            var collected: [PdfImportLesson] = []
            for (index, range) in ranges.enumerated() {
                // 记录被删掉（例如恢复了另一份备份）就不再继续花识别的费用
                guard store.snapshot.pdfImports.contains(where: { $0.id == taskId }) else { return }
                await waitWhilePaused()
                store.updatePdfImportTask(taskId) {
                    $0.progressCurrent = index + 1
                    $0.stageLabel = "正在拆分课文 \(index + 1)/\(ranges.count)"
                }
                let prompt = PdfImportEngine.buildUserPrompt(pages: Array(pages[range]), fromIndex: range.lowerBound)
                let raw = try await request {
                    try await aiClient.callChatText(
                        profile: profile,
                        systemPrompt: PdfImportEngine.systemPrompt,
                        userPrompt: prompt,
                        maxTokens: 6000
                    )
                }
                collected += PdfImportEngine.parseLessons(raw: raw, pageCount: pages.count)
            }
            let merged = PdfImportEngine.mergeLessons(collected, pageCount: pages.count)
            if merged.isEmpty {
                fail(taskId, "没有找到课文。请确认这是语文教材，或者点「再试一次」。")
                return
            }
            store.updatePdfImportTask(taskId) {
                $0.lessons = merged
                $0.status = "ready"
                $0.stageLabel = "找到 \(merged.count) 篇课文"
                $0.progressCurrent = 0
                $0.progressTotal = 0
            }
        } catch {
            fail(taskId, "识别没有完成：\(Self.describe(error))")
        }
    }

    private func fail(_ taskId: String, _ message: String) {
        store?.updatePdfImportTask(taskId) {
            $0.status = "failed"
            $0.error = message
            $0.stageLabel = "识别失败"
        }
    }

    private nonisolated static func fileSize(_ path: String) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    /// recognizeFileOcr 在返回内容不是「pages 数组」时，会把整段返回原样当成一页文字。
    /// 服务用 200 带回的错误信息（如 {"error":...}）不能当成教材内容送去拆课文。
    private nonisolated static func isServicePayload(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("{"), t.hasSuffix("}"), let data = t.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return obj["pages"] == nil
    }

    /// 错误原因：优先用识别客户端给出的中文说明；服务返回的一大段内容只留前面一部分
    private nonisolated static func describe(_ error: Error) -> String {
        var text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            text = "网络或识别服务暂时不可用，请稍后再试"
        }
        if text.count > 240 {
            text = String(text.prefix(240)) + "…"
        }
        return text
    }
}
