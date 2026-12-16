package com.readcraft.app.audio

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale

/**
 * 系统原生 TTS 标准发音播放器，支持中/英文自动切换语种、常速/慢速、单次或循环反复朗读
 */
class TtsPronunciationPlayer(context: Context) {

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())

    private var tts: TextToSpeech? = null
    @Volatile
    private var ready = false

    private var activeKey: String = ""
    private var activeText: String = ""
    private var activeLang: String = "ZH"
    private var activeSlow: Boolean = false
    private var activeLoop: Boolean = false
    private var onStateChanged: ((String) -> Unit)? = null

    private var pendingSpeak: (() -> Unit)? = null
    private var replayRunnable: Runnable? = null

    init {
        tts = TextToSpeech(appContext) { status ->
            if (status == TextToSpeech.SUCCESS) {
                ready = true
                tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String?) {}

                    override fun onDone(utteranceId: String?) {
                        mainHandler.post {
                            if (activeKey.isEmpty() || utteranceId != activeKey) return@post
                            if (activeLoop) {
                                scheduleReplay()
                            } else {
                                activeKey = ""
                                onStateChanged?.invoke("")
                            }
                        }
                    }

                    @Deprecated("Deprecated in Java")
                    override fun onError(utteranceId: String?) {
                        mainHandler.post {
                            activeKey = ""
                            onStateChanged?.invoke("")
                        }
                    }

                    override fun onError(utteranceId: String?, errorCode: Int) {
                        mainHandler.post {
                            activeKey = ""
                            onStateChanged?.invoke("")
                        }
                    }
                })
                pendingSpeak?.let { action ->
                    pendingSpeak = null
                    mainHandler.post { action() }
                }
            }
        }
    }

    fun speak(
        key: String,
        text: String,
        lang: String,
        slow: Boolean = false,
        loop: Boolean = false,
        onState: (String) -> Unit
    ) {
        val clean = text.trim()
        if (clean.isEmpty()) return

        cancelPendingReplay()
        onStateChanged = onState

        if (!ready) {
            activeKey = key
            onState(key)
            pendingSpeak = {
                speak(key, clean, lang, slow, loop, onState)
            }
            return
        }

        val engine = tts ?: return
        activeKey = key
        activeText = clean
        activeLang = lang
        activeSlow = slow
        activeLoop = loop

        val targetLocale = when (lang.uppercase()) {
            "EN" -> Locale.US
            else -> Locale.SIMPLIFIED_CHINESE
        }
        val langRes = engine.setLanguage(targetLocale)
        if (langRes == TextToSpeech.LANG_MISSING_DATA || langRes == TextToSpeech.LANG_NOT_SUPPORTED) {
            engine.setLanguage(if (lang.uppercase() == "EN") Locale.ENGLISH else Locale.CHINESE)
        }
        engine.setSpeechRate(if (slow) 0.72f else 1.0f)
        engine.setPitch(1.0f)

        onState(key)
        engine.speak(clean, TextToSpeech.QUEUE_FLUSH, null, key)
    }

    fun updateLoop(loop: Boolean) {
        activeLoop = loop
        if (!loop) cancelPendingReplay()
    }

    fun stop() {
        cancelPendingReplay()
        pendingSpeak = null
        activeKey = ""
        activeLoop = false
        runCatching { tts?.stop() }
        onStateChanged?.invoke("")
    }

    fun release() {
        stop()
        runCatching { tts?.shutdown() }
        tts = null
        ready = false
    }

    private fun scheduleReplay() {
        cancelPendingReplay()
        val r = Runnable {
            if (activeKey.isNotEmpty() && activeLoop && activeText.isNotEmpty()) {
                val engine = tts ?: return@Runnable
                engine.setSpeechRate(if (activeSlow) 0.72f else 1.0f)
                engine.speak(activeText, TextToSpeech.QUEUE_FLUSH, null, activeKey)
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
