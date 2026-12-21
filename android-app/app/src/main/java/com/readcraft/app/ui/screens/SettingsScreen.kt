package com.readcraft.app.ui.screens

import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowBack
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.SystemUpdate
import androidx.compose.material.icons.rounded.Upload
import androidx.compose.material.icons.rounded.VolumeUp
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.readcraft.app.audio.TtsPronunciationPlayer
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.model.LocalDatabaseSnapshot
import com.readcraft.app.network.AiClient
import com.readcraft.app.network.AppUpdateInfo
import com.readcraft.app.network.AppUpdater
import com.readcraft.app.network.VersionUtils
import com.readcraft.app.ui.components.ArcoCard
import com.readcraft.app.ui.components.ArcoSegmentedBar
import com.readcraft.app.ui.components.ArcoTag
import com.readcraft.app.ui.theme.ArcoColors
import kotlinx.coroutines.launch
import java.io.File

@Composable
fun SettingsScreen(
    snapshot: LocalDatabaseSnapshot,
    repo: LocalStoreRepository,
    aiClient: AiClient,
    appUpdater: AppUpdater,
    onBack: (() -> Unit)? = null
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var settings by remember(snapshot.settings) { mutableStateOf(snapshot.settings) }
    var testingKey by remember { mutableStateOf("") }
    var isCheckingUpdate by remember { mutableStateOf(false) }
    var foundUpdate by remember { mutableStateOf<AppUpdateInfo?>(null) }
    val currentVer = remember { appUpdater.currentVersionName() }
    val ttsPreviewPlayer = remember { TtsPronunciationPlayer(context, aiClient) }
    var ttsPreviewActive by remember { mutableStateOf(false) }
    var ttsPreviewLoading by remember { mutableStateOf(false) }
    DisposableEffect(Unit) {
        onDispose { ttsPreviewPlayer.release() }
    }

    val exportLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("application/json")
    ) { uri: Uri? ->
        if (uri != null) {
            runCatching {
                context.contentResolver.openOutputStream(uri)?.use { out ->
                    out.write(repo.exportBackupJson().toByteArray(Charsets.UTF_8))
                }
            }.onSuccess {
                Toast.makeText(context, "备份已复制", Toast.LENGTH_SHORT).show()
            }.onFailure {
                Toast.makeText(context, "导出失败：${it.message}", Toast.LENGTH_SHORT).show()
            }
        }
    }

    val importLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument()
    ) { uri: Uri? ->
        if (uri != null) {
            runCatching {
                val raw = context.contentResolver.openInputStream(uri)?.bufferedReader()?.readText().orEmpty()
                repo.importBackupJson(raw)
            }.onSuccess { ok ->
                Toast.makeText(context, if (ok) "本地数据恢复成功" else "备份文件格式无效", Toast.LENGTH_SHORT).show()
            }.onFailure {
                Toast.makeText(context, "导入失败：${it.message}", Toast.LENGTH_SHORT).show()
            }
        }
    }

    fun testProvider(provider: String) {
        repo.saveSettings(settings)
        val p = if (provider == "zhipu") settings.zhipu else settings.deepseek
        testingKey = provider
        scope.launch {
            runCatching { aiClient.testConnection(p) }
                .onSuccess { ms ->
                    testingKey = ""
                    Toast.makeText(context, "${p.name} 连接成功 (${ms}ms)", Toast.LENGTH_SHORT).show()
                }
                .onFailure { err ->
                    testingKey = ""
                    Toast.makeText(context, "连接失败：${err.message}", Toast.LENGTH_LONG).show()
                }
        }
    }

    Column(modifier = Modifier.fillMaxSize().background(ArcoColors.PageBg)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(ArcoColors.CardBg)
                .statusBarsPadding()
                .padding(start = 4.dp, end = 16.dp, top = 4.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (onBack != null) {
                IconButton(onClick = onBack, modifier = Modifier.size(44.dp)) {
                    Icon(Icons.Rounded.ArrowBack, contentDescription = "返回", tint = ArcoColors.TextPrimary)
                }
            }
            // 标题占满剩余宽度，长说明只在自己的一行里省略
            Column(modifier = Modifier.weight(1f).padding(start = if (onBack != null) 4.dp else 12.dp)) {
                Text("家长中心", fontSize = 22.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary)
                Text("识别服务、朗读语音、阅读设置和备份", fontSize = 13.sp, color = ArcoColors.TextMuted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.Border))

        Column(
            modifier = Modifier
                .weight(1f)
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(start = 14.dp, end = 14.dp, top = 14.dp, bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // DeepSeek Profile
            ArcoCard {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Column(modifier = Modifier.weight(1f).padding(end = 8.dp)) {
                        Text("识别服务（DeepSeek）", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = ArcoColors.Primary)
                        Text("用来听录音、认照片里的字、读示范音", fontSize = 13.sp, color = ArcoColors.TextMuted)
                    }
                    TestChipButton(isTesting = testingKey == "deepseek") { testProvider("deepseek") }
                }
                Spacer(Modifier.height(12.dp))
                OutlinedTextField(
                    value = settings.deepseek.apiKey,
                    onValueChange = { settings = settings.copy(deepseek = settings.deepseek.copy(apiKey = it)) },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    label = { Text("API Key（只存在这台设备上）") }
                )
                // 服务地址和模型名一般不用改：收进「高级设置」，家长第一眼只需要填 API Key
                var showAdvanced by remember { mutableStateOf(false) }
                Text(
                    if (showAdvanced) "收起高级设置" else "高级设置",
                    fontSize = 13.sp,
                    fontWeight = FontWeight.Medium,
                    color = ArcoColors.TextSecondary,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable { showAdvanced = !showAdvanced }
                        .padding(top = 14.dp, bottom = 14.dp)
                )
                if (showAdvanced) {
                    OutlinedTextField(
                        value = settings.deepseek.baseUrl,
                        onValueChange = { settings = settings.copy(deepseek = settings.deepseek.copy(baseUrl = it)) },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        label = { Text("服务地址（一般不用改）") }
                    )
                    Spacer(Modifier.height(8.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = settings.deepseek.visionModel,
                            onValueChange = { settings = settings.copy(deepseek = settings.deepseek.copy(visionModel = it)) },
                            modifier = Modifier.weight(1f),
                            singleLine = true,
                            label = { Text("看图用的模型") }
                        )
                        OutlinedTextField(
                            value = settings.deepseek.textModel,
                            onValueChange = { settings = settings.copy(deepseek = settings.deepseek.copy(textModel = it)) },
                            modifier = Modifier.weight(1f),
                            singleLine = true,
                            label = { Text("点评用的模型") }
                        )
                    }
                }
            }

            // 备用服务（智谱）：一般用不到，默认折叠，只留一个标题行
            var showZhipu by remember { mutableStateOf(false) }
            ArcoCard {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(8.dp))
                        .clickable { showZhipu = !showZhipu }
                        .padding(bottom = if (showZhipu) 8.dp else 0.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f).padding(end = 12.dp)) {
                        Text("备用服务（智谱）", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                        Text("DeepSeek 不方便时可以用它", fontSize = 13.sp, color = ArcoColors.TextMuted)
                    }
                    Icon(
                        if (showZhipu) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore,
                        contentDescription = if (showZhipu) "收起" else "展开",
                        tint = ArcoColors.TextSecondary,
                        modifier = Modifier.size(44.dp).padding(10.dp)
                    )
                }
                if (showZhipu) {
                    Spacer(Modifier.height(4.dp))
                    OutlinedTextField(
                        value = settings.zhipu.apiKey,
                        onValueChange = { settings = settings.copy(zhipu = settings.zhipu.copy(apiKey = it)) },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        label = { Text("智谱 API Key") }
                    )
                    Spacer(Modifier.height(8.dp))
                    Text("通道", fontSize = 13.sp, color = ArcoColors.TextSecondary)
                    Spacer(Modifier.height(6.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .background(if (settings.zhipu.baseUrl.contains("/coding/")) ArcoColors.PrimaryLight else ArcoColors.PageBg)
                                .clickable { settings = settings.copy(zhipu = settings.zhipu.copy(baseUrl = "https://open.bigmodel.cn/api/coding/paas/v4")) }
                                .padding(horizontal = 14.dp, vertical = 12.dp)
                        ) { Text("默认通道", fontSize = 13.sp, color = if (settings.zhipu.baseUrl.contains("/coding/")) ArcoColors.Primary else ArcoColors.TextSecondary) }
                        Box(
                            modifier = Modifier
                                .clip(RoundedCornerShape(8.dp))
                                .background(if (!settings.zhipu.baseUrl.contains("/coding/")) ArcoColors.PrimaryLight else ArcoColors.PageBg)
                                .clickable { settings = settings.copy(zhipu = settings.zhipu.copy(baseUrl = "https://open.bigmodel.cn/api/paas/v4")) }
                                .padding(horizontal = 14.dp, vertical = 12.dp)
                        ) { Text("标准通道", fontSize = 13.sp, color = if (!settings.zhipu.baseUrl.contains("/coding/")) ArcoColors.Primary else ArcoColors.TextSecondary) }
                    }
                    Spacer(Modifier.height(8.dp))
                    OutlinedTextField(
                        value = settings.zhipu.baseUrl,
                        onValueChange = { settings = settings.copy(zhipu = settings.zhipu.copy(baseUrl = it)) },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        label = { Text("服务地址（一般不用改）") }
                    )
                    Spacer(Modifier.height(8.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(
                            value = settings.zhipu.textModel,
                            onValueChange = { settings = settings.copy(zhipu = settings.zhipu.copy(textModel = it)) },
                            modifier = Modifier.weight(1f),
                            singleLine = true,
                            label = { Text("点评用的模型") }
                        )
                        OutlinedTextField(
                            value = settings.zhipu.visionModel,
                            onValueChange = { settings = settings.copy(zhipu = settings.zhipu.copy(visionModel = it)) },
                            modifier = Modifier.weight(1f),
                            singleLine = true,
                            label = { Text("看图用的模型") }
                        )
                    }
                    Spacer(Modifier.height(12.dp))
                    TestChipButton(isTesting = testingKey == "zhipu") { testProvider("zhipu") }
                }
            }
            // Role routing
            ArcoCard {
                Text("哪些功能用哪个服务", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(8.dp))
                Text("拍照批改、看图认字时用哪个", fontSize = 13.sp, color = ArcoColors.TextSecondary)
                Spacer(Modifier.height(4.dp))
                ArcoSegmentedBar(
                    options = listOf("DeepSeek (${settings.deepseek.visionModel})", "智谱 (${settings.zhipu.visionModel})"),
                    selectedIndex = if (settings.routeVision == "zhipu") 1 else 0,
                    onSelect = { settings = settings.copy(routeVision = if (it == 1) "zhipu" else "deepseek") }
                )
                Spacer(Modifier.height(10.dp))
                Text("朗读点评、作业批改时用哪个", fontSize = 13.sp, color = ArcoColors.TextSecondary)
                Spacer(Modifier.height(4.dp))
                ArcoSegmentedBar(
                    options = listOf("DeepSeek (${settings.deepseek.textModel})", "智谱 (${settings.zhipu.textModel})"),
                    selectedIndex = if (settings.routeText == "zhipu") 1 else 0,
                    onSelect = { settings = settings.copy(routeText = if (it == 1) "zhipu" else "deepseek") }
                )
            }

            // TTS Pronunciation Settings
            ArcoCard {
                Text("示范读音", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(4.dp))
                Text(
                    "推荐开启 DeepSeek AI 真人语音（带本地音频缓存、慢速不变调）；离线或未填 Key 时自动回退系统高质量音色，并修正《岳阳楼记》“浩浩汤汤(shāng shāng)”等古文多音字。",
                    fontSize = 13.sp,
                    color = ArcoColors.TextMuted,
                    lineHeight = 16.sp
                )
                Spacer(Modifier.height(8.dp))
                ArcoSegmentedBar(
                    options = listOf("DeepSeek 真人语音", "仅系统离线语音"),
                    selectedIndex = if (settings.ttsMode == "system") 1 else 0,
                    onSelect = { settings = settings.copy(ttsMode = if (it == 1) "system" else "deepseek") }
                )
                if (settings.ttsMode != "system") {
                    Spacer(Modifier.height(8.dp))
                    Text("声音", fontSize = 13.sp, color = ArcoColors.TextSecondary)
                    Spacer(Modifier.height(4.dp))
                    ArcoSegmentedBar(
                        options = listOf("海星女声 (stella)", "暗潮男声 (tide)"),
                        selectedIndex = if (settings.ttsVoice == "tide") 1 else 0,
                        onSelect = { settings = settings.copy(ttsVoice = if (it == 1) "tide" else "stella") }
                    )
                }
                Spacer(Modifier.height(10.dp))
                Button(
                    onClick = {
                        if (ttsPreviewActive || ttsPreviewLoading) {
                            ttsPreviewPlayer.stop()
                            ttsPreviewActive = false
                            ttsPreviewLoading = false
                            return@Button
                        }
                        repo.saveSettings(settings)
                        ttsPreviewPlayer.speak(
                            key = "settings_preview",
                            text = "予观夫巴陵胜状，在洞庭一湖。衔远山，吞长江，浩浩汤汤，横无际涯，朝晖夕阴，气象万千。",
                            lang = "ZH",
                            settings = settings,
                            slow = false,
                            loop = false,
                            onState = { activeKey, loading ->
                                ttsPreviewActive = activeKey.isNotEmpty()
                                ttsPreviewLoading = loading
                            },
                            onNotice = { msg ->
                                Toast.makeText(context, msg, Toast.LENGTH_SHORT).show()
                            }
                        )
                    },
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (ttsPreviewActive || ttsPreviewLoading) ArcoColors.Primary else ArcoColors.PrimaryLight,
                        contentColor = if (ttsPreviewActive || ttsPreviewLoading) Color.White else ArcoColors.Primary
                    ),
                    shape = RoundedCornerShape(8.dp)
                ) {
                    if (ttsPreviewLoading) {
                        CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp, color = Color.White)
                    } else {
                        Icon(
                            if (ttsPreviewActive) Icons.Rounded.Stop else Icons.Rounded.VolumeUp,
                            contentDescription = null,
                            modifier = Modifier.size(16.dp)
                        )
                    }
                    Spacer(Modifier.width(6.dp))
                    Text(
                        when {
                            ttsPreviewLoading -> "正在合成真人语音…"
                            ttsPreviewActive -> "停止试听"
                            else -> "试听《岳阳楼记》· 校验「浩浩汤汤」读音"
                        },
                        fontSize = 14.sp,
                        fontWeight = FontWeight.SemiBold,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }

            // Reading & Pagination Settings
            ArcoCard {
                Text("阅读设置", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(8.dp))
                StepperRow(
                    label = "每句读到多少算过关",
                    valueText = "${settings.passThreshold}%",
                    onMinus = { settings = settings.copy(passThreshold = (settings.passThreshold - 5).coerceAtLeast(80)) },
                    onPlus = { settings = settings.copy(passThreshold = (settings.passThreshold + 5).coerceAtMost(100)) }
                )
                StepperRow(
                    label = "每段句数",
                    valueText = "${settings.sentencesPerPage} 句",
                    onMinus = { settings = settings.copy(sentencesPerPage = (settings.sentencesPerPage - 1).coerceAtLeast(2)) },
                    onPlus = { settings = settings.copy(sentencesPerPage = (settings.sentencesPerPage + 1).coerceAtMost(15)) }
                )
                StepperRow(
                    label = "列表每页显示条数",
                    valueText = "${settings.listPageSize} 条",
                    onMinus = { settings = settings.copy(listPageSize = (settings.listPageSize - 5).coerceAtLeast(5)) },
                    onPlus = { settings = settings.copy(listPageSize = (settings.listPageSize + 5).coerceAtMost(30)) }
                )
                Spacer(Modifier.height(8.dp))
                Text("读音相近的字算读对", fontSize = 14.sp, fontWeight = FontWeight.Medium, color = ArcoColors.TextPrimary)
                Spacer(Modifier.height(2.dp))
                Text(
                    "比如把「汤」听成「商」，算读对。古文里读音特殊的字很适合打开。",
                    fontSize = 13.sp,
                    color = ArcoColors.TextMuted,
                    lineHeight = 16.sp
                )
                Spacer(Modifier.height(6.dp))
                ArcoSegmentedBar(
                    options = listOf("开启（推荐）", "关闭（严格逐字）"),
                    selectedIndex = if (settings.homophoneTolerance) 0 else 1,
                    onSelect = { settings = settings.copy(homophoneTolerance = it == 0) }
                )
                Spacer(Modifier.height(10.dp))
                Button(
                    onClick = {
                        repo.saveSettings(settings)
                        Toast.makeText(context, "配置已保存到本机", Toast.LENGTH_SHORT).show()
                    },
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                    shape = RoundedCornerShape(8.dp)
                ) {
                    Icon(Icons.Rounded.Check, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(6.dp))
                    Text("保存设置", fontWeight = FontWeight.SemiBold)
                }
            }

            // Local Backup
            ArcoCard {
                Text("备份与恢复", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Text(
                    "这台设备上保存了：${snapshot.articles.size} 篇文章 · ${snapshot.homeworks.size} 份作业",
                    fontSize = 13.sp,
                    color = ArcoColors.TextMuted
                )
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(
                        onClick = { exportLauncher.launch("readcraft-backup.json") },
                        modifier = Modifier.weight(1f),
                        colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.PrimaryLight, contentColor = ArcoColors.Primary),
                        shape = RoundedCornerShape(8.dp)
                    ) {
                        Icon(Icons.Rounded.Download, contentDescription = null, modifier = Modifier.size(15.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("导出备份", fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    }
                    OutlinedButton(
                        onClick = { importLauncher.launch(arrayOf("application/json", "*/*")) },
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(8.dp)
                    ) {
                        Icon(Icons.Rounded.Upload, contentDescription = null, modifier = Modifier.size(15.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("导入恢复", fontSize = 14.sp)
                    }
                }
            }

            // Serverless Update via GitHub Releases
            ArcoCard {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("版本与更新", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                        Text("更新源：GitHub Releases 静态清单（免自建服务器）", fontSize = 13.sp, color = ArcoColors.TextMuted)
                    }
                    ArcoTag("v$currentVer", ArcoColors.PrimaryLight, ArcoColors.Primary)
                }
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = settings.updateProxyUrl,
                    onValueChange = { settings = settings.copy(updateProxyUrl = it) },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    label = { Text("下载加速地址（一般不用填）") },
                    placeholder = { Text("如 https://ghfast.top/") }
                )
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Button(
                        onClick = {
                            if (isCheckingUpdate) return@Button
                            repo.saveSettings(settings)
                            isCheckingUpdate = true
                            scope.launch {
                                runCatching {
                                    appUpdater.checkForUpdate(settings.updateProxyUrl)
                                }.onSuccess { info ->
                                    isCheckingUpdate = false
                                    if (info.hasUpdate) {
                                        foundUpdate = info
                                    } else {
                                        Toast.makeText(context, "当前已是最新版本 (v$currentVer)", Toast.LENGTH_SHORT).show()
                                    }
                                }.onFailure { err ->
                                    isCheckingUpdate = false
                                    Toast.makeText(context, "检查更新失败：${err.message}", Toast.LENGTH_LONG).show()
                                }
                            }
                        },
                        modifier = Modifier.weight(1f),
                        colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                        shape = RoundedCornerShape(8.dp)
                    ) {
                        if (isCheckingUpdate) {
                            CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp, color = Color.White)
                        } else {
                            Icon(Icons.Rounded.SystemUpdate, contentDescription = null, modifier = Modifier.size(15.dp))
                        }
                        Spacer(Modifier.width(5.dp))
                        Text(if (isCheckingUpdate) "检查中…" else "检查新版本", fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    }
                    OutlinedButton(
                        onClick = { appUpdater.openUrlInBrowser(VersionUtils.RELEASES_PAGE_URL) },
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(8.dp)
                    ) {
                        Text("打开发布页", fontSize = 14.sp)
                    }
                }
            }
        }
    }

    foundUpdate?.let { info ->
        AppUpdateDialog(
            info = info,
            proxyUrl = settings.updateProxyUrl,
            appUpdater = appUpdater,
            onDismiss = { foundUpdate = null }
        )
    }
}

