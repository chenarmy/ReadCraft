package com.readcraft.app

import android.graphics.Color as AndroidColor
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bookmarks
import androidx.compose.material.icons.rounded.FactCheck
import androidx.compose.material.icons.rounded.WbSunny
import androidx.compose.material3.Badge
import androidx.compose.material3.BadgedBox
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.model.ArticleItem
import com.readcraft.app.network.AiClient
import com.readcraft.app.network.AppUpdateInfo
import com.readcraft.app.network.AppUpdater
import com.readcraft.app.ui.screens.AppUpdateDialog
import com.readcraft.app.ui.screens.ArticleCaptureScreen
import com.readcraft.app.ui.screens.ArticlePracticeScreen
import com.readcraft.app.ui.screens.HomeworkDetailScreen
import com.readcraft.app.ui.screens.HomeworkHomeScreen
import com.readcraft.app.ui.screens.OnboardingScreen
import com.readcraft.app.ui.screens.PdfImportScreen
import com.readcraft.app.ui.screens.ReadingHomeScreen
import com.readcraft.app.ui.screens.RemoteCatalogScreen
import com.readcraft.app.ui.screens.ReviewBookScreen
import com.readcraft.app.ui.screens.SettingsScreen
import com.readcraft.app.ui.theme.ArcoColors
import com.readcraft.app.ui.theme.ReadCraftTheme

private sealed interface ScreenRoute {
    data object Tabs : ScreenRoute
    /** 首次引导；从家长中心返回时从第 2 步继续 */
    data class Onboarding(val step: Int = 0) : ScreenRoute
    data class Settings(val fromOnboarding: Boolean = false) : ScreenRoute
    data class Capture(val appendToArticle: ArticleItem? = null, val openLibrary: Boolean = false) : ScreenRoute
    /** PDF 识别课文：从添加篇目页的「文档」进来，按任务 id 打开 */
    data class PdfImport(val taskId: String) : ScreenRoute
    /** 网络目录：用户自己添加的 GitHub 目录 / JSON 索引 */
    data object RemoteCatalog : ScreenRoute
    /** openErrors：从复习本进来，直接定位到还没读准的句子 */
    data class Practice(val articleId: String, val initialPage: Int = 1, val openErrors: Boolean = false) : ScreenRoute
    data class HomeworkDetail(val homeworkId: String) : ScreenRoute
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.light(AndroidColor.TRANSPARENT, AndroidColor.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.light(0xFFFFFDF8.toInt(), 0xFFFFFDF8.toInt())
        )
        val app = application as ReadCraftApplication
        val repo = app.repo
        val aiClient = app.aiClient
        val appUpdater = AppUpdater(applicationContext)
        // 启动时清理已无引用的录音与图片（裁剪图、遗弃录音等），放在后台线程避免拖慢首屏
        Thread({ repo.cleanupOrphanFiles() }, "ReadCraftOrphanCleanup").start()

        setContent {
            ReadCraftTheme {
                ReadCraftAppRoot(repo = repo, aiClient = aiClient, appUpdater = appUpdater)
            }
        }
    }
}

