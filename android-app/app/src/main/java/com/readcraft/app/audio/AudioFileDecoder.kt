package com.readcraft.app.audio

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * 把任意采样率 / 声道数的 16 位 PCM 流式转换为 16kHz 单声道：
 * 多声道取平均混为单声道，再用线性插值重采样。纯 Kotlin，不依赖 Android，便于单元测试。
 * 输入为交错排列的采样（frame 0 的各声道、frame 1 的各声道……）。
 */
class PcmResampler(
    private val srcRate: Int,
    private val channels: Int,
    private val dstRate: Int = WavHeaderUtils.SAMPLE_RATE
) {
    init {
        require(srcRate > 0 && channels > 0 && dstRate > 0) { "采样率与声道数必须为正数" }
    }

    private val step = srcRate.toDouble() / dstRate
    /** 下一个输出采样在输入采样序列中的位置（以输入采样为单位） */
    private var nextOutPos = 0.0
    /** 上一帧混音后的值 */
    private var prevMono = 0
    private var framesSeen = 0L
    private val passthrough = step == 1.0 && channels == 1

    /** 处理 [frames] 帧交错 PCM，返回这次新产生的输出采样 */
    fun process(pcm: ShortArray, frames: Int): ShortArray {
        if (frames <= 0) return ShortArray(0)
        require(pcm.size >= frames * channels) { "PCM 数据长度不足" }
        if (passthrough) {
            framesSeen += frames
            return pcm.copyOfRange(0, frames)
        }
        val out = ShortArray((frames / step).toInt() + 2)
        var n = 0
        for (i in 0 until frames) {
            var sum = 0
            for (c in 0 until channels) sum += pcm[i * channels + c].toInt()
            val mono = (sum / channels).toShort().toInt()
            val g = framesSeen + i
            if (g == 0L) {
                // 首帧：第一个输出采样就是它本身，避免从 0 开始的爬升
                prevMono = mono
                out[n++] = mono.toShort()
                nextOutPos = step
            } else {
                // 输出位置落在 (g-1, g) 内的采样，由上一帧与当前帧插值得到
                while (nextOutPos < g) {
                    val frac = nextOutPos - (g - 1)
                    out[n++] = (prevMono + (mono - prevMono) * frac).roundToIntClamped().toShort()
                    nextOutPos += step
                }
                prevMono = mono
            }
        }
        framesSeen += frames
        return out.copyOf(n)
    }

    /** 输入结束后补齐尾部采样（保持最后一帧的值） */
    fun flush(): ShortArray {
        if (passthrough) return ShortArray(0)
        val tail = ShortArray((1.0 / step).toInt() + 2)
        var n = 0
        while (nextOutPos < framesSeen) {
            tail[n++] = prevMono.toShort()
            nextOutPos += step
        }
        return tail.copyOf(n)
    }

    private fun Double.roundToIntClamped(): Int {
        val v = if (this >= 0) (this + 0.5).toLong() else (this - 0.5).toLong()
        return v.coerceIn(-32768L, 32767L).toInt()
    }
}

/**
 * 把用户选择的音频文件（m4a / mp3 / wav / aac / amr / ogg 等）解码为
 * DeepSeek ASR 需要的 16kHz / 16bit / 单声道 WAV。解码在调用方的后台线程进行。
 */
object AudioFileDecoder {
    /** 单个文件最长转写时长，避免超长文件占用过多时间与空间 */
    const val MAX_SECONDS = 30 * 60

    /** 解码循环连续多少轮（每轮最多等 20ms）既喂不进数据也没有输出就判定为卡死 */
    private const val MAX_IDLE_ROUNDS = 600

    private fun intOrDefault(format: MediaFormat, key: String, default: Int): Int {
        if (!format.containsKey(key)) return default
        return runCatching { format.getInteger(key) }.getOrDefault(default)
    }

    class DecodeException(message: String) : Exception(message)

    data class Result(
        val file: File,
        val durationMs: Long,
        val truncated: Boolean,
        val sourceRate: Int,
        val sourceChannels: Int
    )

    fun decodeToWav(
        context: Context,
        uri: Uri,
        outFile: File,
        maxSeconds: Int = MAX_SECONDS
    ): Result {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            try {
                extractor.setDataSource(context, uri, null)
            } catch (e: Exception) {
                throw DecodeException("无法读取音频文件：${e.message ?: "格式不支持"}")
            }
            var trackIndex = -1
            var trackFormat: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val f = extractor.getTrackFormat(i)
                val m = f.getString(MediaFormat.KEY_MIME) ?: continue
                if (m.startsWith("audio/")) {
                    trackIndex = i
                    trackFormat = f
                    break
                }
            }
            val format = trackFormat ?: throw DecodeException("文件中没有音轨")
            extractor.selectTrack(trackIndex)
            extractor.seekTo(0, MediaExtractor.SEEK_TO_CLOSEST_SYNC)
            val mime = format.getString(MediaFormat.KEY_MIME)!!
            val srcRate = intOrDefault(format, MediaFormat.KEY_SAMPLE_RATE, WavHeaderUtils.SAMPLE_RATE)
            val srcChannels = intOrDefault(format, MediaFormat.KEY_CHANNEL_COUNT, 1)

            var resampler: PcmResampler? = null
            fun resamplerFor(rate: Int, ch: Int): PcmResampler =
                resampler ?: PcmResampler(rate, ch).also { resampler = it }

            var pcmBytes = 0L
            val maxPcm = maxSeconds.toLong() * WavHeaderUtils.BYTES_PER_SECOND
            var truncated = false
            var lastRate = srcRate
            var lastChannels = srcChannels

