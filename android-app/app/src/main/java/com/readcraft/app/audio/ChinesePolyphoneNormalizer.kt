package com.readcraft.app.audio

/**
 * 古诗文与常见多音字朗读发音修正器（仅作用于送给 TTS 引擎的朗读文本，不改动界面展示原文）。
 * 解决安卓离线 TTS 与常规语音引擎常把《岳阳楼记》“浩浩汤汤(shāng shāng)”误读为 tāng tāng 等问题。
 */
object ChinesePolyphoneNormalizer {

    // 按词组长度优先匹配，避免误伤现代文普通词汇
    private val PHRASE_REPLACEMENTS: List<Pair<String, String>> = listOf(
        // 《岳阳楼记》及高频文言多音字
        "浩浩汤汤" to "浩浩商商",
        "汤汤洪水" to "商商洪水",
        "予观夫" to "于观扶",
        "属予作文" to "嘱于作文",
        "朝晖夕阴" to "招晖夕阴",
        "薄暮冥冥" to "博暮冥冥",
        "一叶扁舟" to "一叶篇舟",
        "驾一叶之扁舟" to "驾一叶之篇舟",
        "不亦说乎" to "不亦悦乎",
        "重岩叠嶂" to "崇岩叠嶂",
        "重峦叠嶂" to "崇峦叠嶂",
        "重湖叠巘" to "崇湖叠巘",
        "数风流人物" to "属风流人物",
        "仁者乐山" to "仁者要山",
        "智者乐水" to "智者要水",
        "少长咸集" to "邵掌咸集",
        "风吹草低见牛羊" to "风吹草低现牛羊",
        "何时眼前突兀见此屋" to "何时眼前突兀现此屋",
        "才美不外见" to "才美不外现",
        "图穷匕见" to "图穷匕现",
        "一暴十寒" to "一瀑十寒",
        "悄怆幽邃" to "巧怆幽邃",
        "夫战，勇气也" to "扶战，勇气也",
        "朝晖" to "招晖",
        "若夫" to "若扶",
        "嗟夫" to "嗟扶",
        "扁舟" to "篇舟",
        "龟裂" to "军裂"
    ).sortedByDescending { it.first.length }

    fun normalizeForTts(text: String): String {
        if (text.isBlank()) return text
        var result = text
        for ((origin, phonetic) in PHRASE_REPLACEMENTS) {
            if (result.contains(origin)) {
                result = result.replace(origin, phonetic)
            }
        }
        return result
    }
}
