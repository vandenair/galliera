package com.example.galliera

import android.app.Activity
import android.content.Intent
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Channel `galliera/ctd` (`F11c-core`): pondasi Connect to Devices lokal
 * (pemilih output audio Bluetooth/speaker & Cast/Wireless Display sistem)
 * tanpa SDK cloud eksternal.
 */
class CtdHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "openAudioOutputSwitcher" -> result.success(openAudioOutputSwitcher())
            "openCastSettings" -> result.success(openCastSettings())
            else -> result.notImplemented()
        }
    }

    private fun openAudioOutputSwitcher(): Boolean {
        val candidates = mutableListOf<Intent>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            candidates.add(
                Intent("com.android.systemui.action.LAUNCH_MEDIA_OUTPUT_DIALOG")
                    .putExtra("package_name", activity.packageName),
            )
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            candidates.add(Intent(Settings.Panel.ACTION_VOLUME))
        }
        candidates.add(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
        candidates.add(Intent(Settings.ACTION_SOUND_SETTINGS))
        return launchFirstAvailable(candidates)
    }

    private fun openCastSettings(): Boolean {
        val candidates = listOf(
            Intent(Settings.ACTION_CAST_SETTINGS),
            Intent("android.settings.WIFI_DISPLAY_SETTINGS"),
            Intent(Settings.ACTION_DISPLAY_SETTINGS),
        )
        return launchFirstAvailable(candidates)
    }

    private fun launchFirstAvailable(intents: List<Intent>): Boolean {
        for (intent in intents) {
            val launched = runCatching {
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                activity.startActivity(intent)
                true
            }.getOrDefault(false)
            if (launched) return true
        }
        return false
    }
}
