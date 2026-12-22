package com.readcraft.app.ui.screens

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.readcraft.app.ui.theme.ArcoColors
import com.readcraft.app.ui.theme.ReadingFontFamily

/**
 * 首次启动引导（只在全新安装时出现）：
 * ① 这是什么 → ②（家长）配好识别服务，可跳过 → ③ 去背诵库选第一篇。
 * 任一出口都由调用方把 onboardingDone 置为 true。
 */
@Composable
fun OnboardingScreen(
    initialStep: Int,
    onOpenSettings: () -> Unit,
    onOpenLibrary: () -> Unit,
    onFinished: () -> Unit
) {
    var step by remember { mutableIntStateOf(initialStep.coerceIn(0, 2)) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(ArcoColors.PageBg)
            .statusBarsPadding()
            .navigationBarsPadding()
            .padding(horizontal = 28.dp)
    ) {
        Spacer(Modifier.weight(0.5f))

        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            for (i in 0..2) {
                Box(
                    modifier = Modifier
                        .size(width = if (i <= step) 24.dp else 10.dp, height = 10.dp)
                        .clip(RoundedCornerShape(99.dp))
                        .background(if (i <= step) ArcoColors.Primary else ArcoColors.BorderStrong)
                )
            }
        }

        Spacer(Modifier.height(32.dp))
        BookMark(modifier = Modifier.align(Alignment.CenterHorizontally).size(180.dp, 150.dp))
        Spacer(Modifier.height(36.dp))

        val (title, body) = when (step) {
            0 -> "读伴" to "孩子对着手机背，哪里读错当场标出来，家长看一眼结果就行。"
            1 -> "先配好识别服务" to "听录音挑错、认照片里的字，要用 DeepSeek 的识别服务，需要一个 API Key。现在配，或者以后在右上角的「家长中心」里配。"
            else -> "选一篇试试" to "背诵库里有古诗文、名著、散文、作文和英语名篇。选一篇，孩子就可以开始背了。"
        }
        Text(title, fontFamily = ReadingFontFamily, fontSize = 30.sp, fontWeight = FontWeight.Bold, lineHeight = 40.sp, color = ArcoColors.TextPrimary)
        Spacer(Modifier.height(16.dp))
        Text(body, fontSize = 17.sp, lineHeight = 28.sp, color = ArcoColors.TextSecondary)

        Spacer(Modifier.weight(1f))

        when (step) {
            0 -> {
                PrimaryButton("我是家长，先设置") { step = 1 }
                Spacer(Modifier.height(12.dp))
                SecondaryButton("直接开始") { onFinished() }
            }
            1 -> {
                PrimaryButton("去配置") { onOpenSettings() }
                Spacer(Modifier.height(12.dp))
                SecondaryButton("先跳过") { step = 2 }
            }
            else -> {
                PrimaryButton("去背诵库选一篇") { onOpenLibrary() }
                Spacer(Modifier.height(12.dp))
                SecondaryButton("完成") { onFinished() }
            }
        }
        Spacer(Modifier.height(32.dp))
    }
}

@Composable
private fun PrimaryButton(label: String, onClick: () -> Unit) {
    Button(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth().height(56.dp),
        shape = RoundedCornerShape(16.dp),
        colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary)
    ) {
        Text(label, fontSize = 17.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
private fun SecondaryButton(label: String, onClick: () -> Unit) {
    OutlinedButton(
        onClick = onClick,
        modifier = Modifier.fillMaxWidth().height(56.dp),
        shape = RoundedCornerShape(16.dp)
    ) {
        Text(label, fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
    }
}

/** 一本翻开的书和一道荧光笔：用几个色块画出来，不依赖图片资源 */
@Composable
private fun BookMark(modifier: Modifier = Modifier) {
    Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        val lineH = h * 0.016f
        // 封面
        drawRoundRect(
            color = ArcoColors.Primary,
            topLeft = Offset(w * 0.06f, h * 0.10f),
            size = Size(w * 0.88f, h * 0.80f),
            cornerRadius = CornerRadius(w * 0.07f, w * 0.07f)
        )
        // 左右两页
        drawRoundRect(
            color = ArcoColors.CardBg,
            topLeft = Offset(w * 0.13f, h * 0.17f),
            size = Size(w * 0.36f, h * 0.66f),
            cornerRadius = CornerRadius(w * 0.03f, w * 0.03f)
        )
        drawRoundRect(
            color = ArcoColors.CardBg,
            topLeft = Offset(w * 0.51f, h * 0.17f),
            size = Size(w * 0.36f, h * 0.66f),
            cornerRadius = CornerRadius(w * 0.03f, w * 0.03f)
        )
        // 页面上的字行：每行之间留出间隙
        for (i in 0..3) {
            val y = h * (0.30f + i * 0.115f)
            drawLine(ArcoColors.BorderStrong, Offset(w * 0.19f, y), Offset(w * 0.43f, y), strokeWidth = lineH, cap = StrokeCap.Round)
            drawLine(ArcoColors.BorderStrong, Offset(w * 0.57f, y), Offset(w * 0.81f, y), strokeWidth = lineH, cap = StrokeCap.Round)
        }
        // 荧光笔：压在左页第一行下面，和上下两行字各留一点空隙，不压到字上
        drawLine(
            color = ArcoColors.Highlight,
            start = Offset(w * 0.19f, h * 0.355f),
            end = Offset(w * 0.43f, h * 0.355f),
            strokeWidth = h * 0.045f,
            cap = StrokeCap.Round
        )
    }
}
