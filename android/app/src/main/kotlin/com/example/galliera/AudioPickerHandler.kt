package com.example.galliera

import android.app.Activity
import android.content.Intent
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Channel `galliera/audio_picker` (`F13e-3-tsf`): memilih file audio lokal
 * lewat Storage Access Framework (SAF), menyalinnya ke
 * `<filesDir>/studio_audio/` agar draf proyek tidak kehilangan audio saat
 * sistem membersihkan cache, lalu membaca durasinya via
 * `MediaMetadataRetriever`.
 */
class AudioPickerHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val cr get() = activity.contentResolver

    private var pendingPick: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickAudio" -> pickAudio(result)
            else -> result.notImplemented()
        }
    }

    private fun pickAudio(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("busy", "Pemilih audio sedang terbuka", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "audio/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf(
                    "audio/*",
                    "audio/mp4",
                    "audio/x-m4a",
                    "audio/mpeg",
                    "audio/aac",
                    "audio/wav",
                    "audio/ogg",
                    "audio/flac",
                ),
            )
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        pendingPick = result
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_PICK_AUDIO)
        } catch (e: Exception) {
            pendingPick = null
            result.error("launch_failed", e.message, null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_PICK_AUDIO) return false
        val result = pendingPick ?: return true
        pendingPick = null

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }

        io.execute {
            val payload = runCatching { copyAudioToStorage(uri) }
                .onFailure { Log.w(TAG, "Salin audio eksternal gagal", it) }
                .getOrNull()
            main.post {
                if (payload == null) {
                    result.error("copy_failed", "Gagal membaca file audio", null)
                } else {
                    result.success(payload)
                }
            }
        }
        return true
    }

    private fun copyAudioToStorage(uri: Uri): Map<String, Any?> {
        val displayName = queryDisplayName(uri) ?: "audio.m4a"
        val ext = displayName.substringAfterLast('.', "").lowercase()
        if (ext !in SUPPORTED_EXTENSIONS) {
            return mapOf(
                "error" to "unsupported_format",
                "name" to displayName,
            )
        }

        val dir = File(activity.filesDir, AUDIO_FOLDER)
        if (!dir.exists()) dir.mkdirs()

        val safeName = sanitizeFileName(displayName)
        val target = File(dir, "${System.currentTimeMillis()}_$safeName")

        var totalBytes = 0L
        val buffer = ByteArray(32 * 1024)
        cr.openInputStream(uri)?.use { input ->
            FileOutputStream(target).use { output ->
                while (true) {
                    val read = input.read(buffer)
                    if (read <= 0) break
                    totalBytes += read
                    if (totalBytes > MAX_AUDIO_BYTES) {
                        output.close()
                        target.delete()
                        return mapOf(
                            "error" to "file_too_large",
                            "name" to displayName,
                        )
                    }
                    output.write(buffer, 0, read)
                }
            }
        } ?: error("InputStream null untuk URI $uri")

        if (totalBytes <= 0L) {
            target.delete()
            return mapOf(
                "error" to "empty_file",
                "name" to displayName,
            )
        }

        val durationMs = probeDurationMs(target.absolutePath)
        if (durationMs <= 0L) {
            target.delete()
            return mapOf(
                "error" to "invalid_audio",
                "name" to displayName,
            )
        }

        return mapOf(
            "path" to target.absolutePath,
            "name" to displayName,
            "durationMs" to durationMs,
            "size" to totalBytes,
        )
    }

    private fun probeDurationMs(path: String): Long {
        val retriever = MediaMetadataRetriever()
        return try {
            runCatching {
                retriever.setDataSource(path)
                retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                    ?.toLongOrNull() ?: 0L
            }.getOrDefault(0L)
        } finally {
            runCatching { retriever.release() }
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        cr.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) {
                    val name = cursor.getString(idx)
                    if (!name.isNullOrBlank()) return name
                }
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }

    private fun sanitizeFileName(raw: String): String {
        val cleaned = raw.replace(Regex("[^A-Za-z0-9._-]"), "_").trim('_')
        return if (cleaned.isEmpty()) "audio.m4a" else cleaned.take(120)
    }

    companion object {
        private const val TAG = "AudioPickerHandler"
        private const val AUDIO_FOLDER = "studio_audio"
        private const val MAX_AUDIO_BYTES = 100L * 1024L * 1024L // 100 MB
        const val REQUEST_PICK_AUDIO = 0x6A17
        private val SUPPORTED_EXTENSIONS = setOf("mp3", "m4a", "aac", "wav", "ogg", "opus", "flac")
    }
}
