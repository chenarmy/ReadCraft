import Foundation

/**
 * 「我的篇目」记住的筛选条件和滚动位置（v1.12）：切 Tab、进出朗读页、重启 App 之后接着用。
 * 存在 UserDefaults 里（HomeListMemoryStore），换设备不带走。
 * 规则见 docs/design/v1.8-interactions.md 4.6；Android / uni-app x 端逐条对应（HomeListState），测试断言相同。
 */
struct HomeListState: Codable, Equatable {
    var options: ArticleFilterOptions = ArticleFilterOptions()
    /// 状态筛选的标签（all / practice / review / passed / archived）
    var filter: String = "all"
    /// 第一个看得见的篇目的 id；空 = 回到最上面
    var anchorId: String = ""
    /// 它当时在筛选结果里的序号；找不到 id 时按它退而求其次
    var anchorIndex: Int = 0
    /// 它上方被滚过去的像素
    var anchorOffset: Int = 0

    enum CodingKeys: String, CodingKey {
        case options, filter, anchorId, anchorIndex, anchorOffset
    }

    init(
        options: ArticleFilterOptions = ArticleFilterOptions(),
        filter: String = "all",
        anchorId: String = "",
        anchorIndex: Int = 0,
        anchorOffset: Int = 0
    ) {
        self.options = options
        self.filter = filter
        self.anchorId = anchorId
        self.anchorIndex = anchorIndex
        self.anchorOffset = anchorOffset
    }

    /// 从存下来的 JSON 读：缺的字段（旧版本存的）按默认值补上，所以只有 {"filter":"review"} 也能读出来
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        options = try c.decodeIfPresent(ArticleFilterOptions.self, forKey: .options) ?? ArticleFilterOptions()
        filter = try c.decodeIfPresent(String.self, forKey: .filter) ?? "all"
        anchorId = try c.decodeIfPresent(String.self, forKey: .anchorId) ?? ""
        anchorIndex = try c.decodeIfPresent(Int.self, forKey: .anchorIndex) ?? 0
        anchorOffset = try c.decodeIfPresent(Int.self, forKey: .anchorOffset) ?? 0
    }
}

/// 找回「我的篇目」上次滚到的位置。纯逻辑，不依赖界面；与 Android 端 domain/HomeListMemory.kt 同名同义
enum HomeListMemory {
    /// 状态筛选的标签是否有效：不在表里的（含空串）当成「全部」
    static func validFilter(_ filter: String, validKeys: [String]) -> String {
        validKeys.contains(filter) ? filter : "all"
    }

    /// 有没有记着位置
    static func hasPosition(_ state: HomeListState) -> Bool {
        !state.anchorId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || state.anchorIndex > 0
    }

    /**
     * 回到哪一篇（它在筛选结果里的序号）：
     * - 那一篇还在 → 回到它；
     * - 不在了（被删、被筛掉）→ 按原来的序号回去，不超过列表长度；
     * - 没有记位置，或者现在一篇都没有 → nil（回到最上面）。
     */
    static func restoreIndex(_ state: HomeListState, ids: [String]) -> Int? {
        guard hasPosition(state), !ids.isEmpty else { return nil }
        if let found = ids.firstIndex(of: state.anchorId) { return found }
        return min(max(state.anchorIndex, 0), ids.count - 1)
    }

    /// 要回到这个序号，列表得加载到第几页（每页 pageSize 篇，从 1 数起）
    static func pageNeeded(_ index: Int?, pageSize: Int) -> Int {
        guard let index = index, index >= 0 else { return 1 }
        return index / max(pageSize, 1) + 1
    }
}
