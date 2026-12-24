package com.example.galliera

import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.ContentUris
import android.content.ContentValues
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Channel `galliera/media_folder`: menyalin dan memindahkan foto/video ke
 * folder perangkat (album asli, R1).
 *
 * - `getBucketPath` {bucketId}: mengembalikan `RELATIVE_PATH` folder yang
 *   sudah ada (mis. `DCIM/Camera/`).
 * - `copyToFolder` {items, relativePath}: menyalin item ke folder tujuan di
 *   MediaStore (tanpa dialog izin).
 * - `moveToFolder` {items, relativePath}: di Android 10+, memperbarui
 *   `RELATIVE_PATH` langsung pada entri MediaStore sehingga ID tetap sama
 *   (Favorit, Tag, Album virtual tidak hilang). Bila item milik aplikasi lain,
 *   meminta satu dialog `MediaStore.createWriteRequest` (API 30+).
 */
class MediaFolderHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val cr get() = activity.contentResolver

    private var pending: (() -> Unit)? = null
    private var pendingDenied: (() -> Unit)? = null

    private data class MediaItem(val id: Long, val isVideo: Boolean) {
        val uri: Uri
            get() = ContentUris.withAppendedId(
                if (isVideo) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                else MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                id,
            )
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getBucketPath" -> {
                val bucketId = call.argument<String>("bucketId")
                if (bucketId.isNullOrEmpty()) {
                    result.success(null)
                    return
                }
                io.execute {
                    val path = runCatching { queryBucketPath(bucketId) }.getOrNull()
                    main.post { result.success(path) }
                }
            }
            "copyToFolder" -> {
                val items = parseItems(call)
                val target = normalizePath(call.argument<String>("relativePath"))
                if (target == null) {
                    result.error("bad_args", "relativePath kosong", null)
                    return
                }
                io.execute {
                    val res = copyAll(items, target)
                    main.post { result.success(res) }
                }
            }
            "moveToFolder" -> {
                val items = parseItems(call)
                val target = normalizePath(call.argument<String>("relativePath"))
                if (target == null) {
                    result.error("bad_args", "relativePath kosong", null)
                    return
                }
                io.execute {
                    moveAll(items, target, result)
                }
            }
            "saveAudio" -> {
                val filePath = call.argument<String>("filePath")
                val displayName = call.argument<String>("displayName")
                if (filePath.isNullOrEmpty() || displayName.isNullOrEmpty()) {
                    result.error("bad_args", "filePath/displayName kosong", null)
                    return
                }
                io.execute {
                    val outcome = runCatching { saveAudioToMusic(File(filePath), displayName) }
                    main.post {
                        outcome.onSuccess { result.success(it) }
                            .onFailure {
                                Log.e(TAG, "saveAudio gagal", it)
                                result.error("save_failed", it.message, null)
                            }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    /** Dipanggil dari [MainActivity.onActivityResult]. true = ditangani. */
    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != REQUEST_FOLDER_WRITE) return false
        val retry = pending
        val denied = pendingDenied
        pending = null
        pendingDenied = null
        if (resultCode == Activity.RESULT_OK) retry?.invoke() else denied?.invoke()
        return true
    }

    private fun parseItems(call: MethodCall): List<MediaItem> {
        val raw = call.argument<List<Map<String, Any?>>>("items") ?: return emptyList()
        return raw.mapNotNull { m ->
            val id = (m["id"] as? String)?.toLongOrNull() ?: return@mapNotNull null
            val video = m["video"] as? Boolean ?: false
            MediaItem(id, video)
        }
    }

    private fun normalizePath(raw: String?): String? {
        val trimmed = raw?.trim()?.trimStart('/') ?: return null
        if (trimmed.isEmpty()) return null
        return if (trimmed.endsWith('/')) trimmed else "$trimmed/"
    }

    private fun isAllowedTarget(target: String, isVideo: Boolean): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return true
        val lower = target.lowercase()
        return if (isVideo) {
            lower.startsWith("dcim/") || lower.startsWith("movies/")
        } else {
            lower.startsWith("dcim/") || lower.startsWith("pictures/")
        }
    }

    // -------------------------------------------------------------- bucket path

    private fun queryBucketPath(bucketId: String): String? {
        val collections = listOf(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
        )
        val col = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.MediaColumns.RELATIVE_PATH
        } else {
            MediaStore.MediaColumns.DATA
        }
        for (collection in collections) {
            cr.query(
                collection,
                arrayOf(col),
                "${MediaStore.MediaColumns.BUCKET_ID} = ?",
                arrayOf(bucketId),
                null,
            )?.use { c ->
                if (c.moveToFirst()) {
                    val value = c.getString(0) ?: return@use
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        if (value.isNotBlank()) return normalizePath(value)
                    } else {
                        val rel = relativeFromData(value)
                        if (rel != null) return normalizePath(rel)
                    }
                }
            }
        }
        return null
    }

    private fun relativeFromData(path: String?): String? {
        if (path.isNullOrEmpty()) return null
        val parent = File(path).parent ?: return null
        val root = Environment.getExternalStorageDirectory().absolutePath.trimEnd('/')
        return if (parent.startsWith("$root/")) {
            parent.removePrefix("$root/")
        } else {
            null
        }
    }

    // --------------------------------------------------------------------- copy

    private fun copyAll(items: List<MediaItem>, target: String): Map<String, Any> {
        var succeeded = 0
        var failed = 0
        var unsupported = 0
        for (item in items) {
            if (!isAllowedTarget(target, item.isVideo)) {
                unsupported++
                continue
            }
            val ok = runCatching { copyOne(item, target) }
                .onFailure { Log.w(TAG, "salin gagal: ${item.id}", it) }
                .getOrDefault(false)
            if (ok) succeeded++ else failed++
        }
        return resultMap(succeeded, failed, unsupported, denied = false)
    }

    private fun copyOne(item: MediaItem, target: String): Boolean {
        val meta = queryMeta(item.uri) ?: return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val collection = if (item.isVideo) {
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            } else {
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, meta.name)
                if (meta.mime != null) put(MediaStore.MediaColumns.MIME_TYPE, meta.mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, target)
                if (meta.dateTaken > 0L) put(MediaStore.MediaColumns.DATE_TAKEN, meta.dateTaken)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val destUri = cr.insert(collection, values) ?: return false
            val copied = try {
                cr.openInputStream(item.uri)?.use { input ->
                    cr.openOutputStream(destUri)?.use { output ->
                        input.copyTo(output)
                        true
                    }
                } ?: false
            } catch (e: Exception) {
                Log.w(TAG, "salin stream gagal: ${item.id}", e)
                false
            }
            if (!copied) {
                runCatching { cr.delete(destUri, null, null) }
                return false
            }
            val publish = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            cr.update(destUri, publish, null, null)
            return true
        } else {
            val srcPath = meta.data ?: return false
            val srcFile = File(srcPath)
            if (!srcFile.exists()) return false
            val dir = File(Environment.getExternalStorageDirectory(), target)
            if (!dir.exists() && !dir.mkdirs()) return false
            val dstFile = uniqueFile(dir, meta.name)
            srcFile.inputStream().use { input ->
                dstFile.outputStream().use { output -> input.copyTo(output) }
            }
            scanAndWait(dstFile.absolutePath, meta.mime)
            return true
        }
    }

    // --------------------------------------------------------------------- move

    private fun moveAll(
        items: List<MediaItem>,
        target: String,
        result: MethodChannel.Result,
    ) {
        var succeeded = 0
        var failed = 0
        var unsupported = 0
        val needPermission = mutableListOf<MediaItem>()
        var firstRecoverable: RecoverableSecurityException? = null

        for (item in items) {
            if (!isAllowedTarget(target, item.isVideo)) {
                unsupported++
                continue
            }
            try {
                if (moveOne(item, target)) succeeded++ else failed++
            } catch (e: SecurityException) {
                needPermission.add(item)
                if (firstRecoverable == null && e is RecoverableSecurityException) {
                    firstRecoverable = e
                }
            } catch (e: Exception) {
                Log.w(TAG, "pindah gagal: ${item.id}", e)
                failed++
            }
        }

        if (needPermission.isEmpty()) {
            main.post { result.success(resultMap(succeeded, failed, unsupported, denied = false)) }
            return
        }

        main.post {
            requestMovePermission(
                needPermission,
                firstRecoverable,
                onGranted = {
                    io.execute {
                        var s = succeeded
                        var f = failed
                        for (item in needPermission) {
                            val ok = runCatching { moveOne(item, target) }
                                .onFailure { Log.w(TAG, "pindah ulang gagal: ${item.id}", it) }
                                .getOrDefault(false)
                            if (ok) s++ else f++
                        }
                        main.post {
                            result.success(resultMap(s, f, unsupported, denied = false))
                        }
                    }
                },
                onDenied = {
                    result.success(resultMap(succeeded, failed, unsupported, denied = true))
                },
            )
        }
    }

    private fun moveOne(item: MediaItem, target: String): Boolean {
        val meta = queryMeta(item.uri) ?: return false
        if (meta.relativePath != null &&
            normalizePath(meta.relativePath).equals(target, ignoreCase = true)
        ) {
            // Item sudah berada di folder tujuan.
            return true
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.RELATIVE_PATH, target)
            }
            val updated = cr.update(item.uri, values, null, null)
            return updated > 0
        } else {
            val srcPath = meta.data ?: return false
            val srcFile = File(srcPath)
            if (!srcFile.exists()) return false
            val dir = File(Environment.getExternalStorageDirectory(), target)
            if (!dir.exists() && !dir.mkdirs()) return false
            val dstFile = uniqueFile(dir, meta.name)
            val moved = srcFile.renameTo(dstFile) || run {
                srcFile.inputStream().use { input ->
                    dstFile.outputStream().use { output -> input.copyTo(output) }
                }
                srcFile.delete()
            }
            if (!moved) return false
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DATA, dstFile.absolutePath)
                put(MediaStore.MediaColumns.DISPLAY_NAME, dstFile.name)
            }
            cr.update(item.uri, values, null, null)
            scanAndWait(dstFile.absolutePath, meta.mime)
            return true
        }
    }

    private fun requestMovePermission(
        items: List<MediaItem>,
        recoverable: RecoverableSecurityException?,
        onGranted: () -> Unit,
        onDenied: () -> Unit,
    ) {
        val sender = try {
            when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.R ->
                    MediaStore.createWriteRequest(cr, items.map { it.uri }).intentSender
                Build.VERSION.SDK_INT == Build.VERSION_CODES.Q && recoverable != null ->
                    recoverable.userAction.actionIntent.intentSender
                else -> null
            }
        } catch (e: Exception) {
            Log.w(TAG, "write request pindah gagal dibuat", e)
            null
        }
        if (sender == null) {
            onDenied()
            return
        }
        pendingDenied?.invoke()
        pending = onGranted
        pendingDenied = onDenied
        try {
            activity.startIntentSenderForResult(sender, REQUEST_FOLDER_WRITE, null, 0, 0, 0)
        } catch (e: Exception) {
            Log.w(TAG, "dialog izin pindah gagal dibuka", e)
            pending = null
            pendingDenied = null
            onDenied()
        }
    }

    // ------------------------------------------------------------------ helpers

    private data class Meta(
        val name: String,
        val mime: String?,
        val dateTaken: Long,
        val data: String?,
        val relativePath: String?,
    )

    private fun queryMeta(uri: Uri): Meta? {
        val cols = buildList {
            add(MediaStore.MediaColumns.DISPLAY_NAME)
            add(MediaStore.MediaColumns.MIME_TYPE)
            add(MediaStore.MediaColumns.DATE_TAKEN)
            add(MediaStore.MediaColumns.DATA)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                add(MediaStore.MediaColumns.RELATIVE_PATH)
            }
        }.toTypedArray()
        cr.query(uri, cols, null, null, null)?.use { c ->
            if (!c.moveToFirst()) return null
            fun str(col: String) = c.getColumnIndex(col).let { if (it < 0) null else c.getString(it) }
            fun long(col: String) = c.getColumnIndex(col).let { if (it < 0 || c.isNull(it)) 0L else c.getLong(it) }
            val name = str(MediaStore.MediaColumns.DISPLAY_NAME) ?: "media_${System.currentTimeMillis()}"
            val rel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                str(MediaStore.MediaColumns.RELATIVE_PATH)
            } else {
                relativeFromData(str(MediaStore.MediaColumns.DATA))
            }
            return Meta(
                name = name,
                mime = str(MediaStore.MediaColumns.MIME_TYPE),
                dateTaken = long(MediaStore.MediaColumns.DATE_TAKEN),
                data = str(MediaStore.MediaColumns.DATA),
                relativePath = rel,
            )
        }
        return null
    }

    private fun uniqueFile(dir: File, fileName: String): File {
        var candidate = File(dir, fileName)
        if (!candidate.exists()) return candidate
        val dot = fileName.lastIndexOf('.')
        val base = if (dot > 0) fileName.substring(0, dot) else fileName
        val ext = if (dot > 0) fileName.substring(dot) else ""
        var i = 1
        while (candidate.exists()) {
            candidate = File(dir, "${base}_$i$ext")
            i++
        }
        return candidate
    }

    private fun scanAndWait(path: String, mime: String?) {
        val latch = CountDownLatch(1)
        MediaScannerConnection.scanFile(
            activity.applicationContext,
            arrayOf(path),
            mime?.let { arrayOf(it) },
        ) { _, _ -> latch.countDown() }
        latch.await(10, TimeUnit.SECONDS)
    }

    private fun saveAudioToMusic(source: File, displayName: String): String {
        if (!source.exists()) throw IllegalStateException("File audio sementara tidak ditemukan")
        val relativePath = "Music/Galliera/"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
                put(MediaStore.MediaColumns.MIME_TYPE, "audio/mp4")
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = cr.insert(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore menolak insert audio")
            try {
                cr.openOutputStream(uri)?.use { out ->
                    source.inputStream().use { input -> input.copyTo(out) }
                } ?: throw IllegalStateException("Gagal membuka output stream audio")
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                cr.update(uri, values, null, null)
            } catch (t: Throwable) {
                runCatching { cr.delete(uri, null, null) }
                throw t
            }
            return "$relativePath$displayName"
        }

        @Suppress("DEPRECATION")
        val musicRoot = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MUSIC)
        val dir = File(musicRoot, "Galliera")
        if (!dir.exists()) dir.mkdirs()
        val dest = uniqueFile(dir, displayName)
        source.inputStream().use { input ->
            dest.outputStream().use { out -> input.copyTo(out) }
        }
        scanAndWait(dest.absolutePath, "audio/mp4")
        return "$relativePath${dest.name}"
    }

    private fun resultMap(
        succeeded: Int,
        failed: Int,
        unsupported: Int,
        denied: Boolean,
    ): Map<String, Any> = mapOf(
        "succeeded" to succeeded,
        "failed" to failed,
        "unsupported" to unsupported,
        "denied" to denied,
    )

    companion object {
        private const val TAG = "MediaFolder"
        const val REQUEST_FOLDER_WRITE = 0x6A13
    }
}
