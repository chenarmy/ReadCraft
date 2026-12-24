import XCTest
@testable import ReadCraft

/**
 * PDF 识别课文：文件名标签、分块、提示词、模型输出解析、跨块合并、转成文章。
 * 前几组用例与 Android 端的 PdfImportEngineTest 一一对应（断言相同），后面是 iOS 端补充的边界用例。
 * 夹具里的正文都是为测试现写的中性句子，不包含任何教材课文。
 */
final class PdfImportEngineTests: XCTestCase {

    // MARK: 文件名 → 标签

    func testTagFromFileNameExtractsSubjectAndGrade() {
        XCTAssertEqual(PdfImportEngine.tagFromFileName("义务教育教科书·语文一年级上册.pdf"), "语文·一年级上册")
        XCTAssertEqual(PdfImportEngine.tagFromFileName("义务教育教科书·语文三年级下册.pdf"), "语文·三年级下册")
        XCTAssertEqual(PdfImportEngine.tagFromFileName("义务教育教科书·数学一年级上册.pdf"), "数学·一年级上册")
        XCTAssertEqual(PdfImportEngine.tagFromFileName("英语.pdf"), "英语")
        XCTAssertEqual(PdfImportEngine.tagFromFileName("我的课文合集.pdf"), "PDF导入")
        XCTAssertEqual(PdfImportEngine.tagFromFileName("部编版语文二年级上册.pdf"), "语文·二年级上册")
    }

    func testTagFromFileNameHandlesOtherSuffixesAndOnlyGrade() {
        // 扩展名大小写、带序号的副本、Word 文档名都能去掉；只认出年级时用「教材·年级」
        XCTAssertEqual(PdfImportEngine.tagFromFileName("统编版语文五年级下册.PDF"), "语文·五年级下册")
        XCTAssertEqual(PdfImportEngine.tagFromFileName("三年级上册语文.pdf.1"), "语文·三年级上册")
        XCTAssertEqual(PdfImportEngine.tagFromFileName("七年级下册.docx"), "教材·七年级下册")
        XCTAssertEqual(PdfImportEngine.tagFromFileName("   "), "PDF导入")
    }

    // MARK: 分块与提示词

    func testChunkRangesSplitsPagesWithShortLastChunk() {
        XCTAssertEqual(PdfImportEngine.chunkRanges(25, chunkSize: 10), [0...9, 10...19, 20...24])
        XCTAssertEqual(PdfImportEngine.chunkRanges(3, chunkSize: 10), [0...2])
        XCTAssertTrue(PdfImportEngine.chunkRanges(0).isEmpty)
    }

    func testChunkRangesNeverUsesZeroSizedChunks() {
        XCTAssertEqual(PdfImportEngine.chunkRanges(2, chunkSize: 0), [0...0, 1...1])
        XCTAssertEqual(PdfImportEngine.chunkRanges(4, chunkSize: 10), [0...3])
        XCTAssertEqual(PdfImportEngine.chunkRanges(10), [0...9])
    }

    func testBuildUserPromptMarksGlobalPageNumbers() {
        let prompt = PdfImportEngine.buildUserPrompt(pages: ["第一页正文", "第二页正文"], fromIndex: 10)
        XCTAssertTrue(prompt.contains("【第11页】"))
        XCTAssertTrue(prompt.contains("【第12页】"))
        XCTAssertTrue(prompt.contains("第一页正文"))
        XCTAssertTrue(prompt.contains("只输出 JSON 数组"))
    }

    func testBuildUserPromptTrimsPagesAndHasNoTrailingBlank() {
        let prompt = PdfImportEngine.buildUserPrompt(pages: ["  \n 正文一 \n ", "\n正文二\n\n"], fromIndex: 0)
        XCTAssertTrue(prompt.hasPrefix("下面是一本教材按页 OCR 得到的文字，页与页之间用【第N页】分隔。"))
        XCTAssertTrue(prompt.contains("3. 如果这一段里没有课文，输出 []。\n\n【第1页】"))
        XCTAssertTrue(prompt.hasSuffix("【第1页】\n正文一\n\n【第2页】\n正文二"))
        XCTAssertEqual(
            PdfImportEngine.systemPrompt,
            "你是语文教材整理助手。只输出 JSON，不要输出任何解释或 Markdown 代码块。"
        )
    }

