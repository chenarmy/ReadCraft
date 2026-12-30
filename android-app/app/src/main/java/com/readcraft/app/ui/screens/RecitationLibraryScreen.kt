package com.readcraft.app.ui.screens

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
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBack
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.data.RecitationPackLoader
import com.readcraft.app.domain.HomeAgenda
import com.readcraft.app.domain.PaginationEngine
import com.readcraft.app.domain.RecitationLibrary
import com.readcraft.app.model.LibraryItem
import com.readcraft.app.model.RecitationItem
import com.readcraft.app.model.RecitationPack
import com.readcraft.app.ui.components.ArcoCard
import com.readcraft.app.ui.components.ArcoTag
import com.readcraft.app.ui.theme.ArcoColors
import com.readcraft.app.ui.theme.ReadingFontFamily
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** 库中的一条素材及其预先算好的搜索键 */
private class LibraryEntry(val item: RecitationItem, val key: String)

/**
 * 背诵库浏览界面：内置古诗文 / 英语名篇按学段浏览、搜索、预览后一键导入；
 * 「我的文库」里是用户自己保存的教材内容，同样可以导入或删除。
 */
@Composable
fun RecitationLibraryDialog(
    repo: LocalStoreRepository,
    libraryItems: List<LibraryItem>,
    appendMode: Boolean,
    sentencesPerPage: Int,
    onDismiss: () -> Unit,
    onImport: (RecitationItem, Boolean) -> Unit
) {
    var pack by remember { mutableStateOf<RecitationPack?>(null) }
    var loadError by remember { mutableStateOf("") }
    LaunchedEffect(Unit) {
        runCatching { RecitationPackLoader.load(repo) }
            .onSuccess { pack = it }
            .onFailure { loadError = it.message ?: "未知错误" }
    }
    val personal = remember(libraryItems) { libraryItems.map { RecitationLibrary.toRecitationItem(it) } }
    // 搜索键（1297 条的归一化文本）在后台线程算好，避免打开背诵库时卡顿
    var entries by remember { mutableStateOf<List<LibraryEntry>>(emptyList()) }
    LaunchedEffect(pack, personal) {
        entries = withContext(Dispatchers.Default) {
            (pack?.items.orEmpty() + personal).map { LibraryEntry(it, RecitationLibrary.searchKey(it)) }
        }
    }
    val stages = remember { RecitationLibrary.BUILT_IN_STAGES + RecitationLibrary.STAGE_PERSONAL }

    var stage by remember { mutableStateOf(RecitationLibrary.BUILT_IN_STAGES.first()) }
    var sub by remember { mutableStateOf("") }
    var query by remember { mutableStateOf("") }
    var preview by remember { mutableStateOf<RecitationItem?>(null) }
    var deleteTarget by remember { mutableStateOf<RecitationItem?>(null) }

    val stageCounts = remember(entries) { entries.groupingBy { it.item.stage }.eachCount() }
    val subOptions = remember(entries, stage) {
        RecitationLibrary.subFilters(entries.filter { it.item.stage == stage }.map { it.item }, stage)
    }
    val searching = query.isNotBlank()
    val filtered = remember(entries, stage, sub, searching, query) {
        if (searching) {
            val key = RecitationLibrary.normalizeQuery(query)
            entries.filter { RecitationLibrary.matches(it.key, key) }.map { it.item }
        } else {
            RecitationLibrary.filter(entries.map { it.item }, stage, sub)
        }
    }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxSize().padding(8.dp),
            shape = RoundedCornerShape(12.dp),
            color = ArcoColors.PageBg
        ) {
            when {
                pack == null && loadError.isNotEmpty() -> MessagePane(
                    title = "背诵库加载失败",
                    message = "$loadError\n请重新打开 App 后再试。",
                    onBack = onDismiss
                )
                pack == null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        CircularProgressIndicator(modifier = Modifier.size(28.dp), strokeWidth = 3.dp, color = ArcoColors.Primary)
                        Spacer(Modifier.height(10.dp))
                        Text("正在加载背诵库…", fontSize = 13.sp, color = ArcoColors.TextSecondary)
                    }
                }
                else -> {
                    val current = preview
                    if (current != null) {
                        LibraryPreviewPane(
                            item = current,
                            pack = pack!!,
                            appendMode = appendMode,
                            sentencesPerPage = sentencesPerPage,
                            onBack = { preview = null },
                            // 自建文库条目允许删除；内置篇目不可删
                            onDelete = if (current.stage == RecitationLibrary.STAGE_PERSONAL) ({ deleteTarget = current }) else null,
                            onImport = { keyLinesOnly -> onImport(current, keyLinesOnly) }
                        )
                    } else {
                        LibraryListPane(
                            stages = stages,
                            stage = stage,
                            stageCounts = stageCounts,
                            subOptions = subOptions,
                            sub = sub,
                            query = query,
                            searching = searching,
                            filtered = filtered,
                            builtInCount = pack?.items?.size ?: 0,
                            personalCount = personal.size,
                            onDismiss = onDismiss,
                            onStage = { stage = it; sub = "" },
                            onSub = { sub = it },
                            onQuery = { query = it },
                            onOpen = { preview = it }
                        )
                    }
                }
            }
        }
    }

    deleteTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text("从我的文库删除", fontWeight = FontWeight.Bold) },
            text = { Text("确定删除「${target.title}」吗？已经导入的文章不受影响，但之后不能再从文库导入它。") },
            confirmButton = {
                TextButton(onClick = {
                    repo.deleteLibraryItem(target.id.removePrefix("lib:"))
                    deleteTarget = null
                    preview = null
                }) { Text("删除", color = ArcoColors.Danger, fontWeight = FontWeight.SemiBold) }
            },
            dismissButton = { TextButton(onClick = { deleteTarget = null }) { Text("取消") } }
        )
    }
}

