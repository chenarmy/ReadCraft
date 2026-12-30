package com.readcraft.app.ui.screens

import android.Manifest
import android.content.pm.PackageManager
import android.view.View
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBack
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.ChevronLeft
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.TextFields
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.content.ContextCompat
import com.readcraft.app.audio.TtsPronunciationPlayer
import com.readcraft.app.audio.WavAudioPlayer
import com.readcraft.app.audio.WavAudioRecorder
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.domain.HomeAgenda
import com.readcraft.app.domain.PaginationEngine
import com.readcraft.app.domain.ReadingDiffEngine
import com.readcraft.app.domain.ReadingLoad
import com.readcraft.app.model.AppSettings
import com.readcraft.app.model.ArticleItem
import com.readcraft.app.model.ArticlePageBlock
import com.readcraft.app.model.PendingReadingError
import com.readcraft.app.model.ReadingDiffResult
import com.readcraft.app.model.ReadingSession
import com.readcraft.app.model.SegmentProgress
import com.readcraft.app.network.AiClient
import com.readcraft.app.ui.components.ArcoCard
import com.readcraft.app.ui.components.ArcoTag
import com.readcraft.app.ui.theme.ArcoColors
import com.readcraft.app.ui.theme.ReadingFontFamily
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.File

/** 朗读页的两种状态：背诵态（看原文、录音）和结果态（先结论，再错句） */
private enum class PracticeMode { Read, Result }

