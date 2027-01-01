import Foundation

/**
 * 「我的篇目」记住的筛选条件和滚动位置（HomeListState）：存在 UserDefaults 里，
 * 切 Tab、进出朗读页、重启 App 之后接着用。读不出来或格式不对就当没有（全部默认）。
 * 与 Android 端 data/HomeListMemoryStore.kt 对应：键相同、JSON 相同。
 */
struct HomeListMemoryStore {
    static let key = "readcraft_home_list_state"

    /// 存在哪：默认是 standard；测试里换成独立的 suite，不碰真实的存储
    var defaults: UserDefaults = .standard

    /// 上次留下的条件和位置；没有存过、读不出来或格式不对 → HomeListState()
    func load() -> HomeListState {
        if let data = defaults.data(forKey: Self.key), let state = decode(data) {
            return state
        }
        // 也认 JSON 字符串的形式（别的版本 / 别的写法存进去的）
        if let text = defaults.string(forKey: Self.key), let data = text.data(using: .utf8), let state = decode(data) {
            return state
        }
        return HomeListState()
    }

    func save(_ state: HomeListState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults.set(data, forKey: Self.key)
    }

    private func decode(_ data: Data) -> HomeListState? {
        try? JSONDecoder().decode(HomeListState.self, from: data)
    }
}
