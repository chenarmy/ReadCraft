package com.readcraft.app

import com.readcraft.app.audio.PcmResampler
import com.readcraft.app.domain.PaginationEngine
import com.readcraft.app.domain.RecitationLibrary
import com.readcraft.app.model.LibraryItem
import com.readcraft.app.model.RecitationItem
import com.readcraft.app.model.RecitationPack
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** 背诵库：读取真实数据包校验结构、文本约定、搜索筛选、导入与音频转写用的重采样器 */
class RecitationLibraryTest {

    private val pack: RecitationPack by lazy { loadPack() }

    private fun loadPack(): RecitationPack {
        val candidates = listOf(
            File("src/main/assets/recitation_pack.json"),
            File("app/src/main/assets/recitation_pack.json"),
            File("android-app/app/src/main/assets/recitation_pack.json")
        )
        val file = candidates.firstOrNull { it.exists() }
            ?: error("找不到 recitation_pack.json，当前目录：${System.getProperty("user.dir")}")
        return Json { ignoreUnknownKeys = true }.decodeFromString(file.readText())
    }

    private fun item(id: String): RecitationItem = pack.items.first { it.id == id }

    @Test
    fun pack_hasAllStagesAttributionAndOnlyPublicDomainTexts() {
        assertEquals(1, pack.schemaVersion)
        assertEquals(1297, pack.items.size)
        assertEquals(1253, pack.items.count { it.lang == "ZH" })
        assertEquals(44, pack.items.count { it.lang == "EN" })
        assertEquals(mapOf("小学" to 109, "初中" to 121, "高中" to 83, "课外" to 940, "英语" to 44), pack.counts)
        assertTrue(pack.attribution.zh.contains("chinese-language-k12"))
        assertTrue(pack.attribution.en.contains("Project Gutenberg"))

        // 只收录公有领域内容：受版权保护的教材课文不得出现在内置库里
        val forbidden = listOf("Our World", "外研社", "外语教学与研究")
        for (it in pack.items) {
            assertTrue(it.text.isNotBlank())
            assertTrue(it.title.isNotBlank())
            assertTrue("${it.id} 缺少来源标注", it.source.isNotBlank())
            assertFalse("${it.id} 含教材内容", forbidden.any { f -> it.text.contains(f) || it.title.contains(f) })
            assertFalse("${it.id} 正文含连续空行", it.text.contains("\n\n\n"))
            assertEquals("${it.id} 正文首尾不能有空白", it.text.trim(), it.text)
            if (it.recite == "section") {
                assertTrue("${it.id} 缺少名句", it.keyLines.isNotEmpty())
                // 名句应出自正文（允许标点与个别用字差异；上游对《报任安书》《离骚》的名句取的是课标措辞，全文为节选）
                val body = stripPunctuation(it.text)
                for (k in it.keyLines) {
                    if (it.id != "zh:baoranan" && it.id != "zh:lisao") {
                        assertTrue("${it.id} 名句不在正文中：$k", body.contains(stripPunctuation(k)))
                    }
                }
            }
        }
        assertEquals(89, pack.items.count { it.recite == "section" })

        // 课内外延三类：现代散文、名著选读、作文范文，各自要有来源且能区分来源
        assertEquals(13, pack.items.count { it.volume == "现代散文" })
        assertEquals(15, pack.items.count { it.volume == "名著选读" })
        assertEquals(25, pack.items.count { it.volume == "作文范文" })
        val beijing = item("zh:modern:beijing")
        assertEquals("《背影》·朱自清", RecitationLibrary.displayTitle(beijing))
        assertEquals("课外拓展", RecitationLibrary.tagOf(beijing))
        assertTrue(beijing.source.contains("维基文库"))
        val essay = item("zh:essay:wode-mama")
        assertEquals("《我的妈妈》·读伴原创", RecitationLibrary.displayTitle(essay))
        assertTrue(essay.source.contains("读伴原创"))
        assertTrue(essay.source.contains("CC0"))
        val moby = item("en:moby-dick-opening")
        assertTrue(moby.source.contains("Project Gutenberg"))
        assertTrue(pack.items.filter { it.lang == "EN" }.all { it.source.contains("Project Gutenberg") })
    }

    private fun stripPunctuation(s: String): String =
        s.replace(Regex("[\\s\\p{P}\\u3000-\\u303f\\uff00-\\uffef]+"), "")

