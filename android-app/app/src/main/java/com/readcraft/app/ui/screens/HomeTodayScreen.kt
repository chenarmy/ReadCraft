package com.readcraft.app.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AddCircleOutline
import androidx.compose.material.icons.rounded.Checklist
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.FilterList
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.readcraft.app.data.HomeListMemoryStore
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.domain.ArticleFilter
import com.readcraft.app.domain.ArticleFilterOptions
import com.readcraft.app.domain.ArticleSort
import com.readcraft.app.domain.HomeAgenda
import com.readcraft.app.domain.HomeListMemory
import com.readcraft.app.domain.HomeListState
import com.readcraft.app.domain.PaginationEngine
import com.readcraft.app.model.AppSettings
import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.LocalDatabaseSnapshot
import com.readcraft.app.ui.components.ArcoCard
import com.readcraft.app.ui.components.LoadMoreFooter
import com.readcraft.app.ui.theme.ArcoColors
import com.readcraft.app.ui.theme.ReadingFontFamily
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.launch

/** 状态筛选的几个标签（列表上方和筛选弹窗里共用同一组） */
private val STATUS_FILTERS = listOf(
    "all" to "全部",
    "practice" to "练习中",
    "review" to "今日复习",
    "passed" to "已过关",
    "archived" to "已归档"
)

/**
 * 「今日」：孩子每天进来的一页。顶部是今日任务卡（只给一个主操作），下面是「我的篇目」。
 * 家长中心（设置）的入口在右上角的齿轮，不再占用底部 Tab。
 * 篇目多的时候：列表上方是状态标签；点「筛选」图标打开弹窗，按搜索、教材、语言、来源、只看、排序筛。
 */
