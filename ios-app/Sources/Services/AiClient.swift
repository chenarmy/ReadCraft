import Foundation
import CryptoKit

struct OcrResult {
    let pages: [String]
    let fullText: String
}

struct VisionArticleResult {
    let title: String
    let lang: String
    let content: String
}

struct HomeworkGradeResult {
    let subject: String
    let title: String
    let summary: String
    let ocrText: String
    let modelUsed: String
    let items: [HomeworkQuestionItem]
}

enum AiError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

final class AiClient {
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 180
        cfg.timeoutIntervalForResource = 240
        self.session = URLSession(configuration: cfg)
    }

    func resolveProfile(settings: AppSettings, routeKey: String) -> LlmProfile {
        routeKey == "zhipu" ? settings.zhipu : settings.deepseek
    }

    private func chatCompletionsURL(_ baseUrl: String) -> String {
        let clean = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if clean.hasSuffix("/chat/completions") { return clean }
        if clean.hasSuffix("/v4") || clean.hasSuffix("/v1") { return clean + "/chat/completions" }
        return clean + "/v1/chat/completions"
    }

    private func deepSeekToolURL(_ baseUrl: String, toolPath: String) -> String {
        let clean = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return clean.hasSuffix("/v1") ? clean + toolPath : clean + "/v1" + toolPath
    }

    private func extractJsonBlock(_ raw: String) -> String {
        HomeworkJsonParser.extractJsonBlock(raw)
    }

    private func guessMime(_ filename: String) -> String {
        let lower = filename.lowercased()
        if lower.hasSuffix(".png") { return "image/png" }
        if lower.hasSuffix(".webp") { return "image/webp" }
        if lower.hasSuffix(".gif") { return "image/gif" }
        if lower.hasSuffix(".pdf") { return "application/pdf" }
        if lower.hasSuffix(".docx") { return "application/vnd.openxmlformats-officedocument.wordprocessingml.document" }
        if lower.hasSuffix(".doc") { return "application/msword" }
        if lower.hasSuffix(".pptx") { return "application/vnd.openxmlformats-officedocument.presentationml.presentation" }
        if lower.hasSuffix(".wav") { return "audio/wav" }
        return "image/jpeg"
    }

    private func makeMultipartBody(
        boundary: String,
        fields: [String: String],
        fileField: String,
        fileName: String,
        mimeType: String,
        fileData: Data
    ) -> Data {
        var body = Data()
        for (k, v) in fields {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(k)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(v)\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        return body
    }

    func synthesizeSpeech(profile: LlmProfile, text: String, voiceId: String = "stella") async throws -> URL {
        let key = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AiError.message("请先在「模型设置」中配置 DeepSeek API Key") }
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { throw AiError.message("朗读文本为空") }

        let safeVoice = voiceId == "tide" ? "tide" : "stella"
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let ttsDir = cachesDir.appendingPathComponent("tts_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: ttsDir, withIntermediateDirectories: true)

        let digest = SHA256.hash(data: Data("\(safeVoice)|\(cleanText)".utf8))
        let hashHex = digest.map { String(format: "%02x", $0) }.joined()
        let cachedURL = ttsDir.appendingPathComponent("tts_\(String(hashHex.prefix(24))).wav")

        if FileManager.default.fileExists(atPath: cachedURL.path),
           let attrs = try? FileManager.default.attributesOfItem(atPath: cachedURL.path),
           let size = attrs[.size] as? NSNumber, size.intValue > 44 {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: cachedURL.path)
            return cachedURL
        }

        let urlStr = deepSeekToolURL(profile.baseUrl, toolPath: "/tools/tts")
        guard let url = URL(string: urlStr) else { throw AiError.message("无效的 TTS 地址") }

        let payload: [String: Any] = [
            "text": String(cleanText.prefix(4000)),
            "voice_id": safeVoice,
            "format": "wav",
            "filter_markdown": true
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await session.data(for: req)
        let httpResp = resp as? HTTPURLResponse
        let code = httpResp?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let errText = String(data: data, encoding: .utf8)?.prefix(180) ?? ""
            throw AiError.message("TTS 请求失败 (\(code)): \(errText)")
        }
        let ct = (httpResp?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard !ct.contains("json"), data.count > 44 else {
            throw AiError.message("TTS 未返回有效音频")
        }

        try data.write(to: cachedURL, options: .atomic)
        pruneTtsCache(dir: ttsDir, maxFiles: 80)
        return cachedURL
    }

    private func pruneTtsCache(dir: URL, maxFiles: Int) {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let wavs = files.filter { $0.pathExtension.lowercased() == "wav" }
        guard wavs.count > maxFiles else { return }
        let sorted = wavs.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return da < db
        }
        for f in sorted.prefix(wavs.count - maxFiles) {
            try? FileManager.default.removeItem(at: f)
        }
    }

    /// - Parameter onProgress: 上传每一段之前在主线程回调（当前段序号从 1 开始，总段数），用于显示转写进度
    func transcribeAudio(
        profile: LlmProfile,
        wavURL: URL,
        onProgress: ((Int, Int) -> Void)? = nil
    ) async throws -> String {
        let key = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AiError.message("请先在「模型设置」中配置 DeepSeek API Key") }

        let chunks = WavChunker.splitIfNeeded(sourceURL: wavURL)
        let urlStr = deepSeekToolURL(profile.baseUrl, toolPath: "/tools/asr")
        guard let url = URL(string: urlStr) else { throw AiError.message("无效的 ASR 地址") }

        var parts: [String] = []
        defer {
            for c in chunks where c != wavURL {
                try? FileManager.default.removeItem(at: c)
            }
        }

        for (idx, chunk) in chunks.enumerated() {
            if let onProgress = onProgress {
                await MainActor.run { onProgress(idx + 1, chunks.count) }
            }
            let fileData = try Data(contentsOf: chunk)
            let boundary = "Boundary-\(UUID().uuidString)"
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.httpBody = makeMultipartBody(
                boundary: boundary,
                fields: [:],
                fileField: "file",
                fileName: chunk.lastPathComponent,
                mimeType: "audio/wav",
                fileData: fileData
            )

            let (data, resp) = try await session.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let raw = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard (200..<300).contains(code) else { throw AiError.message("ASR 失败 (\(code)): \(raw)") }
            if let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
               let txt = (obj["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !txt.isEmpty {
                parts.append(txt)
            }
        }
        return parts.joined(separator: " ")
    }

    func recognizeFileOcr(profile: LlmProfile, fileURL: URL, purpose: String) async throws -> OcrResult {
        let key = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AiError.message("请先在「模型设置」中配置 DeepSeek API Key") }
        let urlStr = deepSeekToolURL(profile.baseUrl, toolPath: "/tools/ocr")
        guard let url = URL(string: urlStr) else { throw AiError.message("无效的 OCR 地址") }

        let safePurpose = purpose == "rich_layout_recognition" ? "rich_layout_recognition" : "text_recognition"
        let fileData = try Data(contentsOf: fileURL)
        let boundary = "Boundary-\(UUID().uuidString)"

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = makeMultipartBody(
            boundary: boundary,
            fields: ["purpose": safePurpose],
            fileField: "file",
            fileName: fileURL.lastPathComponent,
            mimeType: guessMime(fileURL.lastPathComponent),
            fileData: fileData
        )

        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let raw = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard (200..<300).contains(code) else { throw AiError.message("OCR 失败 (\(code)): \(raw)") }

        guard let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let pagesArr = obj["pages"] as? [[String: Any]] else {
            return OcrResult(pages: raw.isEmpty ? [] : [raw], fullText: raw)
        }
        let pages = pagesArr.compactMap { ($0["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return OcrResult(pages: pages, fullText: pages.joined(separator: "\n\n"))
    }

    func callChatText(profile: LlmProfile, systemPrompt: String, userPrompt: String, maxTokens: Int = 1500) async throws -> String {
        let key = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AiError.message("请先在「模型设置」中配置 \(profile.name) API Key") }
        let model = profile.textModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let payload: [String: Any] = [
            "model": model.isEmpty ? "deepseek-chat" : model,
            "max_tokens": maxTokens,
            "temperature": 0.2,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userPrompt]
            ]
        ]
        return try await executeChat(baseUrl: profile.baseUrl, apiKey: key, payload: payload)
    }

    func callChatVision(profile: LlmProfile, imageURL: URL, systemPrompt: String, userPrompt: String, maxTokens: Int = 2500) async throws -> String {
        let key = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AiError.message("请先在「模型设置」中配置 \(profile.name) API Key") }
        let imgData = try Data(contentsOf: imageURL)
        let b64 = imgData.base64EncodedString()
        let dataUrl = "data:\(guessMime(imageURL.lastPathComponent));base64,\(b64)"
        let model = profile.visionModel.trimmingCharacters(in: .whitespacesAndNewlines)

        let payload: [String: Any] = [
            "model": model.isEmpty ? "deepseek-flash" : model,
            "max_tokens": maxTokens,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": systemPrompt],
                [
                    "role": "user",
                    "content": [
                        ["type": "image_url", "image_url": ["url": dataUrl]],
                        ["type": "text", "text": userPrompt]
                    ]
                ]
            ]
        ]
        return try await executeChat(baseUrl: profile.baseUrl, apiKey: key, payload: payload)
    }

    private func executeChat(baseUrl: String, apiKey: String, payload: [String: Any]) async throws -> String {
        guard let url = URL(string: chatCompletionsURL(baseUrl)) else {
            throw AiError.message("无效的 API 地址")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let raw = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard (200..<300).contains(code) else { throw AiError.message("模型调用失败 (\(code)): \(raw)") }

        if let root = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
           let choices = root["choices"] as? [[String: Any]],
           let msg = choices.first?["message"] as? [String: Any],
           let content = msg["content"] as? String {
            return content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        throw AiError.message("模型返回格式解析失败")
    }

    func extractArticleVision(profile: LlmProfile, imageURL: URL) async throws -> VisionArticleResult {
        let sys = "你是专业阅读学习助手。请准确识别图片中的文章正文，过滤页眉页码与噪点，仅返回合法 JSON。"
        let user = "{\"title\":\"文章标题\",\"lang\":\"ZH或EN或MIXED\",\"content\":\"干净排版后的正文内容\"}。不要输出额外说明。"
        let raw = try await callChatVision(profile: profile, imageURL: imageURL, systemPrompt: sys, userPrompt: user, maxTokens: 2500)
        let jsonStr = extractJsonBlock(raw)
        if let obj = try? JSONSerialization.jsonObject(with: Data(jsonStr.utf8)) as? [String: Any] {
            return VisionArticleResult(
                title: (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "拍照录入文章",
                lang: (obj["lang"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "ZH",
                content: (obj["content"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? raw
            )
        }
        return VisionArticleResult(title: "拍照录入文章", lang: "ZH", content: raw)
    }

    func analyzeReadingErrors(profile: LlmProfile, expectedText: String, recognizedText: String, accuracy: Int) async throws -> String {
        let sys = "你是严谨温和的中英文阅读教练。请对比原文与录音转写文本，区分「可能是同音字/语音识别偏差」与「真实漏读/错读/多读」，用 3 条以内简明要点给出纠错与记忆提示。"
        let user = "【原文】\n\(expectedText)\n\n【录音转写】\n\(recognizedText)\n\n【本地比对准确度】\(accuracy)%\n请给出简洁点评："
        return try await callChatText(profile: profile, systemPrompt: sys, userPrompt: user, maxTokens: 800)
    }

    func gradeHomework(settings: AppSettings, imageURL: URL, channel: String, subjectHint: String) async throws -> HomeworkGradeResult {
        let effSub = subjectHint == "自动识别" ? "综合学科" : subjectHint
        let schema = "请严格只返回纯 JSON 对象，不要包含 Markdown 代码块或任何额外说明；所有字段必须为纯文本字符串，数学符号请使用普通字符（如 ×、÷、√、²、1/2），不要使用未转义的 LaTeX 反斜杠。格式：{\"subject\":\"学科名\",\"title\":\"作业简短标题\",\"summary\":\"总体评价与对错统计\",\"items\":[{\"no\":\"第 1 题\",\"question\":\"题干摘要\",\"userAnswer\":\"学生手写答案\",\"correctAnswer\":\"参考答案\",\"status\":\"CORRECT或WRONG或PARTIAL\",\"explanation\":\"清晰分步解析\",\"knowledge\":\"知识点\"}]}"

        if channel == "ocr_reason" {
            let ocrRes = try await recognizeFileOcr(profile: settings.deepseek, fileURL: imageURL, purpose: "rich_layout_recognition")
            let tp = resolveProfile(settings: settings, routeKey: settings.routeText)
            let sys = "你是严谨耐心的全科作业批改老师。当前学科提示：\(subjectHint)。"
            let user = "以下是作业图片 OCR 识别出的内容，请逐题批改并指出错因：\n\n\(ocrRes.fullText)\n\n\(schema)"
            let raw = try await callChatText(profile: tp, systemPrompt: sys, userPrompt: user, maxTokens: 4096)
            return HomeworkJsonParser.parseHomework(raw: raw, fallbackSubject: effSub, ocrText: ocrRes.fullText, modelUsed: "DeepSeek OCR + \(tp.name)(\(tp.textModel))")
        } else {
            let vp = resolveProfile(settings: settings, routeKey: settings.routeVision)
            let sys = "你是严谨耐心的全科作业批改老师。请仔细查看作业图片中的印刷题干与手写答案，逐题判断对错。学科提示：\(subjectHint)。"
            let user = "请逐题批改图片中的作业并给出分步解析。\(schema)"
            let raw = try await callChatVision(profile: vp, imageURL: imageURL, systemPrompt: sys, userPrompt: user, maxTokens: 4096)
            return HomeworkJsonParser.parseHomework(raw: raw, fallbackSubject: effSub, ocrText: "", modelUsed: "\(vp.name)(\(vp.visionModel))")
        }
    }

    func testConnection(profile: LlmProfile) async throws -> Int {
        let start = Date()
        _ = try await callChatText(profile: profile, systemPrompt: "Reply OK only.", userPrompt: "ping", maxTokens: 16)
        return Int(Date().timeIntervalSince(start) * 1000)
    }
}

enum HomeworkJsonParser {
    static func extractJsonBlock(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let regex = try? NSRegularExpression(pattern: "```(?:json|JSON)?\\s*([\\s\\S]*?)```", options: []),
           let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let r = Range(match.range(at: 1), in: text) {
            text = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            if text.lowercased().hasPrefix("```json") { text = String(text.dropFirst(7)) }
            else if text.hasPrefix("```") { text = String(text.dropFirst(3)) }
            if text.hasSuffix("```") { text = String(text.dropLast(3)) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let firstObj = text.firstIndex(of: "{")
        let firstArr = text.firstIndex(of: "[")
        let start: String.Index?
        if let fo = firstObj, let fa = firstArr {
            start = min(fo, fa)
        } else {
            start = firstObj ?? firstArr
        }
        guard let s = start else { return text }
        let closeChar: Character = text[s] == "{" ? "}" : "]"
        if let end = text.lastIndex(of: closeChar), end > s {
            return String(text[s...end])
        }
        return String(text[s...])
    }

    static func repairJsonString(_ input: String) -> String {
        let chars = Array(input)
        var out = ""
        out.reserveCapacity(chars.count + 32)
        var inString = false
        var i = 0

        func startsWithCmd(_ cmd: String, at idx: Int) -> Bool {
            let cmdChars = Array(cmd)
            guard idx + cmdChars.count <= chars.count else { return false }
            for k in 0..<cmdChars.count {
                if chars[idx + k] != cmdChars[k] { return false }
            }
            return true
        }

        while i < chars.count {
            let ch = chars[i]
            if !inString {
                if ch == "\"" { inString = true }
                out.append(ch)
                i += 1
                continue
            }
            if ch == "\"" {
                inString = false
                out.append(ch)
                i += 1
            } else if ch == "\n" {
                out.append("\\n")
                i += 1
            } else if ch == "\r" {
                i += 1
            } else if ch == "\t" {
                out.append("\\t")
                i += 1
            } else if ch == "\\" {
                if i + 1 >= chars.count {
                    out.append("\\\\")
                    i += 1
                } else {
                    let next = chars[i + 1]
                    let isLatex =
                        (next == "f" && startsWithCmd("\\frac", at: i)) ||
                        (next == "t" && (startsWithCmd("\\times", at: i) || startsWithCmd("\\text", at: i) || startsWithCmd("\\theta", at: i) || startsWithCmd("\\tau", at: i))) ||
                        (next == "b" && (startsWithCmd("\\beta", at: i) || startsWithCmd("\\bar", at: i))) ||
                        (next == "r" && (startsWithCmd("\\right", at: i) || startsWithCmd("\\rho", at: i))) ||
                        (next == "n" && (startsWithCmd("\\nabla", at: i) || startsWithCmd("\\neq", at: i) || startsWithCmd("\\nu", at: i)))
                    let validSimple = next == "\"" || next == "\\" || next == "/" || next == "b" || next == "f" || next == "n" || next == "r" || next == "t"
                    var validUnicode = false
                    if next == "u" && i + 5 < chars.count {
                        let hexSet = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
                        validUnicode = (2...5).allSatisfy { offset in
                            chars[i + offset].unicodeScalars.allSatisfy { hexSet.contains($0) }
                        }
                    }
                    if !isLatex && (validSimple || validUnicode) {
                        out.append("\\")
                        out.append(next)
                        i += 2
                    } else {
                        out.append("\\\\")
                        i += 1
                    }
                }
            } else {
                out.append(ch)
                i += 1
            }
        }
        if let trailingComma = try? NSRegularExpression(pattern: ",\\s*([}\\]])", options: []) {
            let range = NSRange(out.startIndex..., in: out)
            return trailingComma.stringByReplacingMatches(in: out, range: range, withTemplate: "$1")
        }
        return out
    }

    static func parseHomework(
        raw: String,
        fallbackSubject: String,
        ocrText: String,
        modelUsed: String,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) -> HomeworkGradeResult {
        let candidate = extractJsonBlock(raw)
        let repaired = repairJsonString(candidate)

        if let res = parseJsonToResult(candidate, fallbackSubject: fallbackSubject, ocrText: ocrText, modelUsed: modelUsed, now: now) {
            return res
        }
        if let res = parseJsonToResult(repaired, fallbackSubject: fallbackSubject, ocrText: ocrText, modelUsed: modelUsed, now: now) {
            return res
        }
        if let salvaged = salvageTruncatedJson(repaired, fallbackSubject: fallbackSubject, ocrText: ocrText, modelUsed: modelUsed, now: now) {
            return salvaged
        }

        let readable = formatReadableFallback(raw)
        return HomeworkGradeResult(
            subject: fallbackSubject,
            title: "\(fallbackSubject)作业批改结果",
            summary: "已完成智能批改，请核对下方解析内容。",
            ocrText: ocrText,
            modelUsed: modelUsed,
            items: [
                HomeworkQuestionItem(
                    id: "hwi_\(now)_0",
                    no: "完整批改报告",
                    question: "本次作业批改汇总",
                    userAnswer: "-",
                    correctAnswer: "-",
                    status: "PARTIAL",
                    explanation: readable,
                    knowledge: fallbackSubject
                )
            ]
        )
    }

    static func rescueRecordIfNeeded(_ record: HomeworkRecord) -> HomeworkRecord {
        if record.items.count == 1 {
            let exp = record.items[0].explanation.trimmingCharacters(in: .whitespacesAndNewlines)
            if looksLikeJsonPayload(exp) {
                let parsed = parseHomework(
                    raw: exp,
                    fallbackSubject: record.subject,
                    ocrText: record.ocrText,
                    modelUsed: record.modelUsed,
                    now: record.createdAt
                )
                var copy = record
                if !parsed.subject.isEmpty { copy.subject = parsed.subject }
                if !parsed.title.isEmpty { copy.title = parsed.title }
                if !parsed.summary.isEmpty { copy.summary = parsed.summary }
                copy.items = parsed.items
                return copy
            }
        }
        var copy = record
        copy.summary = sanitizeExplanationForDisplay(record.summary)
        copy.items = record.items.map { item in
            var q = item
            q.explanation = sanitizeExplanationForDisplay(item.explanation)
            return q
        }
        return copy
    }

    static func sanitizeExplanationForDisplay(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        if !looksLikeJsonPayload(trimmed) { return trimmed }

        let extracted = extractJsonBlock(trimmed)
        let repaired = repairJsonString(extracted)
        if let data = extracted.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            let formatted = formatAnyHumanReadable(obj)
            if !formatted.isEmpty { return formatted }
        }
        if let data = repaired.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            let formatted = formatAnyHumanReadable(obj)
            if !formatted.isEmpty { return formatted }
        }
        return formatReadableFallback(trimmed)
    }

    private static func looksLikeJsonPayload(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("{") || t.hasPrefix("[") || t.lowercased().hasPrefix("```json") ||
            (t.contains("\"items\"") && t.contains("\"explanation\"")) ||
            (t.contains("\"question\"") && t.contains("\"correctAnswer\""))
    }

    private static func parseJsonToResult(
        _ jsonText: String,
        fallbackSubject: String,
        ocrText: String,
        modelUsed: String,
        now: Int64
    ) -> HomeworkGradeResult? {
        guard let data = jsonText.data(using: .utf8),
              let anyObj = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        if let obj = anyObj as? [String: Any] {
            let subject = firstReadable(obj, keys: ["subject"], defaultVal: fallbackSubject)
            let title = firstReadable(obj, keys: ["title"], defaultVal: "\(subject)作业批改")
            let summary = firstReadable(obj, keys: ["summary"], defaultVal: "批改完成，请逐题核对解析。")
            let rawItems = (obj["items"] ?? obj["questions"] ?? obj["results"] ?? obj["problems"]) as? [[String: Any]] ?? []
            let items = rawItems.enumerated().map { idx, it in
                parseSingleItem(it, idx: idx, subject: subject, now: now)
            }
            if !items.isEmpty {
                return HomeworkGradeResult(subject: subject, title: title, summary: summary, ocrText: ocrText, modelUsed: modelUsed, items: items)
            }
            if obj["question"] != nil || obj["explanation"] != nil || obj["analysis"] != nil {
                return HomeworkGradeResult(subject: subject, title: title, summary: summary, ocrText: ocrText, modelUsed: modelUsed, items: [parseSingleItem(obj, idx: 0, subject: subject, now: now)])
            }
        } else if let arr = anyObj as? [[String: Any]], !arr.isEmpty {
            let items = arr.enumerated().map { idx, it in
                parseSingleItem(it, idx: idx, subject: fallbackSubject, now: now)
            }
            return HomeworkGradeResult(subject: fallbackSubject, title: "\(fallbackSubject)作业批改", summary: "批改完成，共识别 \(items.count) 题。", ocrText: ocrText, modelUsed: modelUsed, items: items)
        }
        return nil
    }

    private static func parseSingleItem(_ it: [String: Any], idx: Int, subject: String, now: Int64) -> HomeworkQuestionItem {
        let stRaw = firstReadable(it, keys: ["status"], defaultVal: "WRONG").uppercased()
        let status: String
        if stRaw.contains("CORRECT") || stRaw == "RIGHT" || stRaw == "PASS" || stRaw == "正确" {
            status = "CORRECT"
        } else if stRaw.contains("PARTIAL") || stRaw.contains("HALF") || stRaw.contains("部分") {
            status = "PARTIAL"
        } else {
            status = "WRONG"
        }
        let rawExp = firstReadable(it, keys: ["explanation", "analysis", "reason", "detail", "solution"], defaultVal: "")
        let cleanExp = sanitizeExplanationForDisplay(rawExp).nilIfEmpty ?? "请核对参考答案与解题步骤。"
        return HomeworkQuestionItem(
            id: "hwi_\(now)_\(idx)",
            no: firstReadable(it, keys: ["no", "number", "index"], defaultVal: "第 \(idx + 1) 题"),
            question: firstReadable(it, keys: ["question", "stem", "title", "content"], defaultVal: "第 \(idx + 1) 题"),
            userAnswer: firstReadable(it, keys: ["userAnswer", "user_answer", "studentAnswer", "student_answer"], defaultVal: "未识别到作答"),
            correctAnswer: firstReadable(it, keys: ["correctAnswer", "correct_answer", "answer", "referenceAnswer"], defaultVal: "-"),
            status: status,
            explanation: cleanExp,
            knowledge: firstReadable(it, keys: ["knowledge", "knowledgePoint", "topic"], defaultVal: subject)
        )
    }

    private static func salvageTruncatedJson(
        _ text: String,
        fallbackSubject: String,
        ocrText: String,
        modelUsed: String,
        now: Int64
    ) -> HomeworkGradeResult? {
        let subject = extractFieldByRegex(text, field: "subject").nilIfEmpty ?? fallbackSubject
        let title = extractFieldByRegex(text, field: "title").nilIfEmpty ?? "\(subject)作业批改"
        let summary = extractFieldByRegex(text, field: "summary").nilIfEmpty ?? "批改完成，已解析出以下题目。"

        let keyCandidates = ["\"items\"", "\"questions\"", "\"results\""]
        guard let keyRange = keyCandidates.compactMap({ text.range(of: $0) }).first,
              let arrStart = text[keyRange.upperBound...].firstIndex(of: "[") else {
            return nil
        }

        let tail = Array(text[text.index(after: arrStart)...])
        var items: [HomeworkQuestionItem] = []
        var depth = 0
        var objStart = -1
        var inStr = false
        var escaped = false

        for (i, ch) in tail.enumerated() {
            if inStr {
                if escaped { escaped = false }
                else if ch == "\\" { escaped = true }
                else if ch == "\"" { inStr = false }
            } else {
                if ch == "\"" {
                    inStr = true
                } else if ch == "{" {
                    if depth == 0 { objStart = i }
                    depth += 1
                } else if ch == "}" {
                    if depth > 0 {
                        depth -= 1
                        if depth == 0 && objStart >= 0 {
                            let chunk = String(tail[objStart...i])
                            if let data = chunk.data(using: .utf8),
                               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                                items.append(parseSingleItem(obj, idx: items.count, subject: subject, now: now))
                            }
                            objStart = -1
                        }
                    }
                } else if ch == "]" && depth == 0 {
                    break
                }
            }
        }
        return items.isEmpty ? nil : HomeworkGradeResult(subject: subject, title: title, summary: summary, ocrText: ocrText, modelUsed: modelUsed, items: items)
    }

    private static func extractFieldByRegex(_ text: String, field: String) -> String {
        let pattern = "\"\(field)\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\""
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else {
            return ""
        }
        return String(text[r])
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func formatAnyHumanReadable(_ val: Any) -> String {
        if val is NSNull { return "" }
        if let s = val as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = val as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue ? "true" : "false"
            }
            return n.stringValue
        }
        if let arr = val as? [Any] {
            return arr.map { formatAnyHumanReadable($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        if let dict = val as? [String: Any] {
            if let itemsArr = (dict["items"] ?? dict["questions"] ?? dict["results"]) as? [[String: Any]], !itemsArr.isEmpty {
                var parts: [String] = []
                let sum = firstReadable(dict, keys: ["summary"], defaultVal: "")
                if !sum.isEmpty { parts.append(sum) }
                for (idx, obj) in itemsArr.enumerated() {
                    let no = firstReadable(obj, keys: ["no", "number"], defaultVal: "第 \(idx + 1) 题")
                    let q = firstReadable(obj, keys: ["question", "stem"], defaultVal: "")
                    let ans = firstReadable(obj, keys: ["correctAnswer", "answer"], defaultVal: "")
                    let exp = firstReadable(obj, keys: ["explanation", "analysis"], defaultVal: "")
                    var line = "【\(no)】"
                    if !q.isEmpty { line += " \(q)" }
                    if !ans.isEmpty { line += "\n参考答案：\(ans)" }
                    if !exp.isEmpty { line += "\n解析：\(exp)" }
                    parts.append(line)
                }
                return parts.joined(separator: "\n\n")
            }
            let labels: [String: String] = [
                "summary": "总结", "question": "题目", "userAnswer": "作答",
                "correctAnswer": "参考答案", "explanation": "解析", "analysis": "解析",
                "steps": "步骤", "knowledge": "知识点", "tip": "提示"
            ]
            return dict.keys.sorted().compactMap { k in
                guard let v = dict[k] else { return nil }
                let str = formatAnyHumanReadable(v)
                return str.isEmpty ? nil : "\(labels[k] ?? k)：\(str)"
            }.joined(separator: "\n")
        }
        return "\(val)".trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func formatReadableFallback(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("```json") { cleaned = String(cleaned.dropFirst(7)) }
        else if cleaned.hasPrefix("```") { cleaned = String(cleaned.dropFirst(3)) }
        if cleaned.hasSuffix("```") { cleaned = String(cleaned.dropLast(3)) }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        let exp = extractFieldByRegex(cleaned, field: "explanation")
        let sum = extractFieldByRegex(cleaned, field: "summary")
        if !exp.isEmpty || !sum.isEmpty {
            return [sum, exp].filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        cleaned = cleaned
            .replacingOccurrences(of: "{", with: "")
            .replacingOccurrences(of: "}", with: "")
            .replacingOccurrences(of: "[", with: "")
            .replacingOccurrences(of: "]", with: "")
            .replacingOccurrences(of: "\"", with: "")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func firstReadable(_ dict: [String: Any], keys: [String], defaultVal: String) -> String {
        for k in keys {
            guard let v = dict[k] else { continue }
            let str = formatAnyHumanReadable(v).trimmingCharacters(in: .whitespacesAndNewlines)
            if !str.isEmpty { return str }
        }
        return defaultVal
    }
}

private extension String {
    var nilIfEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
