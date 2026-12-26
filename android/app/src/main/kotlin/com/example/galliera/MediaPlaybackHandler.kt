package com.example.galliera

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Channel `galliera/media_playback` & EventChannel
 * `galliera/media_playback/events` (`F11c-core`).
 */
class MediaPlaybackHandler(private val activity: Activity) :
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler {

    private val main = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null
    private var pendingNotifPermissionResult: MethodChannel.Result? = null

    init {
        MediaPlaybackService.eventDispatcher = { event ->
            main.post { eventSink?.success(event) }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startOrUpdate" -> {
                val intent = Intent(activity, MediaPlaybackService::class.java).apply {
                    action = MediaPlaybackService.ACTION_START_OR_UPDATE
                    putExtra(MediaPlaybackService.EXTRA_TITLE, call.argument<String>("title") ?: "Video")
                    putExtra(
                        MediaPlaybackService.EXTRA_DURATION_MS,
                        (call.argument<Number>("durationMs")?.toLong() ?: 0L),
                    )
                    putExtra(
                        MediaPlaybackService.EXTRA_POSITION_MS,
                        (call.argument<Number>("positionMs")?.toLong() ?: 0L),
                    )
                    putExtra(
                        MediaPlaybackService.EXTRA_IS_PLAYING,
                        call.argument<Boolean>("isPlaying") ?: false,
                    )
                    putExtra(
                        MediaPlaybackService.EXTRA_CAN_SKIP_PREV,
                        call.argument<Boolean>("canSkipPrev") ?: false,
                    )
                    putExtra(
                        MediaPlaybackService.EXTRA_CAN_SKIP_NEXT,
                        call.argument<Boolean>("canSkipNext") ?: false,
                    )
                    putExtra(MediaPlaybackService.EXTRA_THUMB_PATH, call.argument<String>("thumbPath"))
                }
                val started = runCatching {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        activity.startForegroundService(intent)
                    } else {
                        activity.startService(intent)
                    }
                    true
                }.getOrDefault(false)
                result.success(started)
            }
            "stop" -> {
                runCatching {
                    activity.stopService(Intent(activity, MediaPlaybackService::class.java))
                }
                result.success(null)
            }
            "hasNotificationPermission" -> {
                result.success(hasNotificationPermission())
            }
            "requestNotificationPermission" -> {
                if (hasNotificationPermission() || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                    result.success(true)
                    return
                }
                if (pendingNotifPermissionResult != null) {
                    result.success(false)
                    return
                }
                pendingNotifPermissionResult = result
                activity.requestPermissions(
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQUEST_POST_NOTIFICATIONS,
                )
            }
            else -> result.notImplemented()
        }
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_POST_NOTIFICATIONS) return false
        val pending = pendingNotifPermissionResult ?: return true
        pendingNotifPermissionResult = null
        val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        pending.success(granted)
        return true
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    }

    fun dispose() {
        eventSink = null
        MediaPlaybackService.eventDispatcher = null
        pendingNotifPermissionResult = null
    }

    companion object {
        const val REQUEST_POST_NOTIFICATIONS = 0x6A17
    }
}