@Composable
private fun LibraryHeader(
    title: String,
    subtitle: String,
    onBack: () -> Unit,
    onTrailing: (() -> Unit)? = null,
    trailingLabel: String = ""
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(ArcoColors.CardBg)
            .statusBarsPadding()
            .padding(start = 4.dp, end = 8.dp, top = 4.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        IconButton(onClick = onBack) {
            Icon(Icons.Rounded.ArrowBack, contentDescription = "返回", tint = ArcoColors.TextPrimary)
        }
        Column(modifier = Modifier.weight(1f).padding(end = 6.dp)) {
            Text(title, fontSize = 17.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(subtitle, fontSize = 13.sp, color = ArcoColors.TextMuted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (onTrailing != null) {
            IconButton(onClick = onTrailing) {
                Icon(Icons.Rounded.DeleteOutline, contentDescription = trailingLabel, tint = ArcoColors.Danger, modifier = Modifier.size(20.dp))
            }
        }
    }
    Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.Border))
}

@Composable
private fun MessagePane(title: String, message: String, onBack: () -> Unit) {
    Column(modifier = Modifier.fillMaxSize()) {
        LibraryHeader(title = title, subtitle = "", onBack = onBack)
        Box(Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
            Text(message, fontSize = 13.sp, color = ArcoColors.TextSecondary, lineHeight = 20.sp)
        }
    }
}

@Composable
private fun LibraryListPane(
    stages: List<String>,
    stage: String,
    stageCounts: Map<String, Int>,
    subOptions: List<String>,
    sub: String,
    query: String,
    searching: Boolean,
    filtered: List<RecitationItem>,
    builtInCount: Int,
    personalCount: Int,
    onDismiss: () -> Unit,
    onStage: (String) -> Unit,
    onSub: (String) -> Unit,
    onQuery: (String) -> Unit,
    onOpen: (RecitationItem) -> Unit
) {
    Column(modifier = Modifier.fillMaxSize()) {
        LibraryHeader(
            title = "背诵库",
            subtitle = "内置 $builtInCount 篇 · 我的文库 $personalCount 篇 · 导入后可编辑",
            onBack = onDismiss
        )

        OutlinedTextField(
            value = query,
            onValueChange = onQuery,
            modifier = Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 10.dp),
            singleLine = true,
            shape = RoundedCornerShape(12.dp),
            placeholder = { Text("搜索标题 / 作者 / 开头", fontSize = 13.sp) },
            leadingIcon = { Icon(Icons.Rounded.Search, contentDescription = null, tint = ArcoColors.TextMuted, modifier = Modifier.size(18.dp)) },
            trailingIcon = {
                if (query.isNotEmpty()) {
                    IconButton(onClick = { onQuery("") }, modifier = Modifier.size(32.dp)) {
                        Icon(Icons.Rounded.Close, contentDescription = "清空", tint = ArcoColors.TextMuted, modifier = Modifier.size(18.dp))
                    }
                }
            }
        )

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 12.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            stages.forEach { s ->
                LibraryChip(
                    text = "${RecitationLibrary.stageLabel(s)} ${stageCounts[s] ?: 0}",
                    selected = !searching && stage == s,
                    onClick = { onStage(s) }
                )
            }
        }

        if (!searching && subOptions.size > 1) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState())
                    .padding(start = 12.dp, end = 12.dp, bottom = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                LibraryChip(text = "全部", selected = sub.isBlank(), small = true, onClick = { onSub("") })
                subOptions.forEach { opt ->
                    LibraryChip(text = opt, selected = sub == opt, small = true, onClick = { onSub(opt) })
                }
            }
        }

        Text(
            if (searching) "在全部学段中找到 ${filtered.size} 篇" else "共 ${filtered.size} 篇",
            fontSize = 13.sp,
            color = ArcoColors.TextMuted,
            modifier = Modifier.padding(horizontal = 14.dp, vertical = 4.dp)
        )

        if (filtered.isEmpty()) {
            Box(Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        if (stage == RecitationLibrary.STAGE_PERSONAL && !searching) "我的文库还是空的" else "没有找到匹配的篇目",
                        fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary
                    )
                    Spacer(Modifier.height(6.dp))
                    Text(
                        if (stage == RecitationLibrary.STAGE_PERSONAL && !searching) {
                            "拍照识别或音频转写后，保存时勾选「同时存入我的文库」，教材内容就会留在这里，可以反复导入。内容只保存在本机。"
                        } else {
                            "换个关键词试试，可以按标题、作者或开头搜索"
                        },
                        fontSize = 14.sp, color = ArcoColors.TextMuted, lineHeight = 18.sp
                    )
                }
            }
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize().navigationBarsPadding(),
                contentPadding = PaddingValues(start = 12.dp, end = 12.dp, top = 2.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                items(filtered, key = { it.id }) { item ->
                    LibraryRow(item = item, showStage = searching, onClick = { onOpen(item) })
                }
            }
        }
    }
}

