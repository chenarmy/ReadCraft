package com.readcraft.app.ui.screens

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.data.RemoteCatalogRepository
import com.readcraft.app.domain.RemoteCatalogEngine
import com.readcraft.app.domain.RemoteCatalogItem
import com.readcraft.app.domain.RemoteCatalogListing
import com.readcraft.app.model.PdfImportTask
import com.readcraft.app.model.RemoteCatalogSource
import com.readcraft.app.pdf.PdfImportQueue
import com.readcraft.app.ui.components.ArcoCard
import com.readcraft.app.ui.theme.ArcoColors
import kotlinx.coroutines.launch
import java.io.File

/** 网络目录：用户自己添加 GitHub 目录或 JSON 索引，挑 PDF 下载后直接进入识别课文流程 */
@Composable
fun RemoteCatalogScreen(
    repo: LocalStoreRepository,
    onBack: () -> Unit,
    onOpenPdfImport: (String) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val remoteRepo = remember { RemoteCatalogRepository() }
    val snapshot by repo.state.collectAsState()
    val sources = snapshot.remoteCatalogs

    var selectedSource by remember { mutableStateOf<RemoteCatalogSource?>(null) }
    var history by remember { mutableStateOf<List<RemoteCatalogListing>>(emptyList()) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf("") }
    var showAdd by remember { mutableStateOf(false) }
    var addUrl by remember { mutableStateOf("") }
    var addName by remember { mutableStateOf("") }
    var addError by remember { mutableStateOf("") }
    var adding by remember { mutableStateOf(false) }
    var confirmItem by remember { mutableStateOf<RemoteCatalogItem?>(null) }
    var downloading by remember { mutableStateOf<RemoteCatalogItem?>(null) }
    var progress by remember { mutableIntStateOf(0) }

    fun openSource(source: RemoteCatalogSource) {
        selectedSource = source
        history = emptyList()
        error = ""
        loading = true
        scope.launch {
            runCatching { remoteRepo.fetch(source) }
                .onSuccess { history = listOf(it) }
                .onFailure { error = it.message ?: "读取目录失败，请稍后再试。" }
            loading = false
        }
    }

    fun openDir(item: RemoteCatalogItem) {
        loading = true
        error = ""
        scope.launch {
            runCatching { remoteRepo.fetchUrl(item.url, item.name) }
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

    fun startDownload(item: RemoteCatalogItem) {
        if (snapshot.settings.deepseek.apiKey.isBlank()) {
            error = "请先在「家长中心」里填好识别服务的 API Key，再下载识别。"
            return
        }
        if (item.size > 100L * 1024 * 1024) {
            error = "这个 PDF 超过 100 MB，识别服务一次处理不了，请换一份更小的。"
            return
        }
        confirmItem = null
        downloading = item
        progress = 0
        val now = System.currentTimeMillis()
        val dest = File(context.filesDir, "pdf_imports/pdf_$now.pdf")
        scope.launch {
            runCatching {
                remoteRepo.download(item.url, dest) { p ->
                    ContextCompat.getMainExecutor(context).execute { progress = p }
                }
            }.onSuccess { file ->
                val task = PdfImportTask(
                    id = "pdf_$now",
                    fileName = item.name,
                    filePath = file.absolutePath,
                    tag = RemoteCatalogEngine.tagFor(item.name),
                    status = "pending",
                    createdAt = now,
                    updatedAt = now
                )
                repo.upsertPdfImportTask(task)
                PdfImportQueue.kick()
                downloading = null
                onOpenPdfImport(task.id)
            }.onFailure {
                downloading = null
                error = it.message ?: "下载失败，请稍后再试。"
            }
        }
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
                                        runCatching { remoteRepo.fetchUrl(listing.sourceUrl, listing.title) }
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

            if (downloading != null) {
                item {
                    ArcoCard(containerColor = ArcoColors.PrimaryLight) {
                        Text("正在下载《${downloading?.name}》… $progress%", fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Primary)
                        Spacer(Modifier.height(8.dp))
                        LinearProgressIndicator(
                            progress = { progress / 100f },
                            modifier = Modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(99.dp)),
                            color = ArcoColors.Primary,
                            trackColor = ArcoColors.Primary.copy(alpha = 0.18f)
                        )
                        Spacer(Modifier.height(4.dp))
                        Text("下载完会自动开始识别课文，可以离开这个页面。", fontSize = 13.sp, color = ArcoColors.TextSecondary)
                    }
                }
            }

            if (selectedSource == null) {
                item {
                    ArcoCard {
                        Text("从目录里挑教材", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                        Spacer(Modifier.height(6.dp))
                        Text(
                            "可以添加 GitHub 仓库目录，或一个列出 PDF 的 JSON 索引。点一本教材下载后，会自动识别成一篇篇课文。目录只保存在这台设备上。",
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
                    item {
                        Text(
                            history.joinToString(" / ") { it.title.ifBlank { "目录" } },
                            fontSize = 12.sp,
                            color = ArcoColors.TextMuted,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    val dirs = listing.items.filter { it.kind == "dir" }.sortedBy { it.name }
                    val pdfs = listing.items.filter { it.kind == "pdf" }.sortedBy { it.name }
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
                                Text("›", fontSize = 20.sp, color = ArcoColors.TextMuted)
                            }
                        }
                    }
                    items(pdfs, key = { "f_" + it.url }) { item ->
                        ArcoCard(onClick = { confirmItem = item }) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Icon(Icons.Rounded.PictureAsPdf, contentDescription = null, tint = ArcoColors.Primary, modifier = Modifier.size(22.dp))
                                Spacer(Modifier.width(10.dp))
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(item.name, fontSize = 15.sp, fontWeight = FontWeight.Medium, color = ArcoColors.TextPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    val size = RemoteCatalogEngine.displaySize(item.size)
                                    if (size.isNotBlank()) Text(size, fontSize = 12.sp, color = ArcoColors.TextMuted)
                                }
                                Text("下载", fontSize = 13.sp, color = ArcoColors.Primary)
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
                            runCatching { remoteRepo.fetchUrl(addUrl, addName) }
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

    confirmItem?.let { item ->
        AlertDialog(
            onDismissRequest = { confirmItem = null },
            title = { Text("下载并识别") },
            text = {
                Text(
                    "《${item.name}》${RemoteCatalogEngine.displaySize(item.size)}\n下载后会自动识别整本文字，再拆成一篇篇课文。识别文字按页计费。",
                    fontSize = 14.sp,
                    lineHeight = 21.sp
                )
            },
            confirmButton = {
                TextButton(onClick = { startDownload(item) }) { Text("下载并识别", color = ArcoColors.Primary) }
            },
            dismissButton = { TextButton(onClick = { confirmItem = null }) { Text("取消") } }
        )
    }
}
