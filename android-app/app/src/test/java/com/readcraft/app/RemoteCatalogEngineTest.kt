package com.readcraft.app

import com.readcraft.app.domain.RemoteCatalogEngine
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 网络目录：GitHub 地址转换、目录 JSON 解析、JSON 索引解析 */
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
}
