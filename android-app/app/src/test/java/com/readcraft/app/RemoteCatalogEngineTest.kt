package com.readcraft.app

import com.readcraft.app.domain.RemoteCatalogEngine
import com.readcraft.app.domain.RemoteCatalogItem
import com.readcraft.app.model.PdfImportTask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 网络目录：GitHub 地址转换、目录 JSON 解析、JSON 索引解析、下载与识别每一步的判断 */
class RemoteCatalogEngineTest {

    @Test
    fun normalizeSourceUrl_keepsGithubWebAndUsesHeadForRepoRoot() {
        assertEquals(
            "https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版",
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版")
        )
        assertEquals(
            "https://github.com/owner/repo/tree/HEAD",
            RemoteCatalogEngine.normalizeSourceUrl("https://github.com/owner/repo")
        )
        assertEquals(
            "https://api.github.com/repos/owner/repo/contents/docs?ref=main",
            RemoteCatalogEngine.normalizeSourceUrl("https://api.github.com/repos/owner/repo/contents/docs?ref=main")
        )
        assertEquals("https://example.com/index.json", RemoteCatalogEngine.normalizeSourceUrl(" https://example.com/index.json "))
        assertEquals("", RemoteCatalogEngine.normalizeSourceUrl("ftp://example.com/index.json"))
        assertEquals("", RemoteCatalogEngine.normalizeSourceUrl("not a url"))
    }

    @Test
    fun parseGithubTreeHtml_readsEmbeddedTreeAndBuildsRawUrls() {
        val html = """
            <html><body>
            <script type="application/json" data-target="react-app.embeddedData">{"payload":{"codeViewTreeRoute":{"path":"小学/语文/统编版","refInfo":{"name":"master","refType":"branch","currentOid":"abc123"},"tree":{"items":[{"name":"义务教育教科书·语文三年级上册.pdf","path":"小学/语文/统编版/义务教育教科书·语文三年级上册.pdf","contentType":"file"},{"name":"子目录","path":"小学/语文/统编版/子目录","contentType":"directory"}]}}}}</script>
            </body></html>
        """.trimIndent()
        val listing = RemoteCatalogEngine.parseGithubTreeHtml(
            html,
            "https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版"
        )!!
        assertEquals(2, listing.items.size)
        assertEquals("pdf", listing.items[0].kind)
        assertEquals("义务教育教科书·语文三年级上册.pdf", listing.items[0].name)
        assertTrue(listing.items[0].url.startsWith("https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/abc123/"))
        assertTrue(listing.items[0].url.endsWith(".pdf"))
        assertEquals("dir", listing.items[1].kind)
        assertTrue(listing.items[1].url.contains("/tree/abc123/"))
        assertNull(RemoteCatalogEngine.parseGithubTreeHtml("<html></html>", "https://github.com/o/r/tree/master"))
    }

    @Test
    fun parseListing_readsGithubContentsApi() {
        val json = """
            [
              {"name":"小学","path":"小学","type":"dir","url":"https://api.github.com/repos/o/r/contents/小学?ref=master"},
              {"name":"语文一年级上册.pdf","path":"语文一年级上册.pdf","type":"file","size":10926278,
               "url":"https://api.github.com/repos/o/r/contents/语文一年级上册.pdf?ref=master",
               "download_url":"https://raw.githubusercontent.com/o/r/master/语文一年级上册.pdf"},
              {"name":"README.md","path":"README.md","type":"file","size":100,"url":"https://api.github.com/...","download_url":"https://raw.../README.md"}
            ]
        """.trimIndent()
        val listing = RemoteCatalogEngine.parseListing(json, "https://github.com/o/r")!!
        assertEquals(2, listing.items.size)
        assertEquals("dir", listing.items[0].kind)
        assertEquals("小学", listing.items[0].name)
        assertEquals("pdf", listing.items[1].kind)
        assertEquals("语文一年级上册.pdf", listing.items[1].name)
        assertEquals(10926278L, listing.items[1].size)
        assertTrue(listing.items[1].url.endsWith(".pdf"))
    }