/**
 * 朗读页（v1.4）：一屏只做一件事。
 * - 背诵态：正文 + 段切换 + 三个操作（听示范、录音、遮盖）。
 * - 结果态：先说过没过关，再列读错的句子，每句可以单独重读；逐字对照默认折叠。
 * - 编辑、追加、朗读记录、归档、删除都在右上角「更多」里。
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ArticlePracticeScreen(
    sourceArticle: ArticleItem,
    settings: AppSettings,
    repo: LocalStoreRepository,
    aiClient: AiClient,
    initialPage: Int,
    openErrors: Boolean,
    onBack: () -> Unit,
    onAppendSegment: (ArticleItem) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val view = LocalView.current

    val recorder = remember { WavAudioRecorder() }
    val player = remember { WavAudioPlayer() }
    val ttsPlayer = remember(aiClient) { TtsPronunciationPlayer(context, aiClient) }
    var pendingRetry by remember { mutableStateOf<PendingTranscribe?>(null) }

    // 朗读和录音期间屏幕常亮，离开页面时恢复
    DisposableEffect(view) {
        view.keepScreenOn = true
        onDispose { view.keepScreenOn = false }
    }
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

    var mode by remember(article.id) { mutableStateOf(if (openErrors) PracticeMode.Result else PracticeMode.Read) }
    var readingPage by remember(article.id) {
        // 从复习本进来：直接定位到第一句还没读准的话所在的段
        val firstErrorPage = article.pendingErrors.firstOrNull { !it.resolved }?.pageIndex
        val start = if (openErrors && firstErrorPage != null) firstErrorPage + 1 else initialPage
        mutableIntStateOf(start.coerceIn(1, articlePages.size.coerceAtLeast(1)))
    }
    var maskMode by remember { mutableIntStateOf(0) } // 0=原文, 1=首字提示, 2=全遮背诵
    var isPeeking by remember { mutableStateOf(false) }
    var fontSizeSp by remember { mutableIntStateOf(settings.readingFontSize.coerceIn(16, 32)) }
    var detailsExpanded by remember { mutableStateOf(false) }

    var showFontDialog by remember { mutableStateOf(false) }
    var showMore by remember { mutableStateOf(false) }
    var showTtsOptions by remember { mutableStateOf(false) }
    var showHistory by remember { mutableStateOf(false) }
    var historyDetail by remember { mutableStateOf<ReadingSession?>(null) }
    var showDeleteConfirm by remember { mutableStateOf(false) }
    var showEditor by remember { mutableStateOf(false) }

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
        ttsPlayer.speak(
            key = key,
            text = text,
            lang = ReadingDiffEngine.detectLanguage(text),
            settings = settings,
            slow = ttsSlowMode,
            loop = ttsLoopMode,
            onState = { active, loading ->
                ttsActiveKey = active
                ttsLoadingKey = if (loading) active else ""
            },
            onNotice = { msg -> Toast.makeText(context, msg, Toast.LENGTH_SHORT).show() }
        )
    }

    fun toggleReplay(path: String) {
        if (playingAudioPath == path) {
            player.stop()
            playingAudioPath = ""
        } else {
            ttsPlayer.stop()
            ttsActiveKey = ""
            ttsLoadingKey = ""
            playingAudioPath = path
            player.play(path) { playingAudioPath = "" }
        }
    }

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
        if (!granted) Toast.makeText(context, "需要麦克风权限才能录音", Toast.LENGTH_SHORT).show()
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
                    summary = "家长确认读对了"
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
        Toast.makeText(context, "已记为读对", Toast.LENGTH_SHORT).show()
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
                    // 保留录音，允许直接重试，不必重新朗读
                    pendingRetry = PendingTranscribe(file, durationSec, targetSentenceIdx)
                    return@launch
                }
            isBusy = false
            if (recognized.isBlank()) {
                pendingRetry = PendingTranscribe(file, durationSec, targetSentenceIdx)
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
                    when {
                        passedThis && diff.homophone > 0 -> "这句过关了（${diff.accuracy}%，有 ${diff.homophone} 个字读音相近，已算对）"
                        passedThis -> "这句过关了（${diff.accuracy}%）"
                        else -> "还差一点（${diff.accuracy}%）：$errSummary"
                    },
                    Toast.LENGTH_LONG
                ).show()
                return@launch
            }

            val block = articlePages.getOrElse(readingPage - 1) { articlePages.first() }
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
                mode = if (maskMode == 0) "看原文朗读" else "背诵",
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
            mode = PracticeMode.Result
            detailsExpanded = false
            val verdict = HomeAgenda.verdict(diff.accuracy, settings.passThreshold, newPageErrors.size, 1)
            Toast.makeText(context, "听完了！${diff.accuracy}%${if (verdict.passed) "，过关" else ""}", Toast.LENGTH_SHORT).show()
        }
    }

    fun runAiFeedback(block: ArticlePageBlock, session: ReadingSession) {
        if (isAiLoading) return
        isAiLoading = true
        scope.launch {
            val tp = aiClient.resolveProfile(settings, settings.routeText)
            runCatching {
                aiClient.analyzeReadingErrors(tp, block.text, session.recognizedText, session.accuracy)
            }.onSuccess { reply ->
                isAiLoading = false
                // 只保存点评正文，不带模型名（三端一致，备份互通）
                val updated = article.sessions.map { s -> if (s.id == session.id) s.copy(aiFeedback = reply) else s }
                repo.upsertArticle(article.copy(sessions = updated))
            }.onFailure { err ->
                isAiLoading = false
                Toast.makeText(context, "点评失败：${err.message}", Toast.LENGTH_LONG).show()
            }
        }
    }

    // ---------- 当前段与派生数据 ----------
    val curBlock = articlePages.getOrElse(readingPage - 1) { articlePages.first() }

    val readParaKey = "read_para_${curBlock.pageIndex}"
    val isReadingPara = ttsActiveKey == readParaKey
    val isLoadingPara = ttsLoadingKey == readParaKey

    /** 切换段：点箭头、圆点、左右滑动都走这里。换段时停掉正在播放的示范语音和朗读回放，不自动开始录音 */
    fun goToPage(page: Int) {
        val target = page.coerceIn(1, articlePages.size.coerceAtLeast(1))
        if (target == readingPage) return
        readingPage = target
        stopAllPlayback()
    }

    /** 某一段现在是什么结果（结论卡用）：按这一段最近一次朗读和没读准的句子算 */
    fun verdictOf(block: ArticlePageBlock): HomeAgenda.Verdict {
        val pending = article.pendingErrors.filter { it.pageIndex == block.pageIndex && !it.resolved }
        val session = article.sessions.lastOrNull { it.pageIndex == block.pageIndex }
        val diff = session?.let { ReadingDiffEngine.computeDiff(block.text, it.recognizedText, homophoneTolerance = settings.homophoneTolerance) }
        val tries = article.sessions.count { it.pageIndex == block.pageIndex }
        return when {
            diff != null -> HomeAgenda.verdict(diff.accuracy, settings.passThreshold, pending.size, tries)
            pending.isNotEmpty() -> HomeAgenda.Verdict(false, "还要练 ${pending.size} 句", "把这几句再读一遍就过关了")
            else -> HomeAgenda.Verdict(false, "这一段还没读过", "先读一遍，看看读得怎么样")
        }
    }

    /** 结果态里改完识别出的文字后重新比对这一段 */
    fun recomputeTranscript(block: ArticlePageBlock, session: ReadingSession, clean: String) {
        val newDiff = ReadingDiffEngine.computeDiff(block.text, clean, homophoneTolerance = settings.homophoneTolerance)
        val newErrs = ReadingDiffEngine.detectErrorSentences(
            block.text, clean, block.pageIndex, block.sentenceStartIndex, homophoneTolerance = settings.homophoneTolerance
        )
        val updatedSessions = article.sessions.map { s ->
            if (s.id == session.id) s.copy(recognizedText = clean, accuracy = newDiff.accuracy, errorCount = newDiff.miss + newDiff.sub + newDiff.extra) else s
        }
        val mergedErrs = article.pendingErrors.filter { it.pageIndex != block.pageIndex && !it.resolved } + newErrs
        val segList = PaginationEngine.computeSegmentProgressList(articlePages.size, updatedSessions, mergedErrs, settings.passThreshold)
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
        Toast.makeText(context, "重新比对：${newDiff.accuracy}%", Toast.LENGTH_SHORT).show()
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(ArcoColors.PageBg)
    ) {
        // 顶栏：返回、标题、字号、更多。标题占满剩余宽度并在自己的范围内省略，不会压到图标上。
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(ArcoColors.CardBg)
                .statusBarsPadding()
                .padding(start = 4.dp, end = 4.dp, top = 2.dp, bottom = 2.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onBack, modifier = Modifier.size(44.dp)) {
                Icon(Icons.Rounded.ArrowBack, contentDescription = "返回", tint = ArcoColors.TextPrimary)
            }
            Text(
                article.title,
                fontFamily = ReadingFontFamily,
                fontSize = 20.sp,
                fontWeight = FontWeight.SemiBold,
                color = ArcoColors.TextPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f).padding(horizontal = 6.dp)
            )
            IconButton(onClick = { showFontDialog = true }, modifier = Modifier.size(44.dp)) {
                Icon(Icons.Rounded.TextFields, contentDescription = "字号", tint = ArcoColors.TextSecondary, modifier = Modifier.size(22.dp))
            }
            IconButton(onClick = { showMore = true }, modifier = Modifier.size(44.dp)) {
                Icon(Icons.Rounded.MoreVert, contentDescription = "更多", tint = ArcoColors.TextSecondary, modifier = Modifier.size(24.dp))
            }
        }
        Box(Modifier.fillMaxWidth().height(0.75.dp).background(ArcoColors.Border.copy(alpha = 0.75f)))

        if (mode == PracticeMode.Read) {
            ReadBody(
                pages = articlePages,
                pendingErrors = article.pendingErrors,
                segmentProgressList = segmentProgressList,
                readingPage = readingPage,
                onPageChange = { goToPage(it) },
                curBlock = curBlock,
                pagingEnabled = !isFullRecording && !isBusy,
                onPracticeErrors = { mode = PracticeMode.Result },
                maskMode = maskMode,
                isPeeking = isPeeking,
                onPeekChange = { isPeeking = it },
                fontSizeSp = fontSizeSp,
                modifier = Modifier.weight(1f)
            )
            ReadActionBar(
                isListening = isReadingPara,
                isLoading = isLoadingPara,
                onListen = { toggleTtsPlay(readParaKey, curBlock.text) },
                onListenLongPress = { showTtsOptions = true },
                isRecording = isFullRecording,
                isBusy = isBusy,
                recordSec = recordSec,
                estimatedSec = remember(curBlock.text) { ReadingLoad.estimateSeconds(curBlock.text) },
                onRecord = {
                    if (isFullRecording) {
                        val (file, dur) = recorder.stop()
                        isFullRecording = false
                        if (file != null) transcribeWav(file, dur, -1)
                    } else {
                        if (!hasAudioPerm()) {
                            audioPermLauncher.launch(Manifest.permission.RECORD_AUDIO)
                            return@ReadActionBar
                        }
                        discardPendingRetry()
                        stopAllPlayback()
                        val ok = recorder.start(repo.newAudioFile()) { err ->
                            Toast.makeText(context, err, Toast.LENGTH_SHORT).show()
                        }
                        if (ok) isFullRecording = true
                    }
                },
                maskMode = maskMode,
                onMask = { maskMode = (maskMode + 1) % 3 }
            )
        } else {
            ResultBody(
                pages = articlePages,
                article = article,
                settings = settings,
                segmentProgressList = segmentProgressList,
                readingPage = readingPage,
                onPageChange = { goToPage(it) },
                verdictOf = { verdictOf(it) },
                pagingEnabled = recSentenceIndex < 0 && !isBusy,
                detailsExpanded = detailsExpanded,
                onToggleDetails = { detailsExpanded = !detailsExpanded },
                onRecompute = { block, session, clean -> recomputeTranscript(block, session, clean) },
                isAiLoading = isAiLoading,
                onAiFeedback = { block, session -> runAiFeedback(block, session) },
                recSentenceIndex = recSentenceIndex,
                recordSec = recordSec,
                playingAudioPath = playingAudioPath,
                ttsActiveKey = ttsActiveKey,
                ttsLoadingKey = ttsLoadingKey,
                onReplay = { toggleReplay(it) },
                onListenSentence = { key, text -> toggleTtsPlay(key, text) },
                onRecordSentence = { err ->
                    if (recSentenceIndex == err.sentenceIndex) {
                        val (file, dur) = recorder.stop()
                        recSentenceIndex = -1
                        if (file != null) transcribeWav(file, dur, err.sentenceIndex)
                    } else {
                        if (!hasAudioPerm()) {
                            audioPermLauncher.launch(Manifest.permission.RECORD_AUDIO)
                            return@ResultBody
                        }
                        discardPendingRetry()
                        stopAllPlayback()
                        if (recorder.start(repo.newAudioFile()) { Toast.makeText(context, it, Toast.LENGTH_SHORT).show() }) {
                            recSentenceIndex = err.sentenceIndex
                        }
                    }
                },
                onMarkResolved = { markErrorManuallyResolved(it) },
                onRetest = { err ->
                    repo.upsertArticle(
                        article.copy(
                            pendingErrors = article.pendingErrors.map { e ->
                                if (e.sentenceIndex == err.sentenceIndex) e.copy(resolved = false, lastRecognizedText = "") else e
                            },
                            status = "PRACTICING"
                        )
                    )
                },
                hasNext = readingPage < articlePages.size,
                onNext = {
                    if (readingPage < articlePages.size) {
                        readingPage += 1
                        mode = PracticeMode.Read
                    } else {
                        onBack()
                    }
                },
                onReadAgain = { mode = PracticeMode.Read },
                modifier = Modifier.weight(1f)
            )
        }
    }

    // ---------- 弹窗 ----------
    if (showFontDialog) {
        AlertDialog(
            onDismissRequest = { showFontDialog = false },
            title = { Text("正文字号", fontWeight = FontWeight.Bold) },
            text = {
                Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        TextButton(onClick = { fontSizeSp = (fontSizeSp - 2).coerceAtLeast(16) }) { Text("小一些", fontSize = 15.sp) }
                        Text("$fontSizeSp", fontSize = 20.sp, fontWeight = FontWeight.Bold, modifier = Modifier.padding(horizontal = 16.dp))
                        TextButton(onClick = { fontSizeSp = (fontSizeSp + 2).coerceAtMost(32) }) { Text("大一些", fontSize = 15.sp) }
                    }
                    Spacer(Modifier.height(16.dp))
                    Text(
                        "床前明月光，疑是地上霜。",
                        fontFamily = ReadingFontFamily,
                        fontSize = fontSizeSp.sp,
                        lineHeight = (fontSizeSp * 1.8f).sp,
                        color = ArcoColors.TextPrimary,
                        textAlign = TextAlign.Center
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = {
                    showFontDialog = false
                    if (settings.readingFontSize != fontSizeSp) repo.saveSettings(settings.copy(readingFontSize = fontSizeSp))
                }) { Text("好了", fontWeight = FontWeight.SemiBold) }
            }
        )
    }

    if (showTtsOptions) {
        AlertDialog(
            onDismissRequest = { showTtsOptions = false },
            title = { Text("听示范", fontWeight = FontWeight.Bold) },
            text = {
                Column {
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().clickable { ttsSlowMode = !ttsSlowMode }) {
                        Checkbox(checked = ttsSlowMode, onCheckedChange = { ttsSlowMode = it; ttsPlayer.updateSpeed(ttsSlowMode) })
                        Text("读慢一点", fontSize = 15.sp)
                    }
                    Spacer(Modifier.height(4.dp))
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth().clickable { ttsLoopMode = !ttsLoopMode }) {
                        Checkbox(checked = ttsLoopMode, onCheckedChange = { ttsLoopMode = it; ttsPlayer.updateLoop(ttsLoopMode) })
                        Text("反复读", fontSize = 15.sp)
                    }
                }
            },
            confirmButton = { TextButton(onClick = { showTtsOptions = false }) { Text("好了") } }
        )
    }

    if (showMore) {
        AlertDialog(
            onDismissRequest = { showMore = false },
            title = {
                Text(
                    article.title,
                    fontFamily = ReadingFontFamily,
                    fontWeight = FontWeight.SemiBold,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis
                )
            },
            text = {
                Column {
                    MoreItem("编辑文章") { showMore = false; showEditor = true }
                    MoreItem("追加一段") { showMore = false; onAppendSegment(article) }
                    MoreItem("逐字对照") { showMore = false; mode = PracticeMode.Result; detailsExpanded = true }
                    MoreItem("朗读记录") { showMore = false; showHistory = true }
                    MoreItem(if (article.archived) "取消归档" else "归档") {
                        showMore = false
                        repo.setArticleArchived(article.id, !article.archived)
                    }
                    MoreItem("删除文章", danger = true) { showMore = false; showDeleteConfirm = true }
                }
            },
            confirmButton = { TextButton(onClick = { showMore = false }) { Text("关闭") } }
        )
    }

    if (showHistory) {
        HistoryDialog(
            sessions = article.sessions,
            pages = articlePages,
            playingAudioPath = playingAudioPath,
            onReplay = { toggleReplay(it) },
            onOpen = { historyDetail = it },
            onDismiss = { showHistory = false }
        )
    }

    historyDetail?.let { sess ->
        SessionResultDialog(
            session = sess,
            block = articlePages.getOrElse(sess.pageIndex) { curBlock },
            onDismiss = { historyDetail = null }
        )
    }

    if (showDeleteConfirm) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            title = { Text("删除文章", fontWeight = FontWeight.Bold) },
            text = { Text("确定删除《${article.title}》吗？它的朗读记录和录音会一起删掉，找不回来。") },
            confirmButton = {
                TextButton(onClick = {
                    showDeleteConfirm = false
                    stopAllPlayback()
                    repo.deleteArticle(article.id)
                    onBack()
                }) { Text("删除", color = ArcoColors.Danger, fontWeight = FontWeight.SemiBold) }
            },
            dismissButton = { TextButton(onClick = { showDeleteConfirm = false }) { Text("取消") } }
        )
    }

    pendingRetry?.let { pending ->
        AlertDialog(
            onDismissRequest = { discardPendingRetry() },
            title = { Text("录音没听清", fontWeight = FontWeight.Bold) },
            text = { Text("刚才的录音保留了，可以直接再试一次，不用重读。") },
            confirmButton = {
                TextButton(onClick = { transcribeWav(pending.file, pending.durationSec, pending.targetSentenceIdx) }) {
                    Text("再试一次", fontWeight = FontWeight.SemiBold)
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

// ===================== 背诵态 =====================

/** 当前显示的是哪一段：左右滑动翻页和点箭头、圆点共用同一个段号 */
@Composable
private fun rememberSegmentPager(readingPage: Int, pageCount: Int, onPageChange: (Int) -> Unit): PagerState {
    val pagerState = rememberPagerState(initialPage = (readingPage - 1).coerceIn(0, (pageCount - 1).coerceAtLeast(0))) { pageCount }
    val latestOnPageChange by rememberUpdatedState(onPageChange)
    // 手指滑完停在新的一段：把段号同步给外层
    LaunchedEffect(pagerState, pageCount) {
        snapshotFlow { pagerState.settledPage }.collect { page -> latestOnPageChange(page + 1) }
    }
    // 外层段号变了（点了箭头 / 圆点、「下一段」按钮）：滚到那一段
    LaunchedEffect(readingPage, pageCount) {
        val target = (readingPage - 1).coerceIn(0, (pageCount - 1).coerceAtLeast(0))
        if (pagerState.currentPage != target) pagerState.animateScrollToPage(target)
    }
    return pagerState
}

@Composable
private fun ReadBody(
    pages: List<ArticlePageBlock>,
    pendingErrors: List<PendingReadingError>,
    segmentProgressList: List<SegmentProgress>,
    readingPage: Int,
    onPageChange: (Int) -> Unit,
    curBlock: ArticlePageBlock,
    pagingEnabled: Boolean,
    onPracticeErrors: () -> Unit,
    maskMode: Int,
    isPeeking: Boolean,
    onPeekChange: (Boolean) -> Unit,
    fontSizeSp: Int,
    modifier: Modifier = Modifier
) {
    val pageCount = pages.size
    val pagerState = rememberSegmentPager(readingPage = readingPage, pageCount = pageCount, onPageChange = onPageChange)
    Column(modifier = modifier.fillMaxWidth()) {
        // 左右滑动翻页：每一段各自竖向滚动，内容跟着手指横向移动
        HorizontalPager(
            state = pagerState,
            modifier = Modifier.weight(1f).fillMaxWidth(),
            userScrollEnabled = pagingEnabled,
            beyondViewportPageCount = 1
        ) { page ->
            val block = pages.getOrElse(page) { curBlock }
            val pendingCount = pendingErrors.count { it.pageIndex == block.pageIndex && !it.resolved }
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                if (pendingCount > 0) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(ArcoColors.WarningLight)
                            .clickable { if (block.pageIndex == curBlock.pageIndex) onPracticeErrors() }
                            .padding(start = 16.dp, end = 12.dp, top = 6.dp, bottom = 6.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text(
                            "这一段还有 $pendingCount 句没读准",
                            fontSize = 14.sp,
                            lineHeight = 20.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = Color(0xFF9A4D00),
                            modifier = Modifier.weight(1f).padding(vertical = 8.dp)
                        )
                        Spacer(Modifier.width(8.dp))
                        Text("去练一句", fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = Color(0xFF9A4D00))
                        Spacer(Modifier.width(2.dp))
                        Icon(Icons.Rounded.ChevronRight, contentDescription = null, tint = Color(0xFF9A4D00), modifier = Modifier.size(20.dp))
                    }
                }

                // 一张「课本纸」：正文是这一屏最大的字
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .shadow(4.dp, RoundedCornerShape(20.dp))
                        .clip(RoundedCornerShape(20.dp))
                        .background(ArcoColors.CardBg)
                        .padding(start = 24.dp, end = 24.dp, top = 28.dp, bottom = 28.dp)
                ) {
                    val displayText = if (maskMode == 0 || isPeeking) {
                        block.text
                    } else {
                        block.sentences.joinToString("\n") { s -> HomeAgenda.maskedSentence(s, maskMode) }
                    }
                    // 填空线排成浅色，看起来像课本上的横线，而不是一排黑色色块
                    val annotated = remember(displayText, maskMode, isPeeking) { buildMaskedAnnotated(displayText) }
                    Text(
                        annotated,
                        fontFamily = ReadingFontFamily,
                        fontSize = fontSizeSp.sp,
                        lineHeight = (fontSizeSp * 1.8f).sp,
                        color = ArcoColors.TextPrimary,
                        // 诗按行居中，像课本；长句散文靠左
                        textAlign = if (HomeAgenda.isVerse(block.text)) TextAlign.Center else TextAlign.Unspecified
                    )
                    if (maskMode != 0) {
                        Spacer(Modifier.height(22.dp))
                        Box(
                            modifier = Modifier
                                .align(Alignment.CenterHorizontally)
                                .clip(RoundedCornerShape(99.dp))
                                .background(ArcoColors.PrimaryLight)
                                .pointerInput(Unit) {
                                    detectTapGestures(
                                        onPress = {
                                            onPeekChange(true)
                                            tryAwaitRelease()
                                            onPeekChange(false)
                                        }
                                    )
                                }
                                .padding(horizontal = 20.dp, vertical = 12.dp)
                        ) {
                            Text("按住偷看原文", fontSize = 14.sp, color = ArcoColors.Primary, fontWeight = FontWeight.Medium)
                        }
                    }
                }
            }
        }

        // 段切换条固定在翻页区下方，不随页面滑走
        if (pageCount > 1) {
            SegmentSwitcher(
                progress = segmentProgressList,
                current = readingPage,
                onChange = onPageChange,
                modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 2.dp, bottom = 2.dp)
            )
        }
    }
}