@Composable
private fun LibraryChip(text: String, selected: Boolean, small: Boolean = false, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(if (selected) ArcoColors.Primary else ArcoColors.PrimaryLight)
            .border(1.dp, if (selected) ArcoColors.Primary else ArcoColors.PrimaryBorder, RoundedCornerShape(6.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = if (small) 10.dp else 11.dp, vertical = if (small) 5.dp else 6.dp)
    ) {
        Text(
            text,
            fontSize = if (small) 11.sp else 12.sp,
            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
            color = if (selected) Color.White else ArcoColors.Primary,
            maxLines = 1,
            softWrap = false
        )
    }
}

@Composable
private fun LibraryRow(item: RecitationItem, showStage: Boolean, onClick: () -> Unit) {
    ArcoCard(onClick = onClick) {
        Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(modifier = Modifier.weight(1f).padding(end = 6.dp)) {
                Text(
                    RecitationLibrary.displayTitle(item),
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = ArcoColors.TextPrimary,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis
                )
                Spacer(Modifier.height(3.dp))
                Text(
                    RecitationLibrary.subtitleOf(item),
                    fontSize = 13.sp,
                    color = ArcoColors.TextMuted,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = ArcoColors.BorderStrong, modifier = Modifier.size(18.dp))
        }
        Spacer(Modifier.height(6.dp))
        Row(
            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            if (showStage) ArcoTag(RecitationLibrary.stageLabel(item.stage), ArcoColors.PrimaryLight, ArcoColors.Primary)
            if (item.category.isNotBlank() && item.category != item.volume) ArcoTag(item.category)
            if (item.stage == "英语") ArcoTag(item.volume.ifBlank { "名篇" }, ArcoColors.PrimaryLight, ArcoColors.Primary)
            if (item.recite == "section") ArcoTag("课标只要求名句", ArcoColors.WarningLight, ArcoColors.Warning)
        }
    }
}

