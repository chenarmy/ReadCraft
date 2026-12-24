package com.readcraft.app.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.CloudDownload
import androidx.compose.material.icons.rounded.DeleteOutline
import androidx.compose.material.icons.rounded.Folder
import androidx.compose.material.icons.rounded.PictureAsPdf
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.data.RemoteCatalogRepository
import com.readcraft.app.domain.PdfImportEngine
import com.readcraft.app.domain.RemoteCatalogEngine
import com.readcraft.app.domain.RemoteCatalogEngine.ItemState
import com.readcraft.app.domain.RemoteCatalogItem
import com.readcraft.app.domain.RemoteCatalogListing
import com.readcraft.app.model.PdfImportTask
import com.readcraft.app.model.RemoteCatalogSource
import com.readcraft.app.pdf.PdfImportQueue
import com.readcraft.app.ui.components.ArcoCard
import com.readcraft.app.ui.components.ArcoTag
import com.readcraft.app.ui.theme.ArcoColors
import kotlinx.coroutines.launch
import java.io.File

/**
 * 网络目录：用户自己添加 GitHub 目录或 JSON 索引，挑教材 PDF 下载到本机，再识别成课文。
 * 下载在后台进行，下载过一份就自动标记「已下载」，以后点它不再下载，而是识别课文或查看结果。
 */
