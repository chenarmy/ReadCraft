package com.readcraft.app.data

import android.content.Context
import com.readcraft.app.domain.HomeListState
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/**
 * 「我的篇目」记住的筛选条件和滚动位置（HomeListState）：存在 SharedPreferences 里，
 * 切 Tab、进出朗读页、重启 App 之后接着用。不进备份；读不出来或格式不对就当没有。
 */
object HomeListMemoryStore {
    private const val FILE_NAME = "readcraft_ui_state"
    const val KEY_HOME_LIST = "readcraft_home_list_state"

    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(FILE_NAME, Context.MODE_PRIVATE)

    fun load(context: Context): HomeListState {
        val raw = runCatching { prefs(context).getString(KEY_HOME_LIST, null) }.getOrNull() ?: return HomeListState()
        return runCatching { json.decodeFromString(HomeListState.serializer(), raw) }.getOrNull()
            ?: HomeListState()
    }

    fun save(context: Context, state: HomeListState) {
        runCatching { prefs(context).edit().putString(KEY_HOME_LIST, json.encodeToString(state)).apply() }
    }
}
