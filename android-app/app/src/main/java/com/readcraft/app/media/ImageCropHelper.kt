package com.readcraft.app.media

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import java.io.File
import java.io.FileOutputStream
import kotlin.math.roundToInt

data class CropRectPct(
    val left: Float = 0.06f,
    val top: Float = 0.10f,
    val right: Float = 0.94f,
    val bottom: Float = 0.84f
)

object CropMath {
    private const val MIN_SPAN = 0.10f

    fun normalize(rect: CropRectPct): CropRectPct {
        var l = rect.left.coerceIn(0f, 1f)
        var t = rect.top.coerceIn(0f, 1f)
        var r = rect.right.coerceIn(0f, 1f)
        var b = rect.bottom.coerceIn(0f, 1f)
        if (r - l < MIN_SPAN) {
            if (l + MIN_SPAN <= 1f) r = l + MIN_SPAN else { l = 1f - MIN_SPAN; r = 1f }
        }
        if (b - t < MIN_SPAN) {
            if (t + MIN_SPAN <= 1f) b = t + MIN_SPAN else { t = 1f - MIN_SPAN; b = 1f }
        }
        return CropRectPct(l, t, r, b)
    }

    fun preset(name: String): CropRectPct = when (name) {
        "full" -> CropRectPct(0f, 0f, 1f, 1f)
        "topHalf" -> CropRectPct(0.03f, 0.03f, 0.97f, 0.52f)
        "bottomHalf" -> CropRectPct(0.03f, 0.48f, 0.97f, 0.97f)
        "centerBand" -> CropRectPct(0.05f, 0.25f, 0.95f, 0.75f)
        else -> CropRectPct(0.06f, 0.10f, 0.94f, 0.84f)
    }
}

object ImageFileHelper {

    fun copyUriToFile(context: Context, uri: Uri, destFile: File): File? {
        return runCatching {
            context.contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(destFile).use { out ->
                    input.copyTo(out)
                }
            }
            if (destFile.exists() && destFile.length() > 0) destFile else null
        }.getOrNull()
    }

    fun decodeSampledBitmap(file: File, maxDim: Int = 1600): Bitmap? {
        val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, opts)
        val rawW = opts.outWidth
        val rawH = opts.outHeight
        if (rawW <= 0 || rawH <= 0) return null

        var sample = 1
        while (rawW / sample > maxDim || rawH / sample > maxDim) {
            sample *= 2
        }
        val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sample }
        return BitmapFactory.decodeFile(file.absolutePath, decodeOpts)
    }

    /**
     * 原生像素级精确裁剪，输出清晰 JPEG 文件供 OCR / 视觉模型识别
     */
    fun cropImageFile(sourceFile: File, rect: CropRectPct, outputFile: File): File {
        val norm = CropMath.normalize(rect)
        if (norm.left <= 0.01f && norm.top <= 0.01f && norm.right >= 0.99f && norm.bottom >= 0.99f) {
            return sourceFile
        }
        val src = decodeSampledBitmap(sourceFile, 2000) ?: return sourceFile
        val x = (src.width * norm.left).roundToInt().coerceIn(0, src.width - 1)
        val y = (src.height * norm.top).roundToInt().coerceIn(0, src.height - 1)
        val w = (src.width * (norm.right - norm.left)).roundToInt().coerceIn(16, src.width - x)
        val h = (src.height * (norm.bottom - norm.top)).roundToInt().coerceIn(16, src.height - y)

        val cropped = Bitmap.createBitmap(src, x, y, w, h)
        FileOutputStream(outputFile).use { fos ->
            cropped.compress(Bitmap.CompressFormat.JPEG, 90, fos)
        }
        if (cropped !== src) cropped.recycle()
        src.recycle()
        return outputFile
    }
}