@Composable
fun RemoteCatalogScreen(
    repo: LocalStoreRepository,
    onBack: () -> Unit,
    onOpenPdfImport: (String) -> Unit
) {
    val scope = rememberCoroutineScope()
    val snapshot by repo.state.collectAsState()
    val sources = snapshot.remoteCatalogs
    val pdfTasks = snapshot.pdfImports
    val downloadProgress by RemoteCatalogRepository.progress.collectAsState()
    val activeDownloads by RemoteCatalogRepository.active.collectAsState()

    var selectedSource by remember { mutableStateOf<RemoteCatalogSource?>(null) }
    var history by remember { mutableStateOf<List<RemoteCatalogListing>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    var showAdd by remember { mutableStateOf(false) }
    var addUrl by remember { mutableStateOf("") }
    var addName by remember { mutableStateOf("") }
    var addError by remember { mutableStateOf("") }
    var adding by remember { mutableStateOf(false) }
    // 点了哪一份 PDF（弹窗内容按它处在哪一步决定）；actionError 是弹窗里的操作失败提示
    var dialogItem by remember { mutableStateOf<RemoteCatalogItem?>(null) }
    var actionError by remember { mutableStateOf("") }

    // 下载在页面之外进行；页面在显示时，下载并识别的任务下载完直接打开任务页
    DisposableEffect(Unit) {
        RemoteCatalogRepository.pageVisible = true
        onDispose {
            RemoteCatalogRepository.pageVisible = false
            RemoteCatalogRepository.onDownloadFinished = null
        }
    }
    RemoteCatalogRepository.onDownloadFinished = onOpenPdfImport

    fun openSource(source: RemoteCatalogSource) {
        selectedSource = source
        history = emptyList()
        error = ""
        loading = true
        scope.launch {
            runCatching { RemoteCatalogRepository.fetch(source) }
                .onSuccess { history = listOf(it) }
                .onFailure { error = it.message ?: "读取目录失败，请稍后再试。" }
            loading = false
        }
    }

    fun openDir(item: RemoteCatalogItem) {
        loading = true
        error = ""
        scope.launch {
            runCatching { RemoteCatalogRepository.fetchUrl(item.url, item.name) }
                .onSuccess { history = history + it }
                .onFailure { error = it.message ?: "读取子目录失败，请稍后再试。" }
            loading = false
        }
    }

    fun goBack() {
        if (history.size > 1) {
            history = history.dropLast(1)
        } else if (selectedSource != null) {
            selectedSource = null
            history = emptyList()
            error = ""
        } else {
            onBack()
        }
    }

    BackHandler(enabled = selectedSource != null) { goBack() }

    /** 开始下载；目录里已知大小的先拦下超限的。「下载并识别」要先填好 API Key，没填时提示（仍可选「仅下载」） */
    fun beginDownload(item: RemoteCatalogItem, startAfterDownload: Boolean): Boolean {
        if (item.size > RemoteCatalogRepository.MAX_PDF_BYTES) {
            actionError = "这个 PDF 超过 100 MB，识别服务一次处理不了，请换一份更小的。"
            return false
        }
        if (startAfterDownload && snapshot.settings.deepseek.apiKey.isBlank()) {
            actionError = "请先在「家长中心」里填好识别服务的 API Key，再下载识别。"
            return false
        }
        RemoteCatalogRepository.enqueueDownload(item, startAfterDownload)
        actionError = ""
        return true
    }

    /** 已下载的 PDF 开始识别；文件一直在本机，没填 Key 时提示去填，不用重新下载 */
    fun beginRecognition(task: PdfImportTask): Boolean {
        if (snapshot.settings.deepseek.apiKey.isBlank()) {
            actionError = "请先在「家长中心」里填好识别服务的 API Key，再开始识别。PDF 已经下载好了，不用重新下载。"
            return false
        }
        PdfImportQueue.startRecognition(task.id)
        actionError = ""
        return true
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
            IconButton(onClick = { goBack() }) {
                Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "返回", tint = ArcoColors.TextPrimary)
            }
            Column(modifier = Modifier.weight(1f)) {
                Text("网络目录", fontSize = 16.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary)
                Text(
                    selectedSource?.title ?: "从你添加的目录里挑教材 PDF",
                    fontSize = 12.sp,
                    color = ArcoColors.TextSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            TextButton(onClick = { showAdd = true; addError = "" }) {
                Icon(Icons.Rounded.Add, contentDescription = null, modifier = Modifier.size(18.dp), tint = ArcoColors.Primary)
                Spacer(Modifier.width(2.dp))
                Text("添加目录", fontSize = 14.sp, color = ArcoColors.Primary)
            }
        }

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = androidx.compose.foundation.layout.PaddingValues(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)
        ) {
            if (error.isNotBlank()) {
                item {
                    ArcoCard(containerColor = ArcoColors.DangerLight) {
                        Text(error, fontSize = 14.sp, color = ArcoColors.Danger)
                        if (selectedSource != null) {
                            Spacer(Modifier.height(8.dp))
                            OutlinedButton(onClick = {
                                error = ""
                                history.lastOrNull()?.let { listing ->
                                    loading = true
                                    scope.launch {
                                        runCatching { RemoteCatalogRepository.fetchUrl(listing.sourceUrl, listing.title) }
                                            .onSuccess { history = history.dropLast(1) + it }
                                            .onFailure { error = it.message ?: "读取失败，请稍后再试。" }
                                        loading = false
                                    }
                                }
                            }) { Text("重试") }
                        }
                    }
                }
            }

            // 正在进行的下载（不管在哪个目录里点的）：文件名和百分比；下载在后台进行，离开这个页面也不停
            val downloadingTasks = pdfTasks.filter { it.status == "downloading" }
            items(downloadingTasks, key = { "dl_" + it.id }) { task ->
                val isActive = task.id in activeDownloads
                val percent = if (isActive) (downloadProgress[task.id] ?: task.progressCurrent) else task.progressCurrent
                ArcoCard(containerColor = ArcoColors.PrimaryLight) {
                    Text(
                        if (isActive) "正在下载《${task.fileName}》… $percent%" else "《${task.fileName}》下载中断了，马上重试…",
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = ArcoColors.Primary,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                    Spacer(Modifier.height(8.dp))
                    LinearProgressIndicator(
                        progress = { percent / 100f },
                        modifier = Modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(99.dp)),
                        color = ArcoColors.Primary,
                        trackColor = ArcoColors.Primary.copy(alpha = 0.18f)
                    )
                    Spacer(Modifier.height(4.dp))
                    Text(
                        if (task.startAfterDownload) "下载完会自动开始识别课文，可以离开这个页面。"
                        else "下载在后台进行，完成后标记「已下载」，可以离开这个页面。",
                        fontSize = 13.sp,
                        color = ArcoColors.TextSecondary
                    )
                }
            }

            if (selectedSource == null) {
                item {
                    ArcoCard {
                        Text("从目录里挑教材", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                        Spacer(Modifier.height(6.dp))
                        Text(
                            "可以添加 GitHub 仓库目录，或一个列出 PDF 的 JSON 索引。点一本教材下载，下载过一次就会标记「已下载」，以后不用重复下载，随时可以识别成一篇篇课文。目录只保存在这台设备上。",
                            fontSize = 13.sp,
                            lineHeight = 19.sp,
                            color = ArcoColors.TextSecondary
                        )
                        Spacer(Modifier.height(6.dp))
                        Text(
                            "只添加你有权使用的目录；App 不内置教材，下载内容由第三方提供。",
                            fontSize = 12.sp,
                            lineHeight = 18.sp,
                            color = ArcoColors.TextMuted
                        )
                    }
                }
                if (sources.isEmpty()) {
                    item {
                        ArcoCard {
                            Text("还没有目录", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextSecondary)
                            Spacer(Modifier.height(8.dp))
                            Button(
                                onClick = { showAdd = true; addError = "" },
                                colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                                shape = RoundedCornerShape(10.dp)
                            ) { Text("添加第一个目录") }
                        }
                    }
                } else {
                    items(sources, key = { it.id }) { source ->
                        ArcoCard(onClick = { openSource(source) }) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Rounded.CloudDownload, contentDescription = null, tint = ArcoColors.Primary, modifier = Modifier.size(22.dp))
                                Spacer(Modifier.width(10.dp))
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(source.title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text(source.url, fontSize = 12.sp, color = ArcoColors.TextMuted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                                Spacer(Modifier.width(8.dp))
                                IconButton(onClick = { repo.deleteRemoteCatalog(source.id) }) {
                                    Icon(Icons.Rounded.DeleteOutline, contentDescription = "删除目录", tint = ArcoColors.TextMuted, modifier = Modifier.size(20.dp))
                                }
                            }
                        }
                    }
                }
            } else if (loading) {
                item {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(vertical = 40.dp),
                        horizontalArrangement = Arrangement.Center,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        CircularProgressIndicator(modifier = Modifier.size(22.dp), strokeWidth = 2.dp, color = ArcoColors.Primary)
                        Spacer(Modifier.width(10.dp))
                        Text("正在读取目录…", fontSize = 14.sp, color = ArcoColors.TextSecondary)
                    }
                }
            } else {
                val listing = history.lastOrNull()
                if (listing != null) {
                    val dirs = listing.items.filter { it.kind == "dir" }.sortedBy { it.name }
                    val pdfs = listing.items.filter { it.kind == "pdf" }.sortedBy { it.name }
                    val itemStates = pdfs.associateWith { item ->
                        val task = RemoteCatalogEngine.findItemTask(pdfTasks, item)
                        task to RemoteCatalogEngine.itemState(task, RemoteCatalogRepository.pdfFileExists(task))
                    }
                    val downloadedCount = itemStates.values.count { RemoteCatalogEngine.isDownloaded(it.second) }
                    item {
                        Row(verticalAlignment = Alignment.Top) {
                            Text(
                                history.joinToString(" / ") { it.title.ifBlank { "目录" } },
                                fontSize = 12.sp,
                                lineHeight = 18.sp,
                                color = ArcoColors.TextMuted,
                                modifier = Modifier.weight(1f),
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis
                            )
                            Spacer(Modifier.width(8.dp))
                            if (downloadedCount > 0) {
                                Text(
                                    "已下载 $downloadedCount/${pdfs.size}",
                                    fontSize = 12.sp,
                                    lineHeight = 18.sp,
                                    fontWeight = FontWeight.Medium,
                                    color = ArcoColors.Success,
                                    maxLines = 1,
                                    softWrap = false
                                )
                            }
                        }
                    }
                    if (dirs.isEmpty() && pdfs.isEmpty()) {
                        item {
                            ArcoCard {
                                Text("这个目录里没有 PDF", fontSize = 14.sp, color = ArcoColors.TextSecondary)
                                Text("可以进别的子目录看看，或者换一个目录地址。", fontSize = 13.sp, color = ArcoColors.TextMuted)
                            }
                        }
                    }
                    items(dirs, key = { "d_" + it.url }) { item ->
                        ArcoCard(onClick = { openDir(item) }) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Rounded.Folder, contentDescription = null, tint = ArcoColors.Primary, modifier = Modifier.size(22.dp))
                                Spacer(Modifier.width(10.dp))
                                Text(item.name, fontSize = 15.sp, fontWeight = FontWeight.Medium, color = ArcoColors.TextPrimary, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Spacer(Modifier.width(8.dp))
                                Text("›", fontSize = 20.sp, color = ArcoColors.TextMuted)
                            }
                        }
                    }
                    items(pdfs, key = { "f_" + it.url }) { item ->
                        val (task, state) = itemStates[item] ?: (null to ItemState.NOT_DOWNLOADED)
                        // 正在联网下载才算「下载中」；等着自动重试的那几秒显示「等待下载」
                        val isActive = task != null && task.id in activeDownloads
                        val percent = task?.let { t ->
                            if (t.id in activeDownloads) (downloadProgress[t.id] ?: t.progressCurrent) else t.progressCurrent
                        } ?: 0
                        ArcoCard(onClick = { actionError = ""; dialogItem = item }) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Rounded.PictureAsPdf, contentDescription = null, tint = ArcoColors.Primary, modifier = Modifier.size(22.dp))
                                Spacer(Modifier.width(10.dp))
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(
                                        item.name,
                                        fontSize = 15.sp,
                                        fontWeight = FontWeight.Medium,
                                        color = ArcoColors.TextPrimary,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                    val detail = remoteItemDetail(item, task, state, percent, isActive)
                                    if (detail.isNotBlank()) {
                                        Text(
                                            detail,
                                            fontSize = 12.sp,
                                            lineHeight = 17.sp,
                                            color = if (state == ItemState.DOWNLOAD_FAILED || state == ItemState.RECOGNIZE_FAILED) ArcoColors.Danger else ArcoColors.TextMuted,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis
                                        )
                                    }
                                }
                                Spacer(Modifier.width(8.dp))
                                RemoteItemBadge(state, percent, isActive)
                            }
                        }
                    }
                }
            }
        }
    }

    if (showAdd) {
        AlertDialog(
            onDismissRequest = { if (!adding) showAdd = false },
            title = { Text("添加目录") },
            text = {
                Column {
                    Text(
                        "粘贴 GitHub 仓库目录地址，或一个列出 PDF 的 JSON 索引地址。",
                        fontSize = 13.sp,
                        color = ArcoColors.TextSecondary
                    )
                    Spacer(Modifier.height(10.dp))
                    OutlinedTextField(
                        value = addUrl,
                        onValueChange = { addUrl = it; addError = "" },
                        modifier = Modifier.fillMaxWidth(),
                        label = { Text("目录地址") },
                        singleLine = true,
                        enabled = !adding
                    )
                    Spacer(Modifier.height(8.dp))
                    OutlinedTextField(
                        value = addName,
                        onValueChange = { addName = it },
                        modifier = Modifier.fillMaxWidth(),
                        label = { Text("显示名称（可不填）") },
                        singleLine = true,
                        enabled = !adding
                    )
                    if (addError.isNotBlank()) {
                        Spacer(Modifier.height(8.dp))
                        Text(addError, fontSize = 13.sp, color = ArcoColors.Danger)
                    }
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !adding && addUrl.isNotBlank(),
                    onClick = {
                        adding = true
                        addError = ""
                        scope.launch {
                            runCatching { RemoteCatalogRepository.fetchUrl(addUrl, addName) }
                                .onSuccess { listing ->
                                    val now = System.currentTimeMillis()
                                    val source = RemoteCatalogSource(
                                        id = "catalog_$now",
                                        title = addName.trim().ifBlank { listing.title.ifBlank { RemoteCatalogEngine.hostOf(addUrl) } },
                                        url = addUrl.trim(),
                                        createdAt = now
                                    )
                                    repo.upsertRemoteCatalog(source)
                                    selectedSource = source
                                    history = listOf(listing)
                                    showAdd = false
                                    addUrl = ""
                                    addName = ""
                                }
                                .onFailure { addError = it.message ?: "读取目录失败，请检查地址。" }
                            adding = false
                        }
                    }
                ) {
                    if (adding) CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp) else Text("添加")
                }
            },
            dismissButton = { TextButton(onClick = { if (!adding) showAdd = false }) { Text("取消") } }
        )
    }

    // 点了一份 PDF：没下载过的是「下载教材」，其余按处在哪一步给出识别 / 查看 / 重试 / 重新下载
    dialogItem?.let { item ->
        val task = RemoteCatalogEngine.findItemTask(pdfTasks, item)
        val state = RemoteCatalogEngine.itemState(task, RemoteCatalogRepository.pdfFileExists(task))
        val percent = task?.let { downloadProgress[it.id] } ?: (task?.progressCurrent ?: 0)
        val name = "《${item.name}》"
        val size = RemoteCatalogEngine.displaySize(item.size)
        val close = { dialogItem = null; actionError = "" }
        if (state == ItemState.NOT_DOWNLOADED) {
            AlertDialog(
                onDismissRequest = close,
                title = { Text("下载教材") },
                text = {
                    Column {
                        Text(
                            "$name${if (size.isNotBlank()) " $size" else ""}\n下载在后台进行，完成后标记「已下载」，以后不用重复下载。\n「下载并识别」会在下载完自动识别整本文字，再拆成一篇篇课文（识别文字按页计费）。",
                            fontSize = 14.sp,
                            lineHeight = 21.sp
                        )
                        if (actionError.isNotBlank()) {
                            Spacer(Modifier.height(8.dp))
                            Text(actionError, fontSize = 13.sp, lineHeight = 19.sp, color = ArcoColors.Danger)
                        }
                    }
                },
                confirmButton = {
                    TextButton(onClick = { if (beginDownload(item, true)) close() }) { Text("下载并识别", color = ArcoColors.Primary) }
                },
                dismissButton = {
                    Row {
                        TextButton(onClick = close) { Text("取消") }
                        TextButton(onClick = { if (beginDownload(item, false)) close() }) { Text("仅下载", color = ArcoColors.Primary) }
                    }
                }
            )
        } else {
            val (title, text) = when (state) {
                ItemState.DOWNLOADING ->
                    "正在下载" to "$name 正在后台下载（$percent%），完成后会标记「已下载」。可以离开这个页面，也可以切到后台。"
                ItemState.DOWNLOADED ->
                    "已经下载过" to "$name 已经下载到这台设备，不用重复下载。\n接下来识别整本文字、拆成一篇篇课文（识别文字按页计费）。"
                ItemState.RECOGNIZING ->
                    "正在识别" to "$name 正在识别课文，可以离开这个页面。"
                ItemState.RECOGNIZED ->
                    "已经识别过" to "$name ${PdfImportEngine.taskStatusLabel(task ?: return@let)}。"
                ItemState.RECOGNIZE_FAILED ->
                    "识别没有完成" to "$name ${RemoteCatalogEngine.recognizeFailureDetail(task?.error.orEmpty())}\n重试会用本机已经下载好的 PDF，不会重新下载。"
                ItemState.DOWNLOAD_FAILED ->
                    "下载没有完成" to "$name 下载没有完成：${task?.error.orEmpty()}\n可以重试下载，或者删掉这条记录。"
                ItemState.FILE_MISSING ->
                    "PDF 文件不在了" to "$name 的 PDF 不在这台设备上了（可能被系统清理了）。\n重新下载后会自动接着识别，不用重新找文件。"
                ItemState.NOT_DOWNLOADED -> "" to ""
            }
            if (title.isNotBlank()) {
                val primaryLabel = when (state) {
                    ItemState.DOWNLOADED -> "识别课文"
                    ItemState.RECOGNIZE_FAILED -> "重试识别"
                    ItemState.DOWNLOAD_FAILED -> "重试下载"
                    ItemState.FILE_MISSING -> "重新下载"
                    else -> "查看"
                }
                val canDelete = state == ItemState.DOWNLOAD_FAILED || state == ItemState.FILE_MISSING
                AlertDialog(
                    onDismissRequest = close,
                    title = { Text(title) },
                    text = {
                        Column {
                            Text(text, fontSize = 14.sp, lineHeight = 21.sp)
                            if (actionError.isNotBlank()) {
                                Spacer(Modifier.height(8.dp))
                                Text(actionError, fontSize = 13.sp, lineHeight = 19.sp, color = ArcoColors.Danger)
                            }
                        }
                    },
                    confirmButton = {
                        TextButton(onClick = {
                            val target = task ?: return@TextButton
                            val done = when (state) {
                                ItemState.DOWNLOADED -> beginRecognition(target).also { if (it) onOpenPdfImport(target.id) }
                                ItemState.RECOGNIZE_FAILED -> {
                                    PdfImportQueue.retryRecognition(target.id)
                                    onOpenPdfImport(target.id)
                                    true
                                }
                                ItemState.DOWNLOAD_FAILED, ItemState.FILE_MISSING -> {
                                    RemoteCatalogRepository.redownload(target)
                                    true
                                }
                                else -> {
                                    onOpenPdfImport(target.id)
                                    true
                                }
                            }
                            if (done) close()
                        }) { Text(primaryLabel, color = ArcoColors.Primary) }
                    },
                    dismissButton = {
                        Row {
                            if (canDelete) {
                                TextButton(onClick = {
                                    task?.let { RemoteCatalogRepository.deleteTask(it) }
                                    close()
                                }) { Text("删除", color = ArcoColors.Danger) }
                            }
                            TextButton(onClick = close) { Text("取消") }
                        }
                    }
                )
            }
        }
    }
}

