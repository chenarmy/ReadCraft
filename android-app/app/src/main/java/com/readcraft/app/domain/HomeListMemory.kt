package com.readcraft.app.domain

import kotlinx.serialization.Serializable

/**
 * 「我的篇目」记住的筛选条件和滚动位置（v1.12）：切 Tab、进出朗读页、重启 App 之后接着用。
 * 存在本机的小型键值存储里，不进备份、换设备不带走。
 * 规则见 docs/design/v1.8-interactions.md 4.6；iOS / uni-app x 端逐条对应（HomeListMemory），测试断言相同。
 */
@Serializable
data class HomeListState(
    val options: ArticleFilterOptions = ArticleFilterOptions(),
    // 状态筛选的标签（all / practice / review / passed / archived）
    val filter: String = "all",
    // 第一个看得见的篇目的 id；空 = 回到最上面
    val anchorId: String = "",
    // 它当时在筛选结果里的序号；找不到 id 时按它退而求其次
    val anchorIndex: Int = 0,
    // 它上方被滚过去的像素
    val anchorOffset: Int = 0
)

/** 找回「我的篇目」上次滚到的位置 */
object HomeListMemory {
    /** 状态筛选的标签是否有效（不在表里的当成「全部」） */
    fun validFilter(filter: String, validKeys: Collection<String>): String =
        if (validKeys.contains(filter)) filter else "all"

    /** 有没有记着位置 */
    fun hasPosition(state: HomeListState): Boolean = state.anchorId.isNotBlank() || state.anchorIndex > 0

    /**
     * 回到哪一篇（它在筛选结果里的序号）：
     * - 那一篇还在 → 回到它；
     * - 不在了（被删、被筛掉）→ 按原来的序号回去，不超过列表长度；
     * - 没有记位置，或者现在一篇都没有 → null（回到最上面）。
     */
    fun restoreIndex(state: HomeListState, ids: List<String>): Int? {
        if (!hasPosition(state) || ids.isEmpty()) return null
        val found = ids.indexOf(state.anchorId)
        return if (found >= 0) found else state.anchorIndex.coerceIn(0, ids.lastIndex)
    }

    /** 要回到这个序号，列表得加载到第几页（每页 pageSize 篇，从 1 数起） */
    fun pageNeeded(index: Int?, pageSize: Int): Int {
        if (index == null || index < 0) return 1
        return index / pageSize.coerceAtLeast(1) + 1
    }
}