@OptIn(FlowPreview::class)
@Composable
fun ReadingHomeScreen(
    snapshot: LocalDatabaseSnapshot,
    repo: LocalStoreRepository,
    onOpenSettings: () -> Unit,
    onAddArticle: (openLibrary: Boolean) -> Unit,
    onOpenArticle: (String) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val settings = snapshot.settings
    // 上次留下的筛选条件和位置：切 Tab、进出朗读页、重启 App 都接着用，直到自己清除或重置
    val memory = remember { HomeListMemoryStore.load(context) }
    var activeFilter by remember { mutableStateOf(HomeListMemory.validFilter(memory.filter, STATUS_FILTERS.map { it.first })) }
    // 筛选弹窗里的条件（状态不算在内，它就是上面的 activeFilter）
    var options by remember { mutableStateOf(memory.options) }
    var showFilterSheet by remember { mutableStateOf(false) }
    var deleteTarget by remember { mutableStateOf<ArticleItem?>(null) }
    // 批量删除：选择模式、已选的篇目 id、确认框
    var selecting by remember { mutableStateOf(false) }
    var selectedIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    var showBatchConfirm by remember { mutableStateOf(false) }
    val nowMs = remember(snapshot.articles, settings) { System.currentTimeMillis() }

    // 教材、来源、语言的可选项都按整个文库算，不受其它条件影响
    val tagCounts = remember(snapshot.articles) { ArticleFilter.tagCounts(snapshot.articles) }
    val sourceCounts = remember(snapshot.articles) { ArticleFilter.sourceCounts(snapshot.articles) }
    val langCounts = remember(snapshot.articles) { ArticleFilter.langCounts(snapshot.articles) }
    // 选中的教材 / 来源 / 语言在文库里已经不存在时当作没选
    val effectiveOptions = remember(options, tagCounts, sourceCounts, langCounts) {
        ArticleFilter.sanitized(options, tagCounts, sourceCounts, langCounts)
    }
    // 同时满足所有条件的篇目：状态标签上的数字和下面的列表都以它为准
    val scoped = remember(snapshot.articles, effectiveOptions) { ArticleFilter.apply(snapshot.articles, effectiveOptions) }
    val summaries = remember(scoped, settings, nowMs) {
        scoped.associate { it.id to HomeAgenda.summarize(it, settings, nowMs) }
    }
    val tasks = remember(snapshot.articles, settings, nowMs) { HomeAgenda.todayTasks(snapshot.articles, settings, nowMs) }
    val doneCount = tasks.count { it.doneToday }
    val focusTask = tasks.firstOrNull { !it.doneToday }

    val counts = remember(summaries, scoped) {
        STATUS_FILTERS.associate { (key, _) ->
            key to scoped.count { ArticleFilter.matchesStatus(summaries[it.id]?.state ?: "practice", key) }
        }
    }
    val filtered = remember(summaries, activeFilter, scoped) {
        scoped.filter { ArticleFilter.matchesStatus(summaries[it.id]?.state ?: "practice", activeFilter) }
    }
    val activeCount = ArticleFilter.activeCount(effectiveOptions)
    val summaryText = remember(effectiveOptions, tagCounts, sourceCounts) {
        ArticleFilter.describe(effectiveOptions, tagCounts.map { it.tag }, sourceCounts.map { it.value })
    }
    // 列表上面固定有几项（今日任务卡、标题和状态标签，有条件生效时再加一行筛选摘要）；篇目从它们后面开始
    val headerCount = 2 + (if (activeCount > 0) 1 else 0)

    // 进到这一页时直接从上次的位置开始（「加载更多」先补够页数），不要先闪一下顶部再跳过去
    val initialIndex = remember { HomeListMemory.restoreIndex(memory, filtered.map { it.id }) }
    var currentPage by remember { mutableIntStateOf(HomeListMemory.pageNeeded(initialIndex, settings.listPageSize)) }
    val listState = rememberLazyListState(
        initialFirstVisibleItemIndex = initialIndex?.let { headerCount + it } ?: 0,
        initialFirstVisibleItemScrollOffset = if (initialIndex != null) memory.anchorOffset else 0
    )
    val paged = PaginationEngine.paginateList(filtered, currentPage, settings.listPageSize, cumulative = true)

    // 选择模式下「全选」按当前筛选下的全部篇目算，不只是已经滚动加载出来的那些
    val allSelected = filtered.isNotEmpty() && filtered.all { it.id in selectedIds }
    val selectedCount = filtered.count { it.id in selectedIds }

    fun exitSelection() {
        selecting = false
        selectedIds = emptySet()
    }

    fun deleteArticle(article: ArticleItem) {
        repo.deleteArticle(article.id)
        deleteTarget = null
    }

    /** 把现在的筛选条件和位置存起来；不给位置就是回到最上面 */
    fun persist(anchorId: String = "", anchorIndex: Int = 0, anchorOffset: Int = 0) {
        HomeListMemoryStore.save(
            context,
            HomeListState(options = options, filter = activeFilter, anchorId = anchorId, anchorIndex = anchorIndex, anchorOffset = anchorOffset)
        )
    }

    /** 记下现在第一个看得见的篇目；还在列表顶上就不记位置。批量选择时不记（那不是在找位置） */
    fun persistCurrentPosition() {
        if (selecting) return
        val listIndex = listState.firstVisibleItemIndex - headerCount
        if (listIndex < 0 || filtered.isEmpty()) {
            persist()
            return
        }
        persist(filtered.getOrNull(listIndex)?.id.orEmpty(), listIndex, listState.firstVisibleItemScrollOffset)
    }

    /** 条件变了（弹窗点「查看」、点状态标签、清除筛选）：回到第 1 页和最上面，退出批量选择，按新条件重新记位置 */
    fun onConditionsChanged() {
        currentPage = 1
        if (selecting) exitSelection()
        scope.launch { listState.scrollToItem(0) }
        persist()
    }

    // 滚动监听和「离开页面」这两个效果活得比一次重组长，要让它们调用的是最新一次重组里的那一份
    // （filtered、headerCount 都会随条件变）
    val persistPosition by rememberUpdatedState(newValue = { persistCurrentPosition() })

    // 滚动停下 0.3 秒后记一次位置（退到后台之后进程被杀，至少留着这一次）
    LaunchedEffect(listState) {
        snapshotFlow { listState.firstVisibleItemIndex to listState.firstVisibleItemScrollOffset }
            .debounce(300)
            .collect { persistPosition() }
    }
    // 离开这一页（切 Tab、进朗读页）时再记一次
    DisposableEffect(Unit) {
        onDispose { persistPosition() }
    }

    // 选择模式下按返回键：先退出选择模式，不直接离开「今日」
    BackHandler(enabled = selecting) { exitSelection() }

    Column(modifier = Modifier.fillMaxSize().background(ArcoColors.PageBg)) {
        // 顶部不再写「今日」（底部 Tab 已经标明是哪一页），只留右上角的家长中心入口
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .statusBarsPadding()
                .padding(horizontal = 16.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.End,
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .clickable(onClick = onOpenSettings),
                contentAlignment = Alignment.Center
            ) {
                Box(
                    modifier = Modifier
                        .size(38.dp)
                        .clip(RoundedCornerShape(12.dp))
                        .background(ArcoColors.CardBg)
                        .border(0.75.dp, ArcoColors.Border.copy(alpha = 0.75f), RoundedCornerShape(12.dp)),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(Icons.Rounded.Settings, contentDescription = "家长中心", tint = ArcoColors.TextSecondary, modifier = Modifier.size(20.dp))
                }
            }
        }

        LazyColumn(
            state = listState,
            modifier = Modifier.weight(1f),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 2.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            item(key = "today") {
                TodayCard(
                    tasks = tasks,
                    doneCount = doneCount,
                    focus = focusTask,
                    settings = settings,
                    onStart = { (focusTask ?: tasks.firstOrNull())?.let { onOpenArticle(it.article.id) } },
                    onPick = { onAddArticle(true) }
                )
            }

            item(key = "section_and_filters") {
                Column(modifier = Modifier.fillMaxWidth().padding(top = 4.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(start = 2.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("我的篇目", fontSize = 17.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary, modifier = Modifier.weight(1f))
                        if (selecting) {
                            Text(
                                "完成",
                                fontSize = 15.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = ArcoColors.Primary,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(10.dp))
                                    .clickable { exitSelection() }
                                    .padding(horizontal = 14.dp, vertical = 12.dp)
                            )
                        } else {
                            // 三个图标：筛选、批量、添加（有筛选条件生效时筛选图标是主色并带小圆标）
                            Row(horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
                                HeaderIcon(icon = Icons.Rounded.FilterList, label = "筛选", badge = activeCount, onClick = { showFilterSheet = true })
                                HeaderIcon(icon = Icons.Rounded.Checklist, label = "批量", tint = ArcoColors.Primary, onClick = { selectedIds = emptySet(); selecting = true })
                                HeaderIcon(icon = Icons.Rounded.AddCircleOutline, label = "添加", tint = ArcoColors.Primary, onClick = { onAddArticle(false) })
                            }
                        }
                    }
                    Spacer(Modifier.height(2.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        STATUS_FILTERS.forEach { (key, label) ->
                            HomeChip(
                                text = "$label ${counts[key] ?: 0}",
                                selected = activeFilter == key,
                                onClick = {
                                    // 换筛选先退出选择模式，已选的不会留到别的筛选里；点的是当前这一类就不动位置
                                    if (activeFilter == key) return@HomeChip
                                    activeFilter = key
                                    onConditionsChanged()
                                }
                            )
                        }
                    }
                }
            }

            // 筛选摘要：有条件生效时才显示，一眼看到现在筛了什么，右边可以一键清除
            if (activeCount > 0) {
                item(key = "summary") {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(ArcoColors.PrimaryLight)
                            .border(0.75.dp, ArcoColors.PrimaryBorder, RoundedCornerShape(12.dp))
                            .padding(start = 12.dp, end = 4.dp, top = 2.dp, bottom = 2.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(Icons.Rounded.FilterList, contentDescription = null, tint = ArcoColors.Primary, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(8.dp))
                        Text(
                            summaryText,
                            fontSize = 13.sp,
                            lineHeight = 18.sp,
                            color = ArcoColors.TextPrimary,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f).padding(vertical = 8.dp)
                        )
                        Text(
                            "清除筛选",
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = ArcoColors.Primary,
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .clickable {
                                    options = ArticleFilterOptions()
                                    onConditionsChanged()
                                }
                                .padding(horizontal = 10.dp, vertical = 12.dp)
                        )
                    }
                }
            }

            if (paged.list.isEmpty()) {
                item(key = "empty") {
                    if (snapshot.articles.isEmpty()) {
                        EmptyHome(onPick = { onAddArticle(true) }, onCapture = { onAddArticle(false) })
                    } else {
                        ArcoCard {
                            Column(modifier = Modifier.fillMaxWidth().padding(vertical = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                if (activeCount > 0) {
                                    Text("没有符合筛选条件的篇目", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextSecondary, textAlign = TextAlign.Center)
                                    Spacer(Modifier.height(4.dp))
                                    Text("放宽一点条件，或者清除筛选", fontSize = 13.sp, color = ArcoColors.TextMuted, textAlign = TextAlign.Center)
                                    Spacer(Modifier.height(12.dp))
                                    OutlinedButton(
                                        onClick = {
                                            options = ArticleFilterOptions()
                                            onConditionsChanged()
                                        },
                                        shape = RoundedCornerShape(10.dp)
                                    ) { Text("清除筛选", color = ArcoColors.Primary) }
                                } else {
                                    Text("这一类暂时没有篇目", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextSecondary)
                                }
                            }
                        }
                    }
                }
            } else {
                items(paged.list, key = { it.id }) { art ->
                    val summary = summaries[art.id] ?: HomeAgenda.summarize(art, settings, nowMs)
                    ArticleRow(
                        article = art,
                        summary = summary,
                        onClick = { onOpenArticle(art.id) },
                        onArchive = { repo.setArticleArchived(art.id, !art.archived) },
                        onDelete = { deleteTarget = art },
                        selectable = selecting,
                        selected = art.id in selectedIds,
                        onToggleSelect = {
                            selectedIds = if (art.id in selectedIds) selectedIds - art.id else selectedIds + art.id
                        }
                    )
                }
            }

            if (paged.total > 0) {
                item(key = "more") {
                    LoadMoreFooter(
                        shownCount = paged.list.size,
                        total = paged.total,
                        hasMore = paged.hasMore,
                        onLoadMore = { currentPage++ }
                    )
                }
            }
        }

        // 批量删除的操作栏：在底部 Tab 栏之上
        if (selecting) {
            Surface(color = ArcoColors.CardBg, shadowElevation = 6.dp) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 18.dp, end = 14.dp, top = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        "已选 $selectedCount 篇",
                        fontSize = 14.sp,
                        fontWeight = FontWeight.Medium,
                        color = ArcoColors.TextSecondary,
                        modifier = Modifier.weight(1f)
                    )
                    TextButton(onClick = {
                        selectedIds = if (allSelected) emptySet() else filtered.map { it.id }.toSet()
                    }) {
                        Text(if (allSelected) "取消全选" else "全选", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Primary)
                    }
                    Spacer(Modifier.width(4.dp))
                    Button(
                        onClick = { showBatchConfirm = true },
                        enabled = selectedCount > 0,
                        shape = RoundedCornerShape(10.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Danger),
                        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp)
                    ) {
                        Text(
                            if (selectedCount > 0) "删除 $selectedCount 篇" else "删除",
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold
                        )
                    }
                }
            }
        }
    }

    if (showBatchConfirm) {
        AlertDialog(
            onDismissRequest = { showBatchConfirm = false },
            title = { Text("批量删除", fontWeight = FontWeight.Bold) },
            text = { Text("确定删除选中的 $selectedCount 篇吗？它们的朗读记录和录音会一起删掉，找不回来。") },
            confirmButton = {
                TextButton(onClick = {
                    // 逐篇走和单篇删除一样的入口：朗读记录、录音、错句一起清掉
                    val ids = selectedIds.toList()
                    ids.forEach { repo.deleteArticle(it) }
                    showBatchConfirm = false
                    exitSelection()
                }) {
                    Text("删除", color = ArcoColors.Danger, fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = { TextButton(onClick = { showBatchConfirm = false }) { Text("取消") } }
        )
    }

    deleteTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text("删除这篇", fontWeight = FontWeight.Bold) },
            text = { Text("确定删除《${target.title}》吗？它的朗读记录和录音会一起删掉，找不回来。") },
            confirmButton = {
                TextButton(onClick = { deleteArticle(target) }) {
                    Text("删除", color = ArcoColors.Danger, fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = { TextButton(onClick = { deleteTarget = null }) { Text("取消") } }
        )
    }

    // 筛选弹窗：里面的修改先留在草稿上，点「查看 N 篇」才生效
    if (showFilterSheet) {
        FilterSheet(
            articles = snapshot.articles,
            settings = settings,
            nowMs = nowMs,
            tagCounts = tagCounts,
            sourceCounts = sourceCounts,
            langCounts = langCounts,
            initialOptions = effectiveOptions,
            initialFilter = activeFilter,
            onCancel = { showFilterSheet = false },
            onApply = { newOptions, newFilter ->
                val unchanged = newOptions == effectiveOptions && newFilter == activeFilter
                options = newOptions
                activeFilter = newFilter
                showFilterSheet = false
                // 条件没变（只是打开看了看又点「查看」）就留在原来的位置
                if (!unchanged) onConditionsChanged()
            }
        )
    }
}

/**
 * 标题行右侧的图标按钮（筛选 / 批量 / 添加）。默认是次要文字色；
 * 给了 badge（筛选条件的个数）且大于 0 时是主色，右上角一个小圆标写着个数。
 */
@Composable
private fun HeaderIcon(icon: ImageVector, label: String, onClick: () -> Unit, tint: Color = ArcoColors.TextSecondary, badge: Int = 0) {
    Box(
        modifier = Modifier
            .size(44.dp)
            .clip(RoundedCornerShape(12.dp))
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Box(
            modifier = Modifier
                .size(36.dp)
                .clip(RoundedCornerShape(11.dp))
                .background(if (badge > 0) ArcoColors.PrimaryLight else ArcoColors.CardBg)
                .border(
                    0.75.dp,
                    if (badge > 0) ArcoColors.PrimaryBorder else ArcoColors.Border.copy(alpha = 0.75f),
                    RoundedCornerShape(11.dp)
                ),
            contentAlignment = Alignment.Center
        ) {
            Icon(
                icon,
                contentDescription = label,
                tint = if (badge > 0) ArcoColors.Primary else tint,
                modifier = Modifier.size(20.dp)
            )
        }
        if (badge > 0) {
            Text(
                "$badge",
                fontSize = 10.sp,
                lineHeight = 12.sp,
                fontWeight = FontWeight.Bold,
                color = Color.White,
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .align(Alignment.TopEnd)
                    .padding(top = 2.dp, end = 2.dp)
                    .background(ArcoColors.Primary, CircleShape)
                    .border(1.5.dp, ArcoColors.PageBg, CircleShape)
                    .defaultMinSize(minWidth = 16.dp)
                    .padding(horizontal = 3.dp, vertical = 1.dp)
            )
        }
    }
}

/**
 * 筛选弹窗（从底部弹出）：搜索、状态、教材、语言、来源、只看、排序。
 * 除了搜索都要用点选；点「查看 N 篇」才生效并收起，点「取消」或下滑放弃这次的改动。
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun FilterSheet(
    articles: List<ArticleItem>,
    settings: AppSettings,
    nowMs: Long,
    tagCounts: List<ArticleFilter.TagCount>,
    sourceCounts: List<ArticleFilter.OptionCount>,
    langCounts: List<ArticleFilter.OptionCount>,
    initialOptions: ArticleFilterOptions,
    initialFilter: String,
    onCancel: () -> Unit,
    onApply: (ArticleFilterOptions, String) -> Unit
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var draft by remember { mutableStateOf(initialOptions) }
    var draftFilter by remember { mutableStateOf(initialFilter) }

    // 「查看 N 篇」的数字按弹窗里当前的条件实时算
    val previewCount = remember(draft, draftFilter, articles, tagCounts, sourceCounts, langCounts, settings, nowMs) {
        val scoped = ArticleFilter.apply(articles, ArticleFilter.sanitized(draft, tagCounts, sourceCounts, langCounts))
        scoped.count { ArticleFilter.matchesStatus(HomeAgenda.summarize(it, settings, nowMs).state, draftFilter) }
    }

    ModalBottomSheet(
        onDismissRequest = onCancel,
        sheetState = sheetState,
        containerColor = ArcoColors.CardBg,
        shape = RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp),
        contentWindowInsets = { WindowInsets(0, 0, 0, 0) }
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .fillMaxHeight(0.92f)
                .imePadding()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
        ) {
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text("筛选篇目", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary, modifier = Modifier.weight(1f))
                TextButton(onClick = {
                    draft = ArticleFilterOptions()
                    draftFilter = "all"
                }) { Text("重置", color = ArcoColors.Primary, fontWeight = FontWeight.SemiBold) }
            }

            Column(
                modifier = Modifier
                    .weight(1f)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                FilterSearchField(
                    query = draft.query,
                    onQueryChange = { draft = draft.copy(query = it) },
                    modifier = Modifier.padding(top = 2.dp)
                )

                FilterSection("状态") {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        STATUS_FILTERS.forEach { (key, label) ->
                            HomeChip(text = label, selected = draftFilter == key, onClick = { draftFilter = key })
                        }
                    }
                }

                FilterSection("教材") {
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        tagCounts.forEach { tc ->
                            val on = tc.tag in draft.tags
                            HomeChip(
                                text = "${tc.tag} ${tc.count}",
                                selected = on,
                                onClick = { draft = draft.copy(tags = if (on) draft.tags - tc.tag else draft.tags + tc.tag) }
                            )
                        }
                    }
                }

                // 文库里只有一种语言 / 来源时，这一行没有筛选的意义
                if (langCounts.size >= 2) {
                    FilterSection("语言") {
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            HomeChip(text = "全部", selected = draft.lang.isEmpty(), onClick = { draft = draft.copy(lang = "") })
                            langCounts.forEach { lc ->
                                HomeChip(text = lc.label, selected = draft.lang == lc.value, onClick = { draft = draft.copy(lang = lc.value) })
                            }
                        }
                    }
                }

                if (sourceCounts.size >= 2) {
                    FilterSection("来源") {
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            sourceCounts.forEach { sc ->
                                val on = sc.value in draft.sources
                                HomeChip(
                                    text = "${sc.label} ${sc.count}",
                                    selected = on,
                                    onClick = { draft = draft.copy(sources = if (on) draft.sources - sc.value else draft.sources + sc.value) }
                                )
                            }
                        }
                    }
                }

                FilterSection("只看") {
                    Column {
                        FilterSwitchRow(
                            label = "还有没读准的句子",
                            checked = draft.onlyWithErrors,
                            onCheckedChange = { draft = draft.copy(onlyWithErrors = it) }
                        )
                        FilterSwitchRow(
                            label = "练过的（有朗读记录）",
                            checked = draft.onlyPracticed,
                            onCheckedChange = { draft = draft.copy(onlyPracticed = it) }
                        )
                    }
                }

                FilterSection("排序") {
                    Column {
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            ArticleSort.entries.forEach { sort ->
                                HomeChip(text = sort.label, selected = draft.sort == sort, onClick = { draft = draft.copy(sort = sort) })
                            }
                        }
                        Spacer(Modifier.height(4.dp))
                        // 倒序：把当前排序的结果整个倒过来
                        FilterSwitchRow(
                            label = "倒序",
                            checked = draft.reverse,
                            onCheckedChange = { draft = draft.copy(reverse = it) }
                        )
                    }
                }
                Spacer(Modifier.height(8.dp))
            }

            Row(
                modifier = Modifier.fillMaxWidth().padding(top = 10.dp, bottom = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                OutlinedButton(
                    onClick = onCancel,
                    modifier = Modifier.weight(1f).height(48.dp),
                    shape = RoundedCornerShape(12.dp)
                ) { Text("取消", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary) }
                Button(
                    onClick = { onApply(draft, draftFilter) },
                    modifier = Modifier.weight(1.5f).height(48.dp),
                    shape = RoundedCornerShape(12.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary)
                ) { Text("查看 $previewCount 篇", fontSize = 15.sp, fontWeight = FontWeight.SemiBold) }
            }
        }
    }
}

/** 弹窗里的一节：左边行名，下面是选项 */
@Composable
private fun FilterSection(title: String, content: @Composable () -> Unit) {
    Column(modifier = Modifier.fillMaxWidth()) {
        Text(title, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
        Spacer(Modifier.height(8.dp))
        content()
    }
}

@Composable
private fun FilterSwitchRow(label: String, checked: Boolean, onCheckedChange: (Boolean) -> Unit) {
    // 整行都能点（开关本身也可以），行高 44dp 保证好点
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(44.dp)
            .clip(RoundedCornerShape(8.dp))
            .clickable { onCheckedChange(!checked) },
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(label, fontSize = 14.sp, color = ArcoColors.TextPrimary, modifier = Modifier.weight(1f))
        Switch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            colors = SwitchDefaults.colors(checkedTrackColor = ArcoColors.Primary, uncheckedTrackColor = ArcoColors.Border)
        )
    }
}

/** 弹窗里的搜索框：唯一要打字的地方，可以不填 */
@Composable
private fun FilterSearchField(query: String, onQueryChange: (String) -> Unit, modifier: Modifier = Modifier) {
    val focusManager = LocalFocusManager.current
    TextField(
        value = query,
        onValueChange = onQueryChange,
        modifier = modifier.fillMaxWidth(),
        placeholder = { Text("搜索标题", fontSize = 15.sp, color = ArcoColors.TextMuted) },
        leadingIcon = {
            Icon(Icons.Rounded.Search, contentDescription = null, tint = ArcoColors.TextMuted, modifier = Modifier.size(20.dp))
        },
        trailingIcon = if (query.isEmpty()) {
            null
        } else {
            {
                IconButton(onClick = { onQueryChange("") }) {
                    Icon(Icons.Rounded.Close, contentDescription = "清除搜索", tint = ArcoColors.TextMuted, modifier = Modifier.size(18.dp))
                }
            }
        },
        singleLine = true,
        textStyle = LocalTextStyle.current.copy(fontSize = 15.sp, color = ArcoColors.TextPrimary),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { focusManager.clearFocus() }),
        shape = RoundedCornerShape(12.dp),
        colors = TextFieldDefaults.colors(
            focusedContainerColor = ArcoColors.FillSubtle,
            unfocusedContainerColor = ArcoColors.FillSubtle,
            focusedIndicatorColor = ArcoColors.Primary,
            unfocusedIndicatorColor = Color.Transparent,
            cursorColor = ArcoColors.Primary
        )
    )
}

