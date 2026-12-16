package com.readcraft.app.domain

import android.icu.text.Transliterator
import android.os.Build

/**
 * 轻量级中文拼音音节助手（零第三方依赖）：
 * 1) 在 Android 10+ (API 29+) 自动调用系统内置 ICU Han-Latin 转换器，覆盖全部 2 万+ 汉字；
 * 2) 内置古诗文多音字与高频易混同音字补充表（同时保证 JVM 单元测试与低版本系统可用）。
 */
object ChinesePinyinHelper {

    // 常见多音字 & 古诗文高频读音补充（无声调小写音节集合）
    private val EXTRA_READINGS: Map<Char, Set<String>> = mapOf(
        // 雹/暴/薄 等高频 ASR 混淆组
        '雹' to setOf("bao"),
        '暴' to setOf("bao", "pu"),
        '薄' to setOf("bao", "bo"),
        '包' to setOf("bao"),
        '宝' to setOf("bao"),
        '保' to setOf("bao"),
        '报' to setOf("bao"),
        '抱' to setOf("bao"),
        '爆' to setOf("bao"),
        '饱' to setOf("bao"),
        '胞' to setOf("bao"),
        '褒' to setOf("bao"),
        '瀑' to setOf("pu", "bao"),
        // 《岳阳楼记》与常见古诗文多音字
        '汤' to setOf("tang", "shang"),
        '商' to setOf("shang"),
        '殇' to setOf("shang"),
        '伤' to setOf("shang"),
        '予' to setOf("yu"),
        '于' to setOf("yu"),
        '余' to setOf("yu"),
        '与' to setOf("yu"),
        '雨' to setOf("yu"),
        '语' to setOf("yu"),
        '夫' to setOf("fu"),
        '扶' to setOf("fu"),
        '朝' to setOf("zhao", "chao"),
        '招' to setOf("zhao"),
        '晖' to setOf("hui"),
        '辉' to setOf("hui"),
        '挥' to setOf("hui"),
        '阴' to setOf("yin"),
        '音' to setOf("yin"),
        '因' to setOf("yin"),
        '阳' to setOf("yang"),
        '荡' to setOf("dang"),
        '说' to setOf("shuo", "yue"),
        '悦' to setOf("yue"),
        '乐' to setOf("le", "yue", "yao"),
        '要' to setOf("yao"),
        '重' to setOf("zhong", "chong"),
        '崇' to setOf("chong"),
        '长' to setOf("chang", "zhang"),
        '掌' to setOf("zhang"),
        '少' to setOf("shao"),
        '邵' to setOf("shao"),
        '扁' to setOf("bian", "pian"),
        '篇' to setOf("pian"),
        '偏' to setOf("pian"),
        '属' to setOf("shu", "zhu"),
        '嘱' to setOf("zhu"),
        '数' to setOf("shu", "shuo"),
        '见' to setOf("jian", "xian"),
        '现' to setOf("xian"),
        '衔' to setOf("xian"),
        '咸' to setOf("xian"),
        '龟' to setOf("gui", "jun"),
        '军' to setOf("jun"),
        '行' to setOf("xing", "hang"),
        '还' to setOf("hai", "huan"),
        '藏' to setOf("cang", "zang"),
        '传' to setOf("chuan", "zhuan"),
        '转' to setOf("zhuan"),
        '间' to setOf("jian"),
        '好' to setOf("hao"),
        '冠' to setOf("guan"),
        '观' to setOf("guan"),
        '官' to setOf("guan"),
        '关' to setOf("guan"),
        '涯' to setOf("ya"),
        '崖' to setOf("ya"),
        '备' to setOf("bei"),
        '倍' to setOf("bei"),
        '背' to setOf("bei"),
        '被' to setOf("bei"),
        '矣' to setOf("yi"),
        '以' to setOf("yi"),
        '已' to setOf("yi"),
        '意' to setOf("yi"),
        '义' to setOf("yi"),
        '亦' to setOf("yi"),
        '易' to setOf("yi"),
        '述' to setOf("shu"),
        '树' to setOf("shu"),
        '书' to setOf("shu"),
        '胜' to setOf("sheng"),
        '盛' to setOf("sheng", "cheng"),
        '圣' to setOf("sheng"),
        '状' to setOf("zhuang"),
        '壮' to setOf("zhuang"),
        '撞' to setOf("zhuang"),
        '庭' to setOf("ting"),
        '亭' to setOf("ting"),
        '停' to setOf("ting"),
        '的' to setOf("de", "di"),
        '地' to setOf("di", "de"),
        '得' to setOf("de", "dei"),
        '着' to setOf("zhe", "zhuo", "zhao"),
        '了' to setOf("le", "liao"),
        '在' to setOf("zai"),
        '再' to setOf("zai"),
        '做' to setOf("zuo"),
        '作' to setOf("zuo"),
        '座' to setOf("zuo"),
        '坐' to setOf("zuo"),
        '像' to setOf("xiang"),
        '象' to setOf("xiang"),
        '向' to setOf("xiang"),
        '相' to setOf("xiang"),
        '它' to setOf("ta"),
        '他' to setOf("ta"),
        '她' to setOf("ta"),
        '哪' to setOf("na"),
        '那' to setOf("na")
    )

    private val icuTransliterator: Transliterator? by lazy {
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                Transliterator.getInstance("Han-Latin; NFD; [:Nonspacing Mark:] Remove; Lower")
            } else {
                null
            }
        }.getOrNull()
    }

    private val cache = HashMap<Char, Set<String>>(256)

    fun syllablesOf(ch: Char): Set<String> {
        synchronized(cache) {
            cache[ch]?.let { return it }
        }
        val result = LinkedHashSet<String>(3)
        EXTRA_READINGS[ch]?.let { result.addAll(it) }

        val icuVal = runCatching {
            icuTransliterator?.transliterate(ch.toString())
        }.getOrNull()
        if (!icuVal.isNullOrBlank()) {
            val cleaned = buildString {
                for (c in icuVal.lowercase()) {
                    when {
                        c in 'a'..'z' -> append(c)
                        c == 'ü' -> append('v')
                    }
                }
            }
            if (cleaned.isNotEmpty()) {
                result.add(cleaned)
            }
        }

        val frozen = if (result.isEmpty()) emptySet() else result.toSet()
        synchronized(cache) {
            if (cache.size < 4096) cache[ch] = frozen
        }
        return frozen
    }

    /**
     * 判断两个单字汉字是否共享同一拼音音节（忽略声调），用于容错 ASR 同音词偏置（如“雹”→“暴”）。
     */
    fun isHomophoneChar(a: Char, b: Char): Boolean {
        if (a == b) return true
        if (!ReadingDiffEngine.isCjk(a) || !ReadingDiffEngine.isCjk(b)) return false
        val sa = syllablesOf(a)
        if (sa.isEmpty()) return false
        val sb = syllablesOf(b)
        if (sb.isEmpty()) return false
        return sa.any { it in sb }
    }
}
