import Foundation

/**
 * PDF 识别课文的纯逻辑：文件名 → 标签、按页分块、提示词、模型返回的 JSON → 课文、跨块合并、课文 → 文章。
 * 不依赖界面，便于单元测试；与 Android 端的 PdfImportEngine 规则保持一致。
 */
enum PdfImportEngine {
    static let sourceType = "PDF 识别"
    static let chunkPages = 10

    /// 还没出结果的任务状态：排队、整本识别、拆分课文（队列只认这三种）
    static let activeStatuses: Set<String> = ["pending", "ocr", "splitting"]

    static let systemPrompt = "你是语文教材整理助手。只输出 JSON，不要输出任何解释或 Markdown 代码块。"

    static func buildUserPrompt(pages: [String], fromIndex: Int) -> String {
        var sb = "下面是一本教材按页 OCR 得到的文字，页与页之间用【第N页】分隔。\n"
        sb += "请找出其中适合朗读、背诵的课文篇目（现代文、古诗词、文言文、名句），忽略：目录、单元导语、生字表、拼音、注释、插图说明、课后练习、页眉页脚、页码。\n"
        sb += "只输出 JSON 数组，每项格式：\n"
        sb += "{\"title\":\"课文标题（不带课号）\",\"author\":\"作者，没有就空字符串\",\"startPage\":1,\"endPage\":2,\"text\":\"课文正文，保留原文标点和换行，去掉拼音\"}\n"
        sb += "要求：\n"
        sb += "1. 同一篇课文跨页时合并成一项，text 按原文顺序拼接。\n"
        sb += "2. 不要把练习题、识字表、和大人一起读等算作课文。\n"
        sb += "3. 如果这一段里没有课文，输出 []。\n\n"
        for (i, page) in pages.enumerated() {
            sb += "【第\(fromIndex + i + 1)页】\n"
            sb += page.trimmingCharacters(in: .whitespacesAndNewlines)
            sb += "\n\n"
        }
        return sb.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 把页按 chunkSize 页分块（下标从 0 开始，含首尾）；最后一块可以短一些
    static func chunkRanges(pageCount: Int, chunkSize: Int = chunkPages) -> [ClosedRange<Int>] {
        guard pageCount > 0 else { return [] }
        let size = max(1, chunkSize)
        var out: [ClosedRange<Int>] = []
        var start = 0
        while start < pageCount {
            let end = min(start + size, pageCount) - 1
            out.append(start...end)
            start = end + 1
        }
        return out
    }

    /// 从模型输出里解析课文；兼容 ```json 代码块、前后多余说明、{"lessons":[...]} 包装
    static func parseLessons(raw: String, pageCount: Int) -> [PdfImportLesson] {
        let block = HomeworkJsonParser.extractJsonBlock(raw)
        if block.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        guard let data = block.data(using: .utf8),
              let element = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        let rows: [[String: Any]]
        if let array = element as? [Any] {
            // 不是对象的项直接跳过
            rows = array.compactMap { $0 as? [String: Any] }
        } else if let obj = element as? [String: Any], let wrapped = obj["lessons"] as? [Any] {
            rows = wrapped.compactMap { $0 as? [String: Any] }
        } else {
            return []
        }
        var out: [PdfImportLesson] = []
        for obj in rows {
            let title = normalizeTitle(stringField(obj["title"]))
            let text = stringField(obj["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || text.count < 8 { continue }
            let start = intField(obj["startPage"]) ?? 0
            let end = intField(obj["endPage"]) ?? start
            out.append(PdfImportLesson(
                id: "lesson_\(start)_\(javaHashCode(title))",
                title: title,
                author: stringField(obj["author"]).trimmingCharacters(in: .whitespacesAndNewlines),
                text: text,
                // 页码夹到 0...pageCount；起始页越界时结束页一起落到最后一页
                startPage: min(max(start, 0), pageCount),
                endPage: min(max(end, max(start, 0)), pageCount)
            ))
        }
        return out
    }

    /// 去掉课号、「课文」前缀和书名号，标题里不留多余空白
    static func normalizeTitle(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.replacingOccurrences(of: "^[第\\s]*[一二三四五六七八九十百零\\d]+\\s*[课节讲单元]\\s*", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "^课文\\s*[一二三四五六七八九十百零\\d]*\\s*", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "^\\d+\\s+", with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "^[\\s\\d一二三四五六七八九十]+[、.．·]\\s*", with: "", options: .regularExpression)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: "《》「」“”\" "))
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return String(t.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
    }

    /**
     * 合并分块结果：同一标题且页码相接/重叠的篇目拼成一篇；其余按起始页排序。
     * 模型在分块边界偶尔会把一篇课文切成两段，这里按标题和页码把它们接回来。
     */
    static func mergeLessons(_ lessons: [PdfImportLesson], pageCount: Int) -> [PdfImportLesson] {
        // 页码未知的排在最后；其余按起始页、结束页排序。原始顺序作为最后一项比较，保证是稳定排序
        let sorted = lessons.enumerated().sorted { a, b in
            let startA = a.element.startPage <= 0 ? Int.max : a.element.startPage
            let startB = b.element.startPage <= 0 ? Int.max : b.element.startPage
            if startA != startB { return startA < startB }
            if a.element.endPage != b.element.endPage { return a.element.endPage < b.element.endPage }
            return a.offset < b.offset
        }.map { $0.element }

        var out: [PdfImportLesson] = []
        for lesson in sorted {
            guard let last = out.last else {
                out.append(lesson)
                continue
            }
            let sameTitle = normalizeTitle(last.title) == normalizeTitle(lesson.title)
            let adjacent = lesson.startPage <= 0 || last.endPage <= 0 || lesson.startPage <= last.endPage + 1
            guard sameTitle, adjacent else {
                out.append(lesson)
                continue
            }
            var merged = last
            if last.text.contains(lesson.text) || lesson.text.contains(last.text) {
                // 一段是另一段的一部分（分块边界处重叠）：取长的那个
                merged.text = lesson.text.count > last.text.count ? lesson.text : last.text
            } else {
                merged.text = trimTrailingWhitespace(last.text) + "\n\n" + trimLeadingWhitespace(lesson.text)
            }
            let end = max(last.endPage, lesson.endPage)
            merged.endPage = pageCount > 0 ? min(end, pageCount) : end
            if merged.author.isEmpty {
                merged.author = lesson.author
            }
            out[out.count - 1] = merged
        }
        return withUniqueIds(out)
    }

    /// 课文 → 文章：正文按空行切成朗读段，语言自动判断，标签用教材名（如「语文·一年级上册」）
    static func toArticle(lesson: PdfImportLesson, tag: String, now: Int64) -> ArticleItem {
        let content = lesson.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pages = content.contains("\n\n") ? PaginationEngine.splitByBlankLine(content) : []
        let trimmedTitle = lesson.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        return ArticleItem(
            id: "art_\(now)_\(lesson.id)",
            title: trimmedTitle.isEmpty ? String(content.prefix(18)) : trimmedTitle,
            lang: ReadingDiffEngine.detectLanguage(content),
            tag: cleanTag.isEmpty ? "PDF导入" : cleanTag,
            sourceType: sourceType,
            content: content,
            pages: pages,
            status: "NEW",
            createdAt: now,
            updatedAt: now
        )
    }

    /// 文件名 → 文章标签：语文/数学/英语 + 年级册次；认不出时用「PDF导入」
    static func tagFromFileName(_ rawName: String) -> String {
        var name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        name = name.replacingOccurrences(of: "\\.pdf(?:\\.\\d+)?$", with: "", options: [.regularExpression, .caseInsensitive])
        name = name.replacingOccurrences(of: "\\.(docx?|pptx?)$", with: "", options: [.regularExpression, .caseInsensitive])
        for prefix in ["义务教育教科书", "普通高中教科书", "教科书", "部编版", "统编版"] {
            name = name.replacingOccurrences(of: prefix, with: "")
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " ·-_—"))
        let grade = name.range(of: "([一二三四五六七八九]年级[上下]册|[七八九]年级[上下]册|[一二三四五六七八九]年级)", options: .regularExpression)
            .map { String(name[$0]) }
        let subject: String
        if name.contains("语文") {
            subject = "语文"
        } else if name.contains("英语") {
            subject = "英语"
        } else if name.contains("数学") {
            subject = "数学"
        } else {
            subject = ""
        }
        if !subject.isEmpty {
            if let grade = grade { return "\(subject)·\(grade)" }
            return subject
        }
        if let grade = grade { return "教材·\(grade)" }
        return "PDF导入"
    }

    static func taskStatusLabel(_ task: PdfImportTask) -> String {
        switch task.status {
        case "pending": return "等待识别"
        case "ocr": return "正在识别文字…"
        case "splitting":
            return task.progressTotal > 0 ? "正在拆分课文 \(task.progressCurrent)/\(task.progressTotal)" : "正在拆分课文…"
        case "ready": return "找到 \(task.lessons.count) 篇课文"
        case "importing": return "正在导入…"
        case "done": return "已导入 \(task.lessons.filter { !$0.importedArticleId.isEmpty }.count) 篇"
        case "failed": return "识别失败"
        case "cancelled": return "已取消"
        // v1.7：从网络目录下载的几步（与 Android 端文案一致）
        case "downloading": return task.progressCurrent > 0 ? "正在下载 \(task.progressCurrent)%" : "正在下载…"
        case "downloaded": return "已下载，还没有识别课文"
        case "download_failed": return "下载失败"
        default: return task.stageLabel
        }
    }

    // MARK: - 内部工具

    /// 模型给的字段按文本读取：字符串原样返回，数字、布尔转成文字；null 或没给返回空串
    private static func stringField(_ value: Any?) -> String {
        if let s = value as? String { return s }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue ? "true" : "false" }
            return n.stringValue
        }
        return ""
    }

    /// 模型给的页码：数字直接取整，数字字符串转成整数；其余当作没给
    private static func intField(_ value: Any?) -> Int? {
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.intValue
        }
        if let s = value as? String { return Int(s) }
        return nil
    }

    /// 与 Java/Kotlin 的 String.hashCode() 相同的 32 位散列：三端为同一篇课文生成相同的 id
    static func javaHashCode(_ text: String) -> Int32 {
        var hash: Int32 = 0
        for unit in text.utf16 {
            hash = hash &* 31 &+ Int32(unit)
        }
        return hash
    }

    /// 模型偶尔把同一篇课文输出两次，会造成 id 重复；重复的 id 依次加上序号
    private static func withUniqueIds(_ lessons: [PdfImportLesson]) -> [PdfImportLesson] {
        var seen: [String: Int] = [:]
        var out: [PdfImportLesson] = []
        out.reserveCapacity(lessons.count)
        for var lesson in lessons {
            if let count = seen[lesson.id] {
                seen[lesson.id] = count + 1
                lesson.id = "\(lesson.id)_\(count)"
            } else {
                seen[lesson.id] = 1
            }
            out.append(lesson)
        }
        return out
    }

    private static func trimTrailingWhitespace(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
    }

    private static func trimLeadingWhitespace(_ text: String) -> String {
        text.replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression)
    }
}

extension PdfImportTask {
    /// 还在队列里或正在识别、拆分：任务卡片上转圈的状态
    var inProgress: Bool { PdfImportEngine.activeStatuses.contains(status) }
    /// 界面上按「处理中」对待的状态（勾选框不可改、不能导入）
    var processing: Bool { inProgress || status == "importing" }
    /// 正在从网络目录下载。识别队列不认这一步，由后台下载（RemotePdfDownloader）负责
    var isDownloading: Bool { status == "downloading" }
}
