package com.readcraft.app.ui.screens

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.OpenableColumns
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Archive
import androidx.compose.material.icons.rounded.ArrowBack
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Audiotrack
import androidx.compose.material.icons.rounded.CameraAlt
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Crop
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Description
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.MenuBook
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Repeat
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.Unarchive
import androidx.compose.material.icons.rounded.Visibility
import androidx.compose.material.icons.rounded.VolumeUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.readcraft.app.audio.AudioFileDecoder
import com.readcraft.app.audio.TtsPronunciationPlayer
import com.readcraft.app.audio.WavAudioPlayer
import com.readcraft.app.audio.WavAudioRecorder
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.domain.PaginationEngine
import com.readcraft.app.domain.ReadingDiffEngine
import com.readcraft.app.domain.ReadingLoad
import com.readcraft.app.domain.RecitationLibrary
import com.readcraft.app.media.ImageFileHelper
import com.readcraft.app.model.AppSettings
import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.DiffOpType
import com.readcraft.app.model.LocalDatabaseSnapshot
import com.readcraft.app.model.ReadingDiffResult
import com.readcraft.app.model.ReadingSession
import com.readcraft.app.model.RecitationItem
import com.readcraft.app.network.AiClient
import com.readcraft.app.ui.components.ArcoCard
import com.readcraft.app.ui.components.ArcoSegmentedBar
import com.readcraft.app.ui.components.ArcoTag
import com.readcraft.app.ui.components.ImageCropperDialog
import com.readcraft.app.ui.components.LoadMoreFooter
import com.readcraft.app.ui.components.PageSwitcherBar
import com.readcraft.app.ui.theme.ArcoColors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

@Composable
fun ReadingHomeScreen(
    snapshot: LocalDatabaseSnapshot,
    repo: LocalStoreRepository,
    onOpenCapture: () -> Unit,
    onOpenArticle: (String, Int, Int) -> Unit
) {
    val context = LocalContext.current
    var activeFilter by remember { mutableStateOf("all") }
    var currentPage by remember { mutableIntStateOf(1) }
    var deleteTarget by remember { mutableStateOf<ArticleItem?>(null) }
    val nowMs = remember(snapshot) { System.currentTimeMillis() }

    val activeArticles = remember(snapshot.articles) { snapshot.articles.filter { !it.archived } }
    val archivedArticles = remember(snapshot.articles) { snapshot.articles.filter { it.archived } }
    val pendingSentencesTotal = activeArticles.sumOf { a -> a.pendingErrors.count { !it.resolved } }
    val pendingArticlesCount = activeArticles.count { it.status != "PASSED" }
    val dueCount = activeArticles.count { PaginationEngine.isDueForReview(it.lastPassedAt, it.reviewStage, nowMs) }
    val allSessions = activeArticles.flatMap { it.sessions }
    val avgAcc = if (allSessions.isEmpty()) 0 else allSessions.map { it.accuracy }.average().toInt()

    val filtered = remember(activeArticles, archivedArticles, activeFilter, nowMs) {
        when (activeFilter) {
            "archived" -> archivedArticles
            "pending" -> activeArticles.filter { it.status != "PASSED" }
            "passed" -> activeArticles.filter { it.status == "PASSED" }
            "due" -> activeArticles.filter { PaginationEngine.isDueForReview(it.lastPassedAt, it.reviewStage, nowMs) }
            else -> activeArticles
        }
    }
    val paged = PaginationEngine.paginateList(filtered, currentPage, snapshot.settings.listPageSize, cumulative = true)

    Column(modifier = Modifier.fillMaxSize().background(ArcoColors.PageBg)) {
        // Top Header
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(Color.White)
                .statusBarsPadding()
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Column(modifier = Modifier.weight(1f).padding(end = 10.dp)) {
                Text("阅读训练", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary)
                Text("拍照裁剪记文 · 录音查错 · 分段复读验证", fontSize = 11.sp, color = ArcoColors.TextMuted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Button(
                onClick = onOpenCapture,
                colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                shape = RoundedCornerShape(6.dp),
                contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp)
            ) {
                Icon(Icons.Rounded.Add, contentDescription = null, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(4.dp))
                Text("录文", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
            }
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.Border))

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 14.dp, end = 14.dp, top = 14.dp, bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            // Arco Brand Hero Card
            item {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(ArcoColors.Primary)
                        .padding(14.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text("专注阅读训练台", fontSize = 15.sp, fontWeight = FontWeight.Bold, color = Color.White)
                            Text("DeepSeek ASR + OCR · 数据 100% 存本机", fontSize = 11.sp, color = Color(0xFFD6E4FF))
                        }
                        Row(
                            modifier = Modifier
                                .clip(RoundedCornerShape(4.dp))
                                .background(Color(0x33FFFFFF))
                                .padding(horizontal = 8.dp, vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(Icons.Rounded.Schedule, contentDescription = null, tint = Color.White, modifier = Modifier.size(13.dp))
                            Spacer(Modifier.width(4.dp))
                            Text("今日复习 $dueCount", fontSize = 11.sp, color = Color.White)
                        }
                    }
                    Spacer(Modifier.height(12.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        HeroStatBox(activeArticles.size.toString(), "在练文章", Modifier.weight(1f))
                        HeroStatBox(pendingSentencesTotal.toString(), "待验错句", Modifier.weight(1f))
                        HeroStatBox("$avgAcc%", "平均准确度", Modifier.weight(1f))
                    }
                }
            }

            // Filter Chips
            item {
                Row(
                    modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    listOf(
                        "all" to "全部 (${activeArticles.size})",
                        "pending" to "待验证 ($pendingArticlesCount)",
                        "due" to "今日复习 ($dueCount)",
                        "passed" to "已通关 (${activeArticles.size - pendingArticlesCount})",
                        "archived" to "已归档 (${archivedArticles.size})"
                    ).forEach { (key, label) ->
                        val sel = activeFilter == key
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .background(if (sel) ArcoColors.PrimaryLight else Color.White)
                                .border(1.dp, if (sel) ArcoColors.PrimaryBorder else ArcoColors.Border, RoundedCornerShape(6.dp))
                                .clickable { activeFilter = key; currentPage = 1 }
                                .padding(horizontal = 11.dp, vertical = 6.dp)
                        ) {
                            Text(
                                label,
                                fontSize = 12.sp,
                                fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal,
                                color = if (sel) ArcoColors.Primary else ArcoColors.TextSecondary
                            )
                        }
                    }
                }
            }

            if (paged.list.isEmpty()) {
                item {
                    ArcoCard {
                        Column(
                            modifier = Modifier.fillMaxWidth().padding(vertical = 18.dp),
                            horizontalAlignment = Alignment.CenterHorizontally
                        ) {
                            Text("该分类暂无文章", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                            Spacer(Modifier.height(4.dp))
                            Text("拍照框选书页、导入 PDF/Word，或从背诵库选一篇开始训练", fontSize = 12.sp, color = ArcoColors.TextMuted)
                            Spacer(Modifier.height(12.dp))
                            Button(
                                onClick = onOpenCapture,
                                colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                                shape = RoundedCornerShape(6.dp)
                            ) {
                                Text("立即录文", fontSize = 12.sp)
                            }
                        }
                    }
                }
            }

            items(paged.list, key = { it.id }) { art ->
                val pendingCnt = art.pendingErrors.count { !it.resolved }
                val latest = art.sessions.lastOrNull()
                val segCount = PaginationEngine.buildArticlePages(art.content, art.pages, snapshot.settings.sentencesPerPage).size
                ArcoCard(onClick = { onOpenArticle(art.id, 0, 1) }) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.Top
                    ) {
                        Text(
                            art.title,
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = ArcoColors.TextPrimary,
                            modifier = Modifier.weight(1f).padding(end = 8.dp),
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                        when {
                            art.status == "PASSED" -> ArcoTag("已通关", ArcoColors.SuccessLight, ArcoColors.Success)
                            pendingCnt > 0 -> ArcoTag("待验 $pendingCnt 句", ArcoColors.WarningLight, ArcoColors.Warning)
                            else -> ArcoTag("新录入", ArcoColors.PrimaryLight, ArcoColors.Primary)
                        }
                    }
                    Spacer(Modifier.height(6.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        ArcoTag(when (art.lang) { "ZH" -> "中文"; "EN" -> "英文"; else -> "中英混合" })
                        ArcoTag(art.tag)
                        if (segCount > 1) ArcoTag("共 $segCount 段", ArcoColors.PrimaryLight, ArcoColors.Primary)
                        if (PaginationEngine.isDueForReview(art.lastPassedAt, art.reviewStage, nowMs)) {
                            ArcoTag(PaginationEngine.reviewLabel(art.lastPassedAt, art.reviewStage, nowMs), ArcoColors.PrimaryLight, ArcoColors.Primary)
                        }
                    }
                    Spacer(Modifier.height(6.dp))
                    Text(
                        art.content,
                        fontSize = 12.sp,
                        color = ArcoColors.TextSecondary,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        lineHeight = 18.sp
                    )
                    Spacer(Modifier.height(8.dp))
                    Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.PageBg))
                    Spacer(Modifier.height(8.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            if (latest != null) "最近 ${latest.accuracy}% · ${art.sessions.size}次" else "尚未开始朗读",
                            fontSize = 11.sp,
                            color = ArcoColors.TextMuted,
                            modifier = Modifier.weight(1f).padding(end = 6.dp),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(4.dp))
                                    .background(ArcoColors.FillSubtle)
                                    .clickable {
                                        val nextArchived = !art.archived
                                        repo.setArticleArchived(art.id, nextArchived)
                                        Toast.makeText(
                                            context,
                                            if (nextArchived) "已归档《${art.title}》" else "已取消归档",
                                            Toast.LENGTH_SHORT
                                        ).show()
                                    }
                                    .padding(horizontal = 7.dp, vertical = 3.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Icon(
                                    if (art.archived) Icons.Rounded.Unarchive else Icons.Rounded.Archive,
                                    contentDescription = if (art.archived) "取消归档" else "归档",
                                    tint = ArcoColors.TextSecondary,
                                    modifier = Modifier.size(13.dp)
                                )
                                Spacer(Modifier.width(2.dp))
                                Text(
                                    if (art.archived) "恢复" else "归档",
                                    fontSize = 11.sp,
                                    color = ArcoColors.TextSecondary
                                )
                            }
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(4.dp))
                                    .background(ArcoColors.DangerLight)
                                    .clickable { deleteTarget = art }
                                    .padding(horizontal = 7.dp, vertical = 3.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Icon(
                                    Icons.Rounded.DeleteOutline,
                                    contentDescription = "删除",
                                    tint = ArcoColors.Danger,
                                    modifier = Modifier.size(13.dp)
                                )
                                Spacer(Modifier.width(2.dp))
                                Text("删除", fontSize = 11.sp, color = ArcoColors.Danger)
                            }
                            Text(
                                if (pendingCnt > 0) "复读 →" else "训练 →",
                                fontSize = 12.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = ArcoColors.Primary
                            )
                        }
                    }
                }
            }

            if (paged.total > 0) {
                item {
                    LoadMoreFooter(
                        shownCount = paged.list.size,
                        total = paged.total,
                        hasMore = paged.hasMore,
                        onLoadMore = { currentPage++ }
                    )
                }
            }
        }
    }

    deleteTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text("删除文章", fontWeight = FontWeight.Bold) },
            text = { Text("确定删除《${target.title}》吗？相关朗读录音与错句记录将一并移除，不可恢复。") },
            confirmButton = {
                TextButton(
                    onClick = {
                        repo.deleteArticle(target.id)
                        deleteTarget = null
                        Toast.makeText(context, "已删除文章", Toast.LENGTH_SHORT).show()
                    }
                ) { Text("确认删除", color = ArcoColors.Danger, fontWeight = FontWeight.SemiBold) }
            },
            dismissButton = {
                TextButton(onClick = { deleteTarget = null }) { Text("取消") }
            }
        )
    }
}

@Composable
private fun HeroStatBox(value: String, label: String, modifier: Modifier) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(8.dp))
            .background(Color(0x26FFFFFF))
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text(value, fontSize = 18.sp, fontWeight = FontWeight.Bold, color = Color.White)
        Text(label, fontSize = 10.sp, color = Color(0xFFE8F3FF))
    }
}

