package com.example.galliera

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Channel `galliera/subtitle_picker`: memilih file subtitle eksternal
 * (`.srt`, `.ass`, `.ssa`, `.vtt`) lewat Storage Access Framework (SAF) dan
 * menyalinnya ke `<cacheDir>/subtitles/` agar dapat dimuat langsung oleh
 * `mpv` (`sub-add`) tanpa izin penyimpanan tambahan.
 */
class SubtitlePickerHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val cr get() = activity.contentResolver

    private var pendingPick: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickSubtitle" -> pickSubtitle(result)
            "findSidecarSubtitles" -> {
                val videoPath = call.argument<String>("videoPath") ?: ""
                val relativePath = call.argument<String>("relativePath") ?: ""
                val title = call.argument<String>("title") ?: ""
                io.execute {
                    val found = runCatching {
                        findSidecarSubtitles(videoPath, relativePath, title)
                    }.onFailure { Log.w(TAG, "Cari sidecar subtitle gagal", it) }
                        .getOrDefault(emptyList())
                    main.post { result.success(found) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun pickSubtitle(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("busy", "Pemilih subtitle sedang terbuka", null)
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            // Banyak pengelola file Android tidak memetakan MIME khusus .srt/.ass,
            // jadi gunakan */* lalu validasi ekstensi setelah dipilih.
            type = "*/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        pendingPick = result
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST_PICK_SUBTITLE)
        } catch (e: Exception) {
            pendingPick = null
            result.error("launch_failed", e.message, null)
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_PICK_SUBTITLE) return false
        val result = pendingPick ?: return true
        pendingPick = null

        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return true
        }

        io.execute {
            val payload = runCatching { copySubtitleToCache(uri) }
                .onFailure { Log.w(TAG, "Salin subtitle eksternal gagal", it) }
                .getOrNull()
            main.post {
                if (payload == null) {
                    result.error("copy_failed", "Gagal membaca file subtitle", null)
                } else {
                    result.success(payload)
                }
            }
        }
        return true
    }

    private fun copySubtitleToCache(uri: Uri): Map<String, Any?> {
        val displayName = queryDisplayName(uri) ?: "subtitle.srt"
        val ext = displayName.substringAfterLast('.', "").lowercase()
        if (ext !in SUPPORTED_EXTENSIONS) {
            return mapOf(
                "error" to "unsupported_format",
                "name" to displayName,
            )
        }

        val dir = File(activity.cacheDir, CACHE_FOLDER)
        if (!dir.exists()) dir.mkdirs()

        val safeName = sanitizeFileName(displayName)
        val target = File(dir, "${System.currentTimeMillis()}_$safeName")

        var totalBytes = 0L
        val buffer = ByteArray(16 * 1024)
        cr.openInputStream(uri)?.use { input ->
            FileOutputStream(target).use { output ->
                while (true) {
                    val read = input.read(buffer)
                    if (read <= 0) break
                    totalBytes += read
                    if (totalBytes > MAX_SUBTITLE_BYTES) {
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

        return mapOf(
            "path" to target.absolutePath,
            "name" to displayName,
            "size" to totalBytes,
        )
    }

    private fun findSidecarSubtitles(
        videoPath: String,
        relativePath: String,
        title: String,
    ): List<Map<String, Any?>> {
        val baseNames = linkedSetOf<String>()
        if (videoPath.isNotBlank()) {
            baseNameOf(videoPath).takeIf { it.isNotEmpty() }?.let { baseNames.add(it) }
        }
        if (title.isNotBlank()) {
            baseNameOf(title).takeIf { it.isNotEmpty() }?.let { baseNames.add(it) }
        }
        if (baseNames.isEmpty()) return emptyList()

        val found = mutableListOf<Map<String, Any?>>()
        val seenNames = mutableSetOf<String>()

        // 1. Cek path File langsung (folder dari videoPath & fallback relativePath).
        val dirs = linkedSetOf<File>()
        if (videoPath.isNotBlank()) {
            File(videoPath).parentFile?.let { dirs.add(it) }
        }
        if (relativePath.isNotBlank()) {
            val cleanRel = relativePath.replace('\\', '/').trim('/')
            if (cleanRel.isNotEmpty()) {
                @Suppress("DEPRECATION")
                dirs.add(File(Environment.getExternalStorageDirectory(), cleanRel))
            }
        }

        for (dir in dirs) {
            if (!dir.exists()) continue
            // 1a. Cek kandidat langsung (kadang dibolehkan meski listFiles kosong).
            for (base in baseNames) {
                for (ext in SUPPORTED_EXTENSIONS) {
                    val candidates = listOf("$base.$ext", "$base.${ext.uppercase()}")
                    for (candName in candidates) {
                        val lower = candName.lowercase()
                        if (lower in seenNames) continue
                        val f = File(dir, candName)
                        if (runCatching { f.exists() && f.isFile && f.canRead() && f.length() > 0L }
                                .getOrDefault(false)
                        ) {
                            seenNames.add(lower)
                            found.add(
                                mapOf(
                                    "path" to f.absolutePath,
                                    "name" to f.name,
                                    "isTemp" to false,
                                ),
                            )
                        }
                    }
                }
            }
            // 1b. Cek via listFiles (menangani perbedaan huruf besar/kecil nama dasar).
            val entries = runCatching { dir.listFiles() }.getOrNull() ?: continue
            val lowerBases = baseNames.map { it.lowercase() }.toSet()
            for (f in entries) {
                if (!f.isFile) continue
                val ext = f.extension.lowercase()
                if (ext !in SUPPORTED_EXTENSIONS) continue
                if (f.nameWithoutExtension.lowercase() !in lowerBases) continue
                val lower = f.name.lowercase()
                if (lower in seenNames) continue
                if (runCatching { f.canRead() && f.length() > 0L }.getOrDefault(false)) {
                    seenNames.add(lower)
                    found.add(
                        mapOf(
                            "path" to f.absolutePath,
                            "name" to f.name,
                            "isTemp" to false,
                        ),
                    )
                }
            }
        }

        // 2. Query MediaStore.Files sebagai fallback resmi Android 10+.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && relativePath.isNotBlank()) {
            val normRel = normalizeRelPath(relativePath)
            val lowerBases = baseNames.map { it.lowercase() }.toSet()
            val collection = MediaStore.Files.getContentUri("external")
            val projection = arrayOf(
                MediaStore.Files.FileColumns._ID,
                MediaStore.Files.FileColumns.DISPLAY_NAME,
                MediaStore.Files.FileColumns.SIZE,
                MediaStore.Files.FileColumns.RELATIVE_PATH,
            )
            val selection = "${MediaStore.Files.FileColumns.RELATIVE_PATH} = ?"
            val args = arrayOf(normRel)
            runCatching {
                cr.query(collection, projection, selection, args, null)?.use { cursor ->
                    val idIdx = cursor.getColumnIndex(MediaStore.Files.FileColumns._ID)
                    val nameIdx = cursor.getColumnIndex(MediaStore.Files.FileColumns.DISPLAY_NAME)
                    val sizeIdx = cursor.getColumnIndex(MediaStore.Files.FileColumns.SIZE)
                    while (cursor.moveToNext()) {
                        val name = if (nameIdx >= 0) cursor.getString(nameIdx) else null
                        if (name.isNullOrBlank()) continue
                        val ext = name.substringAfterLast('.', "").lowercase()
                        if (ext !in SUPPORTED_EXTENSIONS) continue
                        if (baseNameOf(name).lowercase() !in lowerBases) continue
                        val lower = name.lowercase()
                        if (lower in seenNames) continue
                        val size = if (sizeIdx >= 0) cursor.getLong(sizeIdx) else 0L
                        if (size <= 0L) continue
                        val id = if (idIdx >= 0) cursor.getLong(idIdx) else continue
                        val contentUri = Uri.withAppendedPath(collection, id.toString())
                        val copied = copyUriToTemp(contentUri, "sidecar_${id}_$name", name)
                        if (copied != null) {
                            seenNames.add(lower)
                            found.add(
                                mapOf(
                                    "path" to copied.absolutePath,
                                    "name" to name,
                                    "isTemp" to true,
                                ),
                            )
                        }
                    }
                }
            }.onFailure { Log.d(TAG, "Query MediaStore sidecar dilewati", it) }
        }

        Log.d(TAG, "findSidecarSubtitles($baseNames, rel=$relativePath) -> ${found.size} file")
        return found
    }

    private fun copyUriToTemp(uri: Uri, targetName: String, displayName: String): File? {
        return runCatching {
            val dir = File(activity.cacheDir, CACHE_FOLDER)
            if (!dir.exists()) dir.mkdirs()
            val target = File(dir, sanitizeFileName(targetName))
            if (target.exists() && target.length() > 0L) return target
            var totalBytes = 0L
            val buffer = ByteArray(16 * 1024)
            cr.openInputStream(uri)?.use { input ->
                FileOutputStream(target).use { output ->
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        totalBytes += read
                        if (totalBytes > MAX_SUBTITLE_BYTES) {
                            output.close()
                            target.delete()
                            Log.d(TAG, "Sidecar terlalu besar: $displayName")
                            return null
                        }
                        output.write(buffer, 0, read)
                    }
                }
            } ?: return null
            if (totalBytes > 0L) target else {
                target.delete()
                null
            }
        }.onFailure {
            Log.d(TAG, "Salin sidecar MediaStore gagal: $displayName", it)
        }.getOrNull()
    }

    private fun baseNameOf(pathOrName: String): String {
        val fileName = pathOrName.replace('\\', '/').substringAfterLast('/')
        val dot = fileName.lastIndexOf('.')
        return if (dot <= 0) fileName else fileName.substring(0, dot)
    }

    private fun normalizeRelPath(raw: String): String {
        val clean = raw.replace('\\', '/').trim().trimStart('/')
        if (clean.isEmpty()) return ""
        return if (clean.endsWith('/')) clean else "$clean/"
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
        return if (cleaned.isEmpty()) "subtitle.srt" else cleaned.take(120)
    }

    companion object {
        private const val TAG = "SubtitlePickerHandler"
        private const val CACHE_FOLDER = "subtitles"
        private const val MAX_SUBTITLE_BYTES = 25L * 1024L * 1024L // 25 MB
        const val REQUEST_PICK_SUBTITLE = 0x6A16
        private val SUPPORTED_EXTENSIONS = setOf("srt", "ass", "ssa", "vtt")
    }
}