@Composable
private fun SegmentSwitcher(
    progress: List<SegmentProgress>,
    current: Int,
    onChange: (Int) -> Unit,
    modifier: Modifier = Modifier
) {
    // 段数不多时画圆点，每个圆点的可点区域有 44dp 高；段数很多时圆点会挤到两边的箭头上，只留「第 n / N 段」
    val showDots = progress.size in 2..12
    Column(modifier = modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = { onChange(current - 1) }, enabled = current > 1, modifier = Modifier.size(44.dp)) {
                Icon(Icons.Rounded.ChevronLeft, contentDescription = "上一段", tint = if (current > 1) ArcoColors.TextPrimary else ArcoColors.BorderStrong)
            }
            if (showDots) {
                Row(
                    modifier = Modifier.weight(1f).horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    progress.forEach { seg ->
                        val active = current == seg.pageNumber
                        // 外层只负责可点区域，内层才是看得见的圆点
                        Box(
                            modifier = Modifier
                                .size(width = if (active) 34.dp else 20.dp, height = 44.dp)
                                .clip(RoundedCornerShape(99.dp))
                                .clickable { onChange(seg.pageNumber) },
                            contentAlignment = Alignment.Center
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(width = if (active) 22.dp else 10.dp, height = 10.dp)
                                    .clip(RoundedCornerShape(99.dp))
                                    .background(
                                        when {
                                            active -> ArcoColors.Primary
                                            seg.passed -> ArcoColors.Success
                                            else -> ArcoColors.BorderStrong
                                        }
                                    )
                            )
                        }
                    }
                }
            } else {
                Text(
                    "第 $current / ${progress.size} 段",
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = ArcoColors.TextPrimary,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.weight(1f)
                )
            }
            IconButton(onClick = { onChange(current + 1) }, enabled = current < progress.size, modifier = Modifier.size(44.dp)) {
                Icon(Icons.Rounded.ChevronRight, contentDescription = "下一段", tint = if (current < progress.size) ArcoColors.TextPrimary else ArcoColors.BorderStrong)
            }
        }
        if (showDots) {
            Text("第 $current / ${progress.size} 段", fontSize = 13.sp, color = ArcoColors.TextMuted, modifier = Modifier.padding(top = 2.dp))
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ReadActionBar(
    isListening: Boolean,
    isLoading: Boolean,
    onListen: () -> Unit,
    onListenLongPress: () -> Unit,
    isRecording: Boolean,
    isBusy: Boolean,
    recordSec: Int,
    estimatedSec: Int,
    onRecord: () -> Unit,
    maskMode: Int,
    onMask: () -> Unit
) {
    Surface(color = ArcoColors.PageBg) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            // 三个等宽的操作区：听示范 | 录音 | 遮盖。左右两块与录音按钮等高，各占自己的宽度，互不挤压。
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .height(84.dp)
                        .shadow(2.dp, RoundedCornerShape(16.dp))
                        .clip(RoundedCornerShape(16.dp))
                        .background(ArcoColors.CardBg)
                        .combinedClickable(onClick = onListen, onLongClick = onListenLongPress),
                    contentAlignment = Alignment.Center
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        if (isLoading) {
                            CircularProgressIndicator(modifier = Modifier.size(24.dp), strokeWidth = 2.dp, color = ArcoColors.Primary)
                        } else {
                            Icon(
                                if (isListening) Icons.Rounded.Stop else Icons.Rounded.VolumeUp,
                                contentDescription = null,
                                tint = ArcoColors.Primary,
                                modifier = Modifier.size(24.dp)
                            )
                        }
                        Spacer(Modifier.height(6.dp))
                        Text(
                            when {
                                isLoading -> "请稍等"
                                isListening -> "停止"
                                else -> "听示范"
                            },
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = ArcoColors.Primary,
                            maxLines = 1,
                            softWrap = false
                        )
                    }
                }

                Box(
                    modifier = Modifier
                        .size(84.dp)
                        .shadow(10.dp, CircleShape, ambientColor = ArcoColors.Primary, spotColor = ArcoColors.Primary)
                        .clip(CircleShape)
                        .background(if (isRecording) ArcoColors.Danger else ArcoColors.Primary)
                        .clickable(enabled = !isBusy, onClick = onRecord),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        if (isRecording) Icons.Rounded.Stop else Icons.Rounded.Mic,
                        contentDescription = "录音",
                        tint = Color.White,
                        modifier = Modifier.size(36.dp)
                    )
                }

                Box(
                    modifier = Modifier
                        .weight(1f)
                        .height(84.dp)
                        .shadow(2.dp, RoundedCornerShape(16.dp))
                        .clip(RoundedCornerShape(16.dp))
                        .background(ArcoColors.CardBg)
                        .clickable(onClick = onMask),
                    contentAlignment = Alignment.Center
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Icon(
                            Icons.Rounded.Visibility,
                            contentDescription = null,
                            tint = ArcoColors.TextPrimary,
                            modifier = Modifier.size(24.dp)
                        )
                        Spacer(Modifier.height(6.dp))
                        Text(
                            HomeAgenda.maskActionLabel(maskMode),
                            fontSize = 15.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = ArcoColors.TextPrimary,
                            maxLines = 1,
                            softWrap = false
                        )
                    }
                }
            }

            // 提示文字独占一整行，不受上面三块宽度的影响，不会被挤成窄窄的几行
            Spacer(Modifier.height(12.dp))
            val recordingTooLong = isRecording && recordSec >= LONG_RECORD_HINT_SEC
            val caption = when {
                isBusy -> "正在听写你的朗读…"
                isRecording -> "正在听你读 · ${formatSec(recordSec)}　读完了点一下" + if (recordingTooLong) "\n有点长了，读完请停下" else ""
                else -> "点一下开始背诵，读完再点一下" + if (estimatedSec > 0) "　大约 $estimatedSec 秒" else ""
            }
            Text(
                caption,
                modifier = Modifier.fillMaxWidth(),
                fontSize = 13.sp,
                lineHeight = 19.sp,
                textAlign = TextAlign.Center,
                color = if (recordingTooLong) ArcoColors.Danger else ArcoColors.TextSecondary
            )
        }
    }
}

