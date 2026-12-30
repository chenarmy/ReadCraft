package com.readcraft.app.ui.components

import android.graphics.Bitmap
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.readcraft.app.media.CropMath
import com.readcraft.app.media.CropRectPct
import com.readcraft.app.media.ImageFileHelper
import com.readcraft.app.ui.theme.ArcoColors
import java.io.File
import kotlin.math.hypot

/**
 * 卡片：默认不描边，靠留白和柔和阴影分层（v1.4）。
 * 只有显式传入非默认的 [borderColor]（如错句卡的红边、通过卡的绿边）时才画边框。
 */
@Composable
fun ArcoCard(
    modifier: Modifier = Modifier,
    borderColor: Color = ArcoColors.Border,
    containerColor: Color = ArcoColors.CardBg,
    onClick: (() -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit
) {
    val hasBorder = borderColor != ArcoColors.Border
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier),
        shape = RoundedCornerShape(18.dp),
        color = containerColor,
        border = BorderStroke(
            if (hasBorder) 1.5.dp else 0.75.dp,
            if (hasBorder) borderColor else ArcoColors.Border.copy(alpha = 0.75f)
        ),
        shadowElevation = 2.dp,
        tonalElevation = 0.dp
    ) {
        Column(modifier = Modifier.padding(16.dp), content = content)
    }
}

@Composable
fun ArcoTag(
    text: String,
    bgColor: Color = ArcoColors.PageBg,
    textColor: Color = ArcoColors.TextSecondary
) {
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(8.dp))
            .background(bgColor)
            .padding(horizontal = 8.dp, vertical = 3.dp)
    ) {
        Text(
            text = text,
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            color = textColor,
            maxLines = 1,
            softWrap = false,
            overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
fun ArcoSegmentedBar(
    options: List<String>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier
) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(ArcoColors.FillSubtle)
            .border(0.75.dp, ArcoColors.Border, RoundedCornerShape(12.dp))
            .padding(3.dp),
        horizontalArrangement = Arrangement.spacedBy(3.dp)
    ) {
        options.forEachIndexed { idx, label ->
            val selected = idx == selectedIndex
            Box(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(9.dp))
                    .background(if (selected) ArcoColors.CardBg else Color.Transparent)
                    .clickable { onSelect(idx) }
                    .padding(horizontal = 8.dp, vertical = 9.dp),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    text = label,
                    fontSize = 13.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                    color = if (selected) ArcoColors.Primary else ArcoColors.TextSecondary,
                    maxLines = 1,
                    softWrap = false,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
    }
}

@Composable
fun LoadMoreFooter(
    shownCount: Int,
    total: Int,
    hasMore: Boolean,
    onLoadMore: () -> Unit
) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 10.dp),
        contentAlignment = Alignment.Center
    ) {
        if (hasMore) {
            OutlinedButton(
                onClick = onLoadMore,
                shape = RoundedCornerShape(99.dp),
                border = BorderStroke(0.75.dp, ArcoColors.Border),
                colors = ButtonDefaults.outlinedButtonColors(
                    containerColor = ArcoColors.CardBg,
                    contentColor = ArcoColors.Primary
                )
            ) {
                Text("加载更多（已显示 $shownCount / $total）", fontSize = 13.sp, fontWeight = FontWeight.Medium)
            }
        } else if (total > 0) {
            Text("已加载全部共 $total 条记录", fontSize = 12.sp, color = ArcoColors.TextMuted)
        }
    }
}

