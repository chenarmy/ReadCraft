import Foundation

/// 背诵库：内置包（古诗文 + 英语名篇）与自建文库共用同一套浏览、搜索与导入逻辑。
/// 与 Android 端的 RecitationLibrary 保持一致。
/// 文本约定：段落/诗节之间空一行，诗节内的诗行用单个换行分隔。
enum RecitationLibrary {
    static let stagePersonal = "我的文库"
    static let sourceBuiltIn = "背诵库"
    static let sourcePersonal = "我的文库"
    static let sourceAudio = "音频转写"

    static let builtInStages = ["小学", "初中", "高中", "课外", "英语"]
    private static let cnNum = ["一", "二", "三", "四", "五", "六", "七", "八", "九"]

    static func stageLabel(_ stage: String) -> String { stage == "课外" ? "课外拓展" : stage }

    static func gradeOptions(_ stage: String) -> [Int] {
        switch stage {
        case "小学": return Array(1...6)
        case "初中": return Array(7...9)
        default: return []
        }
    }

    static func gradeLabel(_ level: Int) -> String {
        (1...9).contains(level) ? "\(cnNum[level - 1])年级" : ""
    }

    static func countChars(_ text: String) -> Int { text.filter { !$0.isWhitespace }.count }

    /// 导入后文章的标签：学段 + 册次 / 英语难度 / 自建文库的分类
    static func tagOf(_ item: RecitationItem) -> String {
        switch item.stage {
        case stagePersonal:
            return item.category.isEmpty ? sourcePersonal : item.category
        case "课外":
            return "课外拓展"
        case "英语":
            return "英语·" + (item.volume.isEmpty ? "名篇" : item.volume)
        default:
            return [item.stage, item.volume].filter { !$0.isEmpty }.joined(separator: "·")
        }
    }

    /// 列表中显示的标题：中文篇目用《》并带作者，英语篇目为「标题 · 作者」，自建文库沿用用户填的标题
    static func displayTitle(_ item: RecitationItem, keyLinesOnly: Bool = false) -> String {
        if item.stage == stagePersonal { return item.title }
        if item.lang == "EN" {
            return item.title + (keyLinesOnly ? "（名句）" : "") + (item.author.isEmpty ? "" : " · \(item.author)")
        }
        return "《\(item.title)》" + (keyLinesOnly ? "名句" : "") + (item.author.isEmpty ? "" : "·\(item.author)")
    }

    static func subtitleOf(_ item: RecitationItem) -> String {
        var parts: [String] = []
        if !item.author.isEmpty { parts.append(item.author) }
        if !item.dynasty.isEmpty { parts.append(item.dynasty) }
        let where_ = item.stage == stagePersonal ? item.volume : (item.volume.isEmpty ? item.category : item.volume)
        if !where_.isEmpty && !parts.contains(where_) { parts.append(where_) }
        parts.append("\(countChars(item.text))字")
        return parts.joined(separator: " · ")
    }

    private static let plainStrip: CharacterSet = {
        var cs = CharacterSet.whitespacesAndNewlines
        cs.formUnion(.punctuationCharacters)
        cs.formUnion(.symbols)
        // 中文标点与全角符号
        for (lo, hi) in [(0x3000, 0x303F), (0xFF00, 0xFFEF)] {
            cs.insert(charactersIn: Unicode.Scalar(lo)!...Unicode.Scalar(hi)!)
        }
        return cs
    }()

    /// 归一化（去空白、标点，忽略大小写），搜索词与索引键使用同一规则
    static func plain(_ s: String) -> String {
        let lowered = s.lowercased()
        return String(String.UnicodeScalarView(lowered.unicodeScalars.filter { !plainStrip.contains($0) }))
    }

