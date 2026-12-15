import Foundation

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
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```json") { text = String(text.dropFirst(7)) }
        else if text.hasPrefix("```") { text = String(text.dropFirst(3)) }
        if text.hasSuffix("```") { text = String(text.dropLast(3)) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}"), first < last {
            return String(text[first...last])
        }
        return text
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

    func transcribeAudio(profile: LlmProfile, wavURL: URL) async throws -> String {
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

        for chunk in chunks {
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
        let schema = "请严格返回合法 JSON：{\"subject\":\"学科名\",\"title\":\"作业简短标题\",\"summary\":\"总体评价与对错统计\",\"items\":[{\"no\":\"第 1 题\",\"question\":\"题干摘要\",\"userAnswer\":\"学生手写答案\",\"correctAnswer\":\"参考答案\",\"status\":\"CORRECT或WRONG或PARTIAL\",\"explanation\":\"清晰分步解析\",\"knowledge\":\"知识点\"}]}。"

        if channel == "ocr_reason" {
            let ocrRes = try await recognizeFileOcr(profile: settings.deepseek, fileURL: imageURL, purpose: "rich_layout_recognition")
            let tp = resolveProfile(settings: settings, routeKey: settings.routeText)
            let sys = "你是严谨耐心的全科作业批改老师。当前学科提示：\(subjectHint)。"
            let user = "以下是作业图片 OCR 识别出的内容，请逐题批改并指出错因：\n\n\(ocrRes.fullText)\n\n\(schema)"
            let raw = try await callChatText(profile: tp, systemPrompt: sys, userPrompt: user, maxTokens: 3000)
            return parseHomework(raw: raw, fallbackSubject: effSub, ocrText: ocrRes.fullText, modelUsed: "DeepSeek OCR + \(tp.name)(\(tp.textModel))")
        } else {
            let vp = resolveProfile(settings: settings, routeKey: settings.routeVision)
            let sys = "你是严谨耐心的全科作业批改老师。请仔细查看作业图片中的印刷题干与手写答案，逐题判断对错。学科提示：\(subjectHint)。"
            let user = "请逐题批改图片中的作业并给出分步解析。\(schema)"
            let raw = try await callChatVision(profile: vp, imageURL: imageURL, systemPrompt: sys, userPrompt: user, maxTokens: 3000)
            return parseHomework(raw: raw, fallbackSubject: effSub, ocrText: "", modelUsed: "\(vp.name)(\(vp.visionModel))")
        }
    }

    func testConnection(profile: LlmProfile) async throws -> Int {
        let start = Date()
        _ = try await callChatText(profile: profile, systemPrompt: "Reply OK only.", userPrompt: "ping", maxTokens: 16)
        return Int(Date().timeIntervalSince(start) * 1000)
    }

    private func parseHomework(raw: String, fallbackSubject: String, ocrText: String, modelUsed: String) -> HomeworkGradeResult {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let jsonStr = extractJsonBlock(raw)
        if let obj = try? JSONSerialization.jsonObject(with: Data(jsonStr.utf8)) as? [String: Any],
           let rawItems = obj["items"] as? [[String: Any]], !rawItems.isEmpty {
            let subject = (obj["subject"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? fallbackSubject
            let title = (obj["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "\(subject)作业批改"
            let summary = (obj["summary"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "批改完成，请逐题核对解析。"
            let items: [HomeworkQuestionItem] = rawItems.enumerated().map { idx, it in
                let stRaw = ((it["status"] as? String) ?? "WRONG").uppercased()
                let status = (stRaw == "CORRECT" || stRaw == "PARTIAL") ? stRaw : "WRONG"
                return HomeworkQuestionItem(
                    id: "hwi_\(now)_\(idx)",
                    no: (it["no"] as? String)?.nilIfEmpty ?? "第 \(idx + 1) 题",
                    question: (it["question"] as? String) ?? "",
                    userAnswer: (it["userAnswer"] as? String)?.nilIfEmpty ?? "未识别到作答",
                    correctAnswer: (it["correctAnswer"] as? String) ?? "",
                    status: status,
                    explanation: (it["explanation"] as? String) ?? "",
                    knowledge: (it["knowledge"] as? String)?.nilIfEmpty ?? subject
                )
            }
            return HomeworkGradeResult(subject: subject, title: title, summary: summary, ocrText: ocrText, modelUsed: modelUsed, items: items)
        }
        return HomeworkGradeResult(
            subject: fallbackSubject,
            title: "\(fallbackSubject)作业批改结果",
            summary: "已保留模型完整批改内容",
            ocrText: ocrText,
            modelUsed: modelUsed,
            items: [
                HomeworkQuestionItem(
                    id: "hwi_\(now)_0",
                    no: "完整批改报告",
                    question: "详见下方解析",
                    userAnswer: "-",
                    correctAnswer: "-",
                    status: "PARTIAL",
                    explanation: raw,
                    knowledge: fallbackSubject
                )
            ]
        )
    }
}

private extension String {
    var nilIfEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