@Composable
private fun ReadCraftAppRoot(
    repo: LocalStoreRepository,
    aiClient: AiClient,
    appUpdater: AppUpdater
) {
    val snapshot by repo.state.collectAsState()
    var activeTab by remember { mutableIntStateOf(0) }
    // 只在全新安装（没有数据、也没做过引导）时进入引导；老用户升级后不受打扰
    val needsOnboarding = !snapshot.settings.onboardingDone && snapshot.articles.isEmpty() && snapshot.homeworks.isEmpty()
    var route by remember { mutableStateOf<ScreenRoute>(if (needsOnboarding) ScreenRoute.Onboarding() else ScreenRoute.Tabs) }
    var startupUpdateInfo by remember { mutableStateOf<AppUpdateInfo?>(null) }

    fun finishOnboarding() {
        if (!snapshot.settings.onboardingDone) repo.saveSettings(snapshot.settings.copy(onboardingDone = true))
    }

    // 启动静默检查一次新版本（不阻塞主流程，无网络或已是最新不打扰）
    LaunchedEffect(Unit) {
        runCatching {
            appUpdater.checkForUpdate(snapshot.settings.updateProxyUrl)
        }.onSuccess { info ->
            if (info.hasUpdate) {
                startupUpdateInfo = info
            }
        }
    }

    val pendingReviewBadge = remember(snapshot) {
        val readingErrs = snapshot.articles.filter { !it.archived }.sumOf { a -> a.pendingErrors.count { !it.resolved } }
        val hwErrs = snapshot.homeworks.sumOf { h -> h.items.count { it.inMistakeBook && !it.mastered } }
        readingErrs + hwErrs
    }

    BackHandler(enabled = route !is ScreenRoute.Tabs) {
        val current = route
        if (current is ScreenRoute.Onboarding) finishOnboarding()
        route = when (current) {
            is ScreenRoute.PdfImport -> ScreenRoute.Capture()
            is ScreenRoute.RemoteCatalog -> ScreenRoute.Capture()
            is ScreenRoute.Settings -> if (current.fromOnboarding) ScreenRoute.Onboarding(2) else ScreenRoute.Tabs
            else -> ScreenRoute.Tabs
        }
    }

    when (val current = route) {
        is ScreenRoute.Onboarding -> OnboardingScreen(
            initialStep = current.step,
            onOpenSettings = { route = ScreenRoute.Settings(fromOnboarding = true) },
            onOpenLibrary = {
                finishOnboarding()
                route = ScreenRoute.Capture(openLibrary = true)
            },
            onFinished = {
                finishOnboarding()
                route = ScreenRoute.Tabs
            }
        )

        is ScreenRoute.Settings -> SettingsScreen(
            snapshot = snapshot,
            repo = repo,
            aiClient = aiClient,
            appUpdater = appUpdater,
            onBack = { route = if (current.fromOnboarding) ScreenRoute.Onboarding(2) else ScreenRoute.Tabs }
        )

        is ScreenRoute.Capture -> ArticleCaptureScreen(
            repo = repo,
            aiClient = aiClient,
            settings = snapshot.settings,
            appendToArticle = current.appendToArticle,
            openLibrary = current.openLibrary,
            onBack = { route = ScreenRoute.Tabs },
            onSaved = { artId, startPage ->
                route = ScreenRoute.Practice(artId, initialPage = startPage)
            },
            onOpenPdfImport = { taskId -> route = ScreenRoute.PdfImport(taskId) },
            onOpenRemoteCatalog = { route = ScreenRoute.RemoteCatalog }
        )

        is ScreenRoute.RemoteCatalog -> RemoteCatalogScreen(
            repo = repo,
            onBack = { route = ScreenRoute.Capture() },
            onOpenPdfImport = { taskId -> route = ScreenRoute.PdfImport(taskId) }
        )

        is ScreenRoute.PdfImport -> PdfImportScreen(
            repo = repo,
            settings = snapshot.settings,
            taskId = current.taskId,
            onBack = { route = ScreenRoute.Capture() }
        )

        is ScreenRoute.Practice -> {
            val art = snapshot.articles.firstOrNull { it.id == current.articleId }
            if (art == null) {
                route = ScreenRoute.Tabs
            } else {
                ArticlePracticeScreen(
                    sourceArticle = art,
                    settings = snapshot.settings,
                    repo = repo,
                    aiClient = aiClient,
                    initialPage = current.initialPage,
                    openErrors = current.openErrors,
                    onBack = { route = ScreenRoute.Tabs },
                    onAppendSegment = { target ->
                        route = ScreenRoute.Capture(appendToArticle = target)
                    }
                )
            }
        }

        is ScreenRoute.HomeworkDetail -> {
            val hw = snapshot.homeworks.firstOrNull { it.id == current.homeworkId }
            if (hw == null) {
                route = ScreenRoute.Tabs
            } else {
                HomeworkDetailScreen(
                    record = hw,
                    repo = repo,
                    onBack = { route = ScreenRoute.Tabs }
                )
            }
        }

        ScreenRoute.Tabs -> {
            Scaffold(
                containerColor = ArcoColors.PageBg,
                contentWindowInsets = WindowInsets(0, 0, 0, 0),
                bottomBar = {
                    Column(modifier = Modifier.fillMaxWidth().background(ArcoColors.CardBg)) {
                        Box(Modifier.fillMaxWidth().height(0.75.dp).background(ArcoColors.Border.copy(alpha = 0.85f)))
                        NavigationBar(
                            containerColor = ArcoColors.CardBg,
                            tonalElevation = 0.dp
                        ) {
                            val navColors = NavigationBarItemDefaults.colors(
                                selectedIconColor = ArcoColors.Primary,
                                selectedTextColor = ArcoColors.Primary,
                                indicatorColor = ArcoColors.PrimaryLight,
                                unselectedIconColor = ArcoColors.TextMuted,
                                unselectedTextColor = ArcoColors.TextMuted
                            )
                            // 底部只留孩子用的三个 Tab；家长中心在「今日」右上角
                            NavigationBarItem(
                                selected = activeTab == 0,
                                onClick = { activeTab = 0 },
                                icon = { Icon(Icons.Rounded.WbSunny, contentDescription = null) },
                                label = { Text("今日", fontSize = 12.sp, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis) },
                                colors = navColors
                            )
                            NavigationBarItem(
                                selected = activeTab == 1,
                                onClick = { activeTab = 1 },
                                icon = { Icon(Icons.Rounded.FactCheck, contentDescription = null) },
                                label = { Text("作业检查", fontSize = 12.sp, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis) },
                                colors = navColors
                            )
                            NavigationBarItem(
                                selected = activeTab == 2,
                                onClick = { activeTab = 2 },
                                icon = {
                                    BadgedBox(
                                        badge = {
                                            if (pendingReviewBadge > 0) {
                                                Badge(containerColor = ArcoColors.Danger, contentColor = Color.White) {
                                                    Text(pendingReviewBadge.toString())
                                                }
                                            }
                                        }
                                    ) {
                                        Icon(Icons.Rounded.Bookmarks, contentDescription = null)
                                    }
                                },
                                label = { Text("复习本", fontSize = 12.sp, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis) },
                                colors = navColors
                            )
                        }
                    }
                }
            ) { innerPadding ->
                Box(modifier = Modifier.fillMaxSize().padding(bottom = innerPadding.calculateBottomPadding())) {
                    when (activeTab) {
                        0 -> ReadingHomeScreen(
                            snapshot = snapshot,
                            repo = repo,
                            onOpenSettings = { route = ScreenRoute.Settings() },
                            onAddArticle = { openLibrary -> route = ScreenRoute.Capture(openLibrary = openLibrary) },
                            onOpenArticle = { id -> route = ScreenRoute.Practice(id) }
                        )
                        1 -> HomeworkHomeScreen(
                            snapshot = snapshot,
                            repo = repo,
                            aiClient = aiClient,
                            onOpenDetail = { id -> route = ScreenRoute.HomeworkDetail(id) }
                        )
                        else -> ReviewBookScreen(
                            snapshot = snapshot,
                            repo = repo,
                            onGoVerifyArticle = { id -> route = ScreenRoute.Practice(id, openErrors = true) }
                        )
                    }
                }
            }
        }
    }

    startupUpdateInfo?.let { info ->
        AppUpdateDialog(
            info = info,
            proxyUrl = snapshot.settings.updateProxyUrl,
            appUpdater = appUpdater,
            onDismiss = { startupUpdateInfo = null }
        )
    }
}