// ===================== 结果态 =====================

@Composable
private fun ResultBody(
    pages: List<ArticlePageBlock>,
    article: ArticleItem,
    settings: AppSettings,
    segmentProgressList: List<SegmentProgress>,
    readingPage: Int,
    onPageChange: (Int) -> Unit,
    verdictOf: (ArticlePageBlock) -> HomeAgenda.Verdict,
    pagingEnabled: Boolean,
    detailsExpanded: Boolean,
    onToggleDetails: () -> Unit,
    onRecompute: (ArticlePageBlock, ReadingSession, String) -> Unit,
    isAiLoading: Boolean,
    onAiFeedback: (ArticlePageBlock, ReadingSession) -> Unit,
    recSentenceIndex: Int,
    recordSec: Int,
    playingAudioPath: String,
    ttsActiveKey: String,
    ttsLoadingKey: String,
    onReplay: (String) -> Unit,
    onListenSentence: (String, String) -> Unit,
    onRecordSentence: (PendingReadingError) -> Unit,
    onMarkResolved: (Int) -> Unit,
    onRetest: (PendingReadingError) -> Unit,
    hasNext: Boolean,
    onNext: () -> Unit,
    onReadAgain: () -> Unit,
    modifier: Modifier = Modifier
) {
    val pageCount = pages.size
    val pagerState = rememberSegmentPager(readingPage = readingPage, pageCount = pageCount, onPageChange = onPageChange)
    Column(modifier = modifier.fillMaxWidth()) {
        // 段切换条固定在翻页区上方，不随页面滑走
        if (pageCount > 1) {
            SegmentSwitcher(
                progress = segmentProgressList,
                current = readingPage,
                onChange = onPageChange,
                modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 10.dp)
            )
        }
        // 左右滑动翻页：每一段各自竖向滚动
        HorizontalPager(
            state = pagerState,
            modifier = Modifier.weight(1f).fillMaxWidth(),
            userScrollEnabled = pagingEnabled,
            beyondViewportPageCount = 1
        ) { page ->
            val block = pages.getOrElse(page) { pages.first() }
            val pageErrors = article.pendingErrors.filter { it.pageIndex == block.pageIndex }
            val latestForPage = article.sessions.lastOrNull { it.pageIndex == block.pageIndex }
            val latestDiff = remember(latestForPage?.recognizedText, block.text, settings.homophoneTolerance) {
                latestForPage?.let { ReadingDiffEngine.computeDiff(block.text, it.recognizedText, homophoneTolerance = settings.homophoneTolerance) }
            }
            // 每一段各自编辑识别出的文字：这一段来了新的朗读记录就换成最新的
            var editableTranscript by remember(block.pageIndex, latestForPage?.id) { mutableStateOf(latestForPage?.recognizedText.orEmpty()) }
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp)
            ) {
                VerdictCard(verdict = verdictOf(block), latestDiff = latestDiff)

                // 小标题 + 说明 + 卡片：标题和说明靠间距分开，不叠在一起
                Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.padding(start = 4.dp)) {
                    Text("读错的地方", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary)
                    when {
                        pageErrors.any { !it.resolved } -> Text("点「只练这句」单独重读", fontSize = 13.sp, lineHeight = 18.sp, color = ArcoColors.TextMuted)
                        latestForPage != null -> Text("这一段没有读错的地方", fontSize = 13.sp, lineHeight = 18.sp, color = ArcoColors.TextMuted)
                        else -> Text("读一遍就知道哪里读错了", fontSize = 13.sp, lineHeight = 18.sp, color = ArcoColors.TextMuted)
                    }
                }
                pageErrors
                    .sortedWith(compareBy<PendingReadingError> { it.resolved }.thenBy { it.sentenceIndex })
                    .forEach { err ->
                        ErrorCard(
                            err = err,
                            block = block,
                            recSentenceIndex = recSentenceIndex,
                            recordSec = recordSec,
                            playingAudioPath = playingAudioPath,
                            ttsActiveKey = ttsActiveKey,
                            ttsLoadingKey = ttsLoadingKey,
                            onReplay = onReplay,
                            onListen = onListenSentence,
                            onRecord = onRecordSentence,
                            onMarkResolved = onMarkResolved,
                            onRetest = onRetest
                        )
                    }

                if (latestForPage != null && latestDiff != null) {
                    DetailsCard(
                        sourceText = block.text,
                        expanded = detailsExpanded,
                        onToggle = onToggleDetails,
                        latestDiff = latestDiff,
                        editableTranscript = editableTranscript,
                        onTranscriptChange = { editableTranscript = it },
                        onRecompute = { onRecompute(block, latestForPage, editableTranscript.trim()) },
                        isAiLoading = isAiLoading,
                        onAiFeedback = { onAiFeedback(block, latestForPage) },
                        aiFeedback = latestForPage.aiFeedback
                    )
                }
            }
        }

        Surface(color = ArcoColors.PageBg) {
            Column(
                modifier = Modifier.fillMaxWidth().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Button(
                    onClick = onNext,
                    modifier = Modifier.fillMaxWidth().height(54.dp),
                    shape = RoundedCornerShape(16.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary)
                ) {
                    Text(
                        if (hasNext) "下一段：第 ${readingPage + 1} 段 →" else "完成",
                        fontSize = 17.sp,
                        fontWeight = FontWeight.Bold
                    )
                }
                OutlinedButton(
                    onClick = onReadAgain,
                    modifier = Modifier.fillMaxWidth().height(50.dp),
                    shape = RoundedCornerShape(16.dp)
                ) {
                    Text("再读一遍", fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}

@Composable
private fun VerdictCard(verdict: HomeAgenda.Verdict, latestDiff: ReadingDiffResult?) {
    val strong = if (verdict.passed) Color(0xFF1E7A39) else Color(0xFF9A4D00)
    val soft = if (verdict.passed) Color(0xFFCDE8D4) else Color(0xFFFBE3C4)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .shadow(4.dp, RoundedCornerShape(24.dp))
            .clip(RoundedCornerShape(24.dp))
            .background(if (verdict.passed) ArcoColors.SuccessLight else ArcoColors.WarningLight)
            .padding(start = 22.dp, end = 22.dp, top = 20.dp, bottom = 22.dp)
    ) {
        // 文字占满剩余宽度并在自己的范围内换行；圆环固定 84dp，两者之间留 16dp
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(verdict.title, fontSize = 30.sp, fontWeight = FontWeight.Bold, color = strong, lineHeight = 38.sp)
                Text(verdict.subtitle, fontSize = 15.sp, lineHeight = 21.sp, color = strong.copy(alpha = 0.9f))
            }
            if (latestDiff != null) {
                Spacer(Modifier.width(16.dp))
                val frac = (latestDiff.accuracy / 100f).coerceIn(0f, 1f)
                val color = if (verdict.passed) ArcoColors.Success else ArcoColors.Warning
                Box(
                    modifier = Modifier
                        .size(84.dp)
                        .clip(CircleShape)
                        .background(Brush.sweepGradient(0f to color, frac to color, frac to soft, 1f to soft)),
                    contentAlignment = Alignment.Center
                ) {
                    Box(modifier = Modifier.size(62.dp).clip(CircleShape).background(ArcoColors.CardBg), contentAlignment = Alignment.Center) {
                        Text("${latestDiff.accuracy}%", fontSize = 19.sp, fontWeight = FontWeight.Bold, color = strong)
                    }
                }
            }
        }
        if (latestDiff != null) {
            Spacer(Modifier.height(16.dp))
            val parts = listOfNotNull(
                "漏读 ${latestDiff.miss}".takeIf { latestDiff.miss > 0 },
                "读错 ${latestDiff.sub}".takeIf { latestDiff.sub > 0 },
                "多读 ${latestDiff.extra}".takeIf { latestDiff.extra > 0 }
            )
            Text("${latestDiff.ok} 个字读对", fontSize = 14.sp, lineHeight = 20.sp, fontWeight = FontWeight.SemiBold, color = strong)
            if (parts.isNotEmpty()) {
                Text(parts.joinToString(" · "), fontSize = 14.sp, lineHeight = 20.sp, color = strong.copy(alpha = 0.9f))
            }
        }
    }
}

