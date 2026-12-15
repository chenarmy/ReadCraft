package com.readcraft.app.ui.theme

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color

object ArcoColors {
    val Primary = Color(0xFF165DFF)
    val PrimaryLight = Color(0xFFE8F3FF)
    val PrimaryBorder = Color(0xFFBEDAFF)

    val Success = Color(0xFF00B42A)
    val SuccessLight = Color(0xFFE8FFEA)

    val Warning = Color(0xFFFF7D00)
    val WarningLight = Color(0xFFFFF7E8)

    val Danger = Color(0xFFF53F3F)
    val DangerLight = Color(0xFFFFECE8)

    val Cyan = Color(0xFF14C9C9)
    val CyanLight = Color(0xFFE8FFFB)

    val PageBg = Color(0xFFF2F3F5)
    val CardBg = Color(0xFFFFFFFF)
    val FillSubtle = Color(0xFFF7F8FA)
    val Border = Color(0xFFE5E6EB)
    val BorderStrong = Color(0xFFC9CDD4)

    val TextPrimary = Color(0xFF1D2129)
    val TextSecondary = Color(0xFF4E5969)
    val TextMuted = Color(0xFF86909C)
}

private val ArcoLightScheme = lightColorScheme(
    primary = ArcoColors.Primary,
    onPrimary = Color.White,
    primaryContainer = ArcoColors.PrimaryLight,
    onPrimaryContainer = ArcoColors.Primary,
    secondary = ArcoColors.Cyan,
    background = ArcoColors.PageBg,
    onBackground = ArcoColors.TextPrimary,
    surface = ArcoColors.CardBg,
    onSurface = ArcoColors.TextPrimary,
    surfaceVariant = ArcoColors.FillSubtle,
    onSurfaceVariant = ArcoColors.TextSecondary,
    outline = ArcoColors.Border,
    error = ArcoColors.Danger,
    errorContainer = ArcoColors.DangerLight
)

@Composable
fun ReadCraftTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = ArcoLightScheme,
        content = content
    )
}