@Composable
private fun LibraryPreviewPane(
    item: RecitationItem,
    pack: RecitationPack,
    appendMode: Boolean,
    sentencesPerPage: Int,
    onBack: () -> Unit,
    onDelete: (() -> Unit)?,
    onImport: (Boolean) -> Unit
) {
    val isPersonal = item.stage == RecitationLibrary.STAGE_PERSONAL
    val verb = if (appendMode) "追加" else "导入"
    val maxLines = sentencesPerPage.coerceIn(2, 8)
    val fullSegments = remember(item, maxLines) { RecitationLibrary.toSegments(item.text, maxLines) }
    val blockCount = remember(fullSegments, sentencesPerPage) {
        PaginationEngine.buildArticlePages(PaginationEngine.mergeSegments(fullSegments), fullSegments, sentencesPerPage).size
    }
    val attribution = item.source.ifBlank { if (item.lang == "EN") pack.attribution.en else pack.attribution.zh }

    Column(modifier = Modifier.fillMaxSize()) {
        LibraryHeader(
            title = "预览",
            subtitle = "${RecitationLibrary.stageLabel(item.stage)} · ${RecitationLibrary.countChars(item.text)} 字 · 约 $blockCount 段",
            onBack = onBack,
            onTrailing = onDelete,
            trailingLabel = "从文库删除"
        )

        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            Text(
                RecitationLibrary.displayTitle(item),
                fontSize = 18.sp,
                fontWeight = FontWeight.Bold,
                color = ArcoColors.TextPrimary,
                lineHeight = 26.sp
            )
            Text(RecitationLibrary.subtitleOf(item), fontSize = 14.sp, color = ArcoColors.TextMuted)
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                if (item.category.isNotBlank()) ArcoTag(item.category)
                if (item.recite == "section") ArcoTag("课标只要求背名句", ArcoColors.WarningLight, ArcoColors.Warning)
                ArcoTag(if (item.lang == "EN") "英语" else "中文", ArcoColors.PrimaryLight, ArcoColors.Primary)
            }

            if (item.keyLines.isNotEmpty()) {
                ArcoCard(borderColor = ArcoColors.PrimaryBorder, containerColor = ArcoColors.PrimaryLight) {
                    Text("课标要求背诵的名句（${item.keyLines.size} 句）", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Primary)
                    Spacer(Modifier.height(6.dp))
                    item.keyLines.forEachIndexed { idx, line ->
                        Text("${idx + 1}. $line", fontSize = 13.sp, lineHeight = 20.sp, color = ArcoColors.TextPrimary)
                    }
                }
            }

            ArcoCard {
                Text("正文", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextMuted)
                Spacer(Modifier.height(6.dp))
                Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.PageBg))
                Spacer(Modifier.height(8.dp))
                Text(
                    item.text,
                    fontFamily = ReadingFontFamily,
                    fontSize = 19.sp,
                    lineHeight = 34.sp,
                    color = ArcoColors.TextPrimary,
                    textAlign = if (HomeAgenda.isVerse(item.text)) TextAlign.Center else TextAlign.Unspecified
                )
            }

            Text(
                if (isPersonal) "这是我自己保存的文库内容，只保存在本机。" else "来源：$attribution",
                fontSize = 13.sp,
                color = ArcoColors.TextMuted,
                lineHeight = 16.sp
            )
        }

        Surface(color = ArcoColors.CardBg, shadowElevation = 6.dp) {
            Column(
                modifier = Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 10.dp)
            ) {
                if (item.keyLines.isNotEmpty()) {
                    Button(
                        onClick = { onImport(true) },
                        modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                        shape = RoundedCornerShape(14.dp),
                        contentPadding = PaddingValues(vertical = 12.dp)
                    ) {
                        Text("$verb${item.keyLines.size} 句名句${if (appendMode) "到当前文章" else "并开始朗读"}", fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    }
                    Spacer(Modifier.height(8.dp))
                    OutlinedButton(
                        onClick = { onImport(false) },
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(14.dp),
                        contentPadding = PaddingValues(vertical = 12.dp)
                    ) {
                        Text("${verb}全文（${RecitationLibrary.countChars(item.text)} 字）", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    }
                } else {
                    Button(
                        onClick = { onImport(false) },
                        modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                        shape = RoundedCornerShape(14.dp),
                        contentPadding = PaddingValues(vertical = 12.dp)
                    ) {
                        Text(
                            if (appendMode) "${verb}到当前文章" else "导入并开始背诵",
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold
                        )
                    }
                }
            }
        }
    }
}
