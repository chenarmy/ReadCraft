package com.readcraft.app.audio

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaPlayer
import android.media.MediaRecorder
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import kotlin.concurrent.thread

object WavHeaderUtils {
    const val SAMPLE_RATE = 16000
    const val CHANNELS = 1
    const val BITS_PER_SAMPLE = 16
    const val BYTES_PER_SECOND = SAMPLE_RATE * CHANNELS * (BITS_PER_SAMPLE / 8) // 32000 B/s

    fun buildHeader(pcmDataSize: Int): ByteArray {
        val totalDataLen = pcmDataSize + 36
        val byteRate = BYTES_PER_SECOND
        val header = ByteArray(44)
        header[0] = 'R'.code.toByte(); header[1] = 'I'.code.toByte(); header[2] = 'F'.code.toByte(); header[3] = 'F'.code.toByte()
        writeIntLE(header, 4, totalDataLen)
        header[8] = 'W'.code.toByte(); header[9] = 'A'.code.toByte(); header[10] = 'V'.code.toByte(); header[11] = 'E'.code.toByte()
        header[12] = 'f'.code.toByte(); header[13] = 'm'.code.toByte(); header[14] = 't'.code.toByte(); header[15] = ' '.code.toByte()
        writeIntLE(header, 16, 16) // PCM chunk size
        writeShortLE(header, 20, 1) // AudioFormat = PCM
        writeShortLE(header, 22, CHANNELS)
        writeIntLE(header, 24, SAMPLE_RATE)
        writeIntLE(header, 28, byteRate)
        writeShortLE(header, 32, CHANNELS * (BITS_PER_SAMPLE / 8))
        writeShortLE(header, 34, BITS_PER_SAMPLE)
        header[36] = 'd'.code.toByte(); header[37] = 'a'.code.toByte(); header[38] = 't'.code.toByte(); header[39] = 'a'.code.toByte()
        writeIntLE(header, 40, pcmDataSize)
        return header
    }

    private fun writeIntLE(buf: ByteArray, offset: Int, value: Int) {
        buf[offset] = (value and 0xFF).toByte()
        buf[offset + 1] = ((value ushr 8) and 0xFF).toByte()
        buf[offset + 2] = ((value ushr 16) and 0xFF).toByte()
        buf[offset + 3] = ((value ushr 24) and 0xFF).toByte()
    }

    private fun writeShortLE(buf: ByteArray, offset: Int, value: Int) {
        buf[offset] = (value and 0xFF).toByte()
        buf[offset + 1] = ((value ushr 8) and 0xFF).toByte()
    }

    /**
     * DeepSeek ASR 限制单段 <= 120s 且 <= 8 MiB，超长 WAV 自动按 110s 安全分段。
     * 切点不取固定的 110s，而是在其前 10 秒范围内找最安静的一帧（词句间的停顿），
     * 避免把一个字切进两段录音导致两端都识别出错。
     */
    fun splitWavIfNeeded(sourceFile: File, tempDir: File, maxSeconds: Int = 110): List<File> {
        val raw = sourceFile.readBytes()
        if (raw.size <= 44) return listOf(sourceFile)
        val pcmLen = raw.size - 44
        val maxPcmBytes = maxSeconds * BYTES_PER_SECOND
        if (pcmLen <= maxPcmBytes && raw.size <= 7_500_000) {
            return listOf(sourceFile)
        }

        val chunks = mutableListOf<File>()
        var offset = 44
        var idx = 0
        while (offset < raw.size) {
            val remaining = raw.size - offset
            val len = if (remaining <= maxPcmBytes) {
                remaining
            } else {
                findQuietCutOffset(raw, offset, offset + maxPcmBytes) - offset
            }
            val alignedLen = len - (len % 2)
            if (alignedLen <= 0) break
            val chunkFile = File(tempDir, "chunk_${System.currentTimeMillis()}_${idx}.wav")
            FileOutputStream(chunkFile).use { fos ->
                fos.write(buildHeader(alignedLen))
                fos.write(raw, offset, alignedLen)
            }
            chunks.add(chunkFile)
            offset += alignedLen
            idx++
        }
        return if (chunks.isEmpty()) listOf(sourceFile) else chunks
    }

    /** 20ms 一帧（16kHz / 16bit / 单声道） */
    private const val FRAME_BYTES = BYTES_PER_SECOND / 50
    /** 在理想切点之前回溯搜索停顿的范围 */
    private const val QUIET_SEARCH_BYTES = 10 * BYTES_PER_SECOND

