import Foundation
import UIKit

/// 内置背诵库解析缓存（只解析一次；全局变量而非 LocalStore 的静态属性，便于在后台队列读写）
private var recitationPackCache: RecitationPack? = nil

/// 本地数据的写入队列：串行，保证后写的一定覆盖先写的；配合原子替换，磁盘上不会出现写了一半的文件
private let dbWriteQueue = DispatchQueue(label: "com.readcraft.app.dbwrite", qos: .utility)

@MainActor
final class LocalStore: ObservableObject {
    @Published private(set) var snapshot: LocalDatabaseSnapshot

    private let dbURL: URL
    let imagesDir: URL
    let audioDir: URL
    /// 导入的教材 PDF 的副本（每条识别任务一个文件）
    let pdfImportDir: URL

    init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.dbURL = docs.appendingPathComponent("readcraft_db.json")
        self.imagesDir = docs.appendingPathComponent("images", isDirectory: true)
        self.audioDir = docs.appendingPathComponent("audio", isDirectory: true)
        // PDF 副本放在 Application Support：「文件」App 的读伴目录里只看到图片和录音，不会被整本教材撑大
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.pdfImportDir = support.appendingPathComponent("pdf_imports", isDirectory: true)
        try? fm.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: audioDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: pdfImportDir, withIntermediateDirectories: true)

        var loaded: LocalDatabaseSnapshot? = nil
        let fileExisted = fm.fileExists(atPath: dbURL.path)
        if fileExisted, let data = try? Data(contentsOf: dbURL) {
            loaded = try? JSONDecoder().decode(LocalDatabaseSnapshot.self, from: data)
        }
        if let decoded = loaded {
            self.snapshot = decoded
        } else {
            if fileExisted {
                // 文件在却读不出来（损坏，或来自更新的版本）：把它挪到一旁保留，
                // 绝不用空数据直接覆盖，家长还有机会把内容找回来
                let backup = docs.appendingPathComponent("readcraft_db_unreadable_\(Int64(Date().timeIntervalSince1970)).json")
                try? fm.moveItem(at: dbURL, to: backup)
            }
            let empty = LocalStore.makeSeed()
            self.snapshot = empty
            // 挪不开原文件时先不落盘，避免覆盖；之后任何一次改动都会把当前数据写进去
            if !fm.fileExists(atPath: dbURL.path) {
                self.persist(empty)
            }
        }
        cleanupOrphanFiles()
    }

    /// 全新安装的初始数据：v1.4 起不再内置示例文章，文章与作业都是空的，
    /// 第一篇由首次引导带孩子去背诵库选
    private static func makeSeed() -> LocalDatabaseSnapshot {
        LocalDatabaseSnapshot()
    }

    /// 编码与写盘都放到后台串行队列，不占主线程；每次写入用原子替换，不会出现半截文件
    private func persist(_ value: LocalDatabaseSnapshot) {
        let url = dbURL
        dbWriteQueue.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            guard let data = try? encoder.encode(value) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    /// App 退到后台或即将退出时同步落盘一次：排队中的写入先写完，再写最新的一份，
    /// 避免最后一次改动还没写完进程就结束了
    func flushToDiskNow() {
        let url = dbURL
        let value = snapshot
        dbWriteQueue.sync {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted]
            guard let data = try? encoder.encode(value) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    func upsertArticle(_ article: ArticleItem) {
        var next = snapshot
        if let idx = next.articles.firstIndex(where: { $0.id == article.id }) {
            next.articles[idx] = article
        } else {
            next.articles.insert(article, at: 0)
        }
        snapshot = next
        persist(next)
    }

    func setArticleArchived(_ id: String, archived: Bool) {
        var next = snapshot
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        if let idx = next.articles.firstIndex(where: { $0.id == id }) {
            next.articles[idx].archived = archived
            next.articles[idx].updatedAt = now
            snapshot = next
            persist(next)
        }
    }

    func deleteArticle(_ id: String) {
        let target = snapshot.articles.first { $0.id == id }
        var next = snapshot
        next.articles.removeAll { $0.id == id }
        snapshot = next
        persist(next)
        if let target = target {
            // 朗读录音、错句验证录音与录文原图一并清理，避免存储空间只增不减
            for s in target.sessions where !s.audioPath.isEmpty {
                deleteFileIfOwned(s.audioPath, in: audioDir)
            }
            for e in target.pendingErrors where !e.lastAudioPath.isEmpty {
                deleteFileIfOwned(e.lastAudioPath, in: audioDir)
            }
            deleteFileIfOwned(target.sourceImagePath, in: imagesDir)
        }
    }

    private func deleteFileIfOwned(_ path: String, in dir: URL) {
        guard !path.isEmpty else { return }
        let u = URL(fileURLWithPath: path)
        if u.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL {
            try? FileManager.default.removeItem(at: u)
        }
    }

    /// 清理不再被任何数据引用的录音、图片和 PDF 副本（如识别完成后的裁剪图、转写失败后遗弃的录音、
    /// 被新一轮朗读替换掉的错句验证录音、建任务前就被结束的 PDF 导入）。仅在 App 启动时调用一次，
    /// 且只清理启动前就已存在的文件，不会误删刚进入的录文/录音流程正在使用的文件。
    private func cleanupOrphanFiles() {
        var referenced = Set<String>()
        func add(_ path: String) {
            if !path.isEmpty {
                referenced.insert(URL(fileURLWithPath: path).standardizedFileURL.path)
            }
        }
        for a in snapshot.articles {
            add(a.sourceImagePath)
            a.sessions.forEach { add($0.audioPath) }
            a.pendingErrors.forEach { add($0.lastAudioPath) }
        }
        snapshot.homeworks.forEach { add($0.imagePath) }
        snapshot.pdfImports.forEach { add($0.filePath) }
        let dirs = [audioDir, imagesDir, pdfImportDir]
        DispatchQueue.global(qos: .utility).async {
            let fm = FileManager.default
            let cutoff = Date().timeIntervalSince1970 - 60
            for dir in dirs {
                guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
                for f in files {
                    guard !referenced.contains(f.standardizedFileURL.path) else { continue }
                    let mod = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                    if let mod = mod, mod.timeIntervalSince1970 < cutoff {
                        try? fm.removeItem(at: f)
                    }
                }
            }
        }
    }

    func upsertHomework(_ hw: HomeworkRecord) {
        var next = snapshot
        if let idx = next.homeworks.firstIndex(where: { $0.id == hw.id }) {
            next.homeworks[idx] = hw
        } else {
            next.homeworks.insert(hw, at: 0)
        }
        snapshot = next
        persist(next)
    }

    func deleteHomework(_ id: String) {
        let target = snapshot.homeworks.first { $0.id == id }
        var next = snapshot
        next.homeworks.removeAll { $0.id == id }
        snapshot = next
        persist(next)
        if let target = target, !target.imagePath.isEmpty {
            let u = URL(fileURLWithPath: target.imagePath)
            if u.deletingLastPathComponent().standardizedFileURL == imagesDir.standardizedFileURL {
                try? FileManager.default.removeItem(at: u)
            }
        }
    }

    func saveSettings(_ settings: AppSettings) {
        var next = snapshot
        next.settings = settings
        snapshot = next
        persist(next)
    }

    // MARK: - 背诵库 / 我的文库

    /// 新增或更新我的文库条目（新条目排在最前）
    func upsertLibraryItem(_ item: LibraryItem) {
        var next = snapshot
        if let idx = next.libraryItems.firstIndex(where: { $0.id == item.id }) {
            next.libraryItems[idx] = item
        } else {
            next.libraryItems.insert(item, at: 0)
        }
        snapshot = next
        persist(next)
    }

    func deleteLibraryItem(_ id: String) {
        var next = snapshot
        next.libraryItems.removeAll { $0.id == id }
        snapshot = next
        persist(next)
    }

    // MARK: - PDF 识别课文的任务

    /// 新增或更新一条 PDF 导入任务（新任务排在最前）
    func upsertPdfImportTask(_ task: PdfImportTask) {
        var next = snapshot
        if let idx = next.pdfImports.firstIndex(where: { $0.id == task.id }) {
            next.pdfImports[idx] = task
        } else {
            next.pdfImports.insert(task, at: 0)
        }
        snapshot = next
        persist(next)
    }

    /// 修改一条任务并刷新它的更新时间；任务已经不在了就什么都不做
    func updatePdfImportTask(_ id: String, _ update: (inout PdfImportTask) -> Void) {
        var next = snapshot
        guard let idx = next.pdfImports.firstIndex(where: { $0.id == id }) else { return }
        var task = next.pdfImports[idx]
        update(&task)
        task.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
        next.pdfImports[idx] = task
        snapshot = next
        persist(next)
    }

    /// 删除一条任务，连同它在 pdf_imports 里的 PDF 副本（半截的 .part 也一起清掉）
    func deletePdfImportTask(_ id: String) {
        let target = snapshot.pdfImports.first { $0.id == id }
        var next = snapshot
        next.pdfImports.removeAll { $0.id == id }
        snapshot = next
        persist(next)
        if let target = target {
            deleteFileIfOwned(target.filePath, in: pdfImportDir)
            deleteFileIfOwned(target.filePath + ".part", in: pdfImportDir)
        }
    }

    // MARK: - 网络目录

    /// 新增或更新一个网络目录（新目录排在最前）。只保存目录地址，不保存目录里的内容
    func upsertRemoteCatalog(_ source: RemoteCatalogSource) {
        var next = snapshot
        if let idx = next.remoteCatalogs.firstIndex(where: { $0.id == source.id }) {
            next.remoteCatalogs[idx] = source
        } else {
            next.remoteCatalogs.insert(source, at: 0)
        }
        snapshot = next
        persist(next)
    }

    /// 删除一个网络目录：只去掉这台设备上保存的地址，已经识别的课文不受影响
    func deleteRemoteCatalog(_ id: String) {
        var next = snapshot
        next.remoteCatalogs.removeAll { $0.id == id }
        snapshot = next
        persist(next)
    }

    /// 读取内置背诵库（随 App 打包的 Resources/recitation_pack.json，约 1.0MB）。
    /// 解析在后台线程进行，完成后回到主线程回调；只解析一次并缓存。
    nonisolated static func loadRecitationPack(completion: @escaping (RecitationPack?) -> Void) {
        if let cached = recitationPackCache {
            DispatchQueue.main.async { completion(cached) }
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var pack: RecitationPack? = nil
            if let url = Bundle.main.url(forResource: "recitation_pack", withExtension: "json"),
               let data = try? Data(contentsOf: url) {
                pack = try? JSONDecoder().decode(RecitationPack.self, from: data)
            }
            recitationPackCache = pack
            DispatchQueue.main.async { completion(pack) }
        }
    }

    func newAudioURL() -> URL {
        audioDir.appendingPathComponent("rec_\(Int64(Date().timeIntervalSince1970 * 1000)).wav")
    }

    func saveImageToDisk(_ image: UIImage, prefix: String = "img") -> URL? {
        let url = imagesDir.appendingPathComponent("\(prefix)_\(Int64(Date().timeIntervalSince1970 * 1000)).jpg")
        guard let data = image.normalizedUpright(maxDim: 1800).jpegData(compressionQuality: 0.9) else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    func exportBackupJson() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        guard let data = try? encoder.encode(snapshot), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    func importBackupJson(_ raw: String) -> Bool {
        guard let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode(LocalDatabaseSnapshot.self, from: data) else {
            return false
        }
        snapshot = decoded
        persist(decoded)
        return true
    }

    static func formatTime(_ ms: Int64) -> String {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        return df.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
    }
}