private val blankRun = Regex(HomeAgenda.BLANK_CHAR + "+")

/** 原文用墨色，遮盖用的填空线用浅色 */
private fun buildMaskedAnnotated(text: String) = buildAnnotatedString {
    var i = 0
    for (m in blankRun.findAll(text)) {
        if (m.range.first > i) append(text.substring(i, m.range.first))
        withStyle(SpanStyle(color = ArcoColors.BorderStrong)) { append(m.value) }
        i = m.range.last + 1
    }
    if (i < text.length) append(text.substring(i))
}

/** 把摘要里提到的期望字词用荧光笔标出来 */
private fun buildSentenceAnnotated(text: String, tokens: List<String>) = buildAnnotatedString {
    var rest = text
    var guard = 0
    val sorted = tokens.filter { it.isNotEmpty() }.distinct().sortedByDescending { it.length }
    while (rest.isNotEmpty() && guard++ < 50) {
        var hit: Pair<String, Int>? = null
        for (t in sorted) {
            val i = rest.indexOf(t)
            if (i >= 0 && (hit == null || i < hit!!.second)) hit = t to i
        }
        if (hit == null) {
            append(rest)
            break
        }
        val (token, idx) = hit
        if (idx > 0) append(rest.substring(0, idx))
        withStyle(SpanStyle(background = ArcoColors.Highlight, fontWeight = FontWeight.SemiBold)) { append(token) }
        rest = rest.substring(idx + token.length)
    }
}