@Composable
fun PageSwitcherBar(
    page: Int,
    totalPages: Int,
    subtitle: String = "",
    onPageChange: (Int) -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(ArcoColors.CardBg)
            .border(0.75.dp, ArcoColors.Border, RoundedCornerShape(14.dp))
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.SpaceBetween
    ) {
        Box(
            modifier = Modifier
                .clip(RoundedCornerShape(8.dp))
                .background(if (page > 1) ArcoColors.PrimaryLight else ArcoColors.PageBg)
                .clickable(enabled = page > 1) { onPageChange(page - 1) }
                .padding(horizontal = 14.dp, vertical = 8.dp)
        ) {
            Text(
                "上一页",
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (page > 1) ArcoColors.Primary else ArcoColors.BorderStrong
            )
        }

        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text("第 $page / $totalPages 页", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = ArcoColors.TextPrimary)
            if (subtitle.isNotEmpty()) {
                Text(subtitle, fontSize = 10.sp, color = ArcoColors.TextMuted)
            }
        }

        Box(
            modifier = Modifier
                .clip(RoundedCornerShape(8.dp))
                .background(if (page < totalPages) ArcoColors.PrimaryLight else ArcoColors.PageBg)
                .clickable(enabled = page < totalPages) { onPageChange(page + 1) }
                .padding(horizontal = 14.dp, vertical = 8.dp)
        ) {
            Text(
                "下一页",
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                color = if (page < totalPages) ArcoColors.Primary else ArcoColors.BorderStrong
            )
        }
    }
}