@Composable
fun AppUpdateDialog(
    info: AppUpdateInfo,
    proxyUrl: String,
    appUpdater: AppUpdater,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var isDownloading by remember { mutableStateOf(false) }
    var progressPct by remember { mutableIntStateOf(0) }
    var downloadedApk by remember { mutableStateOf<File?>(null) }
    var errorMsg by remember { mutableStateOf("") }

    AlertDialog(
        onDismissRequest = { if (!isDownloading) onDismiss() },
        title = {
            Text("发现新版本 ${info.tag}", fontWeight = FontWeight.Bold)
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    "当前版本 v${appUpdater.currentVersionName()} → 最新版本 v${info.version}",
                    fontSize = 14.sp,
                    color = ArcoColors.Primary,
                    fontWeight = FontWeight.SemiBold
                )
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(6.dp))
                        .background(ArcoColors.FillSubtle)
                        .padding(8.dp)
                ) {
                    Text(
                        info.releaseNotes.take(450),
                        fontSize = 14.sp,
                        color = ArcoColors.TextSecondary,
                        lineHeight = 18.sp
                    )
                }
                if (isDownloading) {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        LinearProgressIndicator(
                            progress = { (progressPct / 100f).coerceIn(0f, 1f) },
                            modifier = Modifier.fillMaxWidth(),
                            color = ArcoColors.Primary
                        )
                        Text("正在下载安装包… $progressPct%", fontSize = 13.sp, color = ArcoColors.Primary)
                    }
                }
                if (errorMsg.isNotEmpty()) {
                    Text(errorMsg, fontSize = 13.sp, color = ArcoColors.Danger)
                }
            }
        },
        confirmButton = {
            Button(
                enabled = !isDownloading,
                onClick = {
                    val readyFile = downloadedApk
                    if (readyFile != null && readyFile.exists()) {
                        appUpdater.installApk(readyFile)
                        return@Button
                    }
                    if (!info.downloadUrl.lowercase().endsWith(".apk")) {
                        appUpdater.openUrlInBrowser(info.releasePageUrl)
                        onDismiss()
                        return@Button
                    }
                    errorMsg = ""
                    isDownloading = true
                    progressPct = 0
                    scope.launch {
                        runCatching {
                            appUpdater.downloadApk(info.downloadUrl, proxyUrl) { pct ->
                                progressPct = pct
                            }
                        }.onSuccess { file ->
                            isDownloading = false
                            downloadedApk = file
                            val launched = appUpdater.installApk(file)
                            if (launched) {
                                Toast.makeText(context, "已调起系统安装器", Toast.LENGTH_SHORT).show()
                            }
                        }.onFailure { err ->
                            isDownloading = false
                            errorMsg = "下载失败：${err.message}（可尝试配置加速代理或用浏览器下载）"
                        }
                    }
                },
                colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary)
            ) {
                Text(
                    when {
                        isDownloading -> "下载中 $progressPct%"
                        downloadedApk != null -> "立即安装"
                        else -> "下载并安装"
                    },
                    fontSize = 14.sp,
                    fontWeight = FontWeight.SemiBold
                )
            }
        },
        dismissButton = {
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                TextButton(
                    enabled = !isDownloading,
                    onClick = {
                        appUpdater.openUrlInBrowser(VersionUtils.applyProxyPrefix(info.downloadUrl, proxyUrl))
                    }
                ) { Text("浏览器下载", fontSize = 14.sp) }
                TextButton(enabled = !isDownloading, onClick = onDismiss) {
                    Text("稍后", fontSize = 14.sp)
                }
            }
        }
    )
}

