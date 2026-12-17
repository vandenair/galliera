package com.example.galliera

import android.app.Activity
import android.content.ContentUris
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * Channel `galliera/clip_cutter` (Fase 5b — Potong klip).
 *
 * - `frames` {id, count, size}: [count] frame JPEG merata sepanjang video
 *   (strip trimmer), muat dalam kotak [size] px. Thread latar.
 * - `cut` {id, startMs, endMs, output}: potong presisi dengan Media3
 *   Transformer (encoder hardware; *trim optimization* = hanya GOP awal yang
 *   di-encode ulang bila memungkinkan). Selesai: ok, cancelled, error.
 *   Satu pekerjaan sekaligus.
 * - `progress`: 0–100, atau -1 bila tidak tersedia.
 * - `cancel`: hentikan pekerjaan berjalan.
 */
@OptIn(UnstableApi::class)
class ClipCutterHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    // Diakses hanya di main thread (looper Transformer).
    private var transformer: Transformer? = null
    private var pending: MethodChannel.Result? = null
    private val progressHolder = ProgressHolder()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "frames" -> {
                val id = call.argument<String>("id")?.toLongOrNull()
                val count = call.argument<Int>("count") ?: 12
                val size = call.argument<Int>("size") ?: 240
                if (id == null) return result.success(emptyList<ByteArray>())
                io.execute {
                    val frames = runCatching { frames(uriOf(id), count, size) }
                        .onFailure { Log.w(TAG, "frame strip gagal", it) }
                        .getOrDefault(emptyList())
                    main.post { result.success(frames) }
                }
            }
            "frameAt" -> {
                val id = call.argument<String>("id")?.toLongOrNull()
                val timeMs = call.argument<Number>("timeMs")?.toLong() ?: 0L
                val size = call.argument<Int>("size") ?: 200
                if (id == null) return result.success(null)
                io.execute {
                    val frame = runCatching { frameAt(uriOf(id), timeMs, size) }
                        .onFailure { Log.w(TAG, "frameAt gagal", it) }
                        .getOrNull()
                    main.post { result.success(frame) }
                }
            }
            "cut" -> cut(call, result)
            "progress" -> result.success(progress())
            "cancel" -> {
                cancel()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun uriOf(id: Long): Uri =
        ContentUris.withAppendedId(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, id)

    private fun frames(uri: Uri, count: Int, size: Int): List<ByteArray> {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(activity, uri)
            val durationMs = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: return emptyList()
            return (0 until count).mapNotNull { i ->
                val timeUs = ((i + 0.5) / count * durationMs * 1000).toLong()
                extractScaledFrame(retriever, timeUs, size)
            }
        } finally {
            retriever.release()
        }
    }

    private fun frameAt(uri: Uri, timeMs: Long, size: Int): ByteArray? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(activity, uri)
            extractScaledFrame(retriever, timeMs.coerceAtLeast(0L) * 1000L, size)
        } finally {
            retriever.release()
        }
    }

    private fun extractScaledFrame(
        retriever: MediaMetadataRetriever,
        timeUs: Long,
        size: Int,
    ): ByteArray? {
        val frame = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            retriever.getScaledFrameAtTime(
                timeUs,
                MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                size,
                size,
            )
        } else {
            retriever.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                ?.let { full ->
                    val scale = size.toFloat() / maxOf(full.width, full.height)
                    Bitmap.createScaledBitmap(
                        full,
                        maxOf(1, (full.width * scale).toInt()),
                        maxOf(1, (full.height * scale).toInt()),
                        true,
                    ).also { if (it !== full) full.recycle() }
                }
        } ?: return null
        return ByteArrayOutputStream().use { out ->
            frame.compress(Bitmap.CompressFormat.JPEG, 80, out)
            frame.recycle()
            out.toByteArray()
        }
    }

    /** Bitrate video sumber (bps) dari metadata; null bila tidak terbaca. */
    private fun sourceVideoBitrate(uri: Uri): Int? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(activity, uri)
            val total = retriever
                .extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE)
                ?.toLongOrNull() ?: return null
            // Bitrate total dikurangi perkiraan audio.
            (total - 192_000L).takeIf { it > 0 }?.toInt()
        } catch (e: Exception) {
            null
        } finally {
            retriever.release()
        }
    }

    private fun cut(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")?.toLongOrNull()
        val startMs = call.argument<Number>("startMs")?.toLong()
        val endMs = call.argument<Number>("endMs")?.toLong()
        val output = call.argument<String>("output")
        if (id == null || startMs == null || endMs == null || output == null) {
            return result.error("args", "argumen tidak lengkap", null)
        }
        if (transformer != null) return result.error("busy", "pekerjaan lain berjalan", null)

        val uri = uriOf(id)
        // Baca metadata di thread latar; Transformer dibuat & dijalankan di
        // main (looper-nya).
        io.execute {
            val bitrate = sourceVideoBitrate(uri)
            main.post { start(uri, startMs, endMs, output, bitrate, result) }
        }
    }

    private fun start(
        uri: Uri,
        startMs: Long,
        endMs: Long,
        output: String,
        sourceBitrate: Int?,
        result: MethodChannel.Result,
    ) {
        val context = activity.applicationContext
        // Bitrate sedikit di atas sumber agar bagian yang di-encode ulang
        // tidak terlihat turun kualitasnya.
        val encoderSettings = VideoEncoderSettings.Builder().apply {
            if (sourceBitrate != null) {
                setBitrate((sourceBitrate * 1.2).toInt().coerceIn(2_000_000, 120_000_000))
            }
        }.build()
        val encoderFactory = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(encoderSettings)
            .setEnableFallback(true)
            .build()

        val item = MediaItem.Builder()
            .setUri(uri)
            .setClippingConfiguration(
                MediaItem.ClippingConfiguration.Builder()
                    .setStartPositionMs(startMs)
                    .setEndPositionMs(endMs)
                    .build(),
            )
            .build()

        val t = Transformer.Builder(context)
            .setEncoderFactory(encoderFactory)
            .experimentalSetTrimOptimizationEnabled(true)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    finish("ok")
                }

                override fun onError(
                    composition: Composition,
                    exportResult: ExportResult,
                    exportException: ExportException,
                ) {
                    Log.w(TAG, "Transformer gagal", exportException)
                    finish("error")
                }
            })
            .build()
        transformer = t
        pending = result
        try {
            t.start(item, output)
        } catch (e: Exception) {
            Log.w(TAG, "Transformer tidak bisa mulai", e)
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
        val t = transformer ?: return
        t.cancel() // listener tidak dipanggil setelah cancel
        finish("cancelled")
    }

    private fun finish(status: String) {
        transformer = null
        val result = pending ?: return
        pending = null
        result.success(status)
    }

    private companion object {
        const val TAG = "ClipCutter"
    }
}