@Composable
private fun TodayCard(
    tasks: List<HomeAgenda.TodayTask>,
    doneCount: Int,
    focus: HomeAgenda.TodayTask?,
    settings: AppSettings,
    onStart: () -> Unit,
    onPick: () -> Unit
) {
    val cardShape = RoundedCornerShape(22.dp)
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .shadow(
                elevation = 10.dp,
                shape = cardShape,
                ambientColor = ArcoColors.Primary.copy(alpha = 0.25f),
                spotColor = ArcoColors.Primary.copy(alpha = 0.30f)
            )
            .clip(cardShape)
            .background(Brush.linearGradient(listOf(Color(0xFFF07A3A), ArcoColors.Primary, Color(0xFFD0440E))))
    ) {
        // 右上角柔光圆环装饰：位于底层并被卡片圆角裁切，不干扰文字阅读
        Box(
            modifier = Modifier
                .align(Alignment.TopEnd)
                .offset(x = 42.dp, y = (-48).dp)
                .size(148.dp)
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.13f))
        )
        Box(
            modifier = Modifier
                .align(Alignment.TopEnd)
                .offset(x = (-18).dp, y = (-26).dp)
                .size(84.dp)
                .clip(CircleShape)
                .background(Color.White.copy(alpha = 0.10f))
        )

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 18.dp, vertical = 16.dp)
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("今日任务", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = Color.White.copy(alpha = 0.90f))
                // 没有任务时不显示「0 / 0」
                if (tasks.isNotEmpty()) {
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(99.dp))
                            .background(Color.White.copy(alpha = 0.22f))
                            .padding(horizontal = 9.dp, vertical = 2.dp)
                    ) {
                        Text("$doneCount / ${tasks.size}", fontSize = 12.sp, fontWeight = FontWeight.Bold, color = Color.White)
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
            val title = when {
                tasks.isEmpty() -> "今天没有要背的"
                focus == null -> "今天的任务都完成啦"
                else -> HomeAgenda.displayTitle(focus.article)
            }
            Text(
                title,
                fontFamily = ReadingFontFamily,
                fontSize = 23.sp,
                fontWeight = FontWeight.Bold,
                lineHeight = 31.sp,
                color = Color.White,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis
            )
            val subtitle = when {
                tasks.isEmpty() -> "从背诵库挑一篇，或者让爸爸妈妈加一篇"
                focus == null -> "明天再来复习一遍，会记得更牢"
                else -> HomeAgenda.taskSubtitle(focus.article, settings, focus.minutes, focus.reviewDue)
            }
            Text(subtitle, fontSize = 14.sp, lineHeight = 20.sp, color = Color.White.copy(alpha = 0.88f), modifier = Modifier.padding(top = 4.dp))

            if (tasks.isNotEmpty()) {
                Spacer(Modifier.height(12.dp))
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    // 已完成的排在前面画，进度一眼可见（没完成的仍然排在任务列表前面）
                    tasks.sortedByDescending { it.doneToday }.take(HomeAgenda.MAX_TASKS_SHOWN).forEach { task ->
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .height(5.dp)
                                .clip(RoundedCornerShape(99.dp))
                                .background(if (task.doneToday) Color.White else Color.White.copy(alpha = 0.32f))
                        )
                    }
                }
            }
            Spacer(Modifier.height(14.dp))
            Button(
                onClick = if (tasks.isEmpty()) onPick else onStart,
                modifier = Modifier.fillMaxWidth().height(46.dp),
                shape = RoundedCornerShape(14.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Color(0xFFC9480F)),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 0.dp)
            ) {
                // 任务都完成时按钮变成「再读一遍」，打开排在最前的一篇；不能出现按下去没反应的按钮
                Text(
                    when {
                        tasks.isEmpty() -> "去挑一篇"
                        focus == null -> "再读一遍 →"
                        else -> "开始背诵 →"
                    },
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Bold
                )
            }
        }
    }
}

