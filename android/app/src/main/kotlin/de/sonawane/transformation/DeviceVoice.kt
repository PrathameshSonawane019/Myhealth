package de.sonawane.transformation

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.UUID

internal class DeviceVoice(private val activity: Activity) {
    private var recognition: SpeechRecognizer? = null
    private var listening: MethodChannel.Result? = null
    private var permission: Pair<String, MethodChannel.Result>? = null
    private var engine: TextToSpeech? = null
    private var engineReady = false
    private var reading: Triple<String, String, MethodChannel.Result>? = null
    private var utterance: Pair<String, MethodChannel.Result>? = null
    private var closed = false

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "listen" -> listen(call.arguments as? String ?: "en-GB", result)
            "stopListening" -> {
                if (call.arguments == true) cancelListening()
                else recognition?.stopListening()
                result.success(null)
            }
            "speak" -> speak(call.argument<String>("text").orEmpty(), call.argument<String>("locale") ?: "en-GB", result)
            "stopSpeaking" -> {
                stopReading()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun listen(locale: String, result: MethodChannel.Result) {
        if (closed || Build.VERSION.SDK_INT < 31 || !SpeechRecognizer.isOnDeviceRecognitionAvailable(activity)) {
            result.error("unavailable", null, null)
            return
        }
        if (permission != null || listening != null) {
            result.error("busy", null, null)
            return
        }
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            permission = locale to result
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), requestCode)
        } else {
            start(locale, result)
        }
    }

    fun permissionResult(granted: Boolean) {
        val (locale, result) = permission ?: return
        permission = null
        if (granted && !closed) start(locale, result) else result.error("permission", null, null)
    }

    private fun start(locale: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 31) {
            result.error("unavailable", null, null)
            return
        }
        listening = result
        try {
            val active = SpeechRecognizer.createOnDeviceSpeechRecognizer(activity)
            recognition = active
            active.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {}
                override fun onBeginningOfSpeech() {}
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {}
                override fun onPartialResults(partialResults: Bundle?) {}
                override fun onEvent(eventType: Int, params: Bundle?) {}
                override fun onResults(results: Bundle?) {
                    if (recognition !== active) return
                    val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
                    end(text = text, error = if (text.isNullOrBlank()) "no_match" else null)
                }
                override fun onError(error: Int) {
                    if (recognition !== active) return
                    end(error = when (error) {
                        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "permission"
                        SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "no_match"
                        else -> "unavailable"
                    })
                }
            })
            active.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, locale)
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            })
        } catch (_: Exception) {
            end(error = "unavailable")
        }
    }

    private fun end(text: String? = null, error: String? = null) {
        val pending = listening
        val previous = recognition
        listening = null
        recognition = null
        previous?.destroy()
        if (error == null) pending?.success(text) else pending?.error(error, null, null)
    }

    private fun cancelListening() {
        permission?.second?.success(null)
        permission = null
        end()
    }

    private fun speak(text: String, locale: String, result: MethodChannel.Result) {
        if (closed || text.isBlank() || text.length > 1600 || reading != null || utterance != null) {
            result.error("tts_unavailable", null, null)
            return
        }
        if (engineReady) {
            read(text, locale, result)
            return
        }
        reading = Triple(text, locale, result)
        if (engine != null) return
        engine = TextToSpeech(activity) { status ->
            activity.runOnUiThread {
                if (closed) return@runOnUiThread
                engineReady = status == TextToSpeech.SUCCESS
                if (engineReady) engine?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                    override fun onStart(utteranceId: String) {}
                    override fun onDone(utteranceId: String) = completeReading(utteranceId)
                    override fun onError(utteranceId: String) = completeReading(utteranceId, failed = true)
                    override fun onStop(utteranceId: String, interrupted: Boolean) = completeReading(utteranceId)
                })
                val request = reading
                reading = null
                if (request != null) {
                    if (engineReady) read(request.first, request.second, request.third)
                    else request.third.error("tts_unavailable", null, null)
                }
                if (!engineReady) {
                    engine?.shutdown()
                    engine = null
                }
            }
        }
    }

    private fun read(text: String, tag: String, result: MethodChannel.Result) {
        val player = engine
        val wanted = Locale.forLanguageTag(tag)
        val installed = player?.voices.orEmpty().filter {
            !it.isNetworkConnectionRequired && it.locale.language == wanted.language &&
                "notInstalled" !in it.features.orEmpty()
        }
        val voice = installed.firstOrNull { it.locale == wanted } ?: installed.firstOrNull()
        if (player == null || voice == null || player.setVoice(voice) != TextToSpeech.SUCCESS) {
            result.error("tts_unavailable", null, null)
            return
        }
        val id = UUID.randomUUID().toString()
        utterance = id to result
        if (player.speak(text, TextToSpeech.QUEUE_FLUSH, null, id) != TextToSpeech.SUCCESS) completeReading(id, failed = true)
    }

    private fun completeReading(id: String, failed: Boolean = false) {
        activity.runOnUiThread {
            val active = utterance ?: return@runOnUiThread
            if (active.first != id) return@runOnUiThread
            utterance = null
            if (failed) active.second.error("tts_unavailable", null, null) else active.second.success(null)
        }
    }

    private fun stopReading() {
        val pending = reading
        reading = null
        pending?.third?.success(null)
        utterance?.let { completeReading(it.first) }
        engine?.stop()
    }

    fun pause() {
        cancelListening()
        stopReading()
    }

    fun close() {
        closed = true
        pause()
        engine?.shutdown()
        engine = null
    }

    companion object { const val requestCode = 426 }
}
