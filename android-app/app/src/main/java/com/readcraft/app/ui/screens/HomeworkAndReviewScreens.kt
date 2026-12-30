package com.readcraft.app.ui.screens

import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBack
import androidx.compose.material.icons.rounded.CameraAlt
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.PhotoLibrary
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material.icons.rounded.StarBorder
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.domain.PaginationEngine
import com.readcraft.app.media.ImageFileHelper
import com.readcraft.app.model.HomeworkRecord
import com.readcraft.app.model.LocalDatabaseSnapshot
import com.readcraft.app.model.MistakeEntry
import com.readcraft.app.network.AiClient
import com.readcraft.app.network.HomeworkJsonParser
import com.readcraft.app.ui.components.ArcoCard
import com.readcraft.app.ui.components.ArcoSegmentedBar
import com.readcraft.app.ui.components.ArcoTag
import com.readcraft.app.ui.components.ImageCropperDialog
import com.readcraft.app.ui.components.LoadMoreFooter
import com.readcraft.app.ui.theme.ArcoColors
import kotlinx.coroutines.launch
import java.io.File

@Composable
fun HomeworkHomeScreen(
    snapshot: LocalDatabaseSnapshot,
    repo: LocalStoreRepository,
    aiClient: AiClient,
    onOpenDetail: (String) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var channelIdx by remember { mutableIntStateOf(0) } // 0=vision, 1=ocr_reason
    var selectedSubject by remember { mutableStateOf("自动识别") }
    var isGrading by remember { mutableStateOf(false) }
    var currentPage by remember { mutableIntStateOf(1) }

    var pendingCameraFile by remember { mutableStateOf<File?>(null) }
    var cropSourceFile by remember { mutableStateOf<File?>(null) }
    var deleteTarget by remember { mutableStateOf<HomeworkRecord?>(null) }

    val settings = snapshot.settings
    val vp = aiClient.resolveProfile(settings, settings.routeVision)
    val paged = PaginationEngine.paginateList(snapshot.homeworks, currentPage, settings.listPageSize, cumulative = true)

    fun runGrade(imgFile: File) {
        isGrading = true
        scope.launch {
            val channel = if (channelIdx == 0) "vision" else "ocr_reason"
            runCatching {
                aiClient.gradeHomework(settings, imgFile, channel, selectedSubject)
            }.onSuccess { res ->
                isGrading = false
                val now = System.currentTimeMillis()
                val rec = HomeworkRecord(
                    id = "hw_$now",
                    subject = res.subject,
                    title = res.title,
                    imagePath = imgFile.absolutePath,
                    ocrText = res.ocrText,
                    summary = res.summary,
                    modelUsed = res.modelUsed,
                    createdAt = now,
                    createdAtLabel = LocalStoreRepository.formatTime(now),
                    items = res.items
                )
                repo.upsertHomework(rec)
                currentPage = 1
                Toast.makeText(context, "作业批改完成", Toast.LENGTH_SHORT).show()
                onOpenDetail(rec.id)
            }.onFailure { err ->
                isGrading = false
                Toast.makeText(context, "批改失败：${err.message}", Toast.LENGTH_LONG).show()
            }
        }
    }

    val takePicLauncher = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { ok ->
        val f = pendingCameraFile
        if (ok && f != null && f.exists()) cropSourceFile = f
    }

    val camPermLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) {
            val f = repo.newImageFile("hw_cam")
            pendingCameraFile = f
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", f)
            takePicLauncher.launch(uri)
        } else {
            Toast.makeText(context, "需要相机权限才能拍作业", Toast.LENGTH_SHORT).show()
        }
    }

    val galleryLauncher = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri: Uri? ->
        if (uri != null) {
            val copied = ImageFileHelper.copyUriToFile(context, uri, repo.newImageFile("hw_gal"))
            if (copied != null) cropSourceFile = copied
        }
    }

    fun launchCamera() {
        val granted = ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            val f = repo.newImageFile("hw_cam")
            pendingCameraFile = f
            val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", f)
            takePicLauncher.launch(uri)
        } else {
            camPermLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    Column(modifier = Modifier.fillMaxSize().background(ArcoColors.PageBg)) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(ArcoColors.CardBg)
                .statusBarsPadding()
                .padding(horizontal = 16.dp, vertical = 12.dp)
        ) {
            Text("作业检查", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary)
            Text("拍照框选批改 · 结构化解析 · 本地错题沉淀", fontSize = 13.sp, color = ArcoColors.TextMuted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.Border))

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            item {
                ArcoCard {
                    Text("批改方式", fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.height(8.dp))
                    ArcoSegmentedBar(
                        options = listOf("看图批改（推荐）", "先认字再批改"),
                        selectedIndex = channelIdx,
                        onSelect = { channelIdx = it }
                    )
                    Spacer(Modifier.height(10.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        listOf("自动识别", "数学", "英语", "语文", "物理", "化学").forEach { sub ->
                            val sel = selectedSubject == sub
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(99.dp))
                                    .background(if (sel) ArcoColors.Primary else ArcoColors.CardBg)
                                    .border(0.75.dp, if (sel) ArcoColors.Primary else ArcoColors.Border, RoundedCornerShape(99.dp))
                                    .clickable { selectedSubject = sub }
                                    .padding(horizontal = 13.dp, vertical = 7.dp)
                            ) {
                                Text(sub, fontSize = 13.sp, color = if (sel) Color.White else ArcoColors.TextSecondary, fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal)
                            }
                        }
                    }
                    Spacer(Modifier.height(12.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Button(
                            onClick = { if (!isGrading) launchCamera() },
                            modifier = Modifier.weight(1f).height(46.dp),
                            colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                            shape = RoundedCornerShape(14.dp)
                        ) {
                            Icon(Icons.Rounded.CameraAlt, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(5.dp))
                            Text("拍照批改", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
                        }
                        Button(
                            onClick = { if (!isGrading) galleryLauncher.launch("image/*") },
                            modifier = Modifier.weight(1f).height(46.dp),
                            colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.PrimaryLight, contentColor = ArcoColors.Primary),
                            shape = RoundedCornerShape(14.dp)
                        ) {
                            Icon(Icons.Rounded.PhotoLibrary, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(5.dp))
                            Text("相册选图", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
                        }
                    }

                    if (isGrading) {
                        Spacer(Modifier.height(10.dp))
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                            CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = ArcoColors.Primary)
                            Spacer(Modifier.width(8.dp))
                            Text("正在智能批改作业，请稍候…", fontSize = 14.sp, color = ArcoColors.Primary)
                        }
                    }
                }
            }

            item {
                Text("本地批改历史 (${snapshot.homeworks.size})", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextSecondary)
            }

            if (paged.list.isEmpty()) {
                item {
                    ArcoCard {
                        Column(modifier = Modifier.fillMaxWidth().padding(vertical = 20.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                            Text("暂无作业批改记录", fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                            Text("点击上方「拍照批改」，解析与错题将自动保存在本机", fontSize = 14.sp, color = ArcoColors.TextMuted)
                        }
                    }
                }
            }

            items(paged.list, key = { it.id }) { hw ->
                val rescued = remember(hw) { HomeworkJsonParser.rescueRecordIfNeeded(hw) }
                val okCnt = rescued.items.count { it.status == "CORRECT" }
                val allOk = okCnt == rescued.items.size
                ArcoCard(onClick = { onOpenDetail(hw.id) }) {
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text(rescued.title, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f).padding(end = 8.dp))
                        ArcoTag(
                            "$okCnt/${rescued.items.size} 正确",
                            if (allOk) ArcoColors.SuccessLight else ArcoColors.DangerLight,
                            if (allOk) ArcoColors.Success else ArcoColors.Danger
                        )
                    }
                    Spacer(Modifier.height(6.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        ArcoTag(rescued.subject, ArcoColors.PrimaryLight, ArcoColors.Primary)
                        ArcoTag(rescued.modelUsed)
                    }
                    Spacer(Modifier.height(6.dp))
                    Text(rescued.summary, fontSize = 14.sp, color = ArcoColors.TextSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Spacer(Modifier.height(8.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(hw.createdAtLabel, fontSize = 13.sp, color = ArcoColors.TextMuted)
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(4.dp))
                                    .background(ArcoColors.DangerLight)
                                    .clickable { deleteTarget = hw }
                                    .padding(horizontal = 7.dp, vertical = 3.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Icon(Icons.Rounded.DeleteOutline, contentDescription = "删除", tint = ArcoColors.Danger, modifier = Modifier.size(13.dp))
                                Spacer(Modifier.width(2.dp))
                                Text("删除", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = ArcoColors.Danger)
                            }
                            Text("查看解析 →", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Primary)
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

    cropSourceFile?.let { src ->
        ImageCropperDialog(
            sourceFile = src,
            outputFileProvider = { repo.newImageFile("hw_crop") },
            onCancel = { cropSourceFile = null },
            onConfirm = { cropped ->
                cropSourceFile = null
                runGrade(cropped)
            }
        )
    }

    deleteTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            title = { Text("删除批改记录", fontWeight = FontWeight.Bold) },
            text = { Text("确定删除「${target.title}」吗？该作业关联的复习本错题也会一并移除，操作不可恢复。") },
            confirmButton = {
                TextButton(
                    onClick = {
                        repo.deleteHomework(target.id)
                        deleteTarget = null
                        Toast.makeText(context, "已删除批改记录", Toast.LENGTH_SHORT).show()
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
fun HomeworkDetailScreen(
    record: HomeworkRecord,
    repo: LocalStoreRepository,
    onBack: () -> Unit
) {
    val context = LocalContext.current
    val displayRecord = remember(record) { HomeworkJsonParser.rescueRecordIfNeeded(record) }
    var currentPage by remember(record.id) { mutableIntStateOf(1) }
    var showDeleteConfirm by remember { mutableStateOf(false) }
    val paged = PaginationEngine.paginateList(displayRecord.items, currentPage, 6, cumulative = true)
    val thumb = remember(record.imagePath) {
        if (record.imagePath.isNotEmpty() && File(record.imagePath).exists()) {
            ImageFileHelper.decodeSampledBitmap(File(record.imagePath), 900)
        } else null
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(ArcoColors.PageBg)
            .navigationBarsPadding()
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(ArcoColors.CardBg)
                .statusBarsPadding()
                .padding(horizontal = 8.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.Rounded.ArrowBack, contentDescription = "返回", tint = ArcoColors.TextPrimary)
            }
            Column(modifier = Modifier.weight(1f).padding(end = 6.dp)) {
                Text(displayRecord.title, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text("${displayRecord.subject} · ${displayRecord.modelUsed}", fontSize = 13.sp, color = ArcoColors.TextMuted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            IconButton(onClick = { showDeleteConfirm = true }) {
                Icon(Icons.Rounded.DeleteOutline, contentDescription = "删除记录", tint = ArcoColors.Danger)
            }
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.Border))

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            item {
                ArcoCard {
                    if (thumb != null) {
                        Image(
                            bitmap = thumb.asImageBitmap(),
                            contentDescription = "作业原图",
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(190.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(ArcoColors.FillSubtle),
                            contentScale = ContentScale.Fit
                        )
                        Spacer(Modifier.height(10.dp))
                    }
                    Text(displayRecord.summary, fontSize = 14.sp, color = ArcoColors.TextSecondary, lineHeight = 18.sp)
                }
            }

            itemsIndexed(paged.list, key = { _, it -> it.id }) { idx, item ->
                val borderCol = when (item.status) {
                    "CORRECT" -> ArcoColors.Success
                    "PARTIAL" -> ArcoColors.Warning
                    else -> ArcoColors.Danger
                }
                ArcoCard(borderColor = borderCol) {
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text(item.no, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                        when (item.status) {
                            "CORRECT" -> ArcoTag("正确", ArcoColors.SuccessLight, ArcoColors.Success)
                            "PARTIAL" -> ArcoTag("步骤不完整", ArcoColors.WarningLight, ArcoColors.Warning)
                            else -> ArcoTag("错误", ArcoColors.DangerLight, ArcoColors.Danger)
                        }
                    }
                    Spacer(Modifier.height(6.dp))
                    Text(item.question, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    Spacer(Modifier.height(4.dp))
                    Text("你的作答：${item.userAnswer}", fontSize = 14.sp, color = if (item.status == "CORRECT") ArcoColors.Success else ArcoColors.Danger)
                    Text("参考答案：${item.correctAnswer}", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Success)
                    Spacer(Modifier.height(6.dp))
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(ArcoColors.FillSubtle)
                            .padding(10.dp)
                    ) {
                        Text("解析：${HomeworkJsonParser.sanitizeExplanationForDisplay(item.explanation)}", fontSize = 14.sp, color = ArcoColors.TextPrimary, lineHeight = 18.sp)
                    }
                    Spacer(Modifier.height(8.dp))
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Box(modifier = Modifier.weight(1f).padding(end = 8.dp)) {
                            ArcoTag(item.knowledge)
                        }
                        if (item.status != "CORRECT") {
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(if (item.inMistakeBook) ArcoColors.Primary else ArcoColors.PrimaryLight)
                                    .clickable {
                                        val updatedItems = displayRecord.items.mapIndexed { i, q ->
                                            if (i == idx) q.copy(inMistakeBook = !q.inMistakeBook) else q
                                        }
                                        repo.upsertHomework(displayRecord.copy(items = updatedItems))
                                        Toast.makeText(context, if (!item.inMistakeBook) "已加入复习本" else "已移出复习本", Toast.LENGTH_SHORT).show()
                                    }
                                    .padding(horizontal = 10.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Icon(
                                    if (item.inMistakeBook) Icons.Rounded.Star else Icons.Rounded.StarBorder,
                                    contentDescription = null,
                                    tint = if (item.inMistakeBook) Color.White else ArcoColors.Primary,
                                    modifier = Modifier.size(14.dp)
                                )
                                Spacer(Modifier.width(4.dp))
                                Text(
                                    if (item.inMistakeBook) "已在复习本" else "加入复习本",
                                    fontSize = 13.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = if (item.inMistakeBook) Color.White else ArcoColors.Primary
                                )
                            }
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

    if (showDeleteConfirm) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            title = { Text("删除批改记录", fontWeight = FontWeight.Bold) },
            text = { Text("确定删除「${displayRecord.title}」吗？操作不可恢复。") },
            confirmButton = {
                TextButton(
                    onClick = {
                        showDeleteConfirm = false
                        repo.deleteHomework(record.id)
                        Toast.makeText(context, "已删除批改记录", Toast.LENGTH_SHORT).show()
                        onBack()
                    }
                ) { Text("确认删除", color = ArcoColors.Danger, fontWeight = FontWeight.SemiBold) }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirm = false }) { Text("取消") }
            }
        )
    }
}

@Composable
fun ReviewBookScreen(
    snapshot: LocalDatabaseSnapshot,
    repo: LocalStoreRepository,
    onGoVerifyArticle: (String) -> Unit
) {
    var activeTab by remember { mutableIntStateOf(0) } // 0=reading, 1=homework
    var readingPage by remember { mutableIntStateOf(1) }
    var mistakePage by remember { mutableIntStateOf(1) }
    var subjectFilter by remember { mutableStateOf("全部") }

    val readingGroups = remember(snapshot.articles) {
        snapshot.articles.filter { a -> !a.archived && a.pendingErrors.any { !it.resolved } }
    }
    val allMistakes = remember(snapshot.homeworks) {
        buildList {
            snapshot.homeworks.forEach { hw ->
                hw.items.forEachIndexed { idx, it ->
                    if (it.inMistakeBook) add(MistakeEntry(hw.id, hw.subject, hw.title, idx, it))
                }
            }
        }
    }
    val subjects = remember(allMistakes) { listOf("全部") + allMistakes.map { it.subject }.distinct() }
    val filteredMistakes = remember(allMistakes, subjectFilter) {
        allMistakes.filter { subjectFilter == "全部" || it.subject == subjectFilter }
    }

    val pagedGroups = PaginationEngine.paginateList(readingGroups, readingPage, snapshot.settings.listPageSize, cumulative = true)
    val pagedMistakes = PaginationEngine.paginateList(filteredMistakes, mistakePage, snapshot.settings.listPageSize, cumulative = true)

    Column(modifier = Modifier.fillMaxSize().background(ArcoColors.PageBg)) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(ArcoColors.CardBg)
                .statusBarsPadding()
                .padding(horizontal = 16.dp, vertical = 12.dp)
        ) {
            Text("复习本", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary)
            Text("还要练的句子，和做错的题", fontSize = 13.sp, color = ArcoColors.TextMuted, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Box(modifier = Modifier.fillMaxWidth().background(ArcoColors.CardBg).padding(horizontal = 16.dp, vertical = 6.dp)) {
            ArcoSegmentedBar(
                options = listOf("还要练的句子 (${readingGroups.size})", "错题 (${allMistakes.size})"),
                selectedIndex = activeTab,
                onSelect = { activeTab = it }
            )
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.Border))

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            if (activeTab == 0) {
                if (pagedGroups.list.isEmpty()) {
                    item {
                        ArcoCard {
                            Column(modifier = Modifier.fillMaxWidth().padding(vertical = 22.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                                Icon(Icons.Rounded.CheckCircle, contentDescription = null, tint = ArcoColors.Success, modifier = Modifier.size(34.dp))
                                Spacer(Modifier.height(6.dp))
                                Text("没有要练的句子了", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Success)
                            }
                        }
                    }
                }
                items(pagedGroups.list, key = { it.id }) { art ->
                    val errs = art.pendingErrors.filter { !it.resolved }
                    ArcoCard {
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(art.title, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f).padding(end = 8.dp))
                            ArcoTag("待练 ${errs.size} 句", ArcoColors.WarningLight, ArcoColors.Warning)
                        }
                        Spacer(Modifier.height(8.dp))
                        errs.take(3).forEach { err ->
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(bottom = 6.dp)
                                    .clip(RoundedCornerShape(6.dp))
                                    .background(ArcoColors.WarningLight)
                                    .padding(9.dp)
                            ) {
                                Column {
                                    Text(err.text, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                                    Text("错处：${err.summary}", fontSize = 13.sp, color = ArcoColors.Danger)
                                }
                            }
                        }
                        Button(
                            onClick = { onGoVerifyArticle(art.id) },
                            modifier = Modifier.fillMaxWidth(),
                            colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                            shape = RoundedCornerShape(6.dp)
                        ) {
                            Text("去练这句 →", fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
                if (pagedGroups.total > 0) {
                    item {
                        LoadMoreFooter(pagedGroups.list.size, pagedGroups.total, pagedGroups.hasMore) { readingPage++ }
                    }
                }
            } else {
                item {
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        subjects.forEach { sub ->
                            val sel = subjectFilter == sub
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(99.dp))
                                    .background(if (sel) ArcoColors.Primary else ArcoColors.CardBg)
                                    .border(0.75.dp, if (sel) ArcoColors.Primary else ArcoColors.Border, RoundedCornerShape(99.dp))
                                    .clickable { subjectFilter = sub; mistakePage = 1 }
                                    .padding(horizontal = 13.dp, vertical = 7.dp)
                            ) {
                                Text(sub, fontSize = 13.sp, fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal, color = if (sel) Color.White else ArcoColors.TextSecondary)
                            }
                        }
                    }
                }
                if (pagedMistakes.list.isEmpty()) {
                    item {
                        ArcoCard {
                            Text("暂无收藏的作业错题", fontSize = 13.sp, color = ArcoColors.TextMuted)
                        }
                    }
                }
                items(pagedMistakes.list, key = { it.item.id }) { entry ->
                    ArcoCard(borderColor = if (entry.item.mastered) ArcoColors.Success else ArcoColors.Danger) {
                        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                            Box(modifier = Modifier.weight(1f).padding(end = 8.dp)) {
                                ArcoTag("${entry.subject} · ${entry.item.knowledge}", ArcoColors.PrimaryLight, ArcoColors.Primary)
                            }
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(if (entry.item.mastered) ArcoColors.SuccessLight else ArcoColors.FillSubtle)
                                    .border(1.dp, if (entry.item.mastered) ArcoColors.Success else ArcoColors.BorderStrong, RoundedCornerShape(8.dp))
                                    .clickable {
                                        val hw = snapshot.homeworks.firstOrNull { it.id == entry.homeworkId } ?: return@clickable
                                        val updated = hw.items.mapIndexed { i, q ->
                                            if (i == entry.itemIndex) q.copy(mastered = !q.mastered) else q
                                        }
                                        repo.upsertHomework(hw.copy(items = updated))
                                    }
                                    .padding(horizontal = 10.dp, vertical = 6.dp)
                            ) {
                                Text(
                                    if (entry.item.mastered) "已掌握" else "标记已掌握",
                                    fontSize = 13.sp,
                                    color = if (entry.item.mastered) ArcoColors.Success else ArcoColors.TextSecondary,
                                    fontWeight = FontWeight.SemiBold
                                )
                            }
                        }
                        Spacer(Modifier.height(6.dp))
                        Text(entry.item.question, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                        Text("原错答：${entry.item.userAnswer}", fontSize = 14.sp, color = ArcoColors.Danger)
                        Text("正确解：${entry.item.correctAnswer}", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Success)
                        Spacer(Modifier.height(4.dp))
                        Text(HomeworkJsonParser.sanitizeExplanationForDisplay(entry.item.explanation), fontSize = 14.sp, color = ArcoColors.TextSecondary, lineHeight = 18.sp)
                    }
                }
                if (pagedMistakes.total > 0) {
                    item {
                        LoadMoreFooter(pagedMistakes.list.size, pagedMistakes.total, pagedMistakes.hasMore) { mistakePage++ }
                    }
                }
            }
        }
    }
}
