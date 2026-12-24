package com.readcraft.app

import android.app.Application
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.data.RemoteCatalogRepository
import com.readcraft.app.network.AiClient
import com.readcraft.app.pdf.PdfImportQueue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

/**
 * Application 级的依赖：本地数据库、识别客户端、PDF 导入队列和教材下载都活在整个进程里，
 * 这样识别任务、后台下载不会因为离开某个页面而中断。
 */
class ReadCraftApplication : Application() {
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    lateinit var repo: LocalStoreRepository
        private set
    lateinit var aiClient: AiClient
        private set

    override fun onCreate() {
        super.onCreate()
        repo = LocalStoreRepository(this)
        aiClient = AiClient(cacheDir)
        PdfImportQueue.install(this, repo, aiClient, appScope)
        // 上次没下完的教材 PDF 接着下（记录先落地，所以不会丢）
        RemoteCatalogRepository.install(this, repo)
        // 上次没做完的任务（退出 App / 被系统杀掉）启动后接着跑
        PdfImportQueue.kick()
    }
}