/** 第二行：大小（目录没给大小、但已经下载过的用本机文件的大小）+ 这一步的说明。[isActive]：此刻正在联网下载 */
private fun remoteItemDetail(item: RemoteCatalogItem, task: PdfImportTask?, state: ItemState, percent: Int, isActive: Boolean): String {
    val bytes = if (item.size > 0) {
        item.size
    } else if (task != null && state != ItemState.NOT_DOWNLOADED && state != ItemState.DOWNLOADING) {
        runCatching { File(task.filePath).length() }.getOrDefault(0L)
    } else {
        0L
    }
    val status = when (state) {
        ItemState.NOT_DOWNLOADED -> ""
        // 已经在收数据但算不出百分比（服务器没给总长度）也是「正在下载…」，不显示成排队
        ItemState.DOWNLOADING -> downloadActivityLabel(percent, isActive, "正在下载", "等待下载…")
        ItemState.DOWNLOAD_FAILED, ItemState.RECOGNIZE_FAILED -> task?.error.orEmpty()
        else -> task?.let { PdfImportEngine.taskStatusLabel(it) }.orEmpty()
    }
    return listOf(RemoteCatalogEngine.displaySize(bytes), status).filter { it.isNotBlank() }.joinToString(" · ")
}

/** 下载中的说法：有百分比用百分比；没有百分比时正在下载是「下载中…」，等着重试是「等待」 */
private fun downloadActivityLabel(percent: Int, isActive: Boolean, downloading: String, waiting: String): String = when {
    isActive && percent > 0 -> "$downloading $percent%"
    isActive -> "$downloading…"
    else -> waiting
}

/** 右侧标记：没下载过是「下载」，下载中是百分比，下载过之后一直是绿色「已下载」，失败是红色 */
@Composable
private fun RemoteItemBadge(state: ItemState, percent: Int, isActive: Boolean) {
    when (state) {
        ItemState.NOT_DOWNLOADED -> Text("下载", fontSize = 13.sp, fontWeight = FontWeight.Medium, color = ArcoColors.Primary, maxLines = 1, softWrap = false)
        ItemState.DOWNLOADING -> Text(
            downloadActivityLabel(percent, isActive, downloading = "下载中", waiting = "等待下载"),
            fontSize = 13.sp,
            fontWeight = FontWeight.Medium,
            color = ArcoColors.Primary,
            maxLines = 1,
            softWrap = false
        )
        ItemState.DOWNLOAD_FAILED -> ArcoTag("下载失败", bgColor = ArcoColors.DangerLight, textColor = ArcoColors.Danger)
        ItemState.FILE_MISSING -> ArcoTag("需重新下载", bgColor = ArcoColors.DangerLight, textColor = ArcoColors.Danger)
        else -> ArcoTag("已下载", bgColor = ArcoColors.SuccessLight, textColor = ArcoColors.Success)
    }
}
