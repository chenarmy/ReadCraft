package com.readcraft.app.data

import com.readcraft.app.model.RecitationPack
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** 内置背诵库只读一次并缓存在内存中（约 1.0MB，解析需几十毫秒，放在后台线程） */
object RecitationPackLoader {
    @Volatile
    private var cached: RecitationPack? = null

    suspend fun load(repo: LocalStoreRepository): RecitationPack {
        cached?.let { return it }
        return withContext(Dispatchers.IO) {
            cached ?: repo.loadRecitationPack().also { cached = it }
        }
    }
}