    /// 开头（用于「按开头搜索」）：取正文前 60 个字符，不含换行
    static func firstLine(_ item: RecitationItem) -> String {
        String(item.text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ").prefix(60))
    }

    /// 搜索索引键：标题、作者、朝代、册次、分类与开头拼接后再归一化；列表界面预先算好
    static func searchKey(_ item: RecitationItem) -> String {
        plain([item.title, item.author, item.dynasty, item.volume, item.category, firstLine(item)].joined(separator: "|"))
    }

    static func matches(entryKey: String, normalizedQuery: String) -> Bool {
        normalizedQuery.isEmpty || entryKey.contains(normalizedQuery)
    }

    static func search(_ items: [RecitationItem], query: String) -> [RecitationItem] {
        let q = plain(query)
        if q.isEmpty { return items }
        return items.filter { matches(entryKey: searchKey($0), normalizedQuery: q) }
    }

    private static let volumeOrder = [
        "必修上册", "必修下册", "选择性必修上册", "选择性必修中册", "选择性必修下册", "选修（2026起默写）",
        "现代散文", "名著选读", "作文范文",
        "诗经楚辞", "汉魏六朝", "唐诗", "宋词", "元曲", "明清诗文",
        "基础", "进阶"
    ]

    /// 册次的显示顺序：必修在选择性必修之前，上册在下册之前，课外诵读排在同学期教材之后
    static func volumeRank(_ volume: String) -> Int {
        if let idx = volumeOrder.firstIndex(of: volume) { return idx }
        let semester: Int
        if volume.contains("上册") { semester = 0 }
        else if volume.contains("全册") { semester = 1 }
        else if volume.contains("下册") { semester = 2 }
        else { semester = 3 }
        let extra = volume.contains("课外") ? 1 : 0
        return volumeOrder.count + semester + extra
    }

    /// 学段内的二级筛选项：小学/初中按年级，高中/课外/英语按册次（或专题、难度），我的文库按标签。
    /// 只看属于该学段的条目，册次按教学顺序排列。
    static func subFilters(_ items: [RecitationItem], stage: String) -> [String] {
        if stage == "小学" || stage == "初中" {
            return gradeOptions(stage).map { gradeLabel($0) }
        }
        var seen: [String] = []
        for item in items where item.stage == stage {
            let key = stage == stagePersonal ? (item.category.isEmpty ? sourcePersonal : item.category) : item.volume
            if !key.isEmpty && !seen.contains(key) { seen.append(key) }
        }
        return seen.sorted { volumeRank($0) < volumeRank($1) }
    }

    /// stage 为空串表示全部学段（保持数据包顺序）；sub 为空串表示不限制。
    /// 指定学段时结果按年级、册次排序（稳定排序，同册内保持数据包顺序）。
    static func filter(_ items: [RecitationItem], stage: String, sub: String = "") -> [RecitationItem] {
        let matched = items.filter { item in
            let stageOk = stage.isEmpty || item.stage == stage
            var subOk = sub.isEmpty
            if !subOk {
                switch item.stage {
                case "小学", "初中": subOk = gradeLabel(item.level) == sub
                case stagePersonal: subOk = (item.category.isEmpty ? sourcePersonal : item.category) == sub
                default: subOk = item.volume == sub
                }
            }
            return stageOk && subOk
        }
        if stage.isEmpty { return matched }
        return matched.enumerated()
            .sorted { a, b in
                let la = a.element.level, lb = b.element.level
                if la != lb { return la < lb }
                let va = volumeRank(a.element.volume), vb = volumeRank(b.element.volume)
                if va != vb { return va < vb }
                return a.offset < b.offset
            }
            .map { $0.element }
    }

    /// 把正文按空行切成朗读段：一个诗节或一个自然段为一段；单节超过 maxLines 行的均分成几段，
    /// 每段不超过 maxLines 行，保证朗读时整段显示、不被再切，也不会切出孤零零的一两行。
    static func toSegments(_ text: String, maxLines: Int = 5) -> [String] {
        let cap = min(20, max(2, maxLines))
        // 先按空行切成块，块内每行去掉首尾空白
        var blocks: [[String]] = []
        var current: [String] = []
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !current.isEmpty { blocks.append(current); current = [] }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { blocks.append(current) }

        var out: [String] = []
        for lines in blocks {
            if lines.count <= cap {
                out.append(lines.joined(separator: "\n"))
                continue
            }
            let parts = (lines.count + cap - 1) / cap
            let base = lines.count / parts
            let extra = lines.count % parts
            var start = 0
            for p in 0..<parts {
                let len = base + (p < extra ? 1 : 0)
                out.append(lines[start..<(start + len)].joined(separator: "\n"))
                start += len
            }
        }
        return out
    }

    /// 课标只要求背名句的文言文：仅导入名句，每个名句一段
    static func textForImport(_ item: RecitationItem, keyLinesOnly: Bool) -> String {
        (keyLinesOnly && !item.keyLines.isEmpty) ? item.keyLines.joined(separator: "\n\n") : item.text
    }

    static func toArticle(
        item: RecitationItem,
        now: Int64,
        keyLinesOnly: Bool = false,
        sourceType: String = sourceBuiltIn,
        maxLines: Int = 5
    ) -> ArticleItem {
        let useKeyLines = keyLinesOnly && !item.keyLines.isEmpty
        let segments = toSegments(textForImport(item, keyLinesOnly: keyLinesOnly), maxLines: maxLines)
        return ArticleItem(
            id: "art_\(now)",
            title: displayTitle(item, keyLinesOnly: useKeyLines),
            lang: item.lang,
            tag: tagOf(item),
            sourceType: sourceType,
            content: PaginationEngine.mergeSegments(segments),
            // 始终保存分段（哪怕只有一段）：朗读页按原文显示，保留诗行换行
            pages: segments,
            status: "NEW",
            createdAt: now,
            updatedAt: now
        )
    }

    static func toRecitationItem(_ lib: LibraryItem) -> RecitationItem {
        RecitationItem(
            id: "lib:\(lib.id)",
            lang: lib.lang,
            stage: stagePersonal,
            level: 0,
            category: lib.tag,
            title: lib.title,
            author: "",
            dynasty: "",
            volume: lib.sourceType,
            recite: "full",
            text: lib.text
        )
    }

    static func toLibraryItem(
        title: String,
        lang: String,
        tag: String,
        text: String,
        sourceType: String,
        now: Int64,
        id: String = ""
    ) -> LibraryItem {
        LibraryItem(
            id: id.isEmpty ? "lib_\(now)" : id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            lang: lang,
            tag: tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "日常精读" : tag.trimmingCharacters(in: .whitespacesAndNewlines),
            text: normalizeText(text),
            sourceType: sourceType,
            createdAt: now,
            updatedAt: now
        )
    }

    /// 统一文本格式：去掉行首行尾空格，连续空行压成一个空行
    static func normalizeText(_ text: String) -> String {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var out: [String] = []
        for line in lines {
            if line.isEmpty {
                if let last = out.last, !last.isEmpty { out.append("") }
            } else {
                out.append(line)
            }
        }
        while let last = out.last, last.isEmpty { out.removeLast() }
        return out.joined(separator: "\n")
    }

    private static let cjkSpaceRegex = try! NSRegularExpression(
        pattern: "(?=[\\u3400-\\u9FFF\\u3000-\\u303F\\uFF00-\\uFFEF])[ \\t]+(?=[\\u3400-\\u9FFF\\u3000-\\u303F\\uFF00-\\uFFEF])",
        options: []
    )

    /// 整理语音转写结果：压缩多余空行；去掉汉字之间被 ASR 插入的空格
    /// （超长音频按停顿分段上传后，各段转写之间会用空格拼接），英文单词之间的空格保留。
    static func cleanTranscript(_ text: String) -> String {
        let normalized = normalizeText(text)
        let range = NSRange(normalized.startIndex..., in: normalized)
        return cjkSpaceRegex.stringByReplacingMatches(in: normalized, options: [], range: range, withTemplate: "")
    }
}
