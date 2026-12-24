package com.readcraft.app

import com.readcraft.app.domain.PdfImportEngine
import com.readcraft.app.model.LocalDatabaseSnapshot
import com.readcraft.app.model.PdfImportLesson
import com.readcraft.app.model.PdfImportTask
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** PDF 识别课文：文件名标签、分块、提示词、模型输出解析、跨块合并、转成文章 */
class PdfImportEngineTest {

    @Test
    fun tagFromFileName_extractsSubjectAndGrade() {
        assertEquals("语文·一年级上册", PdfImportEngine.tagFromFileName("义务教育教科书·语文一年级上册.pdf"))
        assertEquals("语文·三年级下册", PdfImportEngine.tagFromFileName("义务教育教科书·语文三年级下册.pdf"))
        assertEquals("数学·一年级上册", PdfImportEngine.tagFromFileName("义务教育教科书·数学一年级上册.pdf"))
        assertEquals("英语", PdfImportEngine.tagFromFileName("英语.pdf"))
        assertEquals("PDF导入", PdfImportEngine.tagFromFileName("我的课文合集.pdf"))
        assertEquals("语文·二年级上册", PdfImportEngine.tagFromFileName("部编版语文二年级上册.pdf"))
    }

    @Test
    fun chunkRanges_splitPagesWithShortLastChunk() {
        assertEquals(listOf(0..9, 10..19, 20..24), PdfImportEngine.chunkRanges(25, 10))
        assertEquals(listOf(0..2), PdfImportEngine.chunkRanges(3, 10))
        assertTrue(PdfImportEngine.chunkRanges(0).isEmpty())
    }

    @Test
    fun buildUserPrompt_marksGlobalPageNumbers() {
        val prompt = PdfImportEngine.buildUserPrompt(listOf("第一页正文", "第二页正文"), fromIndex = 10)
        assertTrue(prompt.contains("【第11页】"))
        assertTrue(prompt.contains("【第12页】"))
        assertTrue(prompt.contains("第一页正文"))
        assertTrue(prompt.contains("只输出 JSON 数组"))
    }

    @Test
    fun parseLessons_acceptsFencedAndWrappedJsonAndFiltersBadRows() {
        val raw = """
            好的，结果如下：
            ```json
            [
              {"title":"1 秋天","author":"","startPage":2,"endPage":3,"text":"天气凉了，树叶黄了，一片片叶子从树上落下来。"},
              {"title":"小小的船","author":"叶圣陶","startPage":5,"endPage":5,"text":"弯弯的月儿小小的船，小小的船儿两头尖。"},
              {"title":"","author":"","startPage":9,"endPage":9,"text":"没有标题的行要丢掉"},
              {"title":"太短","author":"","startPage":1,"endPage":1,"text":"短"},
              {"title":"页码越界","author":"","startPage":99,"endPage":120,"text":"这一篇的页码超出了总页数，需要被夹到最后一页。"}
            ]
            ```
        """.trimIndent()
        val lessons = PdfImportEngine.parseLessons(raw, pageCount = 10)
        assertEquals(3, lessons.size)
        assertEquals("秋天", lessons[0].title)
        assertEquals("叶圣陶", lessons[1].author)
        assertEquals(2, lessons[0].startPage)
        assertEquals(10, lessons[2].endPage)
        assertEquals(10, lessons[2].startPage)

        val wrapped = """{"lessons":[{"title":"江南","startPage":1,"endPage":1,"text":"江南可采莲，莲叶何田田。"}]}"""
        assertEquals("江南", PdfImportEngine.parseLessons(wrapped, 5).single().title)
        assertTrue(PdfImportEngine.parseLessons("不是 JSON", 5).isEmpty())
    }

    @Test
    fun normalizeTitle_stripsLessonNumbersAndBrackets() {
        assertEquals("秋天", PdfImportEngine.normalizeTitle("1 秋天"))
        assertEquals("小小的船", PdfImportEngine.normalizeTitle("第2课 小小的船"))
        assertEquals("江南", PdfImportEngine.normalizeTitle("课文3 江南"))
        assertEquals("静夜思", PdfImportEngine.normalizeTitle("《静夜思》"))
    }

