package com.readcraft.app.audio

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import com.readcraft.app.model.AppSettings
import com.readcraft.app.network.AiClient
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import java.io.File
import java.util.Locale

/**
 * 混合标准读音播放器：
 * 1) 优先使用 DeepSeek AI 真人神经语音 (POST /v1/tools/tts，带本地 WAV 磁盘缓存，慢速不变调)；
 * 2) 离线或未配置 Key 时自动回退到安卓高质量本地系统 TTS，并内建古文多音字发音校正（如“浩浩汤汤”读 shāng shāng）。
 */
class TtsPronunciationPlayer(
    context: Context,
    private val aiClient: AiClient? = null
) {

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private var tts: TextToSpeech? = null
    @Volatile
    private var ttsReady = false

    private var mediaPlayer: MediaPlayer? = null
    private var fetchJob: Job? = null
    private var requestSeq: Long = 0L

    private var activeKey: String = ""
    private var activeSpokenText: String = ""
    private var activeLang: String = "ZH"
    private var activeSlow: Boolean = false
    private var activeLoop: Boolean = false
    private var activeAudioFile: File? = null
    private var onStateChanged: ((activeKey: String, isLoading: Boolean) -> Unit)? = null

    private var pendingSystemSpeak: (() -> Unit)? = null
    private var replayRunnable: Runnable? = null

    init {
        tts = TextToSpeech(appContext) { status ->
            if (status == TextToSpeech.SUCCESS) {
                ttsReady = true
                tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}

                    override fun onDone(utteranceId: String?) {
                        mainHandler.post {
                            if (activeKey.isEmpty() || utteranceId != activeKey) return@post
                            if (activeLoop) {
                                scheduleSystemReplay()
                            } else {
                                activeKey = ""
                                onStateChanged?.invoke("", false)
                            }
                        }
                    }

                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) {
                        mainHandler.post {
                            if (utteranceId == activeKey || activeKey.isEmpty()) {
                                activeKey = ""
                                onStateChanged?.invoke("", false)
                            }
                        }
                    }

                    override fun onError(utteranceId: String?, errorCode: Int) {
                        mainHandler.post {
                            if (utteranceId == activeKey || activeKey.isEmpty()) {
                                activeKey = ""
                                onStateChanged?.invoke("", false)
                            }
                        }
                    }
                })
                pendingSystemSpeak?.let { action ->
                    pendingSystemSpeak = null
                    mainHandler.post { action() }
                }
            }
        }
    }

    fun speak(
        key: String,
        text: String,
        lang: String,
        settings: AppSettings,
        slow: Boolean = false,
        loop: Boolean = false,
        onState: (activeKey: String, isLoading: Boolean) -> Unit,
        onNotice: ((String) -> Unit)? = null
    ) {
        val clean = text.trim()
        if (clean.isEmpty()) return

        stopInternal(notifyState = false)
        val seq = ++requestSeq
        val spokenText = ChinesePolyphoneNormalizer.normalizeForTts(clean)

        activeKey = key
        activeSpokenText = spokenText
        activeLang = lang
        activeSlow = slow
        activeLoop = loop
        onStateChanged = onState

        val useDeepSeek = aiClient != null &&
            settings.ttsMode != "system" &&
            settings.deepseek.apiKey.isNotBlank()

        if (useDeepSeek) {
            onState(key, true)
            fetchJob = scope.launch {
                val res = runCatching {
                    aiClient!!.synthesizeSpeech(settings.deepseek, spokenText, settings.ttsVoice)
                }
                if (seq != requestSeq || activeKey != key) return@launch
                res.onSuccess { wavFile ->
                    activeAudioFile = wavFile
                    playNeuralWav(seq, key, wavFile, onNotice)
                }.onFailure {
                    // 网络异常或接口不可用时无缝回退到高质量系统本地语音（保留古文多音字修正）
                    onNotice?.invoke("真人一样的声音暂不可用，已自动改用系统自带的声音")
                    speakWithSystemTts(key, spokenText, lang, slow)
                }
            }
        } else {
            speakWithSystemTts(key, spokenText, lang, slow)
        }
    }

    private fun playNeuralWav(
        seq: Long,
        key: String,
        wavFile: File,
        onNotice: ((String) -> Unit)?
    ) {
        releaseMediaPlayer()
        try {
            val mp = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                setDataSource(wavFile.absolutePath)
                prepare()
                setOnCompletionListener {
                    mainHandler.post {
                        if (seq != requestSeq || activeKey != key) return@post
                        if (activeLoop) {
                            scheduleMediaReplay(seq, key, wavFile, onNotice)
                        } else {
                            releaseMediaPlayer()
                            activeKey = ""
                            onStateChanged?.invoke("", false)
                        }
                    }
                }
                setOnErrorListener { _, _, _ ->
                    mainHandler.post {
                        if (seq == requestSeq && activeKey == key) {
                            releaseMediaPlayer()
                            onNotice?.invoke("音频播放异常，已改用系统自带的声音")
                            speakWithSystemTts(key, activeSpokenText, activeLang, activeSlow)
                        }
                    }
                    true
                }
                start()
                if (activeSlow) {
                    applyPlaybackSpeed(this, true)
                }
            }
            mediaPlayer = mp
            onStateChanged?.invoke(key, false)
        } catch (_: Exception) {
            releaseMediaPlayer()
            onNotice?.invoke("音频解码异常，已改用系统自带的声音")
            speakWithSystemTts(key, activeSpokenText, activeLang, activeSlow)
        }
    }

    private fun applyPlaybackSpeed(mp: MediaPlayer, slow: Boolean) {
        runCatching {
            val speed = if (slow) 0.78f else 1.0f
            val params = PlaybackParams().setSpeed(speed).setPitch(1.0f)
            mp.playbackParams = params
        }
    }

    private fun speakWithSystemTts(
        key: String,
        spokenText: String,
        lang: String,
        slow: Boolean
    ) {
        if (!ttsReady) {
            onStateChanged?.invoke(key, false)
            pendingSystemSpeak = {
                if (activeKey == key) {
                    speakWithSystemTts(key, spokenText, lang, slow)
                }
            }
            return
        }

        val engine = tts ?: run {
            activeKey = ""
            onStateChanged?.invoke("", false)
            return
        }

        val targetLocale = when (lang.uppercase()) {
            "EN" -> Locale.US
            else -> Locale.SIMPLIFIED_CHINESE
        }

        val bestVoice = selectBestSystemVoice(engine, targetLocale)
        if (bestVoice != null) {
            runCatching { engine.voice = bestVoice }
        } else {
            val langRes = engine.setLanguage(targetLocale)
            if (langRes == TextToSpeech.LANG_MISSING_DATA || langRes == TextToSpeech.LANG_NOT_SUPPORTED) {
                engine.setLanguage(if (lang.uppercase() == "EN") Locale.ENGLISH else Locale.CHINESE)
            }
        }
        engine.setSpeechRate(if (slow) 0.72f else 0.95f)
        engine.setPitch(1.0f)

        onStateChanged?.invoke(key, false)
        engine.speak(spokenText, TextToSpeech.QUEUE_FLUSH, null, key)
    }

    private fun selectBestSystemVoice(engine: TextToSpeech, targetLocale: Locale): Voice? {
        val voices = runCatching { engine.voices }.getOrNull().orEmpty()
        if (voices.isEmpty()) return null
        val wantLang = targetLocale.language.lowercase()
        val wantCountry = targetLocale.country.uppercase()

        return voices
            .filter { v ->
                val loc = v.locale ?: return@filter false
                val notInstalled = v.features?.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED) == true
                loc.language.lowercase() == wantLang && !notInstalled
            }
            .maxByOrNull { v ->
                var score = v.quality
                val loc = v.locale
                if (loc.country.equals(wantCountry, ignoreCase = true)) score += 150
                // 国内环境下优先本地已安装高质量音色，避免 Google 在线音色无响应或超时
                if (!v.isNetworkConnectionRequired) score += 80
                val lowerName = v.name.lowercase()
                if (lowerName.contains("local") || lowerName.contains("hd") || lowerName.contains("neural")) {
                    score += 20
                }
                score
            }
    }

    fun updateSpeed(slow: Boolean) {
        activeSlow = slow
        mediaPlayer?.let { mp ->
            runCatching {
                if (mp.isPlaying) {
                    applyPlaybackSpeed(mp, slow)
                }
            }
        }
    }

    fun updateLoop(loop: Boolean) {
        activeLoop = loop
        if (!loop) cancelPendingReplay()
    }

    fun stop() {
        stopInternal(notifyState = true)
    }

    private fun stopInternal(notifyState: Boolean) {
        requestSeq++
        fetchJob?.cancel()
        fetchJob = null
        cancelPendingReplay()
        pendingSystemSpeak = null
        activeKey = ""
        activeAudioFile = null
        releaseMediaPlayer()
        runCatching { tts?.stop() }
        if (notifyState) {
            onStateChanged?.invoke("", false)
        }
    }

    fun release() {
        stopInternal(notifyState = false)
        scope.cancel()
        runCatching { tts?.shutdown() }
        tts = null
        ttsReady = false
    }

    private fun releaseMediaPlayer() {
        mediaPlayer?.let { mp ->
            runCatching {
                if (mp.isPlaying) mp.stop()
                mp.reset()
                mp.release()
            }
        }
        mediaPlayer = null
    }

    private fun scheduleMediaReplay(
        seq: Long,
        key: String,
        wavFile: File,
        onNotice: ((String) -> Unit)?
    ) {
        cancelPendingReplay()
        val r = Runnable {
            if (seq == requestSeq && activeKey == key && activeLoop && wavFile.exists()) {
                playNeuralWav(seq, key, wavFile, onNotice)
            }
        }
        replayRunnable = r
        mainHandler.postDelayed(r, 650L)
    }

    private fun scheduleSystemReplay() {
        cancelPendingReplay()
        val r = Runnable {
            if (activeKey.isNotEmpty() && activeLoop && activeSpokenText.isNotEmpty()) {
                val engine = tts ?: return@Runnable
                engine.setSpeechRate(if (activeSlow) 0.72f else 0.95f)
                engine.speak(activeSpokenText, TextToSpeech.QUEUE_FLUSH, null, activeKey)
            }
        }
        replayRunnable = r
        mainHandler.postDelayed(r, 650L)
    }

    private fun cancelPendingReplay() {
        replayRunnable?.let { mainHandler.removeCallbacks(it) }
        replayRunnable = null
    }
}
