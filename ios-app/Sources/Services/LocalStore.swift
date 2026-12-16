import Foundation
import UIKit

@MainActor
final class LocalStore: ObservableObject {
    @Published private(set) var snapshot: LocalDatabaseSnapshot

    private let dbURL: URL
    let imagesDir: URL
    let audioDir: URL

    init() {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.dbURL = docs.appendingPathComponent("readcraft_db.json")
        self.imagesDir = docs.appendingPathComponent("images", isDirectory: true)
        self.audioDir = docs.appendingPathComponent("audio", isDirectory: true)
        try? fm.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: audioDir, withIntermediateDirectories: true)

        if let data = try? Data(contentsOf: dbURL),
           let decoded = try? JSONDecoder().decode(LocalDatabaseSnapshot.self, from: data) {
            self.snapshot = decoded
        } else {
            let seeded = LocalStore.makeSeed()
            self.snapshot = seeded
            self.persist(seeded)
        }
    }

    private static func makeSeed() -> LocalDatabaseSnapshot {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let demoEn = ArticleItem(
            id: "art_demo_en",
            title: "The Power of Deliberate Reading",
            lang: "EN",
            tag: "英语精读",
            sourceType: "DeepSeek OCR · text_recognition",
            content: "Deliberate reading is not merely moving your eyes across lines of text. When you read aloud and listen carefully for mistakes, your brain builds stronger memory pathways. Repeating difficult sentences turns hesitation into lasting fluency.\n\nShort daily sessions beat occasional marathons. Keep your voice steady and verify every correction until it feels natural.",
            pages: [
                "Deliberate reading is not merely moving your eyes across lines of text. When you read aloud and listen carefully for mistakes, your brain builds stronger memory pathways. Repeating difficult sentences turns hesitation into lasting fluency.",
                "Short daily sessions beat occasional marathons. Keep your voice steady and verify every correction until it feels natural."
            ],
            status: "PRACTICING",
            createdAt: now - 3600_000,
            updatedAt: now - 1800_000,
            pendingErrors: [
                PendingReadingError(
                    sentenceIndex: 0,
                    pageIndex: 0,
                    text: "Deliberate reading is not merely moving your eyes across lines of text.",
                    summary: "漏读「merely」"
                )
            ]
        )
        let demoZh = ArticleItem(
            id: "art_demo_zh",
            title: "《岳阳楼记》名段背诵",
            lang: "ZH",
            tag: "古诗文",
            sourceType: "拍照 · deepseek-flash",
            content: "予观夫巴陵胜状，在洞庭一湖。衔远山，吞长江，浩浩汤汤，横无际涯，朝晖夕阴，气象万千，此则岳阳楼之大观也，前人之述备矣。",
            status: "PRACTICING",
            createdAt: now - 7200_000,
            updatedAt: now - 3600_000,
            pendingErrors: [
                PendingReadingError(
                    sentenceIndex: 1,
                    pageIndex: 0,
                    text: "衔远山，吞长江，浩浩汤汤，横无际涯，朝晖夕阴，气象万千，此则岳阳楼之大观也，前人之述备矣。",
                    summary: "误读「汤 → 荡」 · 误读「阴 → 阳」"
                )
            ]
        )
        return LocalDatabaseSnapshot(articles: [demoEn, demoZh], homeworks: [], settings: AppSettings())
    }

    private func persist(_ value: LocalDatabaseSnapshot) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(value) {
            try? data.write(to: dbURL, options: .atomic)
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
            for s in target.sessions where !s.audioPath.isEmpty {
                let u = URL(fileURLWithPath: s.audioPath)
                if u.deletingLastPathComponent().standardizedFileURL == audioDir.standardizedFileURL {
                    try? FileManager.default.removeItem(at: u)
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