    @Test
    fun mergeLessons_joinsSameTitleAcrossChunkBoundary() {
        val a = PdfImportLesson(id = "a", title = "秋天", text = "天气凉了，树叶黄了。", startPage = 2, endPage = 3)
        val b = PdfImportLesson(id = "b", title = "秋天", text = "天空那么蓝，那么高。", startPage = 4, endPage = 4)
        val other = PdfImportLesson(id = "c", title = "小小的船", text = "弯弯的月儿小小的船。", startPage = 5, endPage = 5)
        val merged = PdfImportEngine.mergeLessons(listOf(other, b, a), pageCount = 8)
        assertEquals(2, merged.size)
        assertEquals("秋天", merged[0].title)
        assertEquals(4, merged[0].endPage)
        assertTrue(merged[0].text.contains("天气凉了"))
        assertTrue(merged[0].text.contains("天空那么蓝"))
    }

    @Test
    fun toArticle_usesLessonTitleTagAndBlankLinePages() {
        val lesson = PdfImportLesson(id = "x", title = "秋天", text = "天气凉了，树叶黄了。\n\n一群大雁往南飞。", startPage = 1, endPage = 2)
        val article = PdfImportEngine.toArticle(lesson, tag = "语文·一年级上册", now = 42L)
        assertEquals("秋天", article.title)
        assertEquals("语文·一年级上册", article.tag)
        assertEquals(PdfImportEngine.SOURCE_TYPE, article.sourceType)
        assertEquals("ZH", article.lang)
        assertEquals(2, article.pages.size)
        assertEquals("NEW", article.status)
    }

    @Test
    fun snapshot_withoutPdfImportsFieldDecodesAsEmpty() {
        val old = """{"version":"1.0.0","articles":[],"homeworks":[],"settings":{}}"""
        val decoded = Json { ignoreUnknownKeys = true }.decodeFromString<LocalDatabaseSnapshot>(old)
        assertTrue(decoded.pdfImports.isEmpty())
    }

    @Test
    fun task_fromOldVersionDecodesWithoutSourceUrlAndStartAfterDownload() {
        // v1.6.1 及更早的任务没有 sourceUrl / startAfterDownload：按空串 / false 处理，其余字段原样保留
        val old = """
            {"version":"1.0.0","articles":[],"homeworks":[],"settings":{},"pdfImports":[
              {"id":"pdf_1","fileName":"语文三年级上册.pdf","filePath":"/data/pdf_1.pdf","tag":"语文·三年级上册",
               "status":"ready","pageCount":12,"lessons":[],"createdAt":1,"updatedAt":2}
            ]}
        """.trimIndent()
        val task = Json { ignoreUnknownKeys = true }.decodeFromString<LocalDatabaseSnapshot>(old).pdfImports.single()
        assertEquals("", task.sourceUrl)
        assertEquals(false, task.startAfterDownload)
        assertEquals("语文三年级上册.pdf", task.fileName)
    }

    @Test
    fun taskStatusLabel_coversDownloadSteps() {
        fun task(status: String, progress: Int = 0) =
            PdfImportTask(id = "t", fileName = "x.pdf", filePath = "/data/t.pdf", status = status, progressCurrent = progress, progressTotal = 100, createdAt = 1L, updatedAt = 1L)
        assertEquals("正在下载…", PdfImportEngine.taskStatusLabel(task("downloading")))
        assertEquals("正在下载 45%", PdfImportEngine.taskStatusLabel(task("downloading", 45)))
        assertEquals("已下载，还没有识别课文", PdfImportEngine.taskStatusLabel(task("downloaded", 100)))
        assertEquals("下载失败", PdfImportEngine.taskStatusLabel(task("download_failed")))
        assertEquals("等待识别", PdfImportEngine.taskStatusLabel(task("pending")))
    }
}
