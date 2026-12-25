package com.readcraft.app.ui.screens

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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import android.widget.Toast
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.data.RemoteCatalogRepository
import com.readcraft.app.domain.PdfImportEngine
import com.readcraft.app.domain.RecitationLibrary
import com.readcraft.app.domain.RemoteCatalogEngine
import com.readcraft.app.model.AppSettings
import com.readcraft.app.pdf.PdfImportQueue
import com.readcraft.app.ui.components.ArcoCard
import com.readcraft.app.ui.components.ArcoTag
import com.readcraft.app.ui.theme.ArcoColors

/** PDF 识别课文的详情页：看下载和识别的进度、开始识别、勾选要导入的课文、批量导入 */
@Composable
fun PdfImportScreen(
    repo: LocalStoreRepository,
    settings: AppSettings,
    taskId: String,
    onBack: () -> Unit
) {
    val context = LocalContext.current
    val snapshot by repo.state.collectAsState()
    val downloadProgress by RemoteCatalogRepository.progress.collectAsState()
    val activeDownloads by RemoteCatalogRepository.active.collectAsState()
    val task = snapshot.pdfImports.firstOrNull { it.id == taskId }
    var saveToLibrary by remember { mutableStateOf(true) }
    var expandedId by remember { mutableStateOf<String?>(null) }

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
                Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = "返回", tint = ArcoColors.TextPrimary)
            }
            Column(modifier = Modifier.weight(1f)) {
                Text("识别课文", fontSize = 16.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary)
                Text(
                    task?.fileName ?: "PDF 导入",
                    fontSize = 12.sp,
                    color = ArcoColors.TextSecondary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }

        if (task == null) {
            Column(
                modifier = Modifier.fillMaxSize().padding(24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center
            ) {
                Text("这条导入任务已经不在了", fontSize = 15.sp, color = ArcoColors.TextSecondary)
                Spacer(Modifier.height(12.dp))
                OutlinedButton(onClick = onBack) { Text("返回") }
            }
            return
        }

        val processing = task.status in setOf("downloading", "pending", "ocr", "splitting", "importing")
        val apiKeyReady = settings.deepseek.apiKey.isNotBlank()
        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // 状态卡
            ArcoCard(containerColor = ArcoColors.PrimaryLight) {
                when {
                    // 从网络目录来的任务：下载 → 已下载 → 识别，每一步都能接着做
                    task.status == "downloading" -> {
                        val isActive = task.id in activeDownloads
                        val percent = if (isActive) (downloadProgress[task.id] ?: task.progressCurrent) else task.progressCurrent
                        Text(
                            if (isActive) "正在下载… $percent%" else "下载中断了，马上重试…",
                            fontSize = 17.sp,
                            fontWeight = FontWeight.Bold,
                            color = ArcoColors.Primary
                        )
                        Spacer(Modifier.height(8.dp))
                        if (isActive) {
                            LinearProgressIndicator(
                                progress = { percent / 100f },
                                modifier = Modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(99.dp)),
                                color = ArcoColors.Primary,
                                trackColor = ArcoColors.Primary.copy(alpha = 0.18f)
                            )
                        } else {
                            LinearProgressIndicator(
                                modifier = Modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(99.dp)),
                                color = ArcoColors.Primary,
                                trackColor = ArcoColors.Primary.copy(alpha = 0.18f)
                            )
                        }
                        Spacer(Modifier.height(8.dp))
                        Text(
                            if (task.startAfterDownload) "下载在后台进行，可以离开这个页面。下载完会自动开始识别课文。"
                            else "下载在后台进行，可以离开这个页面，也可以切到后台。完成后标记「已下载」，随时可以识别成课文。",
                            fontSize = 14.sp,
                            color = ArcoColors.TextPrimary,
                            lineHeight = 21.sp
                        )
                        Spacer(Modifier.height(12.dp))
                        OutlinedButton(onClick = { RemoteCatalogRepository.deleteTask(task); onBack() }) { Text("删除") }
                    }

                    task.status == "downloaded" -> {
                        Text("已下载", fontSize = 17.sp, fontWeight = FontWeight.Bold, color = ArcoColors.Success)
                        Text(
                            "PDF 已经在这台设备上，不用重新下载。随时可以识别整本文字、拆成一篇篇课文（识别文字按页计费）。",
                            fontSize = 13.sp,
                            color = ArcoColors.TextSecondary,
                            lineHeight = 19.sp
                        )
                        if (!apiKeyReady) {
                            Spacer(Modifier.height(8.dp))
                            Text("请先在「家长中心」里填好识别服务的 API Key，再开始识别。", fontSize = 13.sp, color = ArcoColors.Danger, lineHeight = 19.sp)
                        }
                        Spacer(Modifier.height(12.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                            Button(
                                onClick = { PdfImportQueue.startRecognition(task.id) },
                                enabled = apiKeyReady,
                                colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                                shape = RoundedCornerShape(10.dp)
                            ) { Text("识别课文") }
                            OutlinedButton(onClick = { RemoteCatalogRepository.deleteTask(task); onBack() }) { Text("删除") }
                        }
                    }

                    task.status == "download_failed" -> {
                        Text("下载没有完成", fontSize = 17.sp, fontWeight = FontWeight.Bold, color = ArcoColors.Danger)
                        Spacer(Modifier.height(6.dp))
                        Text(task.error.ifBlank { "请再试一次，或者换一份 PDF。" }, fontSize = 14.sp, color = ArcoColors.TextPrimary, lineHeight = 21.sp)
                        Spacer(Modifier.height(12.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            OutlinedButton(onClick = { RemoteCatalogRepository.redownload(task) }) { Text("重试下载") }
                            OutlinedButton(onClick = { RemoteCatalogRepository.deleteTask(task); onBack() }) { Text("删除记录") }
                        }
                    }

                    task.status == "failed" -> {
                        // 识别失败后 PDF 还在：直接再试一次；PDF 被清理掉了：重新下载（下完自动接着识别）
                        val needRedownload = task.sourceUrl.isNotBlank() && !RemoteCatalogRepository.pdfFileExists(task)
                        Text("识别没有完成", fontSize = 17.sp, fontWeight = FontWeight.Bold, color = ArcoColors.Primary)
                        Spacer(Modifier.height(6.dp))
                        // 标题已经是「识别没有完成」，原因里自带的这一句去掉
                        Text(RemoteCatalogEngine.recognizeFailureReason(task.error).ifBlank { "请再试一次，或者换一份 PDF。" }, fontSize = 14.sp, color = ArcoColors.TextPrimary, lineHeight = 21.sp)
                        Spacer(Modifier.height(12.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            if (needRedownload) {
                                OutlinedButton(onClick = { RemoteCatalogRepository.redownload(task) }) { Text("重新下载") }
                            } else {
                                OutlinedButton(onClick = { PdfImportQueue.retryRecognition(task.id) }) { Text("再试一次") }
                            }
                            OutlinedButton(onClick = { RemoteCatalogRepository.deleteTask(task); onBack() }) { Text("删除记录") }
                        }
                    }

                    processing -> {
                        Text(
                            when (task.status) {
                                "importing" -> "正在导入…"
                                "ocr" -> "正在识别整本文字…"
                                "splitting" -> "正在拆分课文…"
                                else -> "准备开始识别…"
                            },
                            fontSize = 17.sp,
                            fontWeight = FontWeight.Bold,
                            color = ArcoColors.Primary
                        )
                        Spacer(Modifier.height(8.dp))
                        if (task.status == "splitting" && task.progressTotal > 0) {
                            LinearProgressIndicator(
                                progress = { task.progressCurrent.toFloat() / task.progressTotal },
                                modifier = Modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(99.dp)),
                                color = ArcoColors.Primary,
                                trackColor = ArcoColors.Primary.copy(alpha = 0.18f)
                            )
                        } else {
                            LinearProgressIndicator(
                                modifier = Modifier.fillMaxWidth().height(6.dp).clip(RoundedCornerShape(99.dp)),
                                color = ArcoColors.Primary,
                                trackColor = ArcoColors.Primary.copy(alpha = 0.18f)
                            )
                        }
                        Spacer(Modifier.height(8.dp))
                        Text(task.stageLabel.ifBlank { PdfImportEngine.taskStatusLabel(task) }, fontSize = 14.sp, color = ArcoColors.TextPrimary)
                        Text("可以离开这个页面，识别会在后台继续；回来就能看到找到的课文。", fontSize = 13.sp, color = ArcoColors.TextSecondary, lineHeight = 19.sp)
                    }

                    else -> {
                        val imported = task.lessons.count { it.importedArticleId.isNotBlank() }
                        Text(
                            if (task.status == "done") "已导入 $imported 篇课文" else "找到 ${task.lessons.size} 篇课文",
                            fontSize = 17.sp,
                            fontWeight = FontWeight.Bold,
                            color = ArcoColors.Primary
                        )
                        Text(
                            if (task.status == "done") "这些课文已经在「我的篇目」里了" else "勾选要导入的篇目，可以一次导入多篇",
                            fontSize = 13.sp,
                            color = ArcoColors.TextSecondary
                        )
                    }
                }
            }

            // 课文清单的选择：全选 / 全不选（已经导入的篇目不在范围内，也不改它们）
            if (task.lessons.isNotEmpty() && task.status == "ready") {
                val selectable = task.lessons.filter { it.importedArticleId.isBlank() }
                val allSelected = selectable.isNotEmpty() && selectable.all { it.selected }
                val anySelected = selectable.any { it.selected }
                Row(
                    modifier = Modifier.fillMaxWidth().padding(start = 4.dp, end = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.End
                ) {
                    Text(
                        "全选",
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (allSelected) ArcoColors.TextMuted else ArcoColors.Primary,
                        modifier = Modifier
                            .clip(RoundedCornerShape(10.dp))
                            .clickable(enabled = !allSelected) {
                                repo.updatePdfImportTask(task.id) { t ->
                                    t.copy(lessons = t.lessons.map { if (it.importedArticleId.isBlank()) it.copy(selected = true) else it })
                                }
                            }
                            .padding(horizontal = 12.dp, vertical = 12.dp)
                    )
                    Spacer(Modifier.width(4.dp))
                    Text(
                        "全不选",
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (anySelected) ArcoColors.Primary else ArcoColors.TextMuted,
                        modifier = Modifier
                            .clip(RoundedCornerShape(10.dp))
                            .clickable(enabled = anySelected) {
                                repo.updatePdfImportTask(task.id) { t ->
                                    t.copy(lessons = t.lessons.map { if (it.importedArticleId.isBlank()) it.copy(selected = false) else it })
                                }
                            }
                            .padding(horizontal = 12.dp, vertical = 12.dp)
                    )
                }
            }

            // 课文清单
            if (task.lessons.isNotEmpty()) {
                task.lessons.forEach { lesson ->
                    val imported = lesson.importedArticleId.isNotBlank()
                    val expanded = expandedId == lesson.id
                    ArcoCard {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Checkbox(
                                checked = lesson.selected || imported,
                                enabled = !processing && !imported,
                                colors = CheckboxDefaults.colors(checkedColor = ArcoColors.Primary, uncheckedColor = ArcoColors.TextMuted),
                                onCheckedChange = { checked ->
                                    repo.updatePdfImportTask(task.id) { t ->
                                        t.copy(lessons = t.lessons.map { if (it.id == lesson.id) it.copy(selected = checked) else it })
                                    }
                                }
                            )
                            Column(
                                modifier = Modifier
                                    .weight(1f)
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable { expandedId = if (expanded) null else lesson.id }
                                    .padding(vertical = 2.dp)
                            ) {
                                Text(
                                    lesson.title,
                                    fontSize = 15.sp,
                                    fontWeight = FontWeight.SemiBold,
                                    color = ArcoColors.TextPrimary,
                                    maxLines = if (expanded) 5 else 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(
                                    listOfNotNull(
                                        lesson.author.takeIf { it.isNotBlank() },
                                        if (lesson.startPage > 0) "第 ${lesson.startPage}${if (lesson.endPage > lesson.startPage) "–${lesson.endPage}" else ""} 页" else null,
                                        "${RecitationLibrary.countChars(lesson.text)} 字"
                                    ).joinToString(" · "),
                                    fontSize = 13.sp,
                                    color = ArcoColors.TextSecondary
                                )
                            }
                            if (imported) ArcoTag("已导入", bgColor = ArcoColors.SuccessLight, textColor = ArcoColors.Success)
                        }
                        if (expanded) {
                            Spacer(Modifier.height(8.dp))
                            Text(lesson.text, fontSize = 15.sp, lineHeight = 26.sp, color = ArcoColors.TextPrimary)
                        }
                    }
                }
            }
        }

        // 底部操作
        if (task.status == "ready") {
            val selectedCount = task.lessons.count { it.selected && it.importedArticleId.isBlank() }
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(ArcoColors.CardBg)
                    .padding(horizontal = 16.dp, vertical = 10.dp)
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("同时存入我的文库", fontSize = 14.sp, color = ArcoColors.TextPrimary, modifier = Modifier.weight(1f))
                    Switch(
                        checked = saveToLibrary,
                        onCheckedChange = { saveToLibrary = it },
                        colors = SwitchDefaults.colors(checkedTrackColor = ArcoColors.Primary, uncheckedTrackColor = ArcoColors.Border)
                    )
                }
                Button(
                    onClick = {
                        val chosen = task.lessons.filter { it.selected && it.importedArticleId.isBlank() }
                        if (chosen.isEmpty()) return@Button
                        repo.updatePdfImportTask(task.id) { it.copy(status = "importing", stageLabel = "正在导入…") }
                        val now = System.currentTimeMillis()
                        chosen.forEachIndexed { index, lesson ->
                            val article = PdfImportEngine.toArticle(lesson, task.tag, now + index)
                            repo.upsertArticle(article)
                            if (saveToLibrary) {
                                repo.upsertLibraryItem(
                                    RecitationLibrary.toLibraryItem(
                                        title = article.title,
                                        lang = article.lang,
                                        tag = article.tag,
                                        text = article.content,
                                        sourceType = article.sourceType,
                                        now = now + index,
                                        id = "lib_${now}_$index"
                                    )
                                )
                            }
                            repo.updatePdfImportTask(task.id) { t ->
                                t.copy(lessons = t.lessons.map { if (it.id == lesson.id) it.copy(importedArticleId = article.id) else it })
                            }
                        }
                        repo.updatePdfImportTask(task.id) { it.copy(status = "done", stageLabel = "已导入 ${chosen.size} 篇") }
                        Toast.makeText(context, "已导入 ${chosen.size} 篇课文", Toast.LENGTH_SHORT).show()
                        onBack()
                    },
                    modifier = Modifier.fillMaxWidth().padding(top = 10.dp),
                    enabled = selectedCount > 0,
                    colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                    shape = RoundedCornerShape(12.dp),
                    contentPadding = androidx.compose.foundation.layout.PaddingValues(vertical = 14.dp)
                ) {
                    Text("导入选中的 $selectedCount 篇", fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        } else if (task.status == "done") {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(ArcoColors.CardBg)
                    .padding(horizontal = 16.dp, vertical = 10.dp)
            ) {
                OutlinedButton(onClick = onBack, modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(12.dp)) {
                    Text("完成", fontSize = 16.sp)
                }
            }
        }
    }
}