@Composable
fun ImageCropperDialog(
    sourceFile: File,
    outputFileProvider: () -> File,
    onCancel: () -> Unit,
    onConfirm: (File) -> Unit
) {
    val previewBitmap: Bitmap? = remember(sourceFile.absolutePath) {
        ImageFileHelper.decodeSampledBitmap(sourceFile, 1280)
    }
    var cropRect by remember(sourceFile.absolutePath) { mutableStateOf(CropMath.preset("free")) }

    Dialog(
        onDismissRequest = onCancel,
        properties = DialogProperties(usePlatformDefaultWidth = false)
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(Color(0xFF1D2129))
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(14.dp),
            verticalArrangement = Arrangement.SpaceBetween
        ) {
            Column(
                modifier = Modifier.fillMaxWidth().padding(top = 4.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text("框选识别区域", fontSize = 16.sp, fontWeight = FontWeight.Bold, color = Color.White)
                Text("拖动四角缩放或拖动框体移动，亦可使用快捷预设", fontSize = 11.sp, color = Color(0xFFC9CDD4))
            }

            BoxWithConstraints(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .padding(vertical = 12.dp),
                contentAlignment = Alignment.Center
            ) {
                if (previewBitmap != null) {
                    val density = LocalDensity.current
                    val maxW = with(density) { maxWidth.toPx() }
                    val maxH = with(density) { maxHeight.toPx() }
                    val ratio = previewBitmap.width.toFloat() / previewBitmap.height.toFloat().coerceAtLeast(1f)
                    val stageW = if (maxW / ratio <= maxH) maxW else maxH * ratio
                    val stageH = stageW / ratio
                    val stageWDp = with(density) { stageW.toDp() }
                    val stageHDp = with(density) { stageH.toDp() }

                    var activeHandle by remember { mutableStateOf("") }

                    Box(
                        modifier = Modifier
                            .size(stageWDp, stageHDp)
                            .pointerInput(stageW, stageH) {
                                detectDragGestures(
                                    onDragStart = { pos ->
                                        val l = cropRect.left * stageW
                                        val t = cropRect.top * stageH
                                        val r = cropRect.right * stageW
                                        val b = cropRect.bottom * stageH
                                        val tol = 56f
                                        activeHandle = when {
                                            hypot(pos.x - l, pos.y - t) <= tol -> "tl"
                                            hypot(pos.x - r, pos.y - t) <= tol -> "tr"
                                            hypot(pos.x - l, pos.y - b) <= tol -> "bl"
                                            hypot(pos.x - r, pos.y - b) <= tol -> "br"
                                            pos.x in l..r && pos.y in t..b -> "move"
                                            else -> ""
                                        }
                                    },
                                    onDragEnd = { activeHandle = "" },
                                    onDrag = { change, dragAmount ->
                                        change.consume()
                                        if (activeHandle.isEmpty()) return@detectDragGestures
                                        val dx = dragAmount.x / stageW
                                        val dy = dragAmount.y / stageH
                                        cropRect = when (activeHandle) {
                                            "move" -> {
                                                val w = cropRect.right - cropRect.left
                                                val h = cropRect.bottom - cropRect.top
                                                val nl = (cropRect.left + dx).coerceIn(0f, 1f - w)
                                                val nt = (cropRect.top + dy).coerceIn(0f, 1f - h)
                                                CropRectPct(nl, nt, nl + w, nt + h)
                                            }
                                            "tl" -> CropMath.normalize(cropRect.copy(left = cropRect.left + dx, top = cropRect.top + dy))
                                            "tr" -> CropMath.normalize(cropRect.copy(right = cropRect.right + dx, top = cropRect.top + dy))
                                            "bl" -> CropMath.normalize(cropRect.copy(left = cropRect.left + dx, bottom = cropRect.bottom + dy))
                                            "br" -> CropMath.normalize(cropRect.copy(right = cropRect.right + dx, bottom = cropRect.bottom + dy))
                                            else -> cropRect
                                        }
                                    }
                                )
                            }
                    ) {
                        Image(
                            bitmap = previewBitmap.asImageBitmap(),
                            contentDescription = "待裁剪图片",
                            modifier = Modifier.fillMaxSize(),
                            contentScale = ContentScale.FillBounds
                        )
                        Canvas(modifier = Modifier.fillMaxSize()) {
                            val l = cropRect.left * size.width
                            val t = cropRect.top * size.height
                            val r = cropRect.right * size.width
                            val b = cropRect.bottom * size.height
                            val mask = Color(0x88000000)

                            drawRect(mask, Offset(0f, 0f), Size(size.width, t))
                            drawRect(mask, Offset(0f, b), Size(size.width, size.height - b))
                            drawRect(mask, Offset(0f, t), Size(l, b - t))
                            drawRect(mask, Offset(r, t), Size(size.width - r, b - t))

                            drawRect(
                                color = ArcoColors.Primary,
                                topLeft = Offset(l, t),
                                size = Size(r - l, b - t),
                                style = Stroke(width = 5f)
                            )
                            val corners = listOf(Offset(l, t), Offset(r, t), Offset(l, b), Offset(r, b))
                            corners.forEach { c ->
                                drawCircle(Color.White, radius = 16f, center = c)
                                drawCircle(ArcoColors.Primary, radius = 11f, center = c)
                            }
                        }
                    }
                } else {
                    Text("图片加载失败", color = Color.White)
                }
            }

            // Preset Buttons
            Row(
                modifier = Modifier.fillMaxWidth().padding(bottom = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp)
            ) {
                listOf("free" to "默认", "topHalf" to "上半页", "bottomHalf" to "下半页", "centerBand" to "中段", "full" to "整页").forEach { (key, label) ->
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(6.dp))
                            .background(Color(0x26FFFFFF))
                            .clickable { cropRect = CropMath.preset(key) }
                            .padding(vertical = 7.dp),
                        contentAlignment = Alignment.Center
                    ) {
                        Text(label, fontSize = 11.sp, color = Color.White, maxLines = 1, softWrap = false)
                    }
                }
            }

            // Bottom Actions
            Row(
                modifier = Modifier.fillMaxWidth().padding(bottom = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Button(
                    onClick = onCancel,
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0x30FFFFFF)),
                    shape = RoundedCornerShape(8.dp),
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 10.dp)
                ) {
                    Text("取消", fontSize = 13.sp, color = Color.White, maxLines = 1, softWrap = false)
                }
                Button(
                    onClick = { onConfirm(sourceFile) },
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0x38165DFF)),
                    shape = RoundedCornerShape(8.dp),
                    contentPadding = PaddingValues(horizontal = 12.dp, vertical = 10.dp)
                ) {
                    Text("整图识别", fontSize = 13.sp, color = Color(0xFF94BFFF), maxLines = 1, softWrap = false)
                }
                Button(
                    onClick = {
                        val outFile = ImageFileHelper.cropImageFile(sourceFile, cropRect, outputFileProvider())
                        onConfirm(outFile)
                    },
                    modifier = Modifier.weight(1f),
                    colors = ButtonDefaults.buttonColors(containerColor = ArcoColors.Primary),
                    shape = RoundedCornerShape(8.dp),
                    contentPadding = PaddingValues(horizontal = 10.dp, vertical = 10.dp)
                ) {
                    Icon(Icons.Rounded.Check, contentDescription = null, modifier = Modifier.size(16.dp))
                    Spacer(Modifier.width(4.dp))
                    Text("裁剪并识别", fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, softWrap = false)
                }
            }
        }
    }
}