@Composable
private fun ErrorCard(
    err: PendingReadingError,
    block: ArticlePageBlock,
    recSentenceIndex: Int,
    recordSec: Int,
    playingAudioPath: String,
    ttsActiveKey: String,
    ttsLoadingKey: String,
    onReplay: (String) -> Unit,
    onListen: (String, String) -> Unit,
    onRecord: (PendingReadingError) -> Unit,
    onMarkResolved: (Int) -> Unit,
    onRetest: (PendingReadingError) -> Unit
) {
    val isThisRec = recSentenceIndex == err.sentenceIndex
    val isFailed = !err.resolved && err.lastRecognizedText.isNotBlank()
    val kind = HomeAgenda.errorKind(err.summary)
    val count = HomeAgenda.errorCount(err.summary)
    val tokens = remember(err.summary) { HomeAgenda.expectedTokens(err.summary) }
    val sentTtsKey = "verify_sent_${err.sentenceIndex}"
    val isPlayingSent = ttsActiveKey == sentTtsKey
    val isLoadingSent = ttsLoadingKey == sentTtsKey
    val sentenceNo = (err.sentenceIndex - block.sentenceStartIndex + 1).coerceAtLeast(1)

    ArcoCard(
        borderColor = if (err.resolved) ArcoColors.Success else if (isFailed) ArcoColors.Danger else ArcoColors.Warning,
        containerColor = if (err.resolved) Color(0xFFFBFEFB) else ArcoColors.CardBg
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            // 标签、句序、「再测」在一行里：前两个靠左排，「再测」靠右，中间用 weight 撑开
            Row(verticalAlignment = Alignment.CenterVertically) {
                ArcoTag(
                    if (err.resolved) "已读准" else "$kind $count 处",
                    bgColor = if (err.resolved) ArcoColors.SuccessLight else if (isFailed) ArcoColors.DangerLight else ArcoColors.WarningLight,
                    textColor = if (err.resolved) ArcoColors.Success else if (isFailed) ArcoColors.Danger else Color(0xFF9A4D00)
                )
                Spacer(Modifier.width(10.dp))
                Text("第 $sentenceNo 句", fontSize = 13.sp, color = ArcoColors.TextMuted)
                Spacer(Modifier.weight(1f))
                if (err.resolved) {
                    Text(
                        "再测",
                        fontSize = 13.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = ArcoColors.Primary,
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .clickable { onRetest(err) }
                            .padding(horizontal = 10.dp, vertical = 12.dp)
                    )
                }
            }
            Text(
                if (err.resolved) buildAnnotatedString { append(err.text) } else buildSentenceAnnotated(err.text, tokens),
                fontFamily = ReadingFontFamily,
                fontSize = 20.sp,
                lineHeight = 32.sp,
                color = ArcoColors.TextPrimary
            )
            if (isFailed) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("你读的是：${err.lastRecognizedText}", fontSize = 13.sp, lineHeight = 19.sp, color = ArcoColors.TextSecondary)
                    if (err.lastAudioPath.isNotEmpty() && File(err.lastAudioPath).exists()) {
                        Text(
                            if (playingAudioPath == err.lastAudioPath) "停止回听" else "回听我刚才的",
                            fontSize = 13.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = ArcoColors.Primary,
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .clickable { onReplay(err.lastAudioPath) }
                                .padding(horizontal = 10.dp, vertical = 12.dp)
                        )
                    }
                }
            }
            if (err.resolved) {
                Text("这句已经读准了", fontSize = 13.sp, lineHeight = 18.sp, color = ArcoColors.Success)
            } else {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(
                        onClick = { onListen(sentTtsKey, err.text) },
                        modifier = Modifier.weight(1f).height(48.dp),
                        shape = RoundedCornerShape(12.dp)
                    ) {
                        if (isLoadingSent) {
                            CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                        } else {
                            Icon(if (isPlayingSent) Icons.Rounded.Stop else Icons.Rounded.VolumeUp, contentDescription = null, modifier = Modifier.size(18.dp))
                        }
                        Spacer(Modifier.width(6.dp))
                        Text(if (isPlayingSent) "停止" else "听这句", fontSize = 14.sp, maxLines = 1)
                    }
                    Button(
                        onClick = { onRecord(err) },
                        modifier = Modifier.weight(1.3f).height(48.dp),
                        shape = RoundedCornerShape(12.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = if (isThisRec) ArcoColors.Danger else ArcoColors.Primary)
                    ) {
                        Icon(if (isThisRec) Icons.Rounded.Stop else Icons.Rounded.Mic, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(6.dp))
                        Text(
                            when {
                                isThisRec -> "读完了 (${formatSec(recordSec)})"
                                isFailed -> "再读一次这句"
                                else -> "只练这句"
                            },
                            fontSize = 14.sp,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1
                        )
                    }
                }
                Text(
                    "我读对了",
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    color = ArcoColors.TextSecondary,
                    modifier = Modifier
                        .align(Alignment.CenterHorizontally)
                        .clip(RoundedCornerShape(8.dp))
                        .clickable { onMarkResolved(err.sentenceIndex) }
                        .padding(horizontal = 16.dp, vertical = 13.dp)
                )
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DetailsCard(
    sourceText: String,
    expanded: Boolean,
    onToggle: () -> Unit,
    latestDiff: ReadingDiffResult,
    editableTranscript: String,
    onTranscriptChange: (String) -> Unit,
    onRecompute: () -> Unit,
    isAiLoading: Boolean,
    onAiFeedback: () -> Unit,
    aiFeedback: String
) {
    ArcoCard {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(8.dp)).clickable(onClick = onToggle).padding(vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text("逐字对照", fontSize = 16.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary, modifier = Modifier.weight(1f))
                Text(if (expanded) "收起" else "展开", fontSize = 14.sp, color = ArcoColors.Primary, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.width(2.dp))
                Icon(if (expanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, contentDescription = null, tint = ArcoColors.Primary, modifier = Modifier.size(22.dp))
            }
            if (expanded) {
                // 图例一行放不下时自动折行，最后一项不会被屏边裁掉
                FlowRow(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp)
                ) {
                    Text("绿=读对", fontSize = 13.sp, color = ArcoColors.Success)
                    Text("黄底=要注意", fontSize = 13.sp, color = Color(0xFF8A6D00))
                    Text("红删除线=漏读", fontSize = 13.sp, color = ArcoColors.Danger)
                    Text("橙=读错", fontSize = 13.sp, color = Color(0xFFB45309))
                    Text("蓝=多读", fontSize = 13.sp, color = ArcoColors.Review)
                }
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(ArcoColors.FillSubtle)
                        .padding(14.dp)
                ) {
                    val annotated = remember(latestDiff) { buildDiffAnnotatedString(latestDiff, sourceText) }
                    Text(annotated, fontSize = 16.sp, lineHeight = 27.sp, color = ArcoColors.TextPrimary)
                }
                OutlinedTextField(
                    value = editableTranscript,
                    onValueChange = onTranscriptChange,
                    modifier = Modifier.fillMaxWidth(),
                    label = { Text("识别出的文字（可以修改后重新比对）", fontSize = 13.sp) },
                    textStyle = TextStyle(fontSize = 14.sp, lineHeight = 21.sp, color = ArcoColors.TextPrimary),
                    minLines = 2,
                    maxLines = 5
                )
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    OutlinedButton(
                        onClick = onRecompute,
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(12.dp)
                    ) { Text("重新比对", fontSize = 14.sp, maxLines = 1) }
                    Button(
                        onClick = onAiFeedback,
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(12.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.PrimaryLight, contentColor = ArcoColors.Primary)
                    ) {
                        if (isAiLoading) {
                            CircularProgressIndicator(modifier = Modifier.size(15.dp), strokeWidth = 2.dp, color = ArcoColors.Primary)
                            Spacer(Modifier.width(6.dp))
                            Text("点评中…", fontSize = 14.sp, maxLines = 1)
                        } else {
                            Icon(Icons.Rounded.AutoAwesome, contentDescription = null, modifier = Modifier.size(16.dp))
                            Spacer(Modifier.width(6.dp))
                            Text("AI 点评", fontSize = 14.sp, maxLines = 1)
                        }
                    }
                }
                if (aiFeedback.isNotEmpty()) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(ArcoColors.FillSubtle)
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp)
                    ) {
                        Text("AI 点评", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                        Text(aiFeedback, fontSize = 14.sp, lineHeight = 21.sp, color = ArcoColors.TextSecondary)
                    }
                }
            }
        }
    }
}

