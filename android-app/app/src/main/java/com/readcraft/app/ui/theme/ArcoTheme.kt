package com.readcraft.app.ui.theme

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * 读伴的配色（v1.4「书桌 + 课本」）。
 * 名字沿用 Arco* 是为了让既有页面自动换色：暖纸底色、墨色文字、朱砂橙主色、过关绿、复习蓝。
 */
object ArcoColors {
    val Primary = Color(0xFFE2551B)
    val PrimaryLight = Color(0xFFFCE7D8)
    val PrimaryBorder = Color(0xFFF5C4A8)

    val Success = Color(0xFF2E9E4F)
    val SuccessLight = Color(0xFFE3F3E7)

    val Warning = Color(0xFFD97706)
    val WarningLight = Color(0xFFFFF1DB)

    val Danger = Color(0xFFD93A3A)
    val DangerLight = Color(0xFFFBE3E1)

    val Cyan = Color(0xFF0F8B8B)
    val CyanLight = Color(0xFFDDF3F1)

    /** 复习（到期要再背一次）用的蓝 */
    val Review = Color(0xFF3D6FD6)
    val ReviewLight = Color(0xFFE5EDFC)

    /** 荧光笔：标出读错的字词 */
    val Highlight = Color(0xFFFFE066)

    val PageBg = Color(0xFFF4EEE3)
    val CardBg = Color(0xFFFFFDF8)
    val FillSubtle = Color(0xFFF8F2E8)
    val Border = Color(0xFFEADFCF)
    val BorderStrong = Color(0xFFD6C9B6)

    val TextPrimary = Color(0xFF2B2520)
    val TextSecondary = Color(0xFF6E645B)
    val TextMuted = Color(0xFF7D7368)
}

/** 朗读正文用的字体：系统衬线体（有宋体感的设备上会用宋体排古诗） */
val ReadingFontFamily = FontFamily.Serif

private val ReadCraftScheme = lightColorScheme(
    primary = ArcoColors.Primary,
    onPrimary = Color.White,
    primaryContainer = ArcoColors.PrimaryLight,
    onPrimaryContainer = Color(0xFF9A3412),
    secondary = ArcoColors.Review,
    onSecondary = Color.White,
    secondaryContainer = ArcoColors.ReviewLight,
    onSecondaryContainer = Color(0xFF1E3F8F),
    tertiary = ArcoColors.Success,
    onTertiary = Color.White,
    tertiaryContainer = ArcoColors.SuccessLight,
    onTertiaryContainer = Color(0xFF14532D),
    background = ArcoColors.PageBg,
    onBackground = ArcoColors.TextPrimary,
    surface = ArcoColors.CardBg,
    onSurface = ArcoColors.TextPrimary,
    surfaceVariant = ArcoColors.FillSubtle,
    onSurfaceVariant = ArcoColors.TextSecondary,
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = ArcoColors.CardBg,
    surfaceContainer = Color(0xFFFBF6EE),
    surfaceContainerHigh = ArcoColors.FillSubtle,
    surfaceContainerHighest = Color(0xFFF3EBDD),
    outline = ArcoColors.BorderStrong,
    outlineVariant = ArcoColors.Border,
    error = ArcoColors.Danger,
    onError = Color.White,
    errorContainer = ArcoColors.DangerLight,
    onErrorContainer = Color(0xFF8C1D18)
)

private val ReadCraftTypography = Typography(
    headlineSmall = TextStyle(fontWeight = FontWeight.Bold, fontSize = 24.sp, lineHeight = 32.sp),
    titleLarge = TextStyle(fontWeight = FontWeight.Bold, fontSize = 22.sp, lineHeight = 28.sp),
    titleMedium = TextStyle(fontWeight = FontWeight.SemiBold, fontSize = 17.sp, lineHeight = 24.sp),
    titleSmall = TextStyle(fontWeight = FontWeight.SemiBold, fontSize = 15.sp, lineHeight = 20.sp),
    bodyLarge = TextStyle(fontSize = 17.sp, lineHeight = 26.sp),
    bodyMedium = TextStyle(fontSize = 15.sp, lineHeight = 22.sp),
    bodySmall = TextStyle(fontSize = 13.sp, lineHeight = 18.sp),
    labelLarge = TextStyle(fontWeight = FontWeight.SemiBold, fontSize = 15.sp, lineHeight = 20.sp),
    labelMedium = TextStyle(fontWeight = FontWeight.Medium, fontSize = 13.sp, lineHeight = 16.sp),
    labelSmall = TextStyle(fontWeight = FontWeight.Medium, fontSize = 12.sp, lineHeight = 16.sp)
)

private val ReadCraftShapes = Shapes(
    extraSmall = RoundedCornerShape(8.dp),
    small = RoundedCornerShape(12.dp),
    medium = RoundedCornerShape(16.dp),
    large = RoundedCornerShape(22.dp),
    extraLarge = RoundedCornerShape(28.dp)
)

@Composable
fun ReadCraftTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = ReadCraftScheme,
        typography = ReadCraftTypography,
        shapes = ReadCraftShapes,
        content = content
    )
}
