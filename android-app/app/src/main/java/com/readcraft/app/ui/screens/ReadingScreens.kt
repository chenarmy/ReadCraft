package com.readcraft.app.ui.screens

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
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
import androidx.compose.material.icons.rounded.CloudDownload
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
import com.readcraft.app.domain.PdfImportEngine
import com.readcraft.app.domain.ReadingDiffEngine
import com.readcraft.app.domain.ReadingLoad
import com.readcraft.app.domain.RecitationLibrary
import com.readcraft.app.media.ImageFileHelper
import com.readcraft.app.model.AppSettings
import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.DiffOpType
import com.readcraft.app.model.LocalDatabaseSnapshot
import com.readcraft.app.model.PdfImportTask
import com.readcraft.app.model.ReadingDiffResult
import com.readcraft.app.model.ReadingSession
import com.readcraft.app.model.RecitationItem
import com.readcraft.app.network.AiClient
import com.readcraft.app.pdf.PdfImportQueue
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
fun ArticleCaptureScreen(
    repo: LocalStoreRepository,
    aiClient: AiClient,
    settings: AppSettings,
    appendToArticle: ArticleItem?,
    openLibrary: Boolean = false,
    onBack: () -> Unit,
    onSaved: (String, Int) -> Unit,
    onOpenPdfImport: (String) -> Unit = {},
    onOpenRemoteCatalog: () -> Unit = {}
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
    var showLibrary by remember { mutableStateOf(openLibrary) }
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
                    "识别完成，现在是第 ${updated.size} 段"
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
                    "识别完成，共 ${updated.size} 段"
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
        "ds_ocr_layout" -> "拍照识别（保留版面）"
        "vision" -> "看图识别"
        else -> "拍照识别"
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

    val notificationPermLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }

    /** 选了 PDF：不直接整本塞进编辑框，而是建一个后台任务，先识别文字再拆成一篇篇课文 */
    fun startPdfImport(uri: Uri, displayName: String) {
        if (settings.deepseek.apiKey.isBlank()) {
            Toast.makeText(context, "请先在「家长中心」里填好识别服务的 API Key", Toast.LENGTH_LONG).show()
            return
        }
        val dir = File(context.filesDir, "pdf_imports").apply { mkdirs() }
        val dest = File(dir, "pdf_${System.currentTimeMillis()}.pdf")
        val ok = runCatching {
            context.contentResolver.openInputStream(uri)?.use { input ->
                dest.outputStream().use { output -> input.copyTo(output) }
            }
            dest.length() > 0
        }.getOrDefault(false)
        if (!ok) {
            Toast.makeText(context, "读取 PDF 失败，请换一份文件再试", Toast.LENGTH_LONG).show()
            return
        }
        val now = System.currentTimeMillis()
        val task = PdfImportTask(
            id = "pdf_$now",
            fileName = displayName.ifBlank { "教材.pdf" },
            filePath = dest.absolutePath,
            tag = PdfImportEngine.tagFromFileName(displayName),
            status = "pending",
            createdAt = now,
            updatedAt = now
        )
        repo.upsertPdfImportTask(task)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            notificationPermLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        PdfImportQueue.kick()
        onOpenPdfImport(task.id)
    }

    val docLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri: Uri? ->
        if (uri != null) {
            val name = queryDisplayName(context, uri)
            val mime = context.contentResolver.getType(uri).orEmpty()
            val isPdf = name.lowercase().endsWith(".pdf") || mime.lowercase().contains("pdf")
            if (appendToArticle == null && isPdf) {
                startPdfImport(uri, name)
            } else {
                val copied = ImageFileHelper.copyUriToFile(context, uri, File(context.cacheDir, "doc_${System.currentTimeMillis()}.pdf"))
                if (copied != null) {
                    recognizeFile(copied, isDoc = true)
                }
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
                .background(ArcoColors.CardBg)
                .statusBarsPadding()
                .padding(horizontal = 8.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.Rounded.ArrowBack, contentDescription = "返回", tint = ArcoColors.TextPrimary)
            }
            Text(
                if (appendToArticle != null) "追加一段" else "添加篇目",
                fontSize = 17.sp,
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
                .padding(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            if (appendToArticle != null) {
                ArcoCard(borderColor = ArcoColors.PrimaryBorder, containerColor = ArcoColors.PrimaryLight) {
                    Text("续录：追加到《${appendToArticle.title}》", fontSize = 15.sp, fontWeight = FontWeight.Bold, color = ArcoColors.Primary)
                    Text("新内容会接在原文后面，朗读记录都保留。", fontSize = 13.sp, lineHeight = 19.sp, color = ArcoColors.TextSecondary)
                }
            }

            ArcoCard {
                Text("从哪里来？", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CaptureActionTile(
                        icon = Icons.Rounded.MenuBook,
                        label = "背诵库",
                        modifier = Modifier.weight(1f),
                        onClick = { showLibrary = true }
                    )
                    CaptureActionTile(
                        icon = Icons.Rounded.Audiotrack,
                        label = "音频转文字",
                        modifier = Modifier.weight(1f),
                        onClick = { audioLauncher.launch(AUDIO_PICK_MIME_TYPES) }
                    )
                    CaptureActionTile(
                        icon = Icons.Rounded.CloudDownload,
                        label = "网络目录",
                        modifier = Modifier.weight(1f),
                        onClick = onOpenRemoteCatalog
                    )
                }
                if (audioBusy) {
                    Spacer(Modifier.height(8.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp, color = ArcoColors.Primary)
                        Spacer(Modifier.width(6.dp))
                        Text(audioStatus, fontSize = 14.sp, color = ArcoColors.Primary)
                    }
                }
                Spacer(Modifier.height(8.dp))
                Text(
                    "背诵库里有古诗文、名著、散文、作文和英语名篇。教材音频可以转成文字，存进「我的文库」反复用。内容只存在这台设备上。",
                    fontSize = 13.sp,
                    color = ArcoColors.TextMuted,
                    lineHeight = 19.sp
                )
            }

            // PDF 识别任务：选了教材 PDF 后在这里显示进度，点进去可以勾选要导入的课文
            val pdfTasks = repoState.value.pdfImports
            if (pdfTasks.isNotEmpty()) {
                ArcoCard {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("PDF 识别任务", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                        Spacer(Modifier.weight(1f))
                        val active = pdfTasks.count { it.status in setOf("downloading", "pending", "ocr", "splitting") }
                        Text(
                            if (active > 0) "$active 个进行中" else "都可以查看了",
                            fontSize = 13.sp,
                            color = if (active > 0) ArcoColors.Primary else ArcoColors.TextMuted
                        )
                    }
                    Spacer(Modifier.height(6.dp))
                    pdfTasks.take(3).forEach { task ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(8.dp))
                                .clickable { onOpenPdfImport(task.id) }
                                .padding(vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    task.fileName,
                                    fontSize = 14.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = ArcoColors.TextPrimary,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(
                                    PdfImportEngine.taskStatusLabel(task),
                                    fontSize = 13.sp,
                                    color = if (task.status == "failed") ArcoColors.Danger else ArcoColors.TextSecondary
                                )
                            }
                            Spacer(Modifier.width(8.dp))
                            if (task.status in setOf("downloading", "pending", "ocr", "splitting")) {
                                CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp, color = ArcoColors.Primary)
                            } else {
                                Text("查看", fontSize = 13.sp, color = ArcoColors.Primary)
                            }
                        }
                    }
                }
            }

            ArcoCard {
                Text("拍照或粘贴", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    CaptureActionTile(
                        icon = Icons.Rounded.CameraAlt,
                        label = if (segments.isEmpty()) "拍照" else "再拍一张",
                        modifier = Modifier.weight(1f),
                        onClick = { launchCamera() }
                    )
                    CaptureActionTile(
                        icon = Icons.Rounded.PhotoLibrary,
                        label = "相册",
                        modifier = Modifier.weight(1f),
                        onClick = { galleryLauncher.launch("image/*") }
                    )
                    CaptureActionTile(
                        icon = Icons.Rounded.Description,
                        label = "文档",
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
                        Text("同一张图再框一块", fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    }
                }

                var showAdvanced by remember { mutableStateOf(false) }
                Text(
                    if (showAdvanced) "收起高级设置" else "高级设置",
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    color = ArcoColors.TextSecondary,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable { showAdvanced = !showAdvanced }
                        .padding(vertical = 14.dp)
                )
                if (showAdvanced) {
                    Text("识别方式", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = ArcoColors.TextSecondary)
                    Spacer(Modifier.height(6.dp))
                    listOf(
                        "ds_ocr_text" to "只认文字（推荐）",
                        "ds_ocr_layout" to "保留版面（多栏、表格）",
                        "vision" to "看图识别（手写、模糊）"
                    ).forEach { (key, label) ->
                        val sel = engineMode == key
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(bottom = 8.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(if (sel) ArcoColors.PrimaryLight else ArcoColors.FillSubtle)
                                .border(1.dp, if (sel) ArcoColors.Primary else ArcoColors.Border, RoundedCornerShape(12.dp))
                                .clickable { engineMode = key }
                                .padding(horizontal = 14.dp, vertical = 14.dp)
                        ) {
                            Text(label, fontSize = 14.sp, fontWeight = if (sel) FontWeight.SemiBold else FontWeight.Normal, color = ArcoColors.TextPrimary)
                        }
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
                        Text("正在识别…", fontSize = 14.sp, color = ArcoColors.Primary)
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
                        Text("已录 ${segments.size} 段", fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                        ArcoTag("总字数 ${content.length}", ArcoColors.PrimaryLight, ArcoColors.Primary)
                    }
                    if (segments.size > 1) {
                        Spacer(Modifier.height(8.dp))
                        PageSwitcherBar(
                            page = editingPage,
                            totalPages = segments.size,
                            subtitle = "左右切换，逐段校对",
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
                        ) { Text("↑ 上移", fontSize = 13.sp, maxLines = 1, softWrap = false) }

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
                        ) { Text("↓ 下移", fontSize = 13.sp, maxLines = 1, softWrap = false) }

                        OutlinedButton(
                            onClick = {
                                val updated = segments + ""
                                segments = updated
                                editingPage = updated.size
                            },
                            modifier = Modifier.weight(1f).height(34.dp),
                            shape = RoundedCornerShape(6.dp),
                            contentPadding = PaddingValues(horizontal = 4.dp, vertical = 0.dp)
                        ) { Text("+ 加段", fontSize = 13.sp, maxLines = 1, softWrap = false) }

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
                        ) { Text("删除", fontSize = 13.sp, maxLines = 1, softWrap = false) }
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
                        label = { Text("第 $editingPage 段", fontSize = 13.sp) }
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
                    Text(if (appendToArticle != null) "追加的内容" else "这篇的信息", fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                    if (content.isNotBlank()) {
                        Text(
                            "按空行拆段",
                            fontSize = 14.sp,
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
                        label = { Text("标题") }
                    )
                    Spacer(Modifier.height(8.dp))
                    Text("文章语种", fontSize = 13.sp, color = ArcoColors.TextSecondary)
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
                        label = { Text("分类（比如：古诗文、英语课本）") }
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
                            Text("同时存入「我的文库」，以后可以反复导入", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                            Text("内容只存在这台设备上", fontSize = 13.sp, color = ArcoColors.TextMuted)
                        }
                    }
                }

                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = content,
                    onValueChange = { content = it },
                    modifier = Modifier.fillMaxWidth().height(150.dp),
                    label = { Text("全文（可以直接粘贴，空行分段）") }
                )

                Spacer(Modifier.height(14.dp))
                Button(
                    onClick = {
                        val cleanSegs = (if (segments.isNotEmpty()) segments else PaginationEngine.splitByBlankLine(content))
                            .map { it.trim() }.filter { it.isNotEmpty() }
                        val finalContent = if (cleanSegs.isNotEmpty()) PaginationEngine.mergeSegments(cleanSegs) else content.trim()
                        if (finalContent.isEmpty()) {
                            Toast.makeText(context, "先加一点内容再保存", Toast.LENGTH_SHORT).show()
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
                        if (appendToArticle != null) "追加到这篇文章" else "保存并开始背诵",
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
        Text(label, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
    }
}

/**
 * 编辑已保存的文章：修改标题、逐段改文字、调序、删除或新增段落。
 * OCR 识别错的字如果只能重新录文，就会被当成标准答案反复判错，所以保存后必须能改。
 */
@Composable
internal fun ArticleEditorDialog(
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
                        Text("保存后朗读进度与错句会按新内容重新归位", fontSize = 13.sp, color = ArcoColors.TextMuted)
                    }
                    TextButton(onClick = onDismiss) { Text("取消") }
                }
                Spacer(Modifier.height(10.dp))
                OutlinedTextField(
                    value = title,
                    onValueChange = { title = it },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    label = { Text("标题") }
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
                                    fontSize = 14.sp,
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
                            Text("+ 在末尾新增一段", fontSize = 14.sp)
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

/**
 * 逐字对照的富文本。分词时标点和换行被丢掉了，直接把词拼起来会变成「床前明月光疑是地上霜」，
 * 所以传入 [sourceText]（原文）时，按顺序把每个词前面的标点、空格、换行原样抄回来，读起来和原文一样。
 */
internal fun buildDiffAnnotatedString(diff: ReadingDiffResult, sourceText: String? = null) = buildAnnotatedString {
    val src = sourceText.orEmpty()
    var cursor = 0
    for (op in diff.ops) {
        if (src.isNotEmpty() && op.expected.isNotEmpty()) {
            val idx = src.indexOf(op.expected, cursor)
            if (idx >= 0) {
                if (idx > cursor) append(src.substring(cursor, idx))
                cursor = idx + op.expected.length
            }
        }
        val sp = if (op.isEn && src.isEmpty()) " " else ""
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
    // 最后一个词后面的标点、换行也原样保留
    if (cursor < src.length) append(src.substring(cursor))
}

internal fun formatSec(sec: Int): String = "%02d:%02d".format(sec / 60, sec % 60)