    @Test
    fun segments_splitOnBlankLinesAndBalanceLongVerseBlocks() {
        assertEquals(listOf("A\nB", "C\nD"), RecitationLibrary.toSegments("A\nB\n\nC\nD"))
        assertEquals(listOf("A\nB"), RecitationLibrary.toSegments("  A  \n B "))
        val sonnet = (1..14).joinToString("\n") { "line $it" }
        val chunks = RecitationLibrary.toSegments(sonnet, maxLines = 5)
        assertEquals(listOf(5, 5, 4), chunks.map { it.split('\n').size })
        // 6 行诗节不会切成 5+1，而是均分为 3+3；8 行切成 4+4
        val six = (1..6).joinToString("\n") { "v$it" }
        assertEquals(listOf("v1\nv2\nv3", "v4\nv5\nv6"), RecitationLibrary.toSegments(six, maxLines = 5))
        val eight = (1..8).joinToString("\n") { "w$it" }
        assertEquals(listOf(4, 4), RecitationLibrary.toSegments(eight, maxLines = 5).map { it.split('\n').size })
        assertEquals(listOf(3, 3, 2, 2), RecitationLibrary.toSegments((1..10).joinToString("\n"), maxLines = 3).map { it.split('\n').size })
        // 诗节之间有空行时按诗节分段，长诗节才切
        assertEquals(listOf("a\nb\nc\nd\ne\nf", "g\nh"), RecitationLibrary.toSegments("a\nb\nc\nd\ne\nf\n\ng\nh", maxLines = 10))
        assertTrue(RecitationLibrary.toSegments("  \n\n  ").isEmpty())
    }

    @Test
    fun import_buildsEditableArticleWithStageTagAndPreservedVerseLines() {
        val jingye = item("zh:jingyesi")
        val article = RecitationLibrary.toArticle(jingye, now = 42L)
        assertEquals("《静夜思》·李白", article.title)
        assertEquals("小学·一年级下册", article.tag)
        assertEquals("ZH", article.lang)
        assertEquals(RecitationLibrary.SOURCE_BUILT_IN, article.sourceType)
        assertEquals("NEW", article.status)
        assertEquals(1, article.pages.size)
        assertTrue(article.content.contains("\n"))

        // 只有一段的绝句，朗读页也按原文保留诗行换行，而不是并成一行
        val blocks = PaginationEngine.buildArticlePages(article.content, article.pages, 5)
        assertEquals(1, blocks.size)
        assertEquals(article.content, blocks[0].text)
        assertEquals(2, blocks[0].sentences.size)

        // 课标只要求背名句的文言文：可以只导入名句，每个名句一段
        val yueyang = item("zh:yueyanglouji")
        assertEquals("section", yueyang.recite)
        val keyOnly = RecitationLibrary.toArticle(yueyang, now = 43L, keyLinesOnly = true)
        assertEquals("《岳阳楼记》名句·范仲淹", keyOnly.title)
        assertEquals("初中·九年级上册", keyOnly.tag)
        assertEquals(yueyang.keyLines, keyOnly.pages)
        assertTrue(RecitationLibrary.countChars(keyOnly.content) < RecitationLibrary.countChars(yueyang.text))
        val fullText = RecitationLibrary.toArticle(yueyang, now = 44L)
        assertEquals("《岳阳楼记》·范仲淹", fullText.title)
        assertEquals(5, fullText.pages.size)

        // 英语十四行诗没有诗节空行：按 5 行一段切开，标题与标签沿用英语习惯
        val sonnet = item("en:sonnet-18")
        val enArticle = RecitationLibrary.toArticle(sonnet, now = 45L)
        assertEquals("EN", enArticle.lang)
        assertEquals("英语·基础", enArticle.tag)
        assertTrue(enArticle.title.startsWith("Sonnet 18: "))
        assertTrue(enArticle.title.endsWith("· William Shakespeare"))
        assertEquals(3, enArticle.pages.size)
        val enBlocks = PaginationEngine.buildArticlePages(enArticle.content, enArticle.pages, 5)
        assertEquals(3, enBlocks.size)
        assertEquals(enArticle.pages[0], enBlocks[0].text)
    }

    @Test
    fun search_matchesTitleAuthorAndOpeningIgnoringPunctuationAndCase() {
        val items = pack.items
        val byAuthor = RecitationLibrary.search(items, "李白")
        assertTrue(byAuthor.isNotEmpty())
        assertTrue(byAuthor.all { it.author.contains("李白") || it.title.contains("李白") })
        assertTrue(byAuthor.any { it.id == "zh:jingyesi" })

        val byOpening = RecitationLibrary.search(items, "床前明月光")
        assertTrue(byOpening.any { it.id == "zh:jingyesi" })

        val byEnglish = RecitationLibrary.search(items, "SUMMER'S DAY")
        assertTrue(byEnglish.any { it.id == "en:sonnet-18" })
        val spaced = RecitationLibrary.search(items, "李 白")
        assertEquals(RecitationLibrary.search(items, "李白").map { it.id }, spaced.map { it.id })
        assertTrue(RecitationLibrary.search(items, "   ").size == items.size)
        assertTrue(RecitationLibrary.search(items, "不存在的篇目xyz").isEmpty())
    }

