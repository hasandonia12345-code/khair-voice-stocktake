package com.khairalsham.stocktake

import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.khairalsham.stocktake/tones"
    private var toneGenerator: ToneGenerator? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        try {
            toneGenerator = ToneGenerator(AudioManager.STREAM_NOTIFICATION, 90)
        } catch (_: Exception) {
            toneGenerator = null
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "playTone" -> {
                        val type = call.argument<String>("type") ?: "new"
                        playTone(type)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun playTone(type: String) {
        val tg = toneGenerator ?: return
        val handler = Handler(Looper.getMainLooper())
        when (type) {
            "duplicate" -> {
                tg.startTone(ToneGenerator.TONE_PROP_NACK, 180)
            }
            "new" -> {
                tg.startTone(ToneGenerator.TONE_PROP_BEEP, 90)
                handler.postDelayed({
                    tg.startTone(ToneGenerator.TONE_PROP_BEEP2, 110)
                }, 120)
            }
            "success" -> {
                tg.startTone(ToneGenerator.TONE_PROP_ACK, 150)
            }
            "error" -> {
                tg.startTone(ToneGenerator.TONE_SUP_ERROR, 220)
            }
            else -> {
                tg.startTone(ToneGenerator.TONE_PROP_BEEP, 100)
            }
        }
    }

    override fun onDestroy() {
        toneGenerator?.release()
        toneGenerator = null
        super.onDestroy()
    }
}