// ===================== 更多 / 朗读记录 =====================

@Composable
private fun MoreItem(label: String, danger: Boolean = false, onClick: () -> Unit) {
    Text(
        label,
        fontSize = 16.sp,
        color = if (danger) ArcoColors.Danger else ArcoColors.TextPrimary,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 14.dp)
    )
}

@Composable
private fun HistoryDialog(
    sessions: List<ReadingSession>,
    pages: List<ArticlePageBlock>,
    playingAudioPath: String,
    onReplay: (String) -> Unit,
    onOpen: (ReadingSession) -> Unit,
    onDismiss: () -> Unit
) {
    val reversed = remember(sessions) { sessions.asReversed() }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(
            modifier = Modifier.fillMaxSize().padding(12.dp),
            shape = RoundedCornerShape(20.dp),
            color = ArcoColors.PageBg
        ) {
            Column(modifier = Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
                Row(
                    modifier = Modifier.fillMaxWidth().padding(start = 20.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Text("朗读记录", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary)
                        Text("点一条可以看到那一次的逐字对照", fontSize = 13.sp, color = ArcoColors.TextMuted)
                    }
                    IconButton(onClick = onDismiss) { Icon(Icons.Rounded.Close, contentDescription = "关闭", tint = ArcoColors.TextSecondary) }
                }
                if (reversed.isEmpty()) {
                    Box(Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                        Text("还没有朗读记录", fontSize = 15.sp, color = ArcoColors.TextMuted)
                    }
                } else {
                    LazyColumn(
                        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 20.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp)
                    ) {
                        items(reversed, key = { it.id }) { sess ->
                            ArcoCard(onClick = { onOpen(sess) }) {
                                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                            Text(
                                                "第 ${sess.pageIndex + 1} 段 · ${sess.accuracy}%",
                                                fontSize = 16.sp,
                                                fontWeight = FontWeight.SemiBold,
                                                color = if (sess.accuracy >= 95) ArcoColors.Success else ArcoColors.TextPrimary
                                            )
                                            Text(
                                                "${sess.createdAtLabel} · ${sess.mode} · ${sess.durationSec} 秒",
                                                fontSize = 13.sp,
                                                color = ArcoColors.TextMuted
                                            )
                                        }
                                        if (sess.audioPath.isNotEmpty() && File(sess.audioPath).exists()) {
                                            Spacer(Modifier.width(8.dp))
                                            Text(
                                                if (playingAudioPath == sess.audioPath) "停止" else "回听",
                                                fontSize = 13.sp,
                                                fontWeight = FontWeight.SemiBold,
                                                color = ArcoColors.Primary,
                                                modifier = Modifier
                                                    .clip(RoundedCornerShape(8.dp))
                                                    .clickable { onReplay(sess.audioPath) }
                                                    .padding(horizontal = 12.dp, vertical = 13.dp)
                                            )
                                        }
                                    }
                                    Text(
                                        pages.getOrNull(sess.pageIndex)?.text?.lineSequence()?.firstOrNull()?.take(24).orEmpty(),
                                        fontSize = 13.sp,
                                        color = ArcoColors.TextSecondary,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** 某一次朗读的结果：准确度、读对/漏读/读错/多读、逐字对照 */
@Composable
private fun SessionResultDialog(session: ReadingSession, block: ArticlePageBlock, onDismiss: () -> Unit) {
    val diff = remember(session.id, session.recognizedText, block.text) {
        ReadingDiffEngine.computeDiff(block.text, session.recognizedText, homophoneTolerance = true)
    }
    val annotated = remember(diff) { buildDiffAnnotatedString(diff, block.text) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text("第 ${session.pageIndex + 1} 段 · ${session.accuracy}%", fontWeight = FontWeight.Bold, fontSize = 18.sp)
                Text("${session.createdAtLabel} · ${session.durationSec} 秒", fontSize = 13.sp, color = ArcoColors.TextMuted, fontWeight = FontWeight.Normal)
            }
        },
        text = {
            Column(
                modifier = Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                val parts = listOf("读对 ${diff.ok}") + listOfNotNull(
                    "漏读 ${diff.miss}".takeIf { diff.miss > 0 },
                    "读错 ${diff.sub}".takeIf { diff.sub > 0 },
                    "多读 ${diff.extra}".takeIf { diff.extra > 0 }
                )
                Text(parts.joinToString("　"), fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(ArcoColors.FillSubtle)
                        .padding(14.dp)
                ) {
                    Text(annotated, fontSize = 15.sp, lineHeight = 25.sp, color = ArcoColors.TextPrimary)
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text("关闭") } }
    )
}

/** 转写失败后保留的录音，等待用户重试或放弃 */
private data class PendingTranscribe(val file: File, val durationSec: Int, val targetSentenceIdx: Int)

/** 录音超过该秒数时提示及时停止（单段识别有时长上限，超长会在停顿处自动分段） */
private const val LONG_RECORD_HINT_SEC = 100
