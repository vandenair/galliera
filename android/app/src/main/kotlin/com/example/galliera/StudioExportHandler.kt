package com.example.galliera

import android.app.Activity
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Channel `galliera/studio_export` (`F13e-1-tsf`): penggabungan multi-klip
 * *hardware-accelerated* memakai **Media3 Transformer**
 * (`EditedMediaItemSequence`).
 *
 * Dipakai sebagai jalur cepat saat seluruh klip memiliki konfigurasi audio
 * seragam dan rasio proyek `original`. Bila Media3 melaporkan `error`,
 * `StudioExporter` Dart otomatis beralih ke fallback FFmpegKit.
 */
@OptIn(UnstableApi::class)
class StudioExportHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val main = Handler(Looper.getMainLooper())
    private var transformer: Transformer? = null
    private var pending: MethodChannel.Result? = null
    private val progressHolder = ProgressHolder()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "export" -> startExport(call, result)
            "progress" -> result.success(progress())
            "cancel" -> {
                cancel()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun startExport(call: MethodCall, result: MethodChannel.Result) {
        if (transformer != null) {
            return result.error("busy", "Ekspor lain sedang berjalan", null)
        }
        val output = call.argument<String>("output")?.trim().orEmpty()
        val targetShortSide = (call.argument<Number>("targetHeight")?.toInt() ?: 720)
            .coerceIn(480, 1080)
        val rawClips = call.argument<List<Map<String, Any?>>>("clips").orEmpty()
        if (output.isEmpty() || rawClips.isEmpty()) {
            return result.error("args", "Argumen ekspor tidak lengkap", null)
        }

        val videoEffects = Effects(
            emptyList(),
            listOf(Presentation.createForShortSide(targetShortSide)),
        )

        val editedItems = mutableListOf<EditedMediaItem>()
        for (entry in rawClips) {
            val path = (entry["path"] as? String)?.trim().orEmpty()
            val startMs = (entry["startMs"] as? Number)?.toLong() ?: 0L
            val endMs = (entry["endMs"] as? Number)?.toLong() ?: 0L
            if (path.isEmpty() || endMs <= startMs) continue
            val file = File(path)
            if (!file.exists()) continue

            val mediaItem = MediaItem.Builder()
                .setUri(Uri.fromFile(file))
                .setClippingConfiguration(
                    MediaItem.ClippingConfiguration.Builder()
                        .setStartPositionMs(startMs.coerceAtLeast(0L))
                        .setEndPositionMs(endMs)
                        .build(),
                )
                .build()
            editedItems.add(
                EditedMediaItem.Builder(mediaItem)
                    .setEffects(videoEffects)
                    .build(),
            )
        }

        if (editedItems.isEmpty()) {
            return result.success("error")
        }

        val context = activity.applicationContext
        val bitrate = if (targetShortSide >= 1080) 8_500_000 else 4_500_000
        val encoderSettings = VideoEncoderSettings.Builder()
            .setBitrate(bitrate)
            .build()
        val encoderFactory = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(encoderSettings)
            .setEnableFallback(true)
            .build()

        val sequence = EditedMediaItemSequence.Builder(editedItems).build()
        val composition = Composition.Builder(listOf(sequence)).build()

        val t = Transformer.Builder(context)
            .setEncoderFactory(encoderFactory)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    finish("ok")
                }

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException,
                ) {
                    Log.w(TAG, "Media3 multi-klip gagal, fallback FFmpeg", exportException)
                    finish("error")
                }
            })
            .build()

        transformer = t
        pending = result
        try {
            t.start(composition, output)
        } catch (e: Exception) {
            Log.w(TAG, "Media3 multi-klip tidak bisa mulai", e)
            finish("error")
        }
    }

    private fun progress(): Int {
        val t = transformer ?: return -1
        return if (t.getProgress(progressHolder) == Transformer.PROGRESS_STATE_AVAILABLE) {
            progressHolder.progress
        } else {
            -1
        }
    }

    private fun cancel() {
        main.post {
            val t = transformer ?: return@post
            t.cancel()
            finish("cancelled")
        }
    }

    private fun finish(status: String) {
        val result = pending
        pending = null
        transformer = null
        result?.success(status)
    }

    private companion object {
        const val TAG = "StudioExport"
    }
}
