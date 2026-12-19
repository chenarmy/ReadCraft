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
import androidx.compose.material.icons.rounded.MenuBook
import androidx.compose.material.icons.rounded.Settings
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
import com.readcraft.app.ui.screens.ReadingHomeScreen
import com.readcraft.app.ui.screens.ReviewBookScreen
import com.readcraft.app.ui.screens.SettingsScreen
import com.readcraft.app.ui.theme.ArcoColors
import com.readcraft.app.ui.theme.ReadCraftTheme

private sealed interface ScreenRoute {
    data object Tabs : ScreenRoute
    data class Capture(val appendToArticle: ArticleItem? = null) : ScreenRoute
    data class Practice(val articleId: String, val initialSubTab: Int = 0, val initialPage: Int = 1) : ScreenRoute
    data class HomeworkDetail(val homeworkId: String) : ScreenRoute
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.light(AndroidColor.TRANSPARENT, AndroidColor.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.light(AndroidColor.WHITE, AndroidColor.WHITE)
        )
        val repo = LocalStoreRepository(applicationContext)
        val aiClient = AiClient(cacheDir)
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
    var route by remember { mutableStateOf<ScreenRoute>(ScreenRoute.Tabs) }
    var startupUpdateInfo by remember { mutableStateOf<AppUpdateInfo?>(null) }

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
        route = ScreenRoute.Tabs
    }

    when (val current = route) {
        is ScreenRoute.Capture -> {
            ArticleCaptureScreen(
                repo = repo,
                aiClient = aiClient,
                settings = snapshot.settings,
                appendToArticle = current.appendToArticle,
                onBack = { route = ScreenRoute.Tabs },
                onSaved = { artId, startPage ->
                    route = ScreenRoute.Practice(artId, initialSubTab = 0, initialPage = startPage)
                }
            )
        }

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
                    initialSubTab = current.initialSubTab,
                    initialPage = current.initialPage,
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
                    Column(modifier = Modifier.fillMaxWidth().background(Color.White)) {
                        Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.Border))
                        NavigationBar(
                            containerColor = Color.White,
                            tonalElevation = 0.dp
                        ) {
                            val navColors = NavigationBarItemDefaults.colors(
                                selectedIconColor = ArcoColors.Primary,
                                selectedTextColor = ArcoColors.Primary,
                                indicatorColor = ArcoColors.PrimaryLight,
                                unselectedIconColor = ArcoColors.TextMuted,
                                unselectedTextColor = ArcoColors.TextMuted
                            )
                            NavigationBarItem(
                                selected = activeTab == 0,
                                onClick = { activeTab = 0 },
                                icon = { Icon(Icons.Rounded.MenuBook, contentDescription = "阅读训练") },
                                label = { Text("阅读训练", fontSize = 11.sp, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis) },
                                colors = navColors
                            )
                            NavigationBarItem(
                                selected = activeTab == 1,
                                onClick = { activeTab = 1 },
                                icon = { Icon(Icons.Rounded.FactCheck, contentDescription = "作业检查") },
                                label = { Text("作业检查", fontSize = 11.sp, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis) },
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
                                        Icon(Icons.Rounded.Bookmarks, contentDescription = "复习本")
                                    }
                                },
                                label = { Text("复习本", fontSize = 11.sp, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis) },
                                colors = navColors
                            )
                            NavigationBarItem(
                                selected = activeTab == 3,
                                onClick = { activeTab = 3 },
                                icon = { Icon(Icons.Rounded.Settings, contentDescription = "模型设置") },
                                label = { Text("模型设置", fontSize = 11.sp, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis) },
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
                            onOpenCapture = { route = ScreenRoute.Capture() },
                            onOpenArticle = { id, tab, page -> route = ScreenRoute.Practice(id, tab, page) }
                        )
                        1 -> HomeworkHomeScreen(
                            snapshot = snapshot,
                            repo = repo,
                            aiClient = aiClient,
                            onOpenDetail = { id -> route = ScreenRoute.HomeworkDetail(id) }
                        )
                        2 -> ReviewBookScreen(
                            snapshot = snapshot,
                            repo = repo,
                            onGoVerifyArticle = { id -> route = ScreenRoute.Practice(id, initialSubTab = 2, initialPage = 1) }
                        )
                        else -> SettingsScreen(
                            snapshot = snapshot,
                            repo = repo,
                            aiClient = aiClient,
                            appUpdater = appUpdater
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