    @Test
    fun filters_byStageGradeVolumeAndPersonalTag() {
        val items = pack.items
        assertEquals(listOf("一年级", "二年级", "三年级", "四年级", "五年级", "六年级"), RecitationLibrary.subFilters(items, "小学"))
        assertEquals(listOf("基础", "进阶"), RecitationLibrary.subFilters(items, "英语"))
        assertEquals(
            listOf("必修上册", "必修下册", "选择性必修上册", "选择性必修中册", "选择性必修下册", "选修（2026起默写）"),
            RecitationLibrary.subFilters(items, "高中")
        )
        assertEquals(
            listOf("现代散文", "名著选读", "作文范文", "诗经楚辞", "汉魏六朝", "唐诗", "宋词", "元曲", "明清诗文"),
            RecitationLibrary.subFilters(items, "课外")
        )

        // 指定学段时按年级、册次归拢（上游排名会把不同册次交错排在一起），同一册内保持数据包顺序
        val senior = RecitationLibrary.filter(items, "高中")
        val seniorRanks = senior.map { RecitationLibrary.volumeRank(it.volume) }
        assertEquals(seniorRanks.sorted(), seniorRanks)
        val primary = RecitationLibrary.filter(items, "小学")
        assertTrue(primary.zipWithNext().all { (a, b) ->
            a.level < b.level || (a.level == b.level && RecitationLibrary.volumeRank(a.volume) <= RecitationLibrary.volumeRank(b.volume))
        })
        // 初中册次：上册在前、下册在后，课外诵读排在同学期教材之后
        assertEquals(
            listOf("七年级上册", "七年级上册课外诵读", "七年级下册", "七年级下册课外诵读"),
            listOf("七年级下册", "七年级上册课外诵读", "七年级下册课外诵读", "七年级上册").sortedBy { RecitationLibrary.volumeRank(it) }
        )
        // 全部学段时保持数据包顺序
        assertEquals(items, RecitationLibrary.filter(items, ""))

        val grade3 = RecitationLibrary.filter(items, "小学", "三年级")
        assertTrue(grade3.isNotEmpty())
        assertTrue(grade3.all { it.stage == "小学" && it.level == 3 })
        val advanced = RecitationLibrary.filter(items, "英语", "进阶")
        assertEquals(16, advanced.size)
        assertTrue(advanced.all { it.volume == "进阶" && it.level == 2 })
        assertEquals(940, RecitationLibrary.filter(items, "课外").size)
        assertEquals(13, RecitationLibrary.filter(items, "课外", "现代散文").size)
        assertEquals(15, RecitationLibrary.filter(items, "课外", "名著选读").size)
        assertEquals(25, RecitationLibrary.filter(items, "课外", "作文范文").size)
        assertEquals(1297, RecitationLibrary.filter(items, "").size)

        val personal = listOf(
            LibraryItem(id = "1", title = "Unit 1 Hello", lang = "EN", tag = "Our World 3上", text = "Hello!\n\nHi!", sourceType = "音频转写", createdAt = 0, updatedAt = 0),
            LibraryItem(id = "2", title = "Lesson 3", lang = "ZH", tag = "", text = "课文", sourceType = "手动录入", createdAt = 0, updatedAt = 0)
        ).map { RecitationLibrary.toRecitationItem(it) }
        assertEquals(listOf("Our World 3上", "我的文库"), RecitationLibrary.subFilters(personal, RecitationLibrary.STAGE_PERSONAL))
        assertEquals(1, RecitationLibrary.filter(personal, RecitationLibrary.STAGE_PERSONAL, "Our World 3上").size)
        assertEquals(1, RecitationLibrary.filter(personal, RecitationLibrary.STAGE_PERSONAL, "我的文库").size)
        assertEquals("我的文库", personal[0].stage)
    }

