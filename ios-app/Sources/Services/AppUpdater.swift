import Foundation
import UIKit

struct AppUpdateInfo: Identifiable {
    var id: String { tag }
    let version: String
    let tag: String
    let releaseNotes: String
    let ipaUrl: String
    let releasePageUrl: String
    let altStoreSourceUrl: String
    let hasUpdate: Bool
}

enum VersionUtils {
    static let repoOwner = "chenarmy"
    static let repoName = "ReadCraft"
    static let versionManifestUrl = "https://github.com/\(repoOwner)/\(repoName)/releases/latest/download/version.json"
    static let altStoreSourceUrl = "https://github.com/\(repoOwner)/\(repoName)/releases/latest/download/altstore-source.json"
    static let githubLatestApiUrl = "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest"
    static let releasesPageUrl = "https://github.com/\(repoOwner)/\(repoName)/releases"

    static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") {
            s = String(s.dropFirst())
        }
        if let dash = s.firstIndex(of: "-") {
            s = String(s[..<dash])
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func compareVersions(_ v1: String, _ v2: String) -> Int {
        let p1 = normalize(v1).split(separator: ".").map { Int($0) ?? 0 }
        let p2 = normalize(v2).split(separator: ".").map { Int($0) ?? 0 }
        let n = max(p1.count, p2.count)
        for i in 0..<n {
            let a = i < p1.count ? p1[i] : 0
            let b = i < p2.count ? p2[i] : 0
            if a != b { return a < b ? -1 : 1 }
        }
        return 0
    }

    static func isNewerVersion(remote: String, local: String) -> Bool {
        compareVersions(remote, local) > 0
    }

    static func applyProxyPrefix(_ url: String, proxyPrefix: String) -> String {
        let clean = proxyPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, url.hasPrefix("https://github.com/") else { return url }
        let normalized = clean.hasSuffix("/") ? clean : clean + "/"
        return normalized + url
    }

    static func trollStoreInstallURL(ipaUrl: String) -> URL? {
        guard let encoded = ipaUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        return URL(string: "apple-magnifier://install?url=\(encoded)")
    }
}

final class AppUpdater {
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: cfg)
    }

    static func currentVersion() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "1.0.0"
    }

    func checkForUpdate(proxyPrefix: String = "") async throws -> AppUpdateInfo {
        let localVer = AppUpdater.currentVersion()

        // 1) 优先读取 GitHub Releases 静态 version.json（免 API 限流）
        let manifestStr = VersionUtils.applyProxyPrefix(VersionUtils.versionManifestUrl, proxyPrefix: proxyPrefix)
        if let raw = try? await fetchText(manifestStr),
           let parsed = parseManifestJson(raw, localVer: localVer) {
            return parsed
        }

        // 2) 回退读取 GitHub Releases Latest API
        let apiRaw = try await fetchText(VersionUtils.githubLatestApiUrl)
        if let parsed = parseGithubApiJson(apiRaw, localVer: localVer) {
            return parsed
        }
        throw AiError.message("未能解析最新版本信息，请稍后重试")
    }

    private func fetchText(_ urlStr: String) async throws -> String {
        guard let url = URL(string: urlStr) else {
            throw AiError.message("无效的更新地址")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("ReadCraft-iOS/\(AppUpdater.currentVersion())", forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw AiError.message("检查更新失败 (HTTP \(code))")
        }
        return (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func parseManifestJson(_ raw: String, localVer: String) -> AppUpdateInfo? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let verRaw = ((obj["version"] as? String) ?? (obj["tag"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !verRaw.isEmpty else { return nil }
        let normVer = VersionUtils.normalize(verRaw)
        let tag = ((obj["tag"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "v\(normVer)"
        let notes = ((obj["releaseNotes"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "包含功能优化与问题修复。"
        let releasePage = ((obj["releasePageUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "\(VersionUtils.releasesPageUrl)/tag/\(tag)"
        let iosObj = obj["ios"] as? [String: Any]
        let ipaUrl = ((iosObj?["ipaUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? releasePage
        let altUrl = ((iosObj?["altStoreSourceUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? VersionUtils.altStoreSourceUrl

        return AppUpdateInfo(
            version: normVer,
            tag: tag,
            releaseNotes: notes,
            ipaUrl: ipaUrl,
            releasePageUrl: releasePage,
            altStoreSourceUrl: altUrl,
            hasUpdate: VersionUtils.isNewerVersion(remote: normVer, local: localVer)
        )
    }

    private func parseGithubApiJson(_ raw: String, localVer: String) -> AppUpdateInfo? {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = (obj["tag_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tag.isEmpty else {
            return nil
        }
        let normVer = VersionUtils.normalize(tag)
        let notes = ((obj["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "包含功能优化与问题修复。"
        let htmlUrl = (obj["html_url"] as? String) ?? VersionUtils.releasesPageUrl
        let assets = obj["assets"] as? [[String: Any]] ?? []
        let ipaAsset = assets.first { (($0["name"] as? String) ?? "").lowercased().hasSuffix(".ipa") }
        let ipaUrl = (ipaAsset?["browser_download_url"] as? String) ?? htmlUrl

        return AppUpdateInfo(
            version: normVer,
            tag: tag,
            releaseNotes: notes,
            ipaUrl: ipaUrl,
            releasePageUrl: htmlUrl,
            altStoreSourceUrl: VersionUtils.altStoreSourceUrl,
            hasUpdate: VersionUtils.isNewerVersion(remote: normVer, local: localVer)
        )
    }
}