@Composable
fun ArticleCaptureScreen(
    repo: LocalStoreRepository,
    aiClient: AiClient,
    settings: AppSettings,
    appendToArticle: ArticleItem?,
    onBack: () -> Unit,
    onSaved: (String, Int) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var engineMode by remember { mutableStateOf("ds_ocr_text") }
    var title by remember { mutableStateOf(appendToArticle?.title.orEmpty()) }
    var lang by remember { mutableStateOf(appendToArticle?.lang ?: "ZH") }
    var tag by remember { mutableStateOf(appendToArticle?.tag ?: "日常精读") }
    var segments by remember { mutableStateOf<List<String>>(emptyList()) }
    var editingPage by remember { mutableIntStateOf(1) }
    var content by remember { mutableStateOf("") }
    var isLoading by remember { mutableStateOf(false) }
    // 背诵库 / 音频转写 / 我的文库
    var showLibrary by remember { mutableStateOf(false) }
    var saveToLibrary by remember { mutableStateOf(false) }
    var audioBusy by remember { mutableStateOf(false) }
    var audioStatus by remember { mutableStateOf("") }
    // 本次正文来源（音频转写时记录，保存文章时写进 sourceType）
    var lastSourceType by remember { mutableStateOf("") }
    val repoState = repo.state.collectAsState()
    val libraryItems = repoState.value.libraryItems

    var pendingCameraFile by remember { mutableStateOf<File?>(null) }
    var lastRawPhotoFile by remember { mutableStateOf<File?>(null) }
    var cropSourceFile by remember { mutableStateOf<File?>(null) }

    fun syncMerged(newSegs: List<String>) {
        segments = newSegs
        val merged = PaginationEngine.mergeSegments(newSegs)
        content = merged
        if (merged.isNotEmpty()) lang = ReadingDiffEngine.detectLanguage(merged)
    }

    fun recognizeFile(file: File, isDoc: Boolean = false) {
        isLoading = true
        lastSourceType = ""
        scope.launch {
            runCatching {
                if (!isDoc && engineMode == "vision") {
                    val vp = aiClient.resolveProfile(settings, settings.routeVision)
                    val res = aiClient.extractArticleVision(vp, file)
                    if (appendToArticle == null && title.isBlank()) title = res.title
                    val base = if (segments.isEmpty() && content.isNotBlank()) listOf(content.trim()) else segments
                    val updated = base + res.content
                    editingPage = updated.size
                    syncMerged(updated)
                    "视觉识别已追加第 ${updated.size} 段"
                } else {
                    val purpose = if (engineMode == "ds_ocr_layout") "rich_layout_recognition" else "text_recognition"
                    val res = aiClient.recognizeFileOcr(settings.deepseek, file, purpose)
                    val base = if (segments.isEmpty() && content.isNotBlank()) listOf(content.trim()) else segments
                    val updated = base + res.pages
                    editingPage = updated.size.coerceAtLeast(1)
                    syncMerged(updated)
                    if (appendToArticle == null && title.isBlank() && res.fullText.isNotBlank()) {
                        title = res.fullText.lineSequence().firstOrNull()?.trim()?.take(22).orEmpty()
                    }
                    "OCR 识别完成（当前共 ${updated.size} 段）"
                }
            }.onSuccess { msg ->
                isLoading = false
                Toast.makeText(context, msg, Toast.LENGTH_SHORT).show()
            }.onFailure { err ->
                isLoading = false
                Toast.makeText(context, "识别失败：${err.message}", Toast.LENGTH_LONG).show()
            }
        }
    }

    val takePictureLauncher = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { ok ->
        val file = pendingCameraFile
        if (ok && file != null && file.exists()) {
            lastRawPhotoFile = file
            cropSourceFile = file
        }
    }

    fun ocrSourceType(): String = when (engineMode) {
        "ds_ocr_layout" -> "DeepSeek OCR · rich_layout"
        "vision" -> "视觉直读"
        else -> "DeepSeek OCR · text_recognition"
    }

    /** 续录模式：把新段落追加到原文章末尾，原有朗读历史与错句记录完整保留 */
    fun appendSegments(cleanSegs: List<String>) {
        val target = appendToArticle ?: return
        if (cleanSegs.isEmpty()) return
        val now = System.currentTimeMillis()
        // 追加时保留原有分段原文（长页再切分只用于朗读，不改写已保存的段落）
        val baseSegs = target.pages.map { it.trim() }.filter { it.isNotEmpty() }.ifEmpty { listOf(target.content) }
        val combined = baseSegs + cleanSegs
        val baseBlocks = PaginationEngine.buildArticlePages(target.content, target.pages, settings.sentencesPerPage)
        val firstNewPage = baseBlocks.size + 1
        val mergedContent = PaginationEngine.mergeSegments(combined)
        val updated = target.copy(
            pages = combined,
            content = mergedContent,
            lang = ReadingDiffEngine.detectLanguage(mergedContent),
            status = "PRACTICING",
            // 文章有新增内容，复习周期从下一次通关重新开始
            lastPassedAt = 0L,
            reviewStage = 0,
            updatedAt = now
        )
        repo.upsertArticle(updated)
        onSaved(updated.id, firstNewPage)
    }

    fun saveArticleToLibrary(art: ArticleItem) {
        repo.upsertLibraryItem(
            RecitationLibrary.toLibraryItem(
                title = art.title,
                lang = art.lang,
                tag = art.tag,
                text = art.content,
                sourceType = art.sourceType,
                now = System.currentTimeMillis()
            )
        )
    }

    /** 新文章：写入本地文章库，按需同时存入我的文库，然后进入朗读 */
    fun createArticle(finalContent: String, cleanSegs: List<String>, sourceType: String) {
        val now = System.currentTimeMillis()
        val newArt = ArticleItem(
            id = "art_$now",
            title = title.trim().ifBlank { finalContent.take(18) },
            lang = lang,
            tag = tag.trim().ifBlank { "日常精读" },
            sourceType = sourceType,
            sourceImagePath = lastRawPhotoFile?.absolutePath.orEmpty(),
            content = finalContent,
            pages = if (cleanSegs.size > 1) cleanSegs else emptyList(),
            status = "NEW",
            createdAt = now,
            updatedAt = now
        )
        repo.upsertArticle(newArt)
        if (saveToLibrary) saveArticleToLibrary(newArt)
        onSaved(newArt.id, 1)
    }

    /** 从背诵库或我的文库导入：新文章直接进入朗读；续录模式下追加到原文章 */
    fun importFromLibrary(item: RecitationItem, keyLinesOnly: Boolean) {
        showLibrary = false
        val fromPersonal = item.stage == RecitationLibrary.STAGE_PERSONAL
        val article = RecitationLibrary.toArticle(
            item = item,
            now = System.currentTimeMillis(),
            keyLinesOnly = keyLinesOnly,
            sourceType = if (fromPersonal) RecitationLibrary.SOURCE_PERSONAL else RecitationLibrary.SOURCE_BUILT_IN,
            maxLines = settings.sentencesPerPage.coerceIn(2, 8)
        )
        val segs = article.pages.ifEmpty { PaginationEngine.splitByBlankLine(article.content) }
        if (appendToArticle != null) {
            appendSegments(segs)
        } else {
            repo.upsertArticle(article)
            onSaved(article.id, 1)
        }
    }

    /** 把用户选的音频文件解码成 16kHz WAV，交给 DeepSeek ASR 转写成可校对的正文 */
    fun importAudioFile(uri: Uri) {
        if (audioBusy) return
        if (settings.deepseek.apiKey.isBlank()) {
            Toast.makeText(context, "请先在「模型设置」中配置 DeepSeek API Key", Toast.LENGTH_LONG).show()
            return
        }
        audioBusy = true
        audioStatus = "正在解码音频…"
        scope.launch {
            val fileName = withContext(Dispatchers.IO) { queryDisplayName(context, uri) }
            val wav = File(context.cacheDir, "import_${System.currentTimeMillis()}.wav")
            val decoded = runCatching {
                withContext(Dispatchers.IO) { AudioFileDecoder.decodeToWav(context, uri, wav) }
            }.onFailure { if (it is kotlinx.coroutines.CancellationException) throw it }
                .getOrElse { err ->
                    audioBusy = false
                    audioStatus = ""
                    wav.delete()
                    Toast.makeText(context, "音频解码失败：${err.message}", Toast.LENGTH_LONG).show()
                    return@launch
                }
            if (decoded.truncated) {
                Toast.makeText(context, "音频超过 ${AudioFileDecoder.MAX_SECONDS / 60} 分钟，只转写了前面部分", Toast.LENGTH_LONG).show()
            }
            audioStatus = "正在上传并转写…"
            val transcript = try {
                runCatching {
                    aiClient.transcribeAudio(settings.deepseek, wav) { done, total ->
                        scope.launch { audioStatus = "正在转写 $done/$total 段…" }
                    }
                }.onFailure { if (it is kotlinx.coroutines.CancellationException) throw it }
                    .getOrElse { err ->
                        Toast.makeText(context, "转写失败：${err.message}", Toast.LENGTH_LONG).show()
                        return@launch
                    }
            } finally {
                wav.delete()
                audioBusy = false
                audioStatus = ""
            }
            val cleaned = RecitationLibrary.cleanTranscript(transcript)
            if (cleaned.isBlank()) {
                Toast.makeText(context, "没有识别到语音，请换一段更清晰的音频", Toast.LENGTH_LONG).show()
                return@launch
            }
            val newSegs = PaginationEngine.splitByBlankLine(cleaned)
            val base = if (segments.isEmpty() && content.isNotBlank()) listOf(content.trim()) else segments
            val updated = base + newSegs
            editingPage = updated.size
            lastSourceType = RecitationLibrary.SOURCE_AUDIO
            if (appendToArticle == null && title.isBlank()) title = fileName
            syncMerged(updated)
            Toast.makeText(context, "转写完成（${RecitationLibrary.countChars(cleaned)} 字），请逐段校对后保存", Toast.LENGTH_LONG).show()
        }
    }

    val cameraPermLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) {
            val file = repo.newImageFile("cam")
            pendingCameraFile = file
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
            takePictureLauncher.launch(uri)
        } else {
            Toast.makeText(context, "需要相机权限才能拍照", Toast.LENGTH_SHORT).show()
        }
    }

    val galleryLauncher = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null) {
            val copied = ImageFileHelper.copyUriToFile(context, uri, repo.newImageFile("gal"))
            if (copied != null) {
                lastRawPhotoFile = copied
                cropSourceFile = copied
            }
        }
    }

    val docLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri: Uri? ->
        if (uri != null) {
            val copied = ImageFileHelper.copyUriToFile(context, uri, File(context.cacheDir, "doc_${System.currentTimeMillis()}.pdf"))
            if (copied != null) {
                recognizeFile(copied, isDoc = true)
            }
        }
    }

    val audioLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri: Uri? ->
        if (uri != null) importAudioFile(uri)
    }

    fun launchCamera() {
        val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            val file = repo.newImageFile("cam")
            pendingCameraFile = file
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
            takePictureLauncher.launch(uri)
        } else {
            cameraPermLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(ArcoColors.PageBg)
            .navigationBarsPadding()
            .imePadding()
    ) {
        // Top Bar
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(Color.White)
                .statusBarsPadding()
                .padding(horizontal = 8.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.Rounded.ArrowBack, contentDescription = "返回", tint = ArcoColors.TextPrimary)
            }
            Text(
                if (appendToArticle != null) "续录合并新段落" else "拍照 / 文档分段录文",
                fontSize = 16.sp,
                fontWeight = FontWeight.Bold,
                color = ArcoColors.TextPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f)
            )
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.Border))

        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(start = 14.dp, end = 14.dp, top = 14.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            if (appendToArticle != null) {
                ArcoCard(borderColor = ArcoColors.PrimaryBorder, containerColor = ArcoColors.PrimaryLight) {
                    Text("续录合并模式：《${appendToArticle.title}》", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = ArcoColors.Primary)
                    Text("新录入的段落将自动追加到原文章末尾，原有朗读历史与错句记录完整保留。", fontSize = 11.sp, color = ArcoColors.TextSecondary)
                }
            }

            ArcoCard {
                Text("背诵库 / 音频导入", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CaptureActionTile(
                        icon = Icons.Rounded.MenuBook,
                        label = if (appendToArticle != null) "背诵库追加" else "背诵库导入",
                        modifier = Modifier.weight(1f),
                        onClick = { showLibrary = true }
                    )
                    CaptureActionTile(
                        icon = Icons.Rounded.Audiotrack,
                        label = "音频转文字",
                        modifier = Modifier.weight(1f),
                        onClick = { audioLauncher.launch(AUDIO_PICK_MIME_TYPES) }
                    )
                }
                if (audioBusy) {
                    Spacer(Modifier.height(8.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp, color = ArcoColors.Primary)
                        Spacer(Modifier.width(6.dp))
                        Text(audioStatus, fontSize = 12.sp, color = ArcoColors.Primary)
                    }
                }
                Spacer(Modifier.height(8.dp))
                Text(
                    "内置小学、初中、高中课标古诗文与课外名篇、英语名篇，选一篇即可导入为可编辑文章。教材音频可转写成文字，校对后保存，并勾选下方「存入我的文库」反复使用；转写内容只保存在本机。",
                    fontSize = 11.sp,
                    color = ArcoColors.TextMuted,
                    lineHeight = 16.sp
                )
            }

            ArcoCard {
                Text("分段拍照 / 选图 / 文档录入", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CaptureActionTile(
                        icon = Icons.Rounded.CameraAlt,
                        label = if (segments.isEmpty()) "拍照裁剪" else "续拍下段",
                        modifier = Modifier.weight(1f),
                        onClick = { launchCamera() }
                    )
                    CaptureActionTile(
                        icon = Icons.Rounded.PhotoLibrary,
                        label = if (segments.isEmpty()) "相册裁剪" else "相册续传",
                        modifier = Modifier.weight(1f),
                        onClick = { galleryLauncher.launch("image/*") }
                    )
                    CaptureActionTile(
                        icon = Icons.Rounded.Description,
                        label = "PDF/文档",
                        modifier = Modifier.weight(1f),
                        onClick = { docLauncher.launch(arrayOf("application/pdf", "application/msword", "application/vnd.openxmlformats-officedocument.wordprocessingml.document", "image/*")) }
                    )
                }

                if (lastRawPhotoFile != null) {
                    Spacer(Modifier.height(10.dp))
                    Button(
                        onClick = { cropSourceFile = lastRawPhotoFile },
                        modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.PrimaryLight, contentColor = ArcoColors.Primary),
                        shape = RoundedCornerShape(8.dp)
                    ) {
                        Icon(Icons.Rounded.Crop, contentDescription = null, modifier = Modifier.size(16.dp))
                        Spacer(Modifier.width(6.dp))
                        Text("同图再框选下一段（免重复拍照，自动合并）", fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    }
                }

                Spacer(Modifier.height(10.dp))
                Text("识别引擎模式", fontSize = 12.sp, fontWeight = FontWeight.Medium, color = ArcoColors.TextSecondary)
                Spacer(Modifier.height(6.dp))
                val vp = aiClient.resolveProfile(settings, settings.routeVision)
                listOf(
                    "ds_ocr_text" to "DeepSeek 专用 OCR · 普通文字 (text_recognition)",
                    "ds_ocr_layout" to "DeepSeek 专用 OCR · 富文本版面 (rich_layout)",
                    "vision" to "多模态视觉直读（${vp.name} · ${vp.visionModel}）"
                ).forEach { (key, label) ->
                    val sel = engineMode == key
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(bottom = 6.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(if (sel) ArcoColors.PrimaryLight else ArcoColors.FillSubtle)
                            .border(1.dp, if (sel) ArcoColors.Primary else ArcoColors.Border, RoundedCornerShape(8.dp))
                            .clickable { engineMode = key }
                            .padding(10.dp)
                    ) {
                        Text(label, fontSize = 12.sp, fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal, color = ArcoColors.TextPrimary)
                    }
                }

                if (isLoading) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(top = 6.dp),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = ArcoColors.Primary)
                        Spacer(Modifier.width(8.dp))
                        Text("正在识别并解析文本…", fontSize = 12.sp, color = ArcoColors.Primary)
                    }
                }
            }

            // Multi-segment editor
            if (segments.isNotEmpty()) {
                ArcoCard {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("分段校对与调序（已录 ${segments.size} 段）", fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                        ArcoTag("总字数 ${content.length}", ArcoColors.PrimaryLight, ArcoColors.Primary)
                    }
                    if (segments.size > 1) {
                        Spacer(Modifier.height(8.dp))
                        PageSwitcherBar(
                            page = editingPage,
                            totalPages = segments.size,
                            subtitle = "切换段落逐段校对 · 保存自动合并",
                            onPageChange = { editingPage = it }
                        )
                    }
                    Spacer(Modifier.height(8.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        OutlinedButton(
                            onClick = {
                                val idx = editingPage - 1
                                if (idx > 0) {
                                    syncMerged(PaginationEngine.reorderSegments(segments, idx, -1))
                                    editingPage = idx
                                }
                            },
                            modifier = Modifier.weight(1f).height(34.dp),
                            shape = RoundedCornerShape(6.dp),
                            contentPadding = PaddingValues(horizontal = 4.dp, vertical = 0.dp)
                        ) { Text("↑ 上移", fontSize = 11.sp, maxLines = 1, softWrap = false) }

                        OutlinedButton(
                            onClick = {
                                val idx = editingPage - 1
                                if (idx < segments.lastIndex) {
                                    syncMerged(PaginationEngine.reorderSegments(segments, idx, 1))
                                    editingPage = idx + 2
                                }
                            },
                            modifier = Modifier.weight(1f).height(34.dp),
                            shape = RoundedCornerShape(6.dp),
                            contentPadding = PaddingValues(horizontal = 4.dp, vertical = 0.dp)
                        ) { Text("↓ 下移", fontSize = 11.sp, maxLines = 1, softWrap = false) }

                        OutlinedButton(
                            onClick = {
                                val updated = segments + ""
                                segments = updated
                                editingPage = updated.size
                            },
                            modifier = Modifier.weight(1f).height(34.dp),
                            shape = RoundedCornerShape(6.dp),
                            contentPadding = PaddingValues(horizontal = 4.dp, vertical = 0.dp)
                        ) { Text("+ 加段", fontSize = 11.sp, maxLines = 1, softWrap = false) }

                        OutlinedButton(
                            onClick = {
                                val idx = editingPage - 1
                                val updated = segments.filterIndexed { i, _ -> i != idx }
                                editingPage = editingPage.coerceAtMost(updated.size.coerceAtLeast(1))
                                syncMerged(updated)
                            },
                            modifier = Modifier.weight(1f).height(34.dp),
                            shape = RoundedCornerShape(6.dp),
                            colors = ButtonDefaults.outlinedButtonColors(contentColor = ArcoColors.Danger),
                            contentPadding = PaddingValues(horizontal = 4.dp, vertical = 0.dp)
                        ) { Text("删除", fontSize = 11.sp, maxLines = 1, softWrap = false) }
                    }

                    Spacer(Modifier.height(8.dp))
                    val curIdx = (editingPage - 1).coerceIn(0, segments.lastIndex)
                    OutlinedTextField(
                        value = segments[curIdx],
                        onValueChange = { newText ->
                            val mutable = segments.toMutableList()
                            mutable[curIdx] = newText
                            syncMerged(mutable)
                        },
                        modifier = Modifier.fillMaxWidth().height(110.dp),
                        label = { Text("第 $editingPage 段文本", fontSize = 12.sp) }
                    )
                }
            }

            // Metadata & merged content
            ArcoCard {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(if (appendToArticle != null) "待追加合并正文" else "文章档案与合并全文", fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    if (content.isNotBlank()) {
                        Text(
                            "按空行拆段",
                            fontSize = 12.sp,
                            color = ArcoColors.Primary,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier.clickable {
                                val split = PaginationEngine.splitByBlankLine(content)
                                if (split.isNotEmpty()) {
                                    editingPage = 1
                                    syncMerged(split)
                                    Toast.makeText(context, "已拆分为 ${split.size} 段", Toast.LENGTH_SHORT).show()
                                }
                            }
                        )
                    }
                }

                if (appendToArticle == null) {
                    Spacer(Modifier.height(8.dp))
                    OutlinedTextField(
                        value = title,
                        onValueChange = { title = it },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        label = { Text("文章标题") }
                    )
                    Spacer(Modifier.height(8.dp))
                    Text("文章语种", fontSize = 11.sp, color = ArcoColors.TextSecondary)
                    Spacer(Modifier.height(4.dp))
                    ArcoSegmentedBar(
                        options = listOf("中文", "英文", "中英双语"),
                        selectedIndex = when (lang) { "EN" -> 1; "MIXED" -> 2; else -> 0 },
                        onSelect = { idx -> lang = when (idx) { 1 -> "EN"; 2 -> "MIXED"; else -> "ZH" } },
                        modifier = Modifier.fillMaxWidth()
                    )
                    Spacer(Modifier.height(8.dp))
                    OutlinedTextField(
                        value = tag,
                        onValueChange = { tag = it },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        label = { Text("分类标签（如古诗文、英语精读）") }
                    )
                    Spacer(Modifier.height(4.dp))
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(6.dp))
                            .clickable { saveToLibrary = !saveToLibrary }
                            .padding(end = 4.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Checkbox(checked = saveToLibrary, onCheckedChange = { saveToLibrary = it })
                        Column {
                            Text("同时存入「我的文库」", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                            Text("之后可在录文页的「我的文库」里反复导入，只保存在本机", fontSize = 11.sp, color = ArcoColors.TextMuted)
                        }
                    }
                }

                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = content,
                    onValueChange = { content = it },
                    modifier = Modifier.fillMaxWidth().height(150.dp),
                    label = { Text("合并全文（也可直接粘贴长文）") }
                )

                Spacer(Modifier.height(14.dp))
                Button(
                    onClick = {
                        val cleanSegs = (if (segments.isNotEmpty()) segments else PaginationEngine.splitByBlankLine(content))
                            .map { it.trim() }.filter { it.isNotEmpty() }
                        val finalContent = if (cleanSegs.isNotEmpty()) PaginationEngine.mergeSegments(cleanSegs) else content.trim()
                        if (finalContent.isEmpty()) {
                            Toast.makeText(context, "请先识别或输入文章正文", Toast.LENGTH_SHORT).show()
                            return@Button
                        }
                        val sourceType = if (lastSourceType.isNotBlank()) lastSourceType else ocrSourceType()
                        if (appendToArticle != null) appendSegments(cleanSegs) else createArticle(finalContent, cleanSegs, sourceType)
                    },
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                    shape = RoundedCornerShape(8.dp),
                    contentPadding = PaddingValues(vertical = 12.dp)
                ) {
                    Icon(Icons.Rounded.Check, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(
                        if (appendToArticle != null) "合并追加到原文章并继续朗读" else "保存到本地文章库并开始训练",
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold
                    )
                }
            }
        }
    }

    cropSourceFile?.let { src ->
        ImageCropperDialog(
            sourceFile = src,
            outputFileProvider = { repo.newImageFile("crop") },
            onCancel = { cropSourceFile = null },
            onConfirm = { cropped ->
                cropSourceFile = null
                recognizeFile(cropped, isDoc = false)
            }
        )
    }

    if (showLibrary) {
        RecitationLibraryDialog(
            repo = repo,
            libraryItems = libraryItems,
            appendMode = appendToArticle != null,
            sentencesPerPage = settings.sentencesPerPage,
            onDismiss = { showLibrary = false },
            onImport = { item, keyLinesOnly -> importFromLibrary(item, keyLinesOnly) }
        )
    }
}