    @Test
    fun parseListing_readsJsonIndex() {
        val json = """
            {"name":"我的教材","items":[
              {"title":"语文一年级上册","url":"https://example.com/a.pdf","size":12345678},
              {"title":"不是PDF","url":"https://example.com/b.txt"}
            ]}
        """.trimIndent()
        val listing = RemoteCatalogEngine.parseListing(json, "https://example.com/index.json")!!
        assertEquals("我的教材", listing.title)
        assertEquals(1, listing.items.size)
        assertEquals("pdf", listing.items[0].kind)
        assertEquals(12345678L, listing.items[0].size)

        val array = """[{"title":"x","url":"https://e.com/x.pdf"}]"""
        assertEquals("x", RemoteCatalogEngine.parseListing(array, "https://e.com")!!.items.single().name)
        assertNull(RemoteCatalogEngine.parseListing("{}", "https://e.com"))
    }

    @Test
    fun helpers_formatSizeAndTag() {
        assertEquals("10.4 MB", RemoteCatalogEngine.displaySize(10_926_278))
        assertEquals("12 KB", RemoteCatalogEngine.displaySize(12_288))
        assertEquals("500 B", RemoteCatalogEngine.displaySize(500))
        assertEquals("", RemoteCatalogEngine.displaySize(0))
        assertEquals("语文·一年级上册", RemoteCatalogEngine.tagFor("义务教育教科书·语文一年级上册.pdf"))
    }

    // ---------- 下载与识别的每一步 ----------

    private val sha = "e2b3f62213c77bb8c33c5be355f97625ea1b8b61"
    private val otherSha = "0000000000000000000000000000000000000000"
    private val pinnedUrl = "https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/$sha/%E5%B0%8F%E5%AD%A6/%E8%AF%AD%E6%96%87/a.pdf"

    @Test
    fun isSameRemoteFile_ignoresCommitAndDecodesPath() {
        val pinnedAgain = "https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/$otherSha/%E5%B0%8F%E5%AD%A6/%E8%AF%AD%E6%96%87/a.pdf"
        val byBranch = "https://raw.githubusercontent.com/tapxworld/chinatextbook/master/小学/语文/a.pdf"
        val otherFile = "https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/$sha/%E5%B0%8F%E5%AD%A6/%E6%95%B0%E5%AD%A6/a.pdf"
        val otherRepo = "https://raw.githubusercontent.com/other/ChinaTextbook/$sha/%E5%B0%8F%E5%AD%A6/%E8%AF%AD%E6%96%87/a.pdf"
        // 仓库一更新提交号就变：同一个文件按仓库 + 路径认
        assertTrue(RemoteCatalogEngine.isSameRemoteFile(pinnedUrl, pinnedAgain))
        // 一边按提交号固定、一边是分支名：分支名只占一段，去掉再比（接口给的是没编码的中文）
        assertTrue(RemoteCatalogEngine.isSameRemoteFile(pinnedUrl, byBranch))
        assertTrue(RemoteCatalogEngine.isSameRemoteFile(byBranch, pinnedUrl))
        assertFalse(RemoteCatalogEngine.isSameRemoteFile(pinnedUrl, otherFile))
        assertFalse(RemoteCatalogEngine.isSameRemoteFile(pinnedUrl, otherRepo))
        // 其他地址：去掉 # 后面部分后完全相同才算同一个
        assertTrue(RemoteCatalogEngine.isSameRemoteFile("https://example.com/a.pdf#top", "https://example.com/a.pdf"))
        assertFalse(RemoteCatalogEngine.isSameRemoteFile("https://example.com/a.pdf", "https://example.com/b.pdf"))
        assertFalse(RemoteCatalogEngine.isSameRemoteFile("", "https://example.com/a.pdf"))
        assertFalse(RemoteCatalogEngine.isSameRemoteFile("https://example.com/a.pdf", ""))
        assertFalse(RemoteCatalogEngine.isSameRemoteFile(pinnedUrl, "https://example.com/a.pdf"))
    }

    private fun task(id: String, fileName: String, status: String, sourceUrl: String = "") =
        PdfImportTask(id = id, fileName = fileName, filePath = "/data/files/pdf_imports/$id.pdf", status = status, sourceUrl = sourceUrl, createdAt = 1L, updatedAt = 1L)

    private val item = RemoteCatalogItem("语文三年级上册.pdf", pinnedUrl, "pdf")