    /**
     * 在 [idealEnd - QUIET_SEARCH_BYTES, idealEnd) 内返回能量最低的 20ms 帧的起始偏移（PCM 文件内偏移，偶数对齐）。
     * 该帧将作为下一段录音的开头，当前段在它之前结束。
     */
    internal fun findQuietCutOffset(raw: ByteArray, chunkStart: Int, idealEnd: Int): Int {
        val hardEnd = minOf(idealEnd, raw.size)
        val searchStart = maxOf(chunkStart, hardEnd - QUIET_SEARCH_BYTES)
        if (hardEnd - searchStart < FRAME_BYTES) return hardEnd - (hardEnd % 2)

        var minEnergy = Double.MAX_VALUE
        var minOffset = -1
        var offset = searchStart - (searchStart % 2)
        while (offset + FRAME_BYTES <= hardEnd) {
            val energy = frameEnergy(raw, offset)
            if (energy < minEnergy) {
                minEnergy = energy
                minOffset = offset
            }
            offset += FRAME_BYTES
        }
        return if (minOffset >= 0) minOffset else hardEnd - (hardEnd % 2)
    }

    private fun frameEnergy(raw: ByteArray, offset: Int): Double {
        var sum = 0L
        val end = offset + FRAME_BYTES
        var i = offset
        while (i < end) {
            val sample = ((raw[i].toInt() and 0xFF) or (raw[i + 1].toInt() shl 8)).toShort().toInt()
            sum += sample.toLong() * sample
            i += 2
        }
        return sum.toDouble()
    }
}

class WavAudioRecorder {
    @Volatile
    private var recording = false
    private var audioRecord: AudioRecord? = null
    private var workerThread: Thread? = null
    private var targetFile: File? = null
    private var startTimeMs: Long = 0L

    @SuppressLint("MissingPermission")
    fun start(outputFile: File, onError: (String) -> Unit): Boolean {
        stop()
        val minBuf = AudioRecord.getMinBufferSize(
            WavHeaderUtils.SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(4096)

        val recorder = runCatching {
            AudioRecord(
                MediaRecorder.AudioSource.MIC,
                WavHeaderUtils.SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                minBuf * 2
            )
        }.getOrElse {
            onError("初始化麦克风失败：${it.message}")
            return false
        }

        if (recorder.state != AudioRecord.STATE_INITIALIZED) {
            recorder.release()
            onError("麦克风未就绪，请检查录音权限")
            return false
        }

        targetFile = outputFile
        audioRecord = recorder
        recording = true
        startTimeMs = System.currentTimeMillis()
        recorder.startRecording()

        workerThread = thread(name = "ReadCraftWavRecorder") {
            var totalBytes = 0
            try {
                FileOutputStream(outputFile).use { fos ->
                    fos.write(WavHeaderUtils.buildHeader(0))
                    val buffer = ByteArray(minBuf)
                    while (recording) {
                        val read = recorder.read(buffer, 0, buffer.size)
                        if (read > 0) {
                            fos.write(buffer, 0, read)
                            totalBytes += read
                        }
                    }
                }
                if (outputFile.exists() && outputFile.length() >= 44) {
                    RandomAccessFile(outputFile, "rw").use { raf ->
                        raf.seek(0)
                        raf.write(WavHeaderUtils.buildHeader(totalBytes))
                    }
                }
            } catch (e: Exception) {
                onError("写入录音失败：${e.message}")
            }
        }
        return true
    }

    fun stop(): Pair<File?, Int> {
        if (!recording) return Pair(null, 0)
        recording = false
        val durationSec = ((System.currentTimeMillis() - startTimeMs) / 1000L).toInt().coerceAtLeast(1)
        runCatching { audioRecord?.stop() }
        runCatching { workerThread?.join(1500) }
        runCatching { audioRecord?.release() }
        audioRecord = null
        workerThread = null
        val file = targetFile
        targetFile = null
        return Pair(file, durationSec)
    }
}

class WavAudioPlayer {
    private var mediaPlayer: MediaPlayer? = null

    fun play(path: String, onCompleted: () -> Unit) {
        stop()
        runCatching {
            val mp = MediaPlayer()
            mp.setDataSource(path)
            mp.setOnCompletionListener {
                stop()
                onCompleted()
            }
            mp.prepare()
            mp.start()
            mediaPlayer = mp
        }.onFailure {
            stop()
            onCompleted()
        }
    }

    fun stop() {
        runCatching {
            mediaPlayer?.stop()
            mediaPlayer?.release()
        }
        mediaPlayer = null
    }
}