/** 音频导入可选的文件类型：通配 + 常见具体类型，兼容不支持通配符的文件选择器 */
private val AUDIO_PICK_MIME_TYPES = arrayOf(
    "audio/*", "audio/mpeg", "audio/mp4", "audio/x-m4a", "audio/aac", "audio/wav", "audio/x-wav",
    "audio/ogg", "audio/flac", "audio/amr", "audio/3gpp"
)

/** 取用户所选文件的显示名（去掉扩展名），作为音频转写文章的默认标题 */
private fun queryDisplayName(context: Context, uri: Uri): String =
    runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }
    }.getOrNull()?.substringBeforeLast('.')?.trim().orEmpty()

@Composable
private fun CaptureActionTile(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    modifier: Modifier,
    onClick: () -> Unit
) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(8.dp))
            .background(ArcoColors.FillSubtle)
            .border(1.dp, ArcoColors.Border, RoundedCornerShape(8.dp))
            .clickable(onClick = onClick)
            .padding(vertical = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Icon(icon, contentDescription = label, tint = ArcoColors.Primary, modifier = Modifier.size(22.dp))
        Spacer(Modifier.height(6.dp))
        Text(label, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
    }
}

@Composable
fun ArticlePracticeScreen(
    sourceArticle: ArticleItem,
    settings: AppSettings,
    repo: LocalStoreRepository,
    aiClient: AiClient,
    initialSubTab: Int,
    initialPage: Int,
    onBack: () -> Unit,
    onAppendSegment: (ArticleItem) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    val recorder = remember { WavAudioRecorder() }
    val player = remember { WavAudioPlayer() }
    val ttsPlayer = remember(aiClient) { TtsPronunciationPlayer(context, aiClient) }
    var pendingRetry by remember { mutableStateOf<PendingTranscribe?>(null) }
    DisposableEffect(ttsPlayer) {
        onDispose {
            recorder.stop()
            player.stop()
            ttsPlayer.release()
            // 离开页面时丢弃尚未重试成功的转写录音，避免遗留无引用文件
            pendingRetry?.file?.delete()
        }
    }

    val articlePages = remember(sourceArticle.content, sourceArticle.pages, settings.sentencesPerPage) {
        PaginationEngine.buildArticlePages(sourceArticle.content, sourceArticle.pages, settings.sentencesPerPage)
    }
    // 分段方式可能变化（每页句数调整、长页再切分、内容修改）：先把错句与朗读记录重新归位到当前分段
    val article = remember(sourceArticle, articlePages) {
        PaginationEngine.reconcileArticle(sourceArticle, articlePages)
    }
    val segmentProgressList = remember(articlePages.size, article.sessions, article.pendingErrors, settings.passThreshold) {
        PaginationEngine.computeSegmentProgressList(
            articlePages.size,
            article.sessions,
            article.pendingErrors,
            settings.passThreshold
        )
    }

    var subTab by remember(article.id) { mutableIntStateOf(initialSubTab) }
    var readingPage by remember(article.id) { mutableIntStateOf(initialPage.coerceIn(1, articlePages.size.coerceAtLeast(1))) }
    LaunchedEffect(articlePages.size) {
        // 编辑文章后段数可能变少，保证当前页码有效
        if (readingPage > articlePages.size) readingPage = articlePages.size.coerceAtLeast(1)
    }
    var maskMode by remember { mutableIntStateOf(0) } // 0=原文, 1=首字提示, 2=全遮背诵
    var isPeeking by remember { mutableStateOf(false) }
    var fontSizeSp by remember { mutableIntStateOf(16) }

    var isFullRecording by remember { mutableStateOf(false) }
    var recSentenceIndex by remember { mutableIntStateOf(-1) }
    var recordSec by remember { mutableIntStateOf(0) }
    var isBusy by remember { mutableStateOf(false) }
    var isAiLoading by remember { mutableStateOf(false) }
    var playingAudioPath by remember { mutableStateOf("") }
    var ttsActiveKey by remember { mutableStateOf("") }
    var ttsLoadingKey by remember { mutableStateOf("") }
    var ttsSlowMode by remember { mutableStateOf(false) }
    var ttsLoopMode by remember { mutableStateOf(false) }
    var expandedParaSentIdx by remember { mutableIntStateOf(-1) }
    var showDeleteConfirm by remember { mutableStateOf(false) }
    var showEditor by remember { mutableStateOf(false) }

    var verifyPage by remember { mutableIntStateOf(1) }
    var historyPage by remember { mutableIntStateOf(1) }

    val voiceEngineBadge = remember(settings.ttsMode, settings.ttsVoice, settings.deepseek.apiKey) {
        if (settings.ttsMode != "system" && settings.deepseek.apiKey.isNotBlank()) {
            if (settings.ttsVoice == "tide") "AI 暗潮" else "AI 海星"
        } else {
            "系统语音"
        }
    }

    fun stopAllPlayback() {
        player.stop()
        playingAudioPath = ""
        ttsPlayer.stop()
        ttsActiveKey = ""
        ttsLoadingKey = ""
    }

    fun toggleTtsPlay(key: String, text: String) {
        if (ttsActiveKey == key || ttsLoadingKey == key) {
            ttsPlayer.stop()
            ttsActiveKey = ""
            ttsLoadingKey = ""
            return
        }
        player.stop()
        playingAudioPath = ""
        val lang = ReadingDiffEngine.detectLanguage(text)
        ttsPlayer.speak(
            key = key,
            text = text,
            lang = lang,
            settings = settings,
            slow = ttsSlowMode,
            loop = ttsLoopMode,
            onState = { active, loading ->
                ttsActiveKey = active
                ttsLoadingKey = if (loading) active else ""
            },
            onNotice = { msg ->
                Toast.makeText(context, msg, Toast.LENGTH_SHORT).show()
            }
        )
    }

    val latestSession = article.sessions.lastOrNull()
    var editableTranscript by remember(latestSession?.id) { mutableStateOf(latestSession?.recognizedText.orEmpty()) }

    LaunchedEffect(isFullRecording, recSentenceIndex) {
        if (isFullRecording || recSentenceIndex >= 0) {
            recordSec = 0
            while (isFullRecording || recSentenceIndex >= 0) {
                delay(1000)
                recordSec++
            }
        }
    }

    val audioPermLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted) Toast.makeText(context, "需要麦克风权限才能录音朗读", Toast.LENGTH_SHORT).show()
    }

    fun hasAudioPerm(): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    fun markErrorManuallyResolved(targetSentenceIdx: Int) {
        val updatedErrors = article.pendingErrors.map { e ->
            if (e.sentenceIndex == targetSentenceIdx) {
                e.copy(
                    resolved = true,
                    lastVerifyAccuracy = maxOf(e.lastVerifyAccuracy, settings.passThreshold),
                    lastRecognizedText = "",
                    summary = "已人工复核确认读对（同音/ASR 识别偏差）"
                )
            } else e
        }
        val segList = PaginationEngine.computeSegmentProgressList(
            articlePages.size, article.sessions, updatedErrors, settings.passThreshold
        )
        val allPassed = segList.isNotEmpty() && segList.all { it.passed }
        val now = System.currentTimeMillis()
        val pass = PaginationEngine.applyPassResult(article, allPassed, now)
        repo.upsertArticle(
            article.copy(
                pendingErrors = updatedErrors,
                status = pass.status,
                lastPassedAt = pass.lastPassedAt,
                reviewStage = pass.reviewStage,
                updatedAt = now
            )
        )
        Toast.makeText(context, "已确认读对并手动销项", Toast.LENGTH_SHORT).show()
    }

    fun discardPendingRetry() {
        pendingRetry?.file?.delete()
        pendingRetry = null
    }

    fun transcribeWav(file: File, durationSec: Int, targetSentenceIdx: Int) {
        isBusy = true
        pendingRetry = null
        scope.launch {
            val recognized = runCatching { aiClient.transcribeAudio(settings.deepseek, file) }
                .getOrElse { err ->
                    isBusy = false
                    // 保留录音，允许直接重试转写，不必重新朗读
                    pendingRetry = PendingTranscribe(file, durationSec, targetSentenceIdx)
                    Toast.makeText(context, "语音转写失败：${err.message}", Toast.LENGTH_LONG).show()
                    return@launch
                }
            isBusy = false
            if (recognized.isBlank()) {
                pendingRetry = PendingTranscribe(file, durationSec, targetSentenceIdx)
                Toast.makeText(context, "未识别到清晰语音，可重试转写或重新朗读", Toast.LENGTH_LONG).show()
                return@launch
            }

            if (targetSentenceIdx >= 0) {
                val targetErr = article.pendingErrors.firstOrNull { it.sentenceIndex == targetSentenceIdx } ?: return@launch
                val diff = ReadingDiffEngine.computeDiff(
                    targetErr.text,
                    recognized,
                    homophoneTolerance = settings.homophoneTolerance
                )
                val passedThis = diff.accuracy >= settings.passThreshold
                val errSummary = ReadingDiffEngine.summarizeDiffErrors(diff)
                val updatedErrors = article.pendingErrors.map { e ->
                    if (e.sentenceIndex == targetSentenceIdx) {
                        e.copy(
                            resolved = passedThis || e.resolved,
                            lastVerifyAccuracy = diff.accuracy,
                            lastRecognizedText = if (passedThis) "" else recognized,
                            lastAudioPath = file.absolutePath,
                            summary = if (passedThis) {
                                if (diff.homophone > 0) "验证通过（含 ${diff.homophone} 处同音转写自动放行）" else e.summary
                            } else errSummary
                        )
                    } else e
                }
                val segList = PaginationEngine.computeSegmentProgressList(
                    articlePages.size, article.sessions, updatedErrors, settings.passThreshold
                )
                val allPassed = segList.isNotEmpty() && segList.all { it.passed }
                val now = System.currentTimeMillis()
                val pass = PaginationEngine.applyPassResult(article, allPassed, now)
                repo.upsertArticle(
                    article.copy(
                        pendingErrors = updatedErrors,
                        status = pass.status,
                        lastPassedAt = pass.lastPassedAt,
                        reviewStage = pass.reviewStage,
                        updatedAt = now
                    )
                )
                Toast.makeText(
                    context,
                    if (passedThis) {
                        if (diff.homophone > 0) "验证通过 (${diff.accuracy}% · 含${diff.homophone}处同音放行)" else "验证通过 (${diff.accuracy}%)"
                    } else "未通过 (${diff.accuracy}%)：$errSummary",
                    Toast.LENGTH_LONG
                ).show()
                return@launch
            }

            val block = articlePages.getOrNull(readingPage - 1) ?: articlePages.first()
            val diff = ReadingDiffEngine.computeDiff(
                block.text,
                recognized,
                homophoneTolerance = settings.homophoneTolerance
            )
            val errCount = diff.miss + diff.sub + diff.extra
            val tokens = ReadingDiffEngine.countTokens(recognized)
            val wpm = if (durationSec > 0) (tokens * 60) / durationSec else tokens
            val now = System.currentTimeMillis()

            val newSession = ReadingSession(
                id = "sess_$now",
                articleId = article.id,
                createdAt = now,
                createdAtLabel = LocalStoreRepository.formatTime(now),
                mode = if (maskMode == 0) "分段朗读" else "背诵遮盖",
                pageIndex = block.pageIndex,
                audioPath = file.absolutePath,
                durationSec = durationSec,
                wpm = wpm,
                recognizedText = recognized,
                accuracy = diff.accuracy,
                errorCount = errCount,
                sentenceStartIndex = block.sentenceStartIndex,
                sentenceCount = block.sentences.size
            )
            val newPageErrors = ReadingDiffEngine.detectErrorSentences(
                block.text,
                recognized,
                block.pageIndex,
                block.sentenceStartIndex,
                homophoneTolerance = settings.homophoneTolerance
            )
            val mergedErrors = article.pendingErrors.filter { it.pageIndex != block.pageIndex && !it.resolved } + newPageErrors
            val updatedSessions = article.sessions + newSession
            val segList = PaginationEngine.computeSegmentProgressList(
                articlePages.size, updatedSessions, mergedErrors, settings.passThreshold
            )
            val allPassed = segList.isNotEmpty() && segList.all { it.passed }
            val pass = PaginationEngine.applyPassResult(article, allPassed, now)

            repo.upsertArticle(
                article.copy(
                    sessions = updatedSessions,
                    pendingErrors = mergedErrors,
                    status = pass.status,
                    lastPassedAt = pass.lastPassedAt,
                    reviewStage = pass.reviewStage,
                    updatedAt = now
                )
            )
            editableTranscript = recognized
            subTab = 1
            Toast.makeText(context, "查错完成 · 准确度 ${diff.accuracy}%", Toast.LENGTH_SHORT).show()
        }
    }

    val pendingCount = article.pendingErrors.count { !it.resolved }
    val passedSegCount = segmentProgressList.count { it.passed }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(ArcoColors.PageBg)
            .navigationBarsPadding()
            .imePadding()
    ) {
        // Top Header
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(Color.White)
                .statusBarsPadding()
                .padding(start = 4.dp, end = 8.dp, top = 4.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onBack, modifier = Modifier.size(38.dp)) {
                Icon(Icons.Rounded.ArrowBack, contentDescription = "返回", tint = ArcoColors.TextPrimary)
            }
            Column(modifier = Modifier.weight(1f).padding(end = 6.dp)) {
                Text(article.title, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text("共 ${articlePages.size} 段 · 已过 $passedSegCount/${articlePages.size}", fontSize = 11.sp, color = ArcoColors.TextMuted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Box(
                modifier = Modifier
                    .clip(RoundedCornerShape(5.dp))
                    .background(ArcoColors.PrimaryLight)
                    .clickable { onAppendSegment(article) }
                    .padding(horizontal = 8.dp, vertical = 5.dp)
            ) {
                Text("+ 追加段", fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Primary, maxLines = 1, softWrap = false)
            }
            IconButton(onClick = { showEditor = true }, modifier = Modifier.size(34.dp)) {
                Icon(
                    Icons.Rounded.Edit,
                    contentDescription = "编辑文章",
                    tint = ArcoColors.Primary,
                    modifier = Modifier.size(18.dp)
                )
            }
            Spacer(Modifier.width(2.dp))
            IconButton(
                onClick = {
                    val nextArchived = !article.archived
                    repo.setArticleArchived(article.id, nextArchived)
                    Toast.makeText(context, if (nextArchived) "已归档" else "已取消归档", Toast.LENGTH_SHORT).show()
                },
                modifier = Modifier.size(34.dp)
            ) {
                Icon(
                    if (article.archived) Icons.Rounded.Unarchive else Icons.Rounded.Archive,
                    contentDescription = if (article.archived) "取消归档" else "归档",
                    tint = if (article.archived) ArcoColors.Primary else ArcoColors.TextSecondary,
                    modifier = Modifier.size(19.dp)
                )
            }
            IconButton(
                onClick = { showDeleteConfirm = true },
                modifier = Modifier.size(34.dp)
            ) {
                Icon(
                    Icons.Rounded.DeleteOutline,
                    contentDescription = "删除文章",
                    tint = ArcoColors.Danger,
                    modifier = Modifier.size(19.dp)
                )
            }
        }

        // Sub-tabs
        Box(modifier = Modifier.fillMaxWidth().background(Color.White).padding(horizontal = 14.dp, vertical = 6.dp)) {
            ArcoSegmentedBar(
                options = listOf("朗读背诵", "查错报告", "验证($pendingCount)", "轨迹"),
                selectedIndex = subTab,
                onSelect = { subTab = it }
            )
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.Border))

        // Main Content
        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            when (subTab) {
                0 -> {
                    // Segment mastery pills + paginator
                    if (articlePages.size > 1) {
                        Row(
                            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                        ) {
                            segmentProgressList.forEach { seg ->
                                val active = readingPage == seg.pageNumber
                                val bg = when {
                                    active -> ArcoColors.Primary
                                    seg.passed -> ArcoColors.SuccessLight
                                    else -> Color.White
                                }
                                val fg = when {
                                    active -> Color.White
                                    seg.passed -> ArcoColors.Success
                                    else -> ArcoColors.TextSecondary
                                }
                                Box(
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(6.dp))
                                        .background(bg)
                                        .border(1.dp, if (active) ArcoColors.Primary else ArcoColors.Border, RoundedCornerShape(6.dp))
                                        .clickable { readingPage = seg.pageNumber }
                                        .padding(horizontal = 10.dp, vertical = 5.dp)
                                ) {
                                    val st = when {
                                        seg.passed -> "✓"
                                        seg.attemptCount > 0 -> "${seg.bestAccuracy}%"
                                        else -> "未读"
                                    }
                                    Text("第${seg.pageNumber}段 $st", fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = fg)
                                }
                            }
                        }
                        PageSwitcherBar(
                            page = readingPage,
                            totalPages = articlePages.size,
                            subtitle = "分段朗读 · 超长自动切片适配 DeepSeek ASR",
                            onPageChange = { readingPage = it }
                        )
                    }

                    // Paper card
                    val curBlock = articlePages.getOrNull(readingPage - 1) ?: articlePages.first()
                    val readParaKey = "read_para_${curBlock.pageIndex}"
                    val isReadingPara = ttsActiveKey == readParaKey
                    val isLoadingPara = ttsLoadingKey == readParaKey
                    ArcoCard {
                        // Row 1: Display mode & font size (spacious, never wraps)
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                listOf("原文", "首字提示", "全遮背诵").forEachIndexed { idx, label ->
                                    val sel = maskMode == idx
                                    Box(
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(5.dp))
                                            .background(if (sel) ArcoColors.Primary else ArcoColors.FillSubtle)
                                            .clickable { maskMode = idx }
                                            .padding(horizontal = 9.dp, vertical = 5.dp)
                                    ) {
                                        Text(
                                            label,
                                            fontSize = 11.sp,
                                            fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal,
                                            color = if (sel) Color.White else ArcoColors.TextSecondary,
                                            maxLines = 1,
                                            softWrap = false
                                        )
                                    }
                                }
                            }
                            Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
                                Box(
                                    modifier = Modifier.clip(RoundedCornerShape(5.dp)).background(ArcoColors.FillSubtle)
                                        .clickable { fontSizeSp = (fontSizeSp - 2).coerceAtLeast(13) }
                                        .padding(horizontal = 9.dp, vertical = 5.dp)
                                ) { Text("A-", fontSize = 11.sp, fontWeight = FontWeight.Medium, color = ArcoColors.TextSecondary) }
                                Box(
                                    modifier = Modifier.clip(RoundedCornerShape(5.dp)).background(ArcoColors.FillSubtle)
                                        .clickable { fontSizeSp = (fontSizeSp + 2).coerceAtMost(24) }
                                        .padding(horizontal = 9.dp, vertical = 5.dp)
                                ) { Text("A+", fontSize = 11.sp, fontWeight = FontWeight.Medium, color = ArcoColors.TextSecondary) }
                            }
                        }

                        Spacer(Modifier.height(8.dp))

                        // Row 2: Dedicated Pronunciation Bar (AI Voice / Slow / Loop)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(8.dp))
                                .background(ArcoColors.FillSubtle)
                                .border(1.dp, ArcoColors.Border, RoundedCornerShape(8.dp))
                                .padding(horizontal = 8.dp, vertical = 6.dp),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Row(
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Row(
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(6.dp))
                                        .background(if (isReadingPara) ArcoColors.Primary else ArcoColors.PrimaryLight)
                                        .clickable { toggleTtsPlay(readParaKey, curBlock.text) }
                                        .padding(horizontal = 9.dp, vertical = 5.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    if (isLoadingPara) {
                                        CircularProgressIndicator(modifier = Modifier.size(12.dp), strokeWidth = 1.8.dp, color = Color.White)
                                    } else {
                                        Icon(
                                            if (isReadingPara) Icons.Rounded.Stop else Icons.Rounded.VolumeUp,
                                            contentDescription = "听本段读音",
                                            tint = if (isReadingPara) Color.White else ArcoColors.Primary,
                                            modifier = Modifier.size(14.dp)
                                        )
                                    }
                                    Spacer(Modifier.width(4.dp))
                                    Text(
                                        when {
                                            isLoadingPara -> "合成中…"
                                            isReadingPara -> "停止朗读"
                                            else -> "听本段"
                                        },
                                        fontSize = 11.sp,
                                        color = if (isReadingPara) Color.White else ArcoColors.Primary,
                                        fontWeight = FontWeight.SemiBold,
                                        maxLines = 1,
                                        softWrap = false
                                    )
                                }
                                Row(
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(5.dp))
                                        .background(if (ttsSlowMode) ArcoColors.PrimaryLight else Color.White)
                                        .border(1.dp, if (ttsSlowMode) ArcoColors.PrimaryBorder else ArcoColors.Border, RoundedCornerShape(5.dp))
                                        .clickable {
                                            ttsSlowMode = !ttsSlowMode
                                            ttsPlayer.updateSpeed(ttsSlowMode)
                                        }
                                        .padding(horizontal = 7.dp, vertical = 4.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Icon(Icons.Rounded.Speed, contentDescription = null, tint = if (ttsSlowMode) ArcoColors.Primary else ArcoColors.TextSecondary, modifier = Modifier.size(12.dp))
                                    Spacer(Modifier.width(2.dp))
                                    Text(if (ttsSlowMode) "慢速" else "常速", fontSize = 10.sp, color = if (ttsSlowMode) ArcoColors.Primary else ArcoColors.TextSecondary, fontWeight = FontWeight.Medium, maxLines = 1, softWrap = false)
                                }
                                Row(
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(5.dp))
                                        .background(if (ttsLoopMode) ArcoColors.PrimaryLight else Color.White)
                                        .border(1.dp, if (ttsLoopMode) ArcoColors.PrimaryBorder else ArcoColors.Border, RoundedCornerShape(5.dp))
                                        .clickable {
                                            ttsLoopMode = !ttsLoopMode
                                            ttsPlayer.updateLoop(ttsLoopMode)
                                        }
                                        .padding(horizontal = 7.dp, vertical = 4.dp),
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Icon(Icons.Rounded.Repeat, contentDescription = null, tint = if (ttsLoopMode) ArcoColors.Primary else ArcoColors.TextSecondary, modifier = Modifier.size(12.dp))
                                    Spacer(Modifier.width(2.dp))
                                    Text(if (ttsLoopMode) "循环:开" else "循环", fontSize = 10.sp, color = if (ttsLoopMode) ArcoColors.Primary else ArcoColors.TextSecondary, fontWeight = FontWeight.Medium, maxLines = 1, softWrap = false)
                                }
                            }
                            ArcoTag(voiceEngineBadge, Color.White, ArcoColors.TextMuted)
                        }

                        Spacer(Modifier.height(10.dp))
                        Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.PageBg))
                        Spacer(Modifier.height(10.dp))

                        val displayText = if (maskMode == 0 || isPeeking) {
                            curBlock.text
                        } else {
                            curBlock.sentences.joinToString("\n") { s ->
                                if (maskMode == 2) "████████████"
                                else s.take(2) + " ████████…"
                            }
                        }
                        Text(displayText, fontSize = fontSizeSp.sp, lineHeight = (fontSizeSp * 1.75f).sp, color = ArcoColors.TextPrimary)

                        if (maskMode != 0) {
                            Spacer(Modifier.height(10.dp))
                            Box(
                                modifier = Modifier
                                    .align(Alignment.CenterHorizontally)
                                    .clip(RoundedCornerShape(6.dp))
                                    .background(ArcoColors.PrimaryLight)
                                    .pointerInput(Unit) {
                                        detectTapGestures(
                                            onPress = {
                                                isPeeking = true
                                                tryAwaitRelease()
                                                isPeeking = false
                                            }
                                        )
                                    }
                                    .padding(horizontal = 12.dp, vertical = 6.dp)
                            ) {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Icon(Icons.Rounded.Visibility, contentDescription = null, tint = ArcoColors.Primary, modifier = Modifier.size(14.dp))
                                    Spacer(Modifier.width(4.dp))
                                    Text("按住临时偷看原文", fontSize = 12.sp, color = ArcoColors.Primary, fontWeight = FontWeight.Medium)
                                }
                            }
                        }
                    }

                    // Recorder Card
                    ArcoCard {
                        Column(modifier = Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                            val estimatedSec = remember(curBlock.text) { ReadingLoad.estimateSeconds(curBlock.text) }
                            val recordingTooLong = isFullRecording && recordSec >= LONG_RECORD_HINT_SEC
                            Text(
                                when {
                                    isFullRecording -> (
                                        "正在录制 · ${formatSec(recordSec)}" +
                                            if (recordingTooLong) " · 已偏长，读完本段请及时停止" else ""
                                    )
                                    estimatedSec > 0 -> "点击开始录音 · 本段预计朗读约 $estimatedSec 秒"
                                    else -> "点击开始录音，结束后自动 DeepSeek ASR 查错"
                                },
                                fontSize = 12.sp,
                                color = if (recordingTooLong) ArcoColors.Warning else ArcoColors.TextSecondary
                            )
                            Spacer(Modifier.height(12.dp))
                            Box(
                                modifier = Modifier
                                    .size(64.dp)
                                    .clip(CircleShape)
                                    .background(if (isFullRecording) ArcoColors.Danger else ArcoColors.Primary)
                                    .clickable(enabled = !isBusy) {
                                        if (isFullRecording) {
                                            val (file, dur) = recorder.stop()
                                            isFullRecording = false
                                            if (file != null) transcribeWav(file, dur, -1)
                                        } else {
                                            if (!hasAudioPerm()) {
                                                audioPermLauncher.launch(Manifest.permission.RECORD_AUDIO)
                                                return@clickable
                                            }
                                            discardPendingRetry()
                                            stopAllPlayback()
                                            val ok = recorder.start(repo.newAudioFile()) { err ->
                                                Toast.makeText(context, err, Toast.LENGTH_SHORT).show()
                                            }
                                            if (ok) isFullRecording = true
                                        }
                                    },
                                contentAlignment = Alignment.Center
                            ) {
                                Icon(
                                    if (isFullRecording) Icons.Rounded.Stop else Icons.Rounded.Mic,
                                    contentDescription = "录音",
                                    tint = Color.White,
                                    modifier = Modifier.size(28.dp)
                                )
                            }
                            Spacer(Modifier.height(8.dp))
                            Text("16kHz PCM WAV · 超长按停顿自动分段上传 · POST /v1/tools/asr", fontSize = 11.sp, color = ArcoColors.TextMuted)
                            if (isBusy) {
                                Spacer(Modifier.height(8.dp))
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    CircularProgressIndicator(modifier = Modifier.size(15.dp), strokeWidth = 2.dp, color = ArcoColors.Primary)
                                    Spacer(Modifier.width(6.dp))
                                    Text("正在上传语音并计算精确查错…", fontSize = 12.sp, color = ArcoColors.Primary)
                                }
                            }
                        }
                    }
                }

                1 -> {
                    if (latestSession == null) {
                        ArcoCard {
                            Column(modifier = Modifier.fillMaxWidth().padding(vertical = 20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                Text("还没有朗读记录", fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                                Spacer(Modifier.height(4.dp))
                                Text("先录制一段朗读，即可生成逐字词高亮纠错报告", fontSize = 12.sp, color = ArcoColors.TextMuted)
                                Spacer(Modifier.height(10.dp))
                                Button(onClick = { subTab = 0 }, colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary)) {
                                    Text("去录音朗读")
                                }
                            }
                        }
                    } else {
                        val expectedBlock = articlePages.getOrNull(latestSession.pageIndex) ?: articlePages.first()
                        val diff = remember(latestSession.recognizedText, expectedBlock.text, settings.homophoneTolerance) {
                            ReadingDiffEngine.computeDiff(
                                expectedBlock.text,
                                latestSession.recognizedText,
                                homophoneTolerance = settings.homophoneTolerance
                            )
                        }
                        ArcoCard {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Column {
                                    Text("${latestSession.createdAtLabel} · ${latestSession.mode} · 第${latestSession.pageIndex + 1}段", fontSize = 11.sp, color = ArcoColors.TextMuted)
                                    Text(
                                        "${latestSession.accuracy}%",
                                        fontSize = 28.sp,
                                        fontWeight = FontWeight.Bold,
                                        color = if (latestSession.accuracy >= settings.passThreshold) ArcoColors.Success else ArcoColors.Primary
                                    )
                                }
                                ArcoTag(
                                    if (latestSession.accuracy >= settings.passThreshold) "已达合格线" else "目标 ≥${settings.passThreshold}%",
                                    if (latestSession.accuracy >= settings.passThreshold) ArcoColors.SuccessLight else ArcoColors.WarningLight,
                                    if (latestSession.accuracy >= settings.passThreshold) ArcoColors.Success else ArcoColors.Warning
                                )
                            }

                            Spacer(Modifier.height(10.dp))
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                MiniStatTile(diff.ok.toString(), "读对", ArcoColors.Success, Modifier.weight(1f))
                                MiniStatTile(diff.miss.toString(), "漏读", ArcoColors.Danger, Modifier.weight(1f))
                                MiniStatTile(diff.sub.toString(), "错读", ArcoColors.Warning, Modifier.weight(1f))
                                MiniStatTile(diff.extra.toString(), "多读", ArcoColors.Cyan, Modifier.weight(1f))
                            }

                            if (latestSession.audioPath.isNotEmpty() && File(latestSession.audioPath).exists()) {
                                Spacer(Modifier.height(10.dp))
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(ArcoColors.FillSubtle)
                                        .padding(horizontal = 10.dp, vertical = 8.dp),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                    verticalAlignment = Alignment.CenterVertically
                                ) {
                                    Row(
                                        modifier = Modifier.clickable {
                                            if (playingAudioPath == latestSession.audioPath) {
                                                player.stop(); playingAudioPath = ""
                                            } else {
                                                playingAudioPath = latestSession.audioPath
                                                player.play(latestSession.audioPath) { playingAudioPath = "" }
                                            }
                                        },
                                        verticalAlignment = Alignment.CenterVertically
                                    ) {
                                        Icon(
                                            if (playingAudioPath == latestSession.audioPath) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                                            contentDescription = null,
                                            tint = ArcoColors.Primary,
                                            modifier = Modifier.size(18.dp)
                                        )
                                        Spacer(Modifier.width(4.dp))
                                        Text(
                                            if (playingAudioPath == latestSession.audioPath) "停止回放" else "回听本次录音",
                                            fontSize = 12.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            color = ArcoColors.Primary
                                        )
                                    }
                                    Text("${latestSession.durationSec}s · ${latestSession.wpm}/分", fontSize = 11.sp, color = ArcoColors.TextMuted)
                                }
                            }

                            Spacer(Modifier.height(10.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(10.dp)
                            ) {
                                Text("绿=正确", fontSize = 11.sp, color = ArcoColors.Success)
                                if (diff.homophone > 0) {
                                    Text("蓝=同音放行(${diff.homophone})", fontSize = 11.sp, color = ArcoColors.Primary)
                                }
                                Text("红删除=漏读", fontSize = 11.sp, color = ArcoColors.Danger)
                                Text("橙=错读", fontSize = 11.sp, color = ArcoColors.Warning)
                                Text("青=多读", fontSize = 11.sp, color = ArcoColors.Cyan)
                            }
                            Spacer(Modifier.height(6.dp))

                            val annotated = remember(diff) { buildDiffAnnotatedString(diff) }
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(ArcoColors.FillSubtle)
                                    .border(1.dp, ArcoColors.Border, RoundedCornerShape(8.dp))
                                    .padding(12.dp)
                            ) {
                                Text(annotated, fontSize = 14.sp, lineHeight = 24.sp)
                            }

                            Spacer(Modifier.height(10.dp))
                            OutlinedTextField(
                                value = editableTranscript,
                                onValueChange = { editableTranscript = it },
                                modifier = Modifier.fillMaxWidth().height(84.dp),
                                label = { Text("转写文本（可微调重算 Diff）", fontSize = 12.sp) }
                            )
                            Spacer(Modifier.height(8.dp))
                            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                OutlinedButton(
                                    onClick = {
                                        val clean = editableTranscript.trim()
                                        val newDiff = ReadingDiffEngine.computeDiff(
                                            expectedBlock.text,
                                            clean,
                                            homophoneTolerance = settings.homophoneTolerance
                                        )
                                        val newErrs = ReadingDiffEngine.detectErrorSentences(
                                            expectedBlock.text,
                                            clean,
                                            expectedBlock.pageIndex,
                                            expectedBlock.sentenceStartIndex,
                                            homophoneTolerance = settings.homophoneTolerance
                                        )
                                        val updatedSessions = article.sessions.dropLast(1) + latestSession.copy(
                                            recognizedText = clean,
                                            accuracy = newDiff.accuracy,
                                            errorCount = newDiff.miss + newDiff.sub + newDiff.extra
                                        )
                                        val mergedErrs = article.pendingErrors.filter { it.pageIndex != expectedBlock.pageIndex && !it.resolved } + newErrs
                                        val segList = PaginationEngine.computeSegmentProgressList(
                                            articlePages.size, updatedSessions, mergedErrs, settings.passThreshold
                                        )
                                        val allPassed = segList.isNotEmpty() && segList.all { it.passed }
                                        val now = System.currentTimeMillis()
                                        val pass = PaginationEngine.applyPassResult(article, allPassed, now)
                                        repo.upsertArticle(
                                            article.copy(
                                                sessions = updatedSessions,
                                                pendingErrors = mergedErrs,
                                                status = pass.status,
                                                lastPassedAt = pass.lastPassedAt,
                                                reviewStage = pass.reviewStage,
                                                updatedAt = now
                                            )
                                        )
                                        Toast.makeText(context, "重算准确度：${newDiff.accuracy}%", Toast.LENGTH_SHORT).show()
                                    },
                                    modifier = Modifier.weight(1f),
                                    shape = RoundedCornerShape(8.dp)
                                ) { Text("重新比对", fontSize = 12.sp, maxLines = 1, softWrap = false) }

                                Button(
                                    onClick = {
                                        if (isAiLoading) return@Button
                                        isAiLoading = true
                                        scope.launch {
                                            val tp = aiClient.resolveProfile(settings, settings.routeText)
                                            runCatching {
                                                aiClient.analyzeReadingErrors(tp, expectedBlock.text, latestSession.recognizedText, latestSession.accuracy)
                                            }.onSuccess { reply ->
                                                isAiLoading = false
                                                val updated = article.sessions.dropLast(1) + latestSession.copy(
                                                    aiFeedback = "[${tp.name} · ${tp.textModel}]\n$reply"
                                                )
                                                repo.upsertArticle(article.copy(sessions = updated))
                                            }.onFailure { err ->
                                                isAiLoading = false
                                                Toast.makeText(context, "AI 点评失败：${err.message}", Toast.LENGTH_LONG).show()
                                            }
                                        }
                                    },
                                    modifier = Modifier.weight(1f),
                                    shape = RoundedCornerShape(8.dp),
                                    colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.PrimaryLight, contentColor = ArcoColors.Primary)
                                ) {
                                    Icon(Icons.Rounded.AutoAwesome, contentDescription = null, modifier = Modifier.size(15.dp))
                                    Spacer(Modifier.width(4.dp))
                                    Text(if (isAiLoading) "分析中…" else "AI 深度点评", fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
                                }
                            }

                            if (latestSession.aiFeedback.isNotEmpty()) {
                                Spacer(Modifier.height(10.dp))
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(ArcoColors.FillSubtle)
                                        .border(1.dp, ArcoColors.Border, RoundedCornerShape(8.dp))
                                        .padding(10.dp)
                                ) {
                                    Column {
                                        Text("AI 深度纠错点评", fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                        Spacer(Modifier.height(4.dp))
                                        Text(latestSession.aiFeedback, fontSize = 12.sp, color = ArcoColors.TextSecondary, lineHeight = 18.sp)
                                    }
                                }
                            }

                            Spacer(Modifier.height(12.dp))
                            if (pendingCount > 0) {
                                Button(
                                    onClick = { subTab = 2 },
                                    modifier = Modifier.fillMaxWidth(),
                                    colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                                    shape = RoundedCornerShape(8.dp)
                                ) {
                                    Icon(Icons.Rounded.CheckCircle, contentDescription = null, modifier = Modifier.size(16.dp))
                                    Spacer(Modifier.width(6.dp))
                                    Text("进入错句复读验证（剩 $pendingCount 句）", fontWeight = FontWeight.SemiBold)
                                }
                                Spacer(Modifier.height(8.dp))
                            }
                            if (latestSession.accuracy >= settings.passThreshold && latestSession.pageIndex + 1 < articlePages.size) {
                                Button(
                                    onClick = {
                                        readingPage = latestSession.pageIndex + 2
                                        subTab = 0
                                    },
                                    modifier = Modifier.fillMaxWidth(),
                                    colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Success),
                                    shape = RoundedCornerShape(8.dp)
                                ) {
                                    Text("本段通过 · 进入第 ${latestSession.pageIndex + 2} 段继续朗读 →", fontWeight = FontWeight.SemiBold)
                                }
                                Spacer(Modifier.height(8.dp))
                            }
                            OutlinedButton(
                                onClick = { subTab = 0 },
                                modifier = Modifier.fillMaxWidth(),
                                shape = RoundedCornerShape(8.dp)
                            ) {
                                Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(15.dp))
                                Spacer(Modifier.width(6.dp))
                                Text("返回本段再读一遍")
                            }
                        }
                    }
                }

                2 -> {
                    val pagedErrs = PaginationEngine.paginateList(article.pendingErrors, verifyPage, 6, cumulative = true)
                    if (article.pendingErrors.isEmpty()) {
                        ArcoCard {
                            Column(modifier = Modifier.fillMaxWidth().padding(vertical = 22.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = ArcoColors.Success, modifier = Modifier.size(34.dp))
                                Spacer(Modifier.height(6.dp))
                                Text("当前无待验证错句", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Success)
                                Text("可以切换「全遮背诵」脱稿巩固全文", fontSize = 12.sp, color = ArcoColors.TextMuted)
                            }
                        }
                    } else {
                        val resolvedCnt = article.pendingErrors.count { it.resolved }
                        ArcoCard(borderColor = ArcoColors.PrimaryBorder, containerColor = ArcoColors.PrimaryLight) {
                            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                Text("错句靶向销项进度", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                Text("$resolvedCnt / ${article.pendingErrors.size} 句", fontSize = 13.sp, fontWeight = FontWeight.Bold, color = ArcoColors.Primary)
                            }
                            Text("单句重录准确度 ≥ ${settings.passThreshold}% 自动销项", fontSize = 11.sp, color = ArcoColors.TextSecondary)
                        }

                        pagedErrs.list.forEach { err ->
                            val isThisRec = recSentenceIndex == err.sentenceIndex
                            val paraBlock = articlePages.getOrNull(err.pageIndex) ?: articlePages.firstOrNull()
                            val paraText = paraBlock?.text ?: article.content
                            val sentTtsKey = "verify_sent_${err.sentenceIndex}"
                            val paraTtsKey = "verify_para_${err.sentenceIndex}"
                            val isPlayingSent = ttsActiveKey == sentTtsKey
                            val isLoadingSent = ttsLoadingKey == sentTtsKey
                            val isPlayingPara = ttsActiveKey == paraTtsKey
                            val isLoadingPara = ttsLoadingKey == paraTtsKey
                            val isFailedAttempt = !err.resolved && err.lastRecognizedText.isNotBlank()
                            val isParaExpanded = expandedParaSentIdx == err.sentenceIndex

                            ArcoCard(
                                borderColor = when {
                                    err.resolved -> ArcoColors.Success
                                    isFailedAttempt -> ArcoColors.Danger
                                    else -> ArcoColors.Warning
                                },
                                containerColor = if (err.resolved) Color(0xFFFAFFFB) else Color.White
                            ) {
                                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                    Box(modifier = Modifier.weight(1f).padding(end = 6.dp)) {
                                        ArcoTag(
                                            when {
                                                err.resolved -> "已验证通过 (${err.lastVerifyAccuracy}%)"
                                                isFailedAttempt -> "未通过 (${err.lastVerifyAccuracy}%) · 第${err.pageIndex + 1}段第${err.sentenceIndex + 1}句"
                                                else -> "第${err.pageIndex + 1}段 · 第${err.sentenceIndex + 1}句"
                                            },
                                            when {
                                                err.resolved -> ArcoColors.SuccessLight
                                                isFailedAttempt -> ArcoColors.DangerLight
                                                else -> ArcoColors.WarningLight
                                            },
                                            when {
                                                err.resolved -> ArcoColors.Success
                                                isFailedAttempt -> ArcoColors.Danger
                                                else -> ArcoColors.Warning
                                            }
                                        )
                                    }
                                    if (err.resolved) {
                                        Text(
                                            "重测",
                                            fontSize = 11.sp,
                                            color = ArcoColors.Primary,
                                            modifier = Modifier.clickable {
                                                val updated = article.pendingErrors.map {
                                                    if (it.sentenceIndex == err.sentenceIndex) it.copy(resolved = false, lastRecognizedText = "") else it
                                                }
                                                repo.upsertArticle(article.copy(pendingErrors = updated, status = "PRACTICING"))
                                            }
                                        )
                                    }
                                }
                                Spacer(Modifier.height(6.dp))
                                Text(err.text, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, lineHeight = 22.sp)
                                Spacer(Modifier.height(4.dp))
                                Text(
                                    if (err.resolved) "上次错处已在复读中完全修复" else "读错提示：${err.summary}",
                                    fontSize = 12.sp,
                                    color = if (err.resolved) ArcoColors.Success else ArcoColors.Danger
                                )

                                // 验证未通过时：逐字词高亮展示究竟哪里读错了 + 回听本次录音
                                if (isFailedAttempt) {
                                    val verifyDiff = remember(err.text, err.lastRecognizedText, settings.homophoneTolerance) {
                                        ReadingDiffEngine.computeDiff(
                                            err.text,
                                            err.lastRecognizedText,
                                            homophoneTolerance = settings.homophoneTolerance
                                        )
                                    }
                                    Spacer(Modifier.height(8.dp))
                                    Column(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(8.dp))
                                            .background(ArcoColors.DangerLight)
                                            .border(1.dp, Color(0xFFFDC2B8), RoundedCornerShape(8.dp))
                                            .padding(10.dp),
                                        verticalArrangement = Arrangement.spacedBy(5.dp)
                                    ) {
                                        Text(
                                            "未达合格线（${err.lastVerifyAccuracy}% < ${settings.passThreshold}%）· 错误位置对照",
                                            fontSize = 11.sp,
                                            fontWeight = FontWeight.Bold,
                                            color = ArcoColors.Danger
                                        )
                                        Row(
                                            modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                                            horizontalArrangement = Arrangement.spacedBy(8.dp)
                                        ) {
                                            Text("绿=正确", fontSize = 10.sp, color = ArcoColors.Success)
                                            if (verifyDiff.homophone > 0) {
                                                Text("蓝=同音放行", fontSize = 10.sp, color = ArcoColors.Primary)
                                            }
                                            Text("红删=漏读", fontSize = 10.sp, color = ArcoColors.Danger)
                                            Text("橙=错读", fontSize = 10.sp, color = ArcoColors.Warning)
                                            Text("青=多读", fontSize = 10.sp, color = ArcoColors.Cyan)
                                        }
                                        Box(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clip(RoundedCornerShape(6.dp))
                                                .background(Color.White)
                                                .padding(8.dp)
                                        ) {
                                            Text(buildDiffAnnotatedString(verifyDiff), fontSize = 13.sp, lineHeight = 22.sp)
                                        }
                                        Text(
                                            "ASR 转写结果：${err.lastRecognizedText}",
                                            fontSize = 11.sp,
                                            color = ArcoColors.TextSecondary
                                        )
                                        if (err.lastAudioPath.isNotEmpty() && File(err.lastAudioPath).exists()) {
                                            val isPlayingThis = playingAudioPath == err.lastAudioPath
                                            Row(
                                                modifier = Modifier
                                                    .clip(RoundedCornerShape(5.dp))
                                                    .background(Color.White)
                                                    .border(1.dp, ArcoColors.PrimaryBorder, RoundedCornerShape(5.dp))
                                                    .clickable {
                                                        if (isPlayingThis) {
                                                            player.stop()
                                                            playingAudioPath = ""
                                                        } else {
                                                            ttsPlayer.stop()
                                                            ttsActiveKey = ""
                                                            ttsLoadingKey = ""
                                                            playingAudioPath = err.lastAudioPath
                                                            player.play(err.lastAudioPath) { playingAudioPath = "" }
                                                        }
                                                    }
                                                    .padding(horizontal = 9.dp, vertical = 5.dp),
                                                verticalAlignment = Alignment.CenterVertically
                                            ) {
                                                Icon(
                                                    if (isPlayingThis) Icons.Rounded.Pause else Icons.Rounded.PlayArrow,
                                                    contentDescription = null,
                                                    tint = ArcoColors.Primary,
                                                    modifier = Modifier.size(15.dp)
                                                )
                                                Spacer(Modifier.width(4.dp))
                                                Text(
                                                    if (isPlayingThis) "停止回放录音" else "回听我刚才的录音",
                                                    fontSize = 11.sp,
                                                    fontWeight = FontWeight.SemiBold,
                                                    color = ArcoColors.Primary
                                                )
                                            }
                                        }
                                    }
                                }

                                // 标准读音反复播放与段落原文对照
                                if (!err.resolved) {
                                    Spacer(Modifier.height(8.dp))
                                    Column(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(8.dp))
                                            .background(ArcoColors.FillSubtle)
                                            .border(1.dp, ArcoColors.Border, RoundedCornerShape(8.dp))
                                            .padding(8.dp),
                                        verticalArrangement = Arrangement.spacedBy(6.dp)
                                    ) {
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.spacedBy(6.dp)
                                        ) {
                                            Row(
                                                modifier = Modifier
                                                    .weight(1f)
                                                    .clip(RoundedCornerShape(6.dp))
                                                    .background(if (isPlayingSent) ArcoColors.Primary else ArcoColors.PrimaryLight)
                                                    .clickable { toggleTtsPlay(sentTtsKey, err.text) }
                                                    .padding(horizontal = 8.dp, vertical = 7.dp),
                                                horizontalArrangement = Arrangement.Center,
                                                verticalAlignment = Alignment.CenterVertically
                                            ) {
                                                if (isLoadingSent) {
                                                    CircularProgressIndicator(modifier = Modifier.size(13.dp), strokeWidth = 1.8.dp, color = Color.White)
                                                } else {
                                                    Icon(
                                                        if (isPlayingSent) Icons.Rounded.Stop else Icons.Rounded.VolumeUp,
                                                        contentDescription = null,
                                                        tint = if (isPlayingSent) Color.White else ArcoColors.Primary,
                                                        modifier = Modifier.size(15.dp)
                                                    )
                                                }
                                                Spacer(Modifier.width(4.dp))
                                                Text(
                                                    when {
                                                        isLoadingSent -> "合成中…"
                                                        isPlayingSent -> "停止本句"
                                                        else -> "听本句读音"
                                                    },
                                                    fontSize = 11.sp,
                                                    fontWeight = FontWeight.SemiBold,
                                                    color = if (isPlayingSent) Color.White else ArcoColors.Primary,
                                                    maxLines = 1,
                                                    softWrap = false
                                                )
                                            }
                                            Row(
                                                modifier = Modifier
                                                    .weight(1f)
                                                    .clip(RoundedCornerShape(6.dp))
                                                    .background(if (isPlayingPara) ArcoColors.Primary else Color.White)
                                                    .border(1.dp, if (isPlayingPara) ArcoColors.Primary else ArcoColors.BorderStrong, RoundedCornerShape(6.dp))
                                                    .clickable { toggleTtsPlay(paraTtsKey, paraText) }
                                                    .padding(horizontal = 8.dp, vertical = 7.dp),
                                                horizontalArrangement = Arrangement.Center,
                                                verticalAlignment = Alignment.CenterVertically
                                            ) {
                                                if (isLoadingPara) {
                                                    CircularProgressIndicator(modifier = Modifier.size(13.dp), strokeWidth = 1.8.dp, color = Color.White)
                                                } else {
                                                    Icon(
                                                        if (isPlayingPara) Icons.Rounded.Stop else Icons.Rounded.VolumeUp,
                                                        contentDescription = null,
                                                        tint = if (isPlayingPara) Color.White else ArcoColors.TextPrimary,
                                                        modifier = Modifier.size(15.dp)
                                                    )
                                                }
                                                Spacer(Modifier.width(4.dp))
                                                Text(
                                                    when {
                                                        isLoadingPara -> "合成中…"
                                                        isPlayingPara -> "停止本段"
                                                        else -> "听本段读音"
                                                    },
                                                    fontSize = 11.sp,
                                                    fontWeight = FontWeight.SemiBold,
                                                    color = if (isPlayingPara) Color.White else ArcoColors.TextPrimary,
                                                    maxLines = 1,
                                                    softWrap = false
                                                )
                                            }
                                        }

                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                            verticalAlignment = Alignment.CenterVertically
                                        ) {
                                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                                Row(
                                                    modifier = Modifier
                                                        .clip(RoundedCornerShape(5.dp))
                                                        .background(if (ttsSlowMode) ArcoColors.PrimaryLight else Color.White)
                                                        .border(1.dp, if (ttsSlowMode) ArcoColors.PrimaryBorder else ArcoColors.Border, RoundedCornerShape(5.dp))
                                                        .clickable {
                                                            ttsSlowMode = !ttsSlowMode
                                                            ttsPlayer.updateSpeed(ttsSlowMode)
                                                        }
                                                        .padding(horizontal = 7.dp, vertical = 4.dp),
                                                    verticalAlignment = Alignment.CenterVertically
                                                ) {
                                                    Icon(Icons.Rounded.Speed, contentDescription = null, tint = if (ttsSlowMode) ArcoColors.Primary else ArcoColors.TextSecondary, modifier = Modifier.size(13.dp))
                                                    Spacer(Modifier.width(3.dp))
                                                    Text(if (ttsSlowMode) "慢速 0.78x" else "常速", fontSize = 10.sp, color = if (ttsSlowMode) ArcoColors.Primary else ArcoColors.TextSecondary, fontWeight = FontWeight.Medium, maxLines = 1, softWrap = false)
                                                }
                                                Row(
                                                    modifier = Modifier
                                                        .clip(RoundedCornerShape(5.dp))
                                                        .background(if (ttsLoopMode) ArcoColors.PrimaryLight else Color.White)
                                                        .border(1.dp, if (ttsLoopMode) ArcoColors.PrimaryBorder else ArcoColors.Border, RoundedCornerShape(5.dp))
                                                        .clickable {
                                                            ttsLoopMode = !ttsLoopMode
                                                            ttsPlayer.updateLoop(ttsLoopMode)
                                                        }
                                                        .padding(horizontal = 7.dp, vertical = 4.dp),
                                                    verticalAlignment = Alignment.CenterVertically
                                                ) {
                                                    Icon(Icons.Rounded.Repeat, contentDescription = null, tint = if (ttsLoopMode) ArcoColors.Primary else ArcoColors.TextSecondary, modifier = Modifier.size(13.dp))
                                                    Spacer(Modifier.width(3.dp))
                                                    Text(if (ttsLoopMode) "循环:开" else "循环", fontSize = 10.sp, color = if (ttsLoopMode) ArcoColors.Primary else ArcoColors.TextSecondary, fontWeight = FontWeight.Medium, maxLines = 1, softWrap = false)
                                                }
                                            }
                                            Row(
                                                modifier = Modifier
                                                    .clickable {
                                                        expandedParaSentIdx = if (isParaExpanded) -1 else err.sentenceIndex
                                                    }
                                                    .padding(horizontal = 4.dp, vertical = 2.dp),
                                                verticalAlignment = Alignment.CenterVertically
                                            ) {
                                                Text(if (isParaExpanded) "收起段落" else "原段落", fontSize = 11.sp, color = ArcoColors.Primary, fontWeight = FontWeight.Medium, maxLines = 1, softWrap = false)
                                                Icon(
                                                    if (isParaExpanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                                                    contentDescription = null,
                                                    tint = ArcoColors.Primary,
                                                    modifier = Modifier.size(15.dp)
                                                )
                                            }
                                        }

                                        if (isParaExpanded) {
                                            Box(
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .clip(RoundedCornerShape(6.dp))
                                                    .background(Color.White)
                                                    .border(1.dp, ArcoColors.Border, RoundedCornerShape(6.dp))
                                                    .padding(8.dp)
                                            ) {
                                                Column {
                                                    Text("第 ${err.pageIndex + 1} 段完整原文：", fontSize = 10.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextMuted)
                                                    Spacer(Modifier.height(3.dp))
                                                    Text(paraText, fontSize = 12.sp, lineHeight = 20.sp, color = ArcoColors.TextPrimary)
                                                }
                                            }
                                        }
                                    }

                                    Spacer(Modifier.height(10.dp))
                                    Button(
                                        onClick = {
                                            if (isThisRec) {
                                                val (file, dur) = recorder.stop()
                                                recSentenceIndex = -1
                                                if (file != null) transcribeWav(file, dur, err.sentenceIndex)
                                            } else {
                                                if (!hasAudioPerm()) {
                                                    audioPermLauncher.launch(Manifest.permission.RECORD_AUDIO)
                                                    return@Button
                                                }
                                                discardPendingRetry()
                                                stopAllPlayback()
                                                if (recorder.start(repo.newAudioFile()) { Toast.makeText(context, it, Toast.LENGTH_SHORT).show() }) {
                                                    recSentenceIndex = err.sentenceIndex
                                                }
                                            }
                                        },
                                        modifier = Modifier.fillMaxWidth(),
                                        colors = ButtonDefaults.buttonColors(containerColor = if (isThisRec) ArcoColors.Danger else ArcoColors.Primary),
                                        shape = RoundedCornerShape(6.dp)
                                    ) {
                                        Icon(if (isThisRec) Icons.Rounded.Stop else Icons.Rounded.Mic, contentDescription = null, modifier = Modifier.size(16.dp))
                                        Spacer(Modifier.width(6.dp))
                                        Text(if (isThisRec) "停止并验证 (${formatSec(recordSec)})" else if (isFailedAttempt) "再次录音复读验证此句" else "录音复读验证此句", fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                                    }
                                    Spacer(Modifier.height(6.dp))
                                    OutlinedButton(
                                        onClick = { markErrorManuallyResolved(err.sentenceIndex) },
                                        modifier = Modifier.fillMaxWidth(),
                                        shape = RoundedCornerShape(6.dp),
                                        border = BorderStroke(1.dp, ArcoColors.BorderStrong),
                                        contentPadding = PaddingValues(vertical = 7.dp)
                                    ) {
                                        Icon(Icons.Rounded.Check, contentDescription = null, tint = ArcoColors.Success, modifier = Modifier.size(15.dp))
                                        Spacer(Modifier.width(5.dp))
                                        Text(
                                            "识别偏差 · 我已读对，手动销项",
                                            fontSize = 12.sp,
                                            color = ArcoColors.TextSecondary,
                                            fontWeight = FontWeight.Medium
                                        )
                                    }
                                }
                            }
                        }

                        LoadMoreFooter(
                            shownCount = pagedErrs.list.size,
                            total = pagedErrs.total,
                            hasMore = pagedErrs.hasMore,
                            onLoadMore = { verifyPage++ }
                        )
                    }
                }

                else -> {
                    val rev = remember(article.sessions) { article.sessions.reversed() }
                    val pagedHist = PaginationEngine.paginateList(rev, historyPage, 8, cumulative = true)
                    if (rev.isEmpty()) {
                        ArcoCard {
                            Text("暂无历史训练记录", fontSize = 13.sp, color = ArcoColors.TextMuted)
                        }
                    } else {
                        pagedHist.list.forEach { sess ->
                            ArcoCard {
                                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                                    Text("${sess.mode} · 第${sess.pageIndex + 1}段 · ${sess.accuracy}%", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                    ArcoTag(
                                        if (sess.errorCount == 0) "零错误" else "${sess.errorCount} 处错误",
                                        if (sess.accuracy >= settings.passThreshold) ArcoColors.SuccessLight else ArcoColors.WarningLight,
                                        if (sess.accuracy >= settings.passThreshold) ArcoColors.Success else ArcoColors.Warning
                                    )
                                }
                                Spacer(Modifier.height(6.dp))
                                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                                    Text("${sess.createdAtLabel} · ${sess.durationSec}s · ${sess.wpm}/分", fontSize = 11.sp, color = ArcoColors.TextMuted)
                                    if (sess.audioPath.isNotEmpty() && File(sess.audioPath).exists()) {
                                        Text(
                                            if (playingAudioPath == sess.audioPath) "停止" else "回听录音",
                                            fontSize = 12.sp,
                                            color = ArcoColors.Primary,
                                            fontWeight = FontWeight.SemiBold,
                                            modifier = Modifier.clickable {
                                                if (playingAudioPath == sess.audioPath) {
                                                    player.stop(); playingAudioPath = ""
                                                } else {
                                                    playingAudioPath = sess.audioPath
                                                    player.play(sess.audioPath) { playingAudioPath = "" }
                                                }
                                            }
                                        )
                                    }
                                }
                            }
                        }
                        LoadMoreFooter(
                            shownCount = pagedHist.list.size,
                            total = pagedHist.total,
                            hasMore = pagedHist.hasMore,
                            onLoadMore = { historyPage++ }
                        )
                    }
                }
            }
        }
    }

    if (showDeleteConfirm) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            title = { Text("删除文章", fontWeight = FontWeight.Bold) },
            text = { Text("确定删除《${article.title}》吗？相关朗读录音与错句记录将一并移除，不可恢复。") },
            confirmButton = {
                TextButton(
                    onClick = {
                        showDeleteConfirm = false
                        stopAllPlayback()
                        repo.deleteArticle(article.id)
                        Toast.makeText(context, "已删除文章", Toast.LENGTH_SHORT).show()
                        onBack()
                    }
                ) { Text("确认删除", color = ArcoColors.Danger, fontWeight = FontWeight.SemiBold) }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirm = false }) { Text("取消") }
            }
        )
    }

    pendingRetry?.let { pending ->
        AlertDialog(
            onDismissRequest = { discardPendingRetry() },
            title = { Text("录音转写未完成", fontWeight = FontWeight.Bold) },
            text = { Text("刚才的录音已保留，可以直接重试转写，无需重新朗读。") },
            confirmButton = {
                TextButton(onClick = { transcribeWav(pending.file, pending.durationSec, pending.targetSentenceIdx) }) {
                    Text("重试转写", fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = {
                TextButton(onClick = { discardPendingRetry() }) { Text("放弃", color = ArcoColors.Danger) }
            }
        )
    }

    if (showEditor) {
        ArticleEditorDialog(
            article = article,
            sentencesPerPage = settings.sentencesPerPage,
            passThreshold = settings.passThreshold,
            onDismiss = { showEditor = false },
            onSaved = { updated ->
                showEditor = false
                stopAllPlayback()
                repo.upsertArticle(updated)
                Toast.makeText(context, "文章已更新，进度已按新内容重算", Toast.LENGTH_SHORT).show()
            }
        )
    }
}

/** 转写失败后保留的录音，等待用户重试或放弃 */
private data class PendingTranscribe(val file: File, val durationSec: Int, val targetSentenceIdx: Int)

/** 录音超过该秒数时提示及时停止（DeepSeek ASR 单段上限 120 秒，110 秒起按停顿自动分段上传） */
private const val LONG_RECORD_HINT_SEC = 100

/**
 * 编辑已保存的文章：修改标题、逐段改文字、调序、删除或新增段落。
 * OCR 识别错的字如果只能重新录文，就会被当成标准答案反复判错，所以保存后必须能改。
 */
@Composable
private fun ArticleEditorDialog(
    article: ArticleItem,
    sentencesPerPage: Int,
    passThreshold: Int,
    onDismiss: () -> Unit,
    onSaved: (ArticleItem) -> Unit
) {
    val context = LocalContext.current
    var title by remember { mutableStateOf(article.title) }
    var segments by remember {
        mutableStateOf(
            if (article.pages.size > 1) {
                article.pages.map { it.trim() }.filter { it.isNotEmpty() }
            } else {
                listOf(article.content)
            }
        )
    }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxSize().padding(12.dp),
            shape = RoundedCornerShape(12.dp),
            color = Color.White
        ) {
            Column(modifier = Modifier.fillMaxSize().padding(14.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(modifier = Modifier.weight(1f).padding(end = 8.dp)) {
                        Text("编辑文章", fontSize = 16.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary)
                        Text("保存后朗读进度与错句会按新内容重新归位", fontSize = 11.sp, color = ArcoColors.TextMuted)
                    }
                    TextButton(onClick = onDismiss) { Text("取消") }
                }
                Spacer(Modifier.height(10.dp))
                OutlinedTextField(
                    value = title,
                    onValueChange = { title = it },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    label = { Text("文章标题") }
                )
                Spacer(Modifier.height(10.dp))
                LazyColumn(
                    modifier = Modifier.weight(1f).fillMaxWidth(),
                    verticalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    items(segments.size) { idx ->
                        Column(modifier = Modifier.fillMaxWidth()) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(
                                    "第 ${idx + 1} 段 · ${segments[idx].length} 字",
                                    fontSize = 12.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = ArcoColors.TextSecondary,
                                    modifier = Modifier.weight(1f)
                                )
                                IconButton(
                                    onClick = {
                                        if (idx > 0) {
                                            segments = segments.toMutableList().apply { add(idx - 1, removeAt(idx)) }
                                        }
                                    },
                                    enabled = idx > 0,
                                    modifier = Modifier.size(30.dp)
                                ) {
                                    Icon(
                                        Icons.Rounded.ExpandLess,
                                        contentDescription = "上移本段",
                                        tint = ArcoColors.TextSecondary,
                                        modifier = Modifier.size(18.dp)
                                    )
                                }
                                IconButton(
                                    onClick = {
                                        if (idx < segments.lastIndex) {
                                            segments = segments.toMutableList().apply { add(idx + 1, removeAt(idx)) }
                                        }
                                    },
                                    enabled = idx < segments.lastIndex,
                                    modifier = Modifier.size(30.dp)
                                ) {
                                    Icon(
                                        Icons.Rounded.ExpandMore,
                                        contentDescription = "下移本段",
                                        tint = ArcoColors.TextSecondary,
                                        modifier = Modifier.size(18.dp)
                                    )
                                }
                                IconButton(
                                    onClick = {
                                        if (segments.size > 1) {
                                            segments = segments.filterIndexed { i, _ -> i != idx }
                                        }
                                    },
                                    enabled = segments.size > 1,
                                    modifier = Modifier.size(30.dp)
                                ) {
                                    Icon(
                                        Icons.Rounded.DeleteOutline,
                                        contentDescription = "删除本段",
                                        tint = ArcoColors.Danger,
                                        modifier = Modifier.size(18.dp)
                                    )
                                }
                            }
                            OutlinedTextField(
                                value = segments[idx],
                                onValueChange = { newText ->
                                    segments = segments.toMutableList().apply { set(idx, newText) }
                                },
                                modifier = Modifier.fillMaxWidth().heightIn(min = 96.dp),
                                textStyle = TextStyle(fontSize = 14.sp, lineHeight = 21.sp, color = ArcoColors.TextPrimary)
                            )
                        }
                    }
                    item {
                        OutlinedButton(
                            onClick = { segments = segments + "" },
                            modifier = Modifier.fillMaxWidth(),
                            shape = RoundedCornerShape(6.dp)
                        ) {
                            Icon(Icons.Rounded.Add, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("+ 在末尾新增一段", fontSize = 12.sp)
                        }
                    }
                }
                Spacer(Modifier.height(10.dp))
                Button(
                    onClick = {
                        val updated = PaginationEngine.applyEditedContent(
                            article = article,
                            segments = segments,
                            sentencesPerPage = sentencesPerPage,
                            passThreshold = passThreshold,
                            newTitle = title,
                            nowMs = System.currentTimeMillis()
                        )
                        if (updated == null) {
                            Toast.makeText(context, "至少保留一段有效内容", Toast.LENGTH_SHORT).show()
                        } else {
                            onSaved(updated)
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                    shape = RoundedCornerShape(8.dp)
                ) {
                    Icon(Icons.Rounded.Check, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("保存修改", fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

private fun buildDiffAnnotatedString(diff: ReadingDiffResult) = buildAnnotatedString {
    for (op in diff.ops) {
        val sp = if (op.isEn) " " else ""
        when (op.type) {
            DiffOpType.OK -> withStyle(SpanStyle(color = Color(0xFF007A1C))) {
                append(op.expected); append(sp)
            }
            DiffOpType.HOMOPHONE -> {
                withStyle(
                    SpanStyle(
                        color = ArcoColors.Primary,
                        background = ArcoColors.PrimaryLight,
                        fontWeight = FontWeight.Medium
                    )
                ) {
                    append("${op.expected}(≈${op.actual})")
                }
                append(sp)
            }
            DiffOpType.MISS -> {
                withStyle(
                    SpanStyle(
                        color = ArcoColors.Danger,
                        background = ArcoColors.DangerLight,
                        textDecoration = TextDecoration.LineThrough,
                        fontWeight = FontWeight.SemiBold
                    )
                ) {
                    append(op.expected)
                }
                append(sp)
            }
            DiffOpType.SUB -> {
                withStyle(
                    SpanStyle(
                        color = ArcoColors.Warning,
                        background = ArcoColors.WarningLight,
                        fontWeight = FontWeight.SemiBold
                    )
                ) {
                    append("${op.expected}→${op.actual}")
                }
                append(sp)
            }
            DiffOpType.EXTRA -> {
                withStyle(SpanStyle(color = ArcoColors.Cyan, background = ArcoColors.CyanLight)) {
                    append("+${op.actual}")
                }
                append(sp)
            }
        }
    }
}

@Composable
private fun MiniStatTile(value: String, label: String, color: Color, modifier: Modifier) {
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(8.dp))
            .background(ArcoColors.FillSubtle)
            .padding(vertical = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text(value, fontSize = 16.sp, fontWeight = FontWeight.Bold, color = color)
        Text(label, fontSize = 10.sp, color = ArcoColors.TextMuted)
    }
}

private fun formatSec(sec: Int): String = "%02d:%02d".format(sec / 60, sec % 60)
