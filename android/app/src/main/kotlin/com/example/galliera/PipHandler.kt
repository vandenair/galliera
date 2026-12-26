package com.example.galliera

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.Rational
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Channel `galliera/pip` & EventChannel `galliera/pip/events` (`F11c-core`):
 * pondasi Picture-in-Picture Android 8.0+ (API 26+) dengan clamp rasio aspek
 * aman `[100/239, 239/100]` dan `RemoteAction` Play/Pause.
 */
class PipHandler(private val activity: Activity) :
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler {

    private val main = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var receiverRegistered = false
    private var lastWidth = 16
    private var lastHeight = 9

    private val actionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == ACTION_PIP_TOGGLE_PLAY) {
                main.post { eventSink?.success(mapOf("type" to "toggle_play_pause")) }
            }
        }
    }

    init {
        registerActionReceiver()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isPipSupported" -> result.success(isPipSupported())
            "enterPip" -> {
                if (!isPipSupported()) {
                    result.success(false)
                    return
                }
                val width = call.argument<Number>("aspectWidth")?.toInt() ?: 16
                val height = call.argument<Number>("aspectHeight")?.toInt() ?: 9
                val isPlaying = call.argument<Boolean>("isPlaying") ?: true
                lastWidth = width
                lastHeight = height
                val ok = enterPip(width, height, isPlaying)
                result.success(ok)
            }
            "updatePipActions" -> {
                if (!isPipSupported()) {
                    result.success(false)
                    return
                }
                val isPlaying = call.argument<Boolean>("isPlaying") ?: true
                val ok = updatePipActions(isPlaying)
                result.success(ok)
            }
            else -> result.notImplemented()
        }
    }

    fun onPictureInPictureModeChanged(isInPip: Boolean) {
        main.post {
            eventSink?.success(mapOf("type" to "pip_changed", "inPip" to isInPip))
        }
    }

    private fun isPipSupported(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            activity.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    private fun enterPip(width: Int, height: Int, isPlaying: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return runCatching {
            val params = buildParams(width, height, isPlaying)
            activity.enterPictureInPictureMode(params)
        }.onFailure { Log.w(TAG, "Gagal masuk mode PiP", it) }
            .getOrDefault(false)
    }

    private fun updatePipActions(isPlaying: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return runCatching {
            val params = buildParams(lastWidth, lastHeight, isPlaying)
            activity.setPictureInPictureParams(params)
            true
        }.onFailure { Log.w(TAG, "Gagal memperbarui aksi PiP", it) }
            .getOrDefault(false)
    }

    private fun buildParams(width: Int, height: Int, isPlaying: Boolean): PictureInPictureParams {
        val ratio = clampRational(width, height)
        val iconRes = if (isPlaying) {
            android.R.drawable.ic_media_pause
        } else {
            android.R.drawable.ic_media_play
        }
        val title = if (isPlaying) "Jeda" else "Putar"
        val pending = PendingIntent.getBroadcast(
            activity,
            0x6A18,
            Intent(ACTION_PIP_TOGGLE_PLAY).setPackage(activity.packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val action = RemoteAction(
            Icon.createWithResource(activity, iconRes),
            title,
            title,
            pending,
        )
        return PictureInPictureParams.Builder()
            .setAspectRatio(ratio)
            .setActions(listOf(action))
            .build()
    }

    private fun clampRational(width: Int, height: Int): Rational {
        if (width <= 0 || height <= 0) return Rational(16, 9)
        val raw = width.toDouble() / height.toDouble()
        val minRatio = 100.0 / 239.0
        val maxRatio = 239.0 / 100.0
        val clamped = raw.coerceIn(minRatio, maxRatio)
        val num = (clamped * 1000.0).toInt().coerceIn(419, 2390)
        return Rational(num, 1000)
    }

    private fun registerActionReceiver() {
        if (receiverRegistered) return
        val filter = IntentFilter(ACTION_PIP_TOGGLE_PLAY)
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                activity.registerReceiver(actionReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                activity.registerReceiver(actionReceiver, filter)
            }
            receiverRegistered = true
        }.onFailure { Log.w(TAG, "Gagal mendaftarkan receiver PiP", it) }
    }

    fun dispose() {
        eventSink = null
        if (receiverRegistered) {
            runCatching { activity.unregisterReceiver(actionReceiver) }
            receiverRegistered = false
        }
    }

    companion object {
        private const val TAG = "PipHandler"
        private const val ACTION_PIP_TOGGLE_PLAY = "com.example.galliera.action.PIP_TOGGLE_PLAY"
    }
}