            BufferedOutputStream(FileOutputStream(outFile)).use { sink ->
                sink.write(ByteArray(44)) // 先占位，结束时回填 WAV 头
                fun writePcm(samples: ShortArray) {
                    if (samples.isEmpty()) return
                    val bytes = ByteArray(samples.size * 2)
                    var j = 0
                    for (s in samples) {
                        bytes[j++] = (s.toInt() and 0xFF).toByte()
                        bytes[j++] = ((s.toInt() shr 8) and 0xFF).toByte()
                    }
                    sink.write(bytes)
                    pcmBytes += bytes.size
                }

                if (mime == "audio/raw") {
                    // WAV 等未压缩音频：MediaExtractor 直接给出 PCM 采样
                    if (format.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                        format.getInteger(MediaFormat.KEY_PCM_ENCODING) != AudioFormat.ENCODING_PCM_16BIT
                    ) {
                        throw DecodeException("暂不支持该 WAV 编码，请转换为 16 位 PCM")
                    }
                    val buf = ByteBuffer.allocateDirect(1 shl 20).order(ByteOrder.nativeOrder())
                    while (true) {
                        val size = extractor.readSampleData(buf, 0)
                        if (size < 0) break
                        buf.position(0)
                        buf.limit(size)
                        val samples = size / 2
                        val arr = ShortArray(samples)
                        buf.asShortBuffer().get(arr)
                        writePcm(resamplerFor(srcRate, srcChannels).process(arr, samples / srcChannels))
                        extractor.advance()
                        if (pcmBytes >= maxPcm) {
                            truncated = true
                            break
                        }
                    }
                } else {
                    codec = try {
                        MediaCodec.createDecoderByType(mime)
                    } catch (e: Exception) {
                        throw DecodeException("设备不支持该音频格式（$mime）")
                    }
                    codec.configure(format, null, null, 0)
                    codec.start()
                    val info = MediaCodec.BufferInfo()
                    var inputDone = false
                    var outputDone = false
                    var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT
                    // 连续多轮既喂不进数据也拿不到输出（文件损坏等）时放弃，避免无限等待
                    var idleRounds = 0
                    while (!outputDone) {
                        var progressed = false
                        if (!inputDone) {
                            val inIdx = codec.dequeueInputBuffer(10_000)
                            if (inIdx >= 0) {
                                progressed = true
                                val inBuf = codec.getInputBuffer(inIdx)
                                if (inBuf != null) {
                                    val size = extractor.readSampleData(inBuf, 0)
                                    if (size < 0) {
                                        codec.queueInputBuffer(inIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                        inputDone = true
                                    } else {
                                        codec.queueInputBuffer(inIdx, 0, size, extractor.sampleTime, 0)
                                        extractor.advance()
                                    }
                                }
                            }
                        }
                        val outIdx = codec.dequeueOutputBuffer(info, 10_000)
                        if (outIdx != MediaCodec.INFO_TRY_AGAIN_LATER) progressed = true
                        when {
                            outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                                val of = codec.outputFormat
                                lastRate = intOrDefault(of, MediaFormat.KEY_SAMPLE_RATE, lastRate)
                                lastChannels = intOrDefault(of, MediaFormat.KEY_CHANNEL_COUNT, lastChannels)
                                pcmEncoding = intOrDefault(of, MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
                            }
                            outIdx >= 0 -> {
                                val outBuf = codec.getOutputBuffer(outIdx)
                                if (outBuf != null && info.size > 0) {
                                    outBuf.position(info.offset)
                                    outBuf.limit(info.offset + info.size)
                                    outBuf.order(ByteOrder.nativeOrder())
                                    if (pcmEncoding == AudioFormat.ENCODING_PCM_FLOAT) {
                                        val fb = outBuf.asFloatBuffer()
                                        val cnt = fb.remaining()
                                        val arr = ShortArray(cnt)
                                        for (k in 0 until cnt) {
                                            val v = fb.get(k).coerceIn(-1f, 1f)
                                            arr[k] = (v * 32767f).toInt().coerceIn(-32768, 32767).toShort()
                                        }
                                        writePcm(resamplerFor(lastRate, lastChannels).process(arr, cnt / lastChannels))
                                    } else {
                                        val sb = outBuf.asShortBuffer()
                                        val cnt = sb.remaining()
                                        val arr = ShortArray(cnt)
                                        sb.get(arr)
                                        writePcm(resamplerFor(lastRate, lastChannels).process(arr, cnt / lastChannels))
                                    }
                                }
                                codec.releaseOutputBuffer(outIdx, false)
                                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                                if (pcmBytes >= maxPcm) {
                                    truncated = true
                                    outputDone = true
                                }
                            }
                        }
                        idleRounds = if (progressed) 0 else idleRounds + 1
                        if (!outputDone && idleRounds > MAX_IDLE_ROUNDS) {
                            throw DecodeException("解码超时，文件可能已损坏，请换一个文件")
                        }
                    }
                }
                resampler?.let { writePcm(it.flush()) }
            }
            if (pcmBytes == 0L) throw DecodeException("没有解码出音频数据，请换一个文件")
            RandomAccessFile(outFile, "rw").use { raf ->
                raf.seek(0)
                raf.write(WavHeaderUtils.buildHeader(pcmBytes.toInt()))
            }
            return Result(
                file = outFile,
                durationMs = pcmBytes / (WavHeaderUtils.BYTES_PER_SECOND / 1000),
                truncated = truncated,
                sourceRate = lastRate,
                sourceChannels = lastChannels
            )
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            runCatching { extractor.release() }
        }
    }
}