    @Test
    fun personalLibrary_itemsConvertToArticlesAndKeepUserTitle() {
        val lib = RecitationLibrary.toLibraryItem(
            title = " Unit 1 Hello ",
            lang = "EN",
            tag = " Our World 3上 ",
            text = "  Hello! \n\n\n\n Hi!  \n",
            sourceType = RecitationLibrary.SOURCE_AUDIO,
            now = 7L
        )
        assertEquals("Unit 1 Hello", lib.title)
        assertEquals("Our World 3上", lib.tag)
        assertEquals("Hello!\n\nHi!", lib.text)
        assertEquals("lib_7", lib.id)

        val entry = RecitationLibrary.toRecitationItem(lib)
        assertEquals("lib:lib_7", entry.id)
        val article = RecitationLibrary.toArticle(entry, now = 9L, sourceType = RecitationLibrary.SOURCE_PERSONAL)
        assertEquals("Unit 1 Hello", article.title)
        assertEquals("Our World 3上", article.tag)
        assertEquals("我的文库", RecitationLibrary.SOURCE_PERSONAL)
        assertEquals(RecitationLibrary.SOURCE_PERSONAL, article.sourceType)
        assertEquals(listOf("Hello!", "Hi!"), article.pages)
    }

    @Test
    fun cleanTranscript_removesSpacesOnlyBetweenChineseCharacters() {
        assertEquals(
            "床前明月光疑是地上霜。\n\nHello world 你好世界",
            RecitationLibrary.cleanTranscript("  床前明月光 疑是地上霜。 \n\n\n\n Hello world 你好 世界 \n")
        )
        assertEquals("Let's go.  Let's go.", RecitationLibrary.cleanTranscript("Let's go.  Let's go."))
        assertEquals("", RecitationLibrary.cleanTranscript(" \n\n "))
        assertEquals("I love 阅读 and 阅读", RecitationLibrary.cleanTranscript("I love 阅读 and 阅读"))
    }

    @Test
    fun pcmResampler_mixesChannelsAndResamplesTo16k() {
        // 48kHz 立体声 1 秒恒定值 → 16kHz 单声道，长度 16000，左右声道取平均
        val stereo = PcmResampler(srcRate = 48000, channels = 2)
        val frames = 48000
        val input = ShortArray(frames * 2) { i -> if (i % 2 == 0) 1000 else 3000 }
        val out = stereo.process(input, frames) + stereo.flush()
        assertEquals(16000, out.size)
        assertTrue(out.all { it.toInt() == 2000 })

        // 32kHz → 16kHz 斜坡信号：输出应恰好是偶数位置的采样
        val ramp = PcmResampler(srcRate = 32000, channels = 1)
        val rampInput = ShortArray(10) { it.toShort() }
        val rampOut = ramp.process(rampInput, 10) + ramp.flush()
        assertEquals(listOf<Short>(0, 2, 4, 6, 8), rampOut.toList())

        // 不能整除时向上取整，尾部保持最后一帧的值
        val odd = PcmResampler(srcRate = 48000, channels = 1)
        val oddInput = ShortArray(13) { (it * 10).toShort() }
        val oddOut = odd.process(oddInput, 13) + odd.flush()
        assertEquals(5, oddOut.size)
        assertEquals(listOf<Short>(0, 30, 60, 90, 120), oddOut.toList())

        // 8kHz → 16kHz 线性插值上采样
        val up = PcmResampler(srcRate = 8000, channels = 1)
        val upOut = up.process(shortArrayOf(0, 10, 20, 30), 4) + up.flush()
        assertEquals(listOf<Short>(0, 5, 10, 15, 20, 25, 30, 30), upOut.toList())

        // 已经是 16kHz 单声道：原样透传
        val same = PcmResampler(srcRate = 16000, channels = 1)
        assertEquals(listOf<Short>(1, 2, 3), (same.process(shortArrayOf(1, 2, 3), 3) + same.flush()).toList())
        assertEquals(0, same.process(ShortArray(0), 0).size)
    }

    @Test
    fun editedArticles_keepSingleSegmentPagesAndExistingJoinBehaviour() {
        // 只有单段、没有显式分段的文章（粘贴文本）仍然按句子用空格连接
        val pasted = PaginationEngine.buildArticlePages("第一句。 第二句。", emptyList(), 5)
        assertEquals("第一句。 第二句。", pasted[0].text)

        // 编辑后保存的单段文章也会存成显式分段，诗行换行得以保留
        val base = RecitationLibrary.toArticle(item("zh:jingyesi"), now = 1L)
        val edited = PaginationEngine.applyEditedContent(base, listOf("床前明月光，疑是地上霜。\n举头望明月，低头思故乡。"), 5, 95, "静夜思", 2L)
        assertNotNull(edited)
        assertEquals(1, edited!!.pages.size)
        assertEquals("静夜思", edited.title)
        assertTrue(PaginationEngine.buildArticlePages(edited.content, edited.pages, 5)[0].text.contains("\n"))
    }
}
