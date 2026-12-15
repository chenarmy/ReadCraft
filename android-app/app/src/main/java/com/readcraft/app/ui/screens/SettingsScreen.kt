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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Upload
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.readcraft.app.data.LocalStoreRepository
import com.readcraft.app.model.LocalDatabaseSnapshot
import com.readcraft.app.network.AiClient
import com.readcraft.app.ui.components.ArcoCard
import com.readcraft.app.ui.components.ArcoSegmentedBar
import com.readcraft.app.ui.theme.ArcoColors
import kotlinx.coroutines.launch

@Composable
fun SettingsScreen(
    snapshot: LocalDatabaseSnapshot,
    repo: LocalStoreRepository,
    aiClient: AiClient
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var settings by remember(snapshot.settings) { mutableStateOf(snapshot.settings) }
    var testingKey by remember { mutableStateOf("") }

    val exportLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.CreateDocument("application/json")
    ) { uri: Uri? ->
        if (uri != null) {
            runCatching {
                context.contentResolver.openOutputStream(uri)?.use { out ->
                    out.write(repo.exportBackupJson().toByteArray(Charsets.UTF_8))
                }
            }.onSuccess {
                Toast.makeText(context, "本地 JSON 备份已导出", Toast.LENGTH_SHORT).show()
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
        Column(
            modifier = Modifier.fillMaxWidth().background(Color.White).padding(horizontal = 16.dp, vertical = 12.dp)
        ) {
            Text("模型与本地设置", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = ArcoColors.TextPrimary)
            Text("DeepSeek + 智谱 GLM Coding Plan · 100% 本地隐私存储", fontSize = 11.sp, color = ArcoColors.TextMuted)
        }
        Box(Modifier.fillMaxWidth().height(1.dp).background(ArcoColors.Border))

        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp)
        ) {
            // DeepSeek Profile
            ArcoCard {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("DeepSeek（主力全能配置）", fontSize = 14.sp, fontWeight = FontWeight.Bold, color = ArcoColors.Primary)
                        Text("支持 /v1/tools/asr、/v1/tools/ocr、deepseek-flash 与推理", fontSize = 11.sp, color = ArcoColors.TextMuted)
                    }
                    TestChipButton(isTesting = testingKey == "deepseek") { testProvider("deepseek") }
                }
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = settings.deepseek.baseUrl,
                    onValueChange = { settings = settings.copy(deepseek = settings.deepseek.copy(baseUrl = it)) },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    label = { Text("Base URL") }
                )
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = settings.deepseek.apiKey,
                    onValueChange = { settings = settings.copy(deepseek = settings.deepseek.copy(apiKey = it)) },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    label = { Text("DeepSeek API Key（仅存本机）") }
                )
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = settings.deepseek.visionModel,
                        onValueChange = { settings = settings.copy(deepseek = settings.deepseek.copy(visionModel = it)) },
                        modifier = Modifier.weight(1f),
                        singleLine = true,
                        label = { Text("多模态模型") }
                    )
                    OutlinedTextField(
                        value = settings.deepseek.textModel,
                        onValueChange = { settings = settings.copy(deepseek = settings.deepseek.copy(textModel = it)) },
                        modifier = Modifier.weight(1f),
                        singleLine = true,
                        label = { Text("文本/推理模型") }
                    )
                }
            }

            // Zhipu GLM Coding Plan Profile
            ArcoCard {
                Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text("智谱 GLM Coding Plan", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                        Text("默认 Coding Plan 通道，可一键切换标准端点", fontSize = 11.sp, color = ArcoColors.TextMuted)
                    }
                    TestChipButton(isTesting = testingKey == "zhipu") { testProvider("zhipu") }
                }
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = settings.zhipu.baseUrl,
                    onValueChange = { settings = settings.copy(zhipu = settings.zhipu.copy(baseUrl = it)) },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    label = { Text("Base URL") }
                )
                Spacer(Modifier.height(6.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(4.dp))
                            .background(ArcoColors.PageBg)
                            .clickable { settings = settings.copy(zhipu = settings.zhipu.copy(baseUrl = "https://open.bigmodel.cn/api/coding/paas/v4")) }
                            .padding(horizontal = 8.dp, vertical = 4.dp)
                    ) { Text("Coding Plan 端点", fontSize = 11.sp, color = ArcoColors.TextSecondary) }
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(4.dp))
                            .background(ArcoColors.PageBg)
                            .clickable { settings = settings.copy(zhipu = settings.zhipu.copy(baseUrl = "https://open.bigmodel.cn/api/paas/v4")) }
                            .padding(horizontal = 8.dp, vertical = 4.dp)
                    ) { Text("标准开放平台端点", fontSize = 11.sp, color = ArcoColors.TextSecondary) }
                }
                Spacer(Modifier.height(8.dp))
                OutlinedTextField(
                    value = settings.zhipu.apiKey,
                    onValueChange = { settings = settings.copy(zhipu = settings.zhipu.copy(apiKey = it)) },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    label = { Text("智谱 Coding Plan API Key") }
                )
                Spacer(Modifier.height(8.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(
                        value = settings.zhipu.textModel,
                        onValueChange = { settings = settings.copy(zhipu = settings.zhipu.copy(textModel = it)) },
                        modifier = Modifier.weight(1f),
                        singleLine = true,
                        label = { Text("文本模型") }
                    )
                    OutlinedTextField(
                        value = settings.zhipu.visionModel,
                        onValueChange = { settings = settings.copy(zhipu = settings.zhipu.copy(visionModel = it)) },
                        modifier = Modifier.weight(1f),
                        singleLine = true,
                        label = { Text("视觉模型") }
                    )
                }
            }

            // Role routing
            ArcoCard {
                Text("分场景模型路由", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(8.dp))
                Text("视觉理解（拍照批改 / 视觉录文）", fontSize = 11.sp, color = ArcoColors.TextSecondary)
                Spacer(Modifier.height(4.dp))
                ArcoSegmentedBar(
                    options = listOf("DeepSeek (${settings.deepseek.visionModel})", "智谱 (${settings.zhipu.visionModel})"),
                    selectedIndex = if (settings.routeVision == "zhipu") 1 else 0,
                    onSelect = { settings = settings.copy(routeVision = if (it == 1) "zhipu" else "deepseek") }
                )
                Spacer(Modifier.height(10.dp))
                Text("文本点评与作业推理", fontSize = 11.sp, color = ArcoColors.TextSecondary)
                Spacer(Modifier.height(4.dp))
                ArcoSegmentedBar(
                    options = listOf("DeepSeek (${settings.deepseek.textModel})", "智谱 (${settings.zhipu.textModel})"),
                    selectedIndex = if (settings.routeText == "zhipu") 1 else 0,
                    onSelect = { settings = settings.copy(routeText = if (it == 1) "zhipu" else "deepseek") }
                )
            }

            // Reading & Pagination Settings
            ArcoCard {
                Text("阅读训练与分页参数", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Spacer(Modifier.height(8.dp))
                StepperRow(
                    label = "复读验证合格准确度阈值",
                    valueText = "${settings.passThreshold}%",
                    onMinus = { settings = settings.copy(passThreshold = (settings.passThreshold - 5).coerceAtLeast(80)) },
                    onPlus = { settings = settings.copy(passThreshold = (settings.passThreshold + 5).coerceAtMost(100)) }
                )
                StepperRow(
                    label = "长文章自动分页（每段句数）",
                    valueText = "${settings.sentencesPerPage} 句",
                    onMinus = { settings = settings.copy(sentencesPerPage = (settings.sentencesPerPage - 1).coerceAtLeast(2)) },
                    onPlus = { settings = settings.copy(sentencesPerPage = (settings.sentencesPerPage + 1).coerceAtMost(15)) }
                )
                StepperRow(
                    label = "列表每页加载条数",
                    valueText = "${settings.listPageSize} 条",
                    onMinus = { settings = settings.copy(listPageSize = (settings.listPageSize - 5).coerceAtLeast(5)) },
                    onPlus = { settings = settings.copy(listPageSize = (settings.listPageSize + 5).coerceAtMost(30)) }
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
                    Text("保存全部模型与分页配置", fontWeight = FontWeight.SemiBold)
                }
            }

            // Local Backup
            ArcoCard {
                Text("本地数据备份与恢复", fontSize = 14.sp, fontWeight = FontWeight.Bold)
                Text(
                    "当前本机保存：${snapshot.articles.size} 篇文章 · ${snapshot.homeworks.size} 份作业",
                    fontSize = 11.sp,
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
                        Text("导出 JSON", fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    }
                    OutlinedButton(
                        onClick = { importLauncher.launch(arrayOf("application/json", "*/*")) },
                        modifier = Modifier.weight(1f),
                        shape = RoundedCornerShape(8.dp)
                    ) {
                        Icon(Icons.Rounded.Upload, contentDescription = null, modifier = Modifier.size(15.dp))
                        Spacer(Modifier.width(4.dp))
                        Text("导入恢复", fontSize = 12.sp)
                    }
                }
            }
        }
    }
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
        Text(if (isTesting) "测试中" else "测速", fontSize = 11.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.Primary)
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
        Text(label, fontSize = 12.sp, color = ArcoColors.TextPrimary)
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