    @Test
    fun findItemTask_prefersSourceUrlThenLegacyFileName() {
        val byUrl = task("t_url", "随便叫什么.pdf", "downloaded", sourceUrl = "https://raw.githubusercontent.com/TapXWorld/ChinaTextbook/$otherSha/%E5%B0%8F%E5%AD%A6/%E8%AF%AD%E6%96%87/a.pdf")
        val legacy = task("t_legacy", "语文三年级上册.pdf", "ready")
        val unrelated = task("t_other", "数学.pdf", "ready", sourceUrl = "https://example.com/math.pdf")
        assertEquals(byUrl, RemoteCatalogEngine.findItemTask(listOf(unrelated, legacy, byUrl), item))
        // v1.6.1 及更早建的任务没记下载地址：按文件名认
        assertEquals(legacy, RemoteCatalogEngine.findItemTask(listOf(unrelated, legacy), item))
        assertNull(RemoteCatalogEngine.findItemTask(listOf(unrelated), item))
    }

    @Test
    fun itemState_coversEveryStep() {
        assertEquals(RemoteCatalogEngine.ItemState.NOT_DOWNLOADED, RemoteCatalogEngine.itemState(null, fileExists = true))
        assertEquals(RemoteCatalogEngine.ItemState.DOWNLOADING, RemoteCatalogEngine.itemState(task("a", "x", "downloading"), false))
        assertEquals(RemoteCatalogEngine.ItemState.DOWNLOADED, RemoteCatalogEngine.itemState(task("b", "x", "downloaded"), false))
        assertEquals(RemoteCatalogEngine.ItemState.DOWNLOAD_FAILED, RemoteCatalogEngine.itemState(task("c", "x", "download_failed"), false))
        for (status in listOf("pending", "ocr", "splitting", "importing")) {
            assertEquals(RemoteCatalogEngine.ItemState.RECOGNIZING, RemoteCatalogEngine.itemState(task("d", "x", status), true))
        }
        for (status in listOf("ready", "done")) {
            // 课文已经存在任务里，PDF 不在了也算已识别
            assertEquals(RemoteCatalogEngine.ItemState.RECOGNIZED, RemoteCatalogEngine.itemState(task("e", "x", status), false))
        }
        assertEquals(RemoteCatalogEngine.ItemState.RECOGNIZE_FAILED, RemoteCatalogEngine.itemState(task("f", "x", "failed"), true))
        // 识别失败且 PDF 不在了：有下载地址的要重新下载；本机选的文件没有下载地址，只能删除记录
        assertEquals(
            RemoteCatalogEngine.ItemState.FILE_MISSING,
            RemoteCatalogEngine.itemState(task("g", "x", "failed", sourceUrl = pinnedUrl), false)
        )
        assertEquals(RemoteCatalogEngine.ItemState.RECOGNIZE_FAILED, RemoteCatalogEngine.itemState(task("h", "x", "failed"), false))
    }

    @Test
    fun isDownloaded_countsEveryStepAfterDownload() {
        val states = RemoteCatalogEngine.ItemState.values().associateWith { RemoteCatalogEngine.isDownloaded(it) }
        assertEquals(
            setOf(RemoteCatalogEngine.ItemState.DOWNLOADED, RemoteCatalogEngine.ItemState.RECOGNIZING, RemoteCatalogEngine.ItemState.RECOGNIZED, RemoteCatalogEngine.ItemState.RECOGNIZE_FAILED),
            states.filterValues { it }.keys
        )
    }

    @Test
    fun recognizeFailureTexts_doNotRepeatThePrefix() {
        // 弹窗里的完整说法：原因里没有「识别没有完成」时补上，有就不重复
        assertEquals("识别没有完成：网络超时", RemoteCatalogEngine.recognizeFailureDetail("网络超时"))
        assertEquals("识别没有完成：网络超时", RemoteCatalogEngine.recognizeFailureDetail("识别没有完成：网络超时"))
        assertEquals("识别没有完成：请再试一次。", RemoteCatalogEngine.recognizeFailureDetail(""))
        // 详情页的标题已经是这句话：原因里自带的去掉
        assertEquals("网络超时", RemoteCatalogEngine.recognizeFailureReason("识别没有完成：网络超时"))
        assertEquals("没有找到课文。", RemoteCatalogEngine.recognizeFailureReason("没有找到课文。"))
    }
}
