package com.readcraft.app.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.domain.ArticleFilter
import com.readcraft.app.domain.HomeAgenda
import com.readcraft.app.domain.PaginationEngine
import com.readcraft.app.model.AppSettings
import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.LocalDatabaseSnapshot
import com.readcraft.app.ui.components.ArcoCard
import com.readcraft.app.ui.components.LoadMoreFooter
import com.readcraft.app.ui.theme.ArcoColors
import com.readcraft.app.ui.theme.ReadingFontFamily

/**
 * 「今日」：孩子每天进来的一页。顶部是今日任务卡（只给一个主操作），下面是「我的篇目」。
 * 家长中心（设置）的入口在右上角的齿轮，不再占用底部 Tab。
 */
@Composable
fun ReadingHomeScreen(
    snapshot: LocalDatabaseSnapshot,
    repo: LocalStoreRepository,
    onOpenSettings: () -> Unit,
    onAddArticle: (openLibrary: Boolean) -> Unit,
    onOpenArticle: (String) -> Unit
) {
    val settings = snapshot.settings
    var activeFilter by remember { mutableStateOf("all") }
    // 教材筛选："" = 全部教材；搜索：按标题包含（空 = 不限）
    var activeTag by remember { mutableStateOf("") }
    var searchQuery by remember { mutableStateOf("") }
    var currentPage by remember { mutableIntStateOf(1) }
    var deleteTarget by remember { mutableStateOf<ArticleItem?>(null) }
    // 批量删除：选择模式、已选的篇目 id、确认框
    var selecting by remember { mutableStateOf(false) }
    var selectedIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    var showBatchConfirm by remember { mutableStateOf(false) }
    val nowMs = remember(snapshot.articles, settings) { System.currentTimeMillis() }

    val summaries = remember(snapshot.articles, settings, nowMs) {
        snapshot.articles.associate { it.id to HomeAgenda.summarize(it, settings, nowMs) }
    }
    val tasks = remember(snapshot.articles, settings, nowMs) { HomeAgenda.todayTasks(snapshot.articles, settings, nowMs) }
    val doneCount = tasks.count { it.doneToday }
    val focusTask = tasks.firstOrNull { !it.doneToday }

    // 教材标签和篇数是整个文库的，不受搜索和状态筛选影响；选中的标签失效时回到「全部教材」
    val tagCounts = remember(snapshot.articles) { ArticleFilter.tagCounts(snapshot.articles) }
    val effectiveTag = ArticleFilter.effectiveTag(tagCounts, activeTag)
    val scoped = remember(snapshot.articles, searchQuery, effectiveTag) {
        ArticleFilter.scoped(snapshot.articles, searchQuery, effectiveTag)
    }
    // 状态筛选上的数字 = 当前搜索 + 教材范围内各状态的篇数，和列表里看到的一致
    val counts = remember(summaries, scoped) {
        listOf("all", "practice", "review", "passed", "archived").associateWith { key ->
            scoped.count { ArticleFilter.matchesStatus(summaries[it.id]?.state ?: "practice", key) }
        }
    }
    val filtered = remember(summaries, activeFilter, scoped) {
        scoped.filter { ArticleFilter.matchesStatus(summaries[it.id]?.state ?: "practice", activeFilter) }
    }
    val paged = PaginationEngine.paginateList(filtered, currentPage, settings.listPageSize, cumulative = true)

    // 选择模式下「全选」按当前筛选下的全部篇目算，不只是已经滚动加载出来的那些
    val allSelected = filtered.isNotEmpty() && filtered.all { it.id in selectedIds }
    val selectedCount = filtered.count { it.id in selectedIds }

    fun exitSelection() {
        selecting = false
        selectedIds = emptySet()
    }

    // 教材或搜索变了：回到第 1 页、退出批量选择模式并清空已选（状态筛选在它自己的点击里做同样的事）
    fun applySearchAndTag(tag: String = activeTag, query: String = searchQuery) {
        activeTag = tag
        searchQuery = query
        currentPage = 1
        if (selecting) exitSelection()
    }

    fun deleteArticle(article: ArticleItem) {
        repo.deleteArticle(article.id)
        deleteTarget = null
    }

    // 选择模式下按返回键：先退出选择模式，不直接离开「今日」
    BackHandler(enabled = selecting) { exitSelection() }

    Column(modifier = Modifier.fillMaxSize().background(ArcoColors.PageBg)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .statusBarsPadding()
                .padding(start = 20.dp, end = 8.dp, top = 6.dp, bottom = 2.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text("今日", fontSize = 28.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary, modifier = Modifier.weight(1f))
            IconButton(onClick = onOpenSettings) {
                Icon(Icons.Rounded.Settings, contentDescription = "家长中心", tint = ArcoColors.TextSecondary, modifier = Modifier.size(26.dp))
            }
        }

        LazyColumn(
            modifier = Modifier.weight(1f),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 20.dp),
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

            item(key = "section") {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(start = 4.dp, end = 0.dp, top = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text("我的篇目", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary, modifier = Modifier.weight(1f))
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
                        Text(
                            "批量",
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = ArcoColors.Primary,
                            modifier = Modifier
                                .clip(RoundedCornerShape(10.dp))
                                .clickable { selectedIds = emptySet(); selecting = true }
                                .padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 12.dp)
                        )
                        Text(
                            "添加",
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = ArcoColors.Primary,
                            modifier = Modifier
                                .clip(RoundedCornerShape(10.dp))
                                .clickable { onAddArticle(false) }
                                .padding(horizontal = 14.dp, vertical = 12.dp)
                        )
                    }
                }
            }

            // 搜索标题：输入即筛选；有内容时右侧可以一键清除
            item(key = "search") {
                ArticleSearchField(
                    query = searchQuery,
                    onQueryChange = { applySearchAndTag(query = it) },
                    modifier = Modifier.padding(top = 2.dp, bottom = 10.dp)
                )
            }

            item(key = "filters") {
                Row(
                    modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    listOf(
                        "all" to "全部",
                        "practice" to "练习中",
                        "review" to "今日复习",
                        "passed" to "已过关",
                        "archived" to "已归档"
                    ).forEach { (key, label) ->
                        HomeChip(
                            text = "$label ${counts[key] ?: 0}",
                            selected = activeFilter == key,
                            onClick = {
                                // 换筛选先退出选择模式，已选的不会留到别的筛选里
                                if (selecting) exitSelection()
                                activeFilter = key
                                currentPage = 1
                            }
                        )
                    }
                }
            }

            // 教材筛选：文库里的标签不足 2 种时没有筛选的意义，整行不显示
            if (tagCounts.size >= 2) {
                item(key = "tags") {
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        HomeChip(text = "全部教材", selected = effectiveTag.isEmpty(), onClick = { applySearchAndTag(tag = "") })
                        tagCounts.forEach { tc ->
                            HomeChip(
                                text = "${tc.tag} ${tc.count}",
                                selected = effectiveTag == tc.tag,
                                onClick = { applySearchAndTag(tag = tc.tag) }
                            )
                        }
                    }
                }
            }

            if (paged.list.isEmpty()) {
                item(key = "empty") {
                    if (snapshot.articles.isEmpty()) {
                        EmptyHome(onPick = { onAddArticle(true) }, onCapture = { onAddArticle(false) })
                    } else if (searchQuery.isNotBlank() && scoped.isEmpty()) {
                        ArcoCard {
                            Column(modifier = Modifier.fillMaxWidth().padding(vertical = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                Text(
                                    "没有找到标题包含「${searchQuery.trim()}」的篇目",
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = ArcoColors.TextSecondary,
                                    textAlign = TextAlign.Center
                                )
                                Spacer(Modifier.height(4.dp))
                                Text("换个关键词，或清空搜索", fontSize = 13.sp, color = ArcoColors.TextMuted, textAlign = TextAlign.Center)
                            }
                        }
                    } else {
                        ArcoCard {
                            Column(modifier = Modifier.fillMaxWidth().padding(vertical = 16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                Text("这一类暂时没有篇目", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextSecondary)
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
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(24.dp))
            .background(Brush.linearGradient(listOf(Color(0xFFF07A3A), ArcoColors.Primary, Color(0xFFD0440E))))
            .padding(start = 20.dp, end = 20.dp, top = 18.dp, bottom = 18.dp)
    ) {
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text("今日任务", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color.White.copy(alpha = 0.95f))
            // 没有任务时不显示「0 / 0」
            if (tasks.isNotEmpty()) {
                Text("$doneCount / ${tasks.size}", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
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
            fontSize = 26.sp,
            fontWeight = FontWeight.Bold,
            lineHeight = 34.sp,
            color = Color.White,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis
        )
        val subtitle = when {
            tasks.isEmpty() -> "从背诵库挑一篇，或者让爸爸妈妈加一篇"
            focus == null -> "明天再来复习一遍，会记得更牢"
            else -> HomeAgenda.taskSubtitle(focus.article, settings, focus.minutes, focus.reviewDue)
        }
        Text(subtitle, fontSize = 14.sp, lineHeight = 20.sp, color = Color.White.copy(alpha = 0.92f), modifier = Modifier.padding(top = 6.dp))

        if (tasks.isNotEmpty()) {
            Spacer(Modifier.height(14.dp))
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                // 已完成的排在前面画，进度一眼可见（没完成的仍然排在任务列表前面）
                tasks.sortedByDescending { it.doneToday }.take(HomeAgenda.MAX_TASKS_SHOWN).forEach { task ->
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .height(8.dp)
                            .clip(RoundedCornerShape(99.dp))
                            .background(if (task.doneToday) Color.White else Color.White.copy(alpha = 0.35f))
                    )
                }
            }
        }
        Spacer(Modifier.height(18.dp))
        Button(
            onClick = if (tasks.isEmpty()) onPick else onStart,
            modifier = Modifier.fillMaxWidth().height(52.dp),
            shape = RoundedCornerShape(16.dp),
            colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Color(0xFFC9480F))
        ) {
            // 任务都完成时按钮变成「再读一遍」，打开排在最前的一篇；不能出现按下去没反应的按钮
            Text(
                when {
                    tasks.isEmpty() -> "去挑一篇"
                    focus == null -> "再读一遍 →"
                    else -> "开始背诵 →"
                },
                fontSize = 17.sp,
                fontWeight = FontWeight.Bold
            )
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
    Box(modifier = Modifier.fillMaxWidth()) {
        if (selectable) {
            // 选择模式：左边是复选框，点卡片任意位置切换选中；不显示归档 / 删除 / 继续，避免误触
            ArcoCard(
                modifier = Modifier.padding(start = 5.dp),
                borderColor = if (selected) ArcoColors.Primary else ArcoColors.Border,
                containerColor = if (selected) ArcoColors.PrimaryLight else ArcoColors.CardBg,
                onClick = onToggleSelect
            ) {
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Checkbox(
                        checked = selected,
                        onCheckedChange = { onToggleSelect() },
                        colors = CheckboxDefaults.colors(checkedColor = ArcoColors.Primary, uncheckedColor = ArcoColors.TextMuted)
                    )
                    Spacer(Modifier.width(6.dp))
                    Column(modifier = Modifier.weight(1f).padding(end = 14.dp)) {
                        Text(
                            article.title,
                            fontFamily = ReadingFontFamily,
                            fontSize = 20.sp,
                            lineHeight = 27.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = ArcoColors.TextPrimary,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                        Spacer(Modifier.height(4.dp))
                        Text(
                            "${HomeAgenda.langLabel(article.lang)} · ${ArticleFilter.tagOf(article)}",
                            fontSize = 13.sp,
                            color = ArcoColors.TextMuted,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    Column(horizontalAlignment = Alignment.End) {
                        Text(summary.primary, fontSize = 16.sp, fontWeight = FontWeight.Bold, color = rightColor, maxLines = 1)
                        if (summary.caption.isNotEmpty()) {
                            Text(summary.caption, fontSize = 12.sp, color = ArcoColors.TextMuted, maxLines = 1)
                        }
                    }
                }
            }
        } else {
            ArcoCard(modifier = Modifier.padding(start = 5.dp), onClick = onClick) {
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    // 标题和右侧状态各占一列，中间留 14dp，长标题省略也不会贴到状态文字上
                    Column(modifier = Modifier.weight(1f).padding(end = 14.dp)) {
                        Text(
                            article.title,
                            fontFamily = ReadingFontFamily,
                            fontSize = 20.sp,
                            lineHeight = 27.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = ArcoColors.TextPrimary,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                        Spacer(Modifier.height(4.dp))
                        Text(
                            "${HomeAgenda.langLabel(article.lang)} · ${ArticleFilter.tagOf(article)}",
                            fontSize = 13.sp,
                            color = ArcoColors.TextMuted,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    Column(horizontalAlignment = Alignment.End) {
                        Text(summary.primary, fontSize = 16.sp, fontWeight = FontWeight.Bold, color = rightColor, maxLines = 1)
                        if (summary.caption.isNotEmpty()) {
                            Text(summary.caption, fontSize = 12.sp, color = ArcoColors.TextMuted, maxLines = 1)
                        }
                    }
                }
                Spacer(Modifier.height(6.dp))
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.weight(1f)) {
                        SmallAction(if (article.archived) "恢复" else "归档", ArcoColors.TextSecondary, onArchive)
                        SmallAction("删除", ArcoColors.Danger, onDelete)
                    }
                    Text(
                        if (summary.state == "passed" || summary.state == "archived") "打开 →" else "继续 →",
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = ArcoColors.Primary,
                        modifier = Modifier.clip(RoundedCornerShape(8.dp)).clickable(onClick = onClick).padding(horizontal = 8.dp, vertical = 12.dp)
                    )
                }
            }
        }
        Box(
            modifier = Modifier
                .align(Alignment.CenterStart)
                .width(5.dp)
                .height(56.dp)
                .clip(RoundedCornerShape(topEnd = 6.dp, bottomEnd = 6.dp))
                .background(stripe)
        )
    }
}

/** 触控区域高度不小于 44dp 的小文字按钮 */
@Composable
private fun SmallAction(label: String, color: Color, onClick: () -> Unit) {
    Text(
        label,
        fontSize = 13.sp,
        fontWeight = FontWeight.Medium,
        color = color,
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 14.dp)
    )
}

/** 搜索标题：输入即筛选；和卡片一个底色的圆角输入框，有内容时右侧一键清除 */
@Composable
private fun ArticleSearchField(query: String, onQueryChange: (String) -> Unit, modifier: Modifier = Modifier) {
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
            focusedContainerColor = ArcoColors.CardBg,
            unfocusedContainerColor = ArcoColors.CardBg,
            focusedIndicatorColor = ArcoColors.Primary,
            unfocusedIndicatorColor = Color.Transparent,
            cursorColor = ArcoColors.Primary
        )
    )
}

@Composable
private fun HomeChip(text: String, selected: Boolean, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(99.dp))
            .background(if (selected) ArcoColors.Primary else ArcoColors.CardBg)
            .border(1.dp, if (selected) ArcoColors.Primary else ArcoColors.Border, RoundedCornerShape(99.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 13.dp)
    ) {
        Text(text, fontSize = 14.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal, color = if (selected) Color.White else ArcoColors.TextSecondary)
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