@Composable
private fun ArticleRow(
    article: ArticleItem,
    summary: HomeAgenda.ArticleSummary,
    onClick: () -> Unit,
    onArchive: () -> Unit,
    onDelete: () -> Unit,
    selectable: Boolean = false,
    selected: Boolean = false,
    onToggleSelect: () -> Unit = {}
) {
    val stripe = when (summary.state) {
        "practice" -> ArcoColors.Primary
        "review" -> ArcoColors.Review
        "passed" -> ArcoColors.Success
        else -> ArcoColors.BorderStrong
    }
    val rightColor = when (summary.state) {
        "practice" -> ArcoColors.Primary
        "review" -> ArcoColors.Review
        "passed" -> ArcoColors.Success
        else -> ArcoColors.TextMuted
    }
    val badgeBg = when (summary.state) {
        "practice" -> ArcoColors.PrimaryLight
        "review" -> ArcoColors.ReviewLight
        "passed" -> ArcoColors.SuccessLight
        else -> ArcoColors.FillSubtle
    }
    val cardShape = RoundedCornerShape(18.dp)
    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = if (selectable) onToggleSelect else onClick),
        shape = cardShape,
        color = if (selectable && selected) ArcoColors.PrimaryLight else ArcoColors.CardBg,
        border = BorderStroke(
            if (selectable && selected) 1.5.dp else 0.75.dp,
            if (selectable && selected) ArcoColors.Primary else ArcoColors.Border.copy(alpha = 0.75f)
        ),
        shadowElevation = 2.dp,
        tonalElevation = 0.dp
    ) {
        Box(modifier = Modifier.fillMaxWidth()) {
            // 左侧状态色条：内嵌于卡片左内缘
            Box(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(top = 16.dp)
                    .width(4.dp)
                    .height(38.dp)
                    .clip(RoundedCornerShape(topEnd = 4.dp, bottomEnd = 4.dp))
                    .background(stripe)
            )
            Column(modifier = Modifier.fillMaxWidth()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(
                            start = 16.dp,
                            end = 16.dp,
                            top = 14.dp,
                            bottom = if (selectable) 14.dp else 11.dp
                        ),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    if (selectable) {
                        // 选择模式：左边是复选框，点卡片任意位置切换选中；不显示归档 / 删除 / 继续，避免误触
                        Checkbox(
                            checked = selected,
                            onCheckedChange = { onToggleSelect() },
                            colors = CheckboxDefaults.colors(checkedColor = ArcoColors.Primary, uncheckedColor = ArcoColors.TextMuted)
                        )
                        Spacer(Modifier.width(6.dp))
                    }
                    // 标题和右侧状态各占一列，中间留 14dp，长标题省略也不会贴到状态徽章上
                    Column(modifier = Modifier.weight(1f).padding(end = 14.dp)) {
                        Text(
                            article.title,
                            fontFamily = ReadingFontFamily,
                            fontSize = 18.sp,
                            lineHeight = 25.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = ArcoColors.TextPrimary,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                        Spacer(Modifier.height(3.dp))
                        Text(
                            "${HomeAgenda.langLabel(article.lang)} · ${ArticleFilter.tagOf(article)}",
                            fontSize = 13.sp,
                            color = ArcoColors.TextMuted,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    Column(horizontalAlignment = Alignment.End) {
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .background(badgeBg)
                                .padding(horizontal = 8.dp, vertical = 3.dp)
                        ) {
                            Text(summary.primary, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = rightColor, maxLines = 1)
                        }
                        if (summary.caption.isNotEmpty()) {
                            Spacer(Modifier.height(3.dp))
                            Text(summary.caption, fontSize = 12.sp, color = ArcoColors.TextMuted, maxLines = 1)
                        }
                    }
                }
                if (!selectable) {
                    HorizontalDivider(
                        modifier = Modifier.padding(horizontal = 16.dp),
                        thickness = 0.75.dp,
                        color = ArcoColors.Border.copy(alpha = 0.6f)
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth().height(44.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxHeight()
                                .clickable(onClick = onArchive)
                                .padding(start = 16.dp, end = 10.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                if (article.archived) "恢复" else "归档",
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Medium,
                                color = ArcoColors.TextSecondary
                            )
                        }
                        Box(
                            modifier = Modifier
                                .fillMaxHeight()
                                .clickable(onClick = onDelete)
                                .padding(horizontal = 10.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                "删除",
                                fontSize = 13.sp,
                                fontWeight = FontWeight.Medium,
                                color = ArcoColors.Danger
                            )
                        }
                        Spacer(Modifier.weight(1f))
                        Box(
                            modifier = Modifier
                                .fillMaxHeight()
                                .clickable(onClick = onClick)
                                .padding(start = 12.dp, end = 16.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Text(
                                if (summary.state == "passed" || summary.state == "archived") "打开 →" else "继续 →",
                                fontSize = 14.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = ArcoColors.Primary
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun HomeChip(text: String, selected: Boolean, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .heightIn(min = 44.dp)
            .clip(RoundedCornerShape(99.dp))
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center
    ) {
        Box(
            modifier = Modifier
                .clip(RoundedCornerShape(99.dp))
                .background(if (selected) ArcoColors.Primary else ArcoColors.CardBg)
                .border(0.75.dp, if (selected) ArcoColors.Primary else ArcoColors.Border, RoundedCornerShape(99.dp))
                .padding(horizontal = 13.dp, vertical = 7.dp)
        ) {
            Text(
                text,
                fontSize = 13.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                color = if (selected) Color.White else ArcoColors.TextSecondary
            )
        }
    }
}

@Composable
private fun EmptyHome(onPick: () -> Unit, onCapture: () -> Unit) {
    ArcoCard {
        Column(modifier = Modifier.fillMaxWidth().padding(vertical = 20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Text("还没有篇目", fontSize = 19.sp, fontWeight = FontWeight.Bold, fontFamily = ReadingFontFamily, color = ArcoColors.TextPrimary)
            Spacer(Modifier.height(6.dp))
            Text("从背诵库选一篇，或者拍一页课本", fontSize = 14.sp, color = ArcoColors.TextSecondary)
            Spacer(Modifier.height(18.dp))
            Button(
                onClick = onPick,
                modifier = Modifier.width(260.dp),
                shape = RoundedCornerShape(14.dp),
                colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                contentPadding = PaddingValues(horizontal = 28.dp, vertical = 12.dp)
            ) { Text("从背诵库选一篇", fontSize = 15.sp, fontWeight = FontWeight.SemiBold) }
            Spacer(Modifier.height(4.dp))
            OutlinedButton(
                onClick = onCapture,
                modifier = Modifier.width(260.dp),
                shape = RoundedCornerShape(14.dp),
                contentPadding = PaddingValues(horizontal = 28.dp, vertical = 12.dp)
            ) { Text("拍照或粘贴", fontSize = 15.sp) }
        }
    }
}
