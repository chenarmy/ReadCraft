package com.readcraft.app.model

import kotlinx.serialization.Serializable

/** 背诵库数据来源署名（内置包自带，界面上展示） */
@Serializable
data class RecitationAttribution(val zh: String = "", val en: String = "")

/**
 * 背诵库中的一篇素材（内置库条目；自建文库条目也会转换成同样结构用于浏览）。
 *
 * text 约定：段落/诗节之间空一行，诗节内的诗行用单个换行分隔；导入时按空行切成朗读段。
 */
@Serializable
data class RecitationItem(
    val id: String,
    val lang: String = "ZH", // ZH | EN
    val stage: String = "", // 小学 | 初中 | 高中 | 课外 | 英语 | 我的文库
    val level: Int = 0, // 小学/初中：年级 1-9；英语：1 基础 / 2 进阶
    val category: String = "",
    val title: String,
    val author: String = "",
    val dynasty: String = "",
    val volume: String = "", // 教材册次或难度档
    val recite: String = "full", // full 全文 | section 课标只要求背名句
    val text: String,
    val keyLines: List<String> = emptyList(),
    /** 单篇来源标注（预览页「来源：」一行优先显示它，为空时退回数据包的 zh / en 署名） */
    val source: String = ""
)

@Serializable
data class RecitationPack(
    val schemaVersion: Int = 1,
    val packVersion: String = "",
    val attribution: RecitationAttribution = RecitationAttribution(),
    val counts: Map<String, Int> = emptyMap(),
    val items: List<RecitationItem> = emptyList()
)

/** 自建文库条目：用户自己录入、拍照识别或音频转写得到的背诵素材，只保存在本机 */
@Serializable
data class LibraryItem(
    val id: String,
    val title: String,
    val lang: String = "ZH", // ZH | EN | MIXED
    val tag: String = "",
    val text: String,
    val sourceType: String = "",
    val createdAt: Long,
    val updatedAt: Long
)