@Composable
private fun TestChipButton(isTesting: Boolean, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(ArcoColors.PrimaryLight)
            .clickable(enabled = !isTesting, onClick = onClick)
            .padding(horizontal = 9.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(Icons.Rounded.Bolt, contentDescription = null, tint = ArcoColors.Primary, modifier = Modifier.size(14.dp))
        Spacer(Modifier.width(2.dp))
        Text(if (isTesting) "测试中" else "测试", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Primary)
    }
}

@Composable
private fun StepperRow(
    label: String,
    valueText: String,
    onMinus: () -> Unit,
    onPlus: () -> Unit
) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(vertical = 6.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            label,
            fontSize = 14.sp,
            color = ArcoColors.TextPrimary,
            modifier = Modifier.weight(1f).padding(end = 8.dp)
        )
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(
                modifier = Modifier
                    .size(28.dp)
                    .clip(RoundedCornerShape(6.dp))
                    .background(ArcoColors.PageBg)
                    .clickable(onClick = onMinus),
                contentAlignment = Alignment.Center
            ) { Text("-", fontSize = 15.sp, fontWeight = FontWeight.Bold) }
            Text(valueText, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Primary)
            Box(
                modifier = Modifier
                    .size(28.dp)
                    .clip(RoundedCornerShape(6.dp))
                    .background(ArcoColors.PageBg)
                    .clickable(onClick = onPlus),
                contentAlignment = Alignment.Center
            ) { Text("+", fontSize = 15.sp, fontWeight = FontWeight.Bold) }
        }
    }
}