    // MARK: 模型输出 → 课文

    func testParseLessonsAcceptsFencedAndWrappedJsonAndFiltersBadRows() {
        let raw = #"""
        好的，结果如下：
        ```json
        [
          {"title":"1 秋天","author":"","startPage":2,"endPage":3,"text":"清晨的公园里，露珠挂在草叶上，太阳慢慢升起来了。"},
          {"title":"小小的船","author":"","startPage":5,"endPage":5,"text":"湖面上一只小船轻轻摇晃，风把柳条吹得飘来飘去。"},
          {"title":"","author":"","startPage":9,"endPage":9,"text":"没有标题的行要丢掉"},
          {"title":"太短","author":"","startPage":1,"endPage":1,"text":"短"},
          {"title":"页码越界","author":"","startPage":99,"endPage":120,"text":"这一篇的页码超出了总页数，需要被夹到最后一页。"}
        ]
        ```
        """#
        let lessons = PdfImportEngine.parseLessons(raw, pageCount: 10)
        XCTAssertEqual(lessons.count, 3)
        XCTAssertEqual(lessons[0].title, "秋天")
        XCTAssertEqual(lessons[0].startPage, 2)
        XCTAssertEqual(lessons[0].endPage, 3)
        XCTAssertEqual(lessons[2].endPage, 10)
        XCTAssertEqual(lessons[2].startPage, 10)
        // id 由起始页和标题的散列组成，与 Android 端（String.hashCode()）一致
        XCTAssertEqual(lessons[0].id, "lesson_2_989374")
        XCTAssertTrue(lessons.allSatisfy { $0.selected && $0.importedArticleId.isEmpty })

        let wrapped = #"{"lessons":[{"title":"江南","startPage":1,"endPage":1,"text":"荷塘里荷叶挨着荷叶，鱼儿在水里游来游去。"}]}"#
        let wrappedLessons = PdfImportEngine.parseLessons(wrapped, pageCount: 5)
        XCTAssertEqual(wrappedLessons.count, 1)
        XCTAssertEqual(wrappedLessons.first?.title, "江南")
        XCTAssertTrue(PdfImportEngine.parseLessons("不是 JSON", pageCount: 5).isEmpty)
    }

    func testParseLessonsClampsPagesAndSkipsNonObjects() {
        // 起始页为负时夹到 0；结束页小于起始页时抬到起始页；数组里不是对象的项跳过
        let raw = #"""
        [
          "不是对象的项要跳过",
          {"title":"夜色","startPage":-3,"endPage":-1,"text":"窗外一片安静，屋里的灯还亮着没有熄灭。"},
          {"title":"雨后","startPage":4,"endPage":2,"text":"雨水顺着屋檐滴下来，院子里的花更精神了。"}
        ]
        """#
        let lessons = PdfImportEngine.parseLessons(raw, pageCount: 6)
        XCTAssertEqual(lessons.map { $0.title }, ["夜色", "雨后"])
        XCTAssertEqual(lessons[0].startPage, 0)
        XCTAssertEqual(lessons[0].endPage, 0)
        XCTAssertEqual(lessons[1].startPage, 4)
        XCTAssertEqual(lessons[1].endPage, 4)
    }

    func testParseLessonsReadsPrimitiveFieldsLeniently() {
        // 字段是数字时按它的文字读取，数字字符串可以当页码；null 当作没给
        let raw = #"[{"title":12,"author":null,"startPage":"3","endPage":3,"text":"山路弯弯绕绕向上，一直伸到看不清的远方去了。"}]"#
        let lessons = PdfImportEngine.parseLessons(raw, pageCount: 9)
        XCTAssertEqual(lessons.count, 1)
        XCTAssertEqual(lessons[0].title, "12")
        XCTAssertEqual(lessons[0].author, "")
        XCTAssertEqual(lessons[0].startPage, 3)
        XCTAssertEqual(lessons[0].endPage, 3)
    }

    func testNormalizeTitleStripsLessonNumbersAndBrackets() {
        XCTAssertEqual(PdfImportEngine.normalizeTitle("1 秋天"), "秋天")
        XCTAssertEqual(PdfImportEngine.normalizeTitle("第2课 小小的船"), "小小的船")
        XCTAssertEqual(PdfImportEngine.normalizeTitle("课文3 江南"), "江南")
        XCTAssertEqual(PdfImportEngine.normalizeTitle("《静夜思》"), "静夜思")
        XCTAssertEqual(PdfImportEngine.normalizeTitle("  一、  村居\n "), "村居")
        XCTAssertEqual(PdfImportEngine.normalizeTitle("  小   松 鼠  找  汗 "), "小 松 鼠 找 汗")
        XCTAssertEqual(PdfImportEngine.normalizeTitle(String(repeating: "字", count: 60)).count, 40)
    }

    // MARK: 跨块合并

    func testMergeLessonsJoinsSameTitleAcrossChunkBoundary() {
        let a = PdfImportLesson(id: "a", title: "秋天", text: "清晨的公园里，露珠挂在草叶上。", startPage: 2, endPage: 3)
        let b = PdfImportLesson(id: "b", title: "秋天", text: "太阳慢慢升起来了。", startPage: 4, endPage: 4)
        let other = PdfImportLesson(id: "c", title: "小小的船", text: "湖面上一只小船轻轻摇晃。", startPage: 5, endPage: 5)
        let merged = PdfImportEngine.mergeLessons([other, b, a], pageCount: 8)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].title, "秋天")
        XCTAssertEqual(merged[0].id, "a")
        XCTAssertEqual(merged[0].startPage, 2)
        XCTAssertEqual(merged[0].endPage, 4)
        XCTAssertTrue(merged[0].text.contains("清晨的公园里"))
        XCTAssertTrue(merged[0].text.contains("太阳慢慢升起来"))
        XCTAssertEqual(merged[1].id, "c")
    }

    func testMergeLessonsKeepsSeparateLessonsAndClampsMergedEndPage() {
        let a = PdfImportLesson(id: "a", title: "秋天", text: "清晨的公园里，露珠挂在草叶上。", startPage: 2, endPage: 3)
        let other = PdfImportLesson(id: "c", title: "小小的船", text: "湖面上一只小船轻轻摇晃。", startPage: 5, endPage: 5)
        // 同名但中间隔着别的课文：不合并
        let far = PdfImportLesson(id: "d", title: "秋天", text: "远处的山坡上映出一片金黄的颜色。", startPage: 20, endPage: 22)
        let kept = PdfImportEngine.mergeLessons([a, other, far], pageCount: 12)
        XCTAssertEqual(kept.map { $0.id }, ["a", "c", "d"])
        // 合并后的结束页不超过总页数
        let longTail = PdfImportLesson(id: "d", title: "秋天", text: "远处的山坡上映出一片金黄的颜色。", startPage: 4, endPage: 20)
        let clamped = PdfImportEngine.mergeLessons([other, longTail, a], pageCount: 12)
        XCTAssertEqual(clamped.map { $0.id }, ["a", "c"])
        XCTAssertEqual(clamped[0].endPage, 12)
        // 合并时补上缺失的作者
        let authored = PdfImportLesson(id: "b", title: "秋天", author: "某人", text: "太阳慢慢升起来了。", startPage: 4, endPage: 4)
        XCTAssertEqual(PdfImportEngine.mergeLessons([authored, a], pageCount: 12).first?.author, "某人")
    }

    func testMergeLessonsPutsUnknownPagesLastAndKeepsIdsUnique() {
        let known = PdfImportLesson(id: "k", title: "影子", text: "路灯把影子拉得长长的，一会儿在前一会儿在后。", startPage: 4, endPage: 4)
        let unknown = PdfImportLesson(id: "u", title: "雨点", text: "雨点落在池塘里，溅起一圈一圈细细的水花。", startPage: 0, endPage: 0)
        XCTAssertEqual(PdfImportEngine.mergeLessons([unknown, known], pageCount: 9).map { $0.id }, ["k", "u"])

        // 标题不同、id 却相同的两篇不会被合并，重名的 id 依次加上序号
        let sameId = PdfImportLesson(id: "k", title: "夜色", text: "窗外一片安静，屋里的灯还亮着没有熄灭。", startPage: 6, endPage: 6)
        let merged = PdfImportEngine.mergeLessons([sameId, unknown, known], pageCount: 9)
        XCTAssertEqual(merged.map { $0.title }, ["影子", "夜色", "雨点"])
        XCTAssertEqual(merged.map { $0.id }, ["k", "k_1", "u"])
        XCTAssertEqual(Set(merged.map { $0.id }).count, merged.count)
    }

    // MARK: 课文 → 文章

    func testToArticleUsesLessonTitleTagAndBlankLinePages() {
        let lesson = PdfImportLesson(id: "x", title: "秋天", text: "清晨的公园里，露珠挂在草叶上。\n\n太阳慢慢升起来了。", startPage: 1, endPage: 2)
        let article = PdfImportEngine.toArticle(lesson: lesson, tag: "语文·一年级上册", now: 42)
        XCTAssertEqual(article.title, "秋天")
        XCTAssertEqual(article.tag, "语文·一年级上册")
        XCTAssertEqual(article.sourceType, "PDF 识别")
        XCTAssertEqual(PdfImportEngine.sourceType, "PDF 识别")
        XCTAssertEqual(article.lang, "ZH")
        XCTAssertEqual(article.pages, ["清晨的公园里，露珠挂在草叶上。", "太阳慢慢升起来了。"])
        XCTAssertEqual(article.status, "NEW")
        XCTAssertEqual(article.id, "art_42_x")
        XCTAssertEqual(article.createdAt, 42)
        XCTAssertEqual(article.updatedAt, 42)
    }

    func testToArticleFallsBackWhenTitleOrTagIsMissing() {
        // 没有空行的正文不强行分段；标签为空时用「PDF导入」；标题为空时取正文前 18 个字
        let text = "The little boat floats quietly on the wide blue lake near the hill."
        let blank = PdfImportLesson(id: "b", title: "   ", text: text, startPage: 1, endPage: 1)
        let article = PdfImportEngine.toArticle(lesson: blank, tag: "  ", now: 7)
        XCTAssertEqual(article.title, "The little boat fl")
        XCTAssertEqual(article.tag, "PDF导入")
        XCTAssertEqual(article.lang, "EN")
        XCTAssertTrue(article.pages.isEmpty)
        XCTAssertEqual(article.content, text)
    }

    // MARK: 状态文案

    func testTaskStatusLabelMatchesAndroidWording() {
        func task(_ status: String, current: Int = 0, total: Int = 0, imported: Int = 0) -> PdfImportTask {
            PdfImportTask(
                id: "t",
                fileName: "a.pdf",
                filePath: "/a.pdf",
                status: status,
                progressCurrent: current,
                progressTotal: total,
                lessons: (0..<2).map { idx in
                    PdfImportLesson(id: "l\(idx)", title: "篇目\(idx)", text: "内容", importedArticleId: idx < imported ? "art" : "")
                },
                createdAt: 0,
                updatedAt: 0
            )
        }
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("pending")), "等待识别")
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("ocr")), "正在识别文字…")
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("splitting", current: 3, total: 10)), "正在拆分课文 3/10")
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("splitting")), "正在拆分课文…")
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("ready")), "找到 2 篇课文")
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("importing")), "正在导入…")
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("done", imported: 1)), "已导入 1 篇")
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("failed")), "识别失败")
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("cancelled")), "已取消")
        // v1.7：从网络目录下载的几步（与 Android 文案一致）
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("downloading")), "正在下载…")
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("downloading", current: 45, total: 100)), "正在下载 45%")
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("downloaded")), "已下载，还没有识别课文")
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("download_failed")), "下载失败")
        // 认不出的状态退回阶段文案
        XCTAssertEqual(PdfImportEngine.taskStatusLabel(task("mystery", total: 0)).isEmpty, true)

        // 还在队列里的状态：排队、识别、拆分；导入中按「处理中」对待；下载中不算在识别队列里，由后台下载负责
        XCTAssertTrue(task("pending").inProgress)
        XCTAssertTrue(task("ocr").inProgress)
        XCTAssertTrue(task("splitting").inProgress)
        XCTAssertFalse(task("importing").inProgress)
        XCTAssertTrue(task("importing").processing)
        XCTAssertFalse(task("ready").processing)
        XCTAssertFalse(task("failed").processing)
        XCTAssertFalse(task("downloading").inProgress)
        XCTAssertFalse(task("downloading").processing)
        XCTAssertTrue(task("downloading").isDownloading)
        XCTAssertFalse(task("downloaded").isDownloading)
        XCTAssertFalse(task("downloaded").processing)
    }

    // MARK: 数据兼容

    func testSnapshotWithoutPdfImportsFieldDecodesAsEmpty() throws {
        let old = #"{"version":"1.0.0","articles":[],"homeworks":[],"settings":{}}"#
        let decoded = try JSONDecoder().decode(LocalDatabaseSnapshot.self, from: Data(old.utf8))
        XCTAssertTrue(decoded.pdfImports.isEmpty)
    }

    func testPdfImportTaskDecodesAndroidShapedJsonAndMissingFields() throws {
        // Android 端写出的完整数据
        let full = #"""
        {"id":"pdf_1","fileName":"语文一年级上册.pdf","filePath":"/data/a.pdf","tag":"语文·一年级上册","status":"ready",
         "progressCurrent":0,"progressTotal":0,"stageLabel":"找到 1 篇课文","error":"","pageCount":2,"pages":["第一页","第二页"],
         "lessons":[{"id":"lesson_1_1","title":"江南","author":"","text":"荷塘里荷叶挨着荷叶。","startPage":1,"endPage":1,"selected":true,"importedArticleId":""}],
         "createdAt":10,"updatedAt":20}
        """#
        let task = try JSONDecoder().decode(PdfImportTask.self, from: Data(full.utf8))
        XCTAssertEqual(task.tag, "语文·一年级上册")
        XCTAssertEqual(task.status, "ready")
        XCTAssertEqual(task.pages, ["第一页", "第二页"])
        XCTAssertEqual(task.pageCount, 2)
        XCTAssertEqual(task.lessons.first?.title, "江南")
        XCTAssertEqual(task.createdAt, 10)
        XCTAssertEqual(task.updatedAt, 20)

        // 缺省字段按默认值补上，不让解码失败
        let minimal = #"{"id":"pdf_2","lessons":[{"id":"lesson_2_2","text":"荷塘里荷叶挨着荷叶。","importedArticleId":"art_1"}]}"#
        let sparse = try JSONDecoder().decode(PdfImportTask.self, from: Data(minimal.utf8))
        XCTAssertEqual(sparse.tag, "PDF导入")
        XCTAssertEqual(sparse.status, "pending")
        XCTAssertEqual(sparse.fileName, "")
        XCTAssertTrue(sparse.pages.isEmpty)
        XCTAssertEqual(sparse.createdAt, 0)
        XCTAssertEqual(sparse.updatedAt, 0)
        XCTAssertEqual(sparse.lessons.first?.selected, true)
        XCTAssertEqual(sparse.lessons.first?.importedArticleId, "art_1")
        // v1.6.1 及更早的数据没有 sourceUrl / startAfterDownload：按空串 / false 处理
        XCTAssertEqual(sparse.sourceUrl, "")
        XCTAssertEqual(sparse.startAfterDownload, false)
    }

    func testPdfImportTaskDecodesDownloadFieldsAndToleratesOtherShapes() throws {
        // Android 端写出的「下载中」的任务
        let downloading = #"""
        {"id":"pdf_9","fileName":"语文一年级上册.pdf","filePath":"/data/a.pdf","tag":"语文·一年级上册",
         "sourceUrl":"https://raw.githubusercontent.com/o/r/main/a.pdf","startAfterDownload":true,"status":"downloading",
         "progressCurrent":45,"progressTotal":100,"stageLabel":"正在下载…","error":"","createdAt":10,"updatedAt":20}
        """#
        let task = try JSONDecoder().decode(PdfImportTask.self, from: Data(downloading.utf8))
        XCTAssertEqual(task.sourceUrl, "https://raw.githubusercontent.com/o/r/main/a.pdf")
        XCTAssertEqual(task.startAfterDownload, true)
        XCTAssertEqual(task.status, "downloading")
        XCTAssertEqual(task.progressCurrent, 45)
        XCTAssertEqual(task.progressTotal, 100)
        XCTAssertEqual(task.isDownloading, true)

        // 旧数据里没有这两个字段
        let legacy = #"{"id":"pdf_1","status":"downloaded","sourceUrl":"https://example.com/a.pdf"}"#
        let decodedLegacy = try JSONDecoder().decode(PdfImportTask.self, from: Data(legacy.utf8))
        XCTAssertEqual(decodedLegacy.sourceUrl, "https://example.com/a.pdf")
        XCTAssertEqual(decodedLegacy.startAfterDownload, false)

        // 字段是 null，或者其他端写成了 1 / 0：也不能让解码失败（整份数据读不出来等于全丢）
        for (json, expected) in [
            (#""startAfterDownload":null"#, false),
            (#""startAfterDownload":1"#, true),
            (#""startAfterDownload":0"#, false),
            (#""sourceUrl":null"#, false)
        ] {
            let text = #"{"id":"pdf_2",\#(json)}"#
            let decoded = try JSONDecoder().decode(PdfImportTask.self, from: Data(text.utf8))
            XCTAssertEqual(decoded.startAfterDownload, expected, json)
            if json.hasPrefix(#""sourceUrl""#) {
                XCTAssertEqual(decoded.sourceUrl, "")
            }
        }
    }

    func testPdfImportTaskRoundTripsDownloadFields() throws {
        let task = PdfImportTask(
            id: "pdf_4",
            fileName: "教材.pdf",
            filePath: "/tmp/教材.pdf",
            tag: "PDF导入",
            sourceUrl: "https://example.com/a.pdf",
            startAfterDownload: true,
            status: "downloading",
            progressCurrent: 45,
            progressTotal: 100,
            stageLabel: "正在下载…",
            createdAt: 100,
            updatedAt: 200
        )
        let data = try JSONEncoder().encode(task)
        let text = String(data: data, encoding: .utf8) ?? ""
        // 字段名与 Android 一致（sourceUrl / startAfterDownload）
        XCTAssertTrue(text.contains(#""sourceUrl":"https://example.com/a.pdf""#))
        XCTAssertTrue(text.contains(#""startAfterDownload":true"#))
        let decoded = try JSONDecoder().decode(PdfImportTask.self, from: data)
        XCTAssertEqual(decoded, task)
        XCTAssertEqual(decoded.sourceUrl, "https://example.com/a.pdf")
        XCTAssertEqual(decoded.startAfterDownload, true)
    }

    func testPdfImportTaskRoundTripsThroughJson() throws {
        let task = PdfImportTask(
            id: "pdf_3",
            fileName: "教材.pdf",
            filePath: "/tmp/教材.pdf",
            tag: "PDF导入",
            status: "splitting",
            progressCurrent: 2,
            progressTotal: 5,
            stageLabel: "正在拆分课文 2/5",
            pageCount: 41,
            pages: (1...41).map { "第\($0)页" },
            lessons: [
                PdfImportLesson(id: "lesson_3_1", title: "影子", author: "林", text: "路灯把影子拉得长长的。", startPage: 3, endPage: 4, selected: false, importedArticleId: "art_9_lesson_3_1")
            ],
            createdAt: 100,
            updatedAt: 200
        )
        let snapshot = LocalDatabaseSnapshot(articles: [], homeworks: [], settings: AppSettings(), pdfImports: [task])
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(LocalDatabaseSnapshot.self, from: data)
        XCTAssertEqual(decoded, snapshot)
        XCTAssertEqual(decoded.pdfImports.first?.lessons.first?.importedArticleId, "art_9_lesson_3_1")
        XCTAssertEqual(decoded.pdfImports.first?.pages.count, 41)
    }

    func testJavaHashCodeMatchesJvm() {
        // Java / Kotlin 的 String.hashCode()："abc" → 96354，"hello" → 99162322，
        // 超出 32 位时回绕成负数："zzzzzzzz" → -1910022912
        XCTAssertEqual(PdfImportEngine.javaHashCode(""), 0)
        XCTAssertEqual(PdfImportEngine.javaHashCode("abc"), 96354)
        XCTAssertEqual(PdfImportEngine.javaHashCode("hello"), 99162322)
        XCTAssertEqual(PdfImportEngine.javaHashCode("zzzzzzzz"), -1910022912)
        // 课文 id 用的是标题的散列：UTF-16 编码逐位计算
        XCTAssertEqual(PdfImportEngine.javaHashCode("秋天"), 989374)
    }
}
