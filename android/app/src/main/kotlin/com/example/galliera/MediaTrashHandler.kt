package com.example.galliera

import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.ActivityNotFoundException
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Intent
import android.content.IntentSender
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.Settings
import android.util.Log
import android.util.Size
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * Channel `galliera/media_trash`: Sampah sistem (Android 11+) dan hapus
 * permanen.
 *
 * - API 30+: `MediaStore.createTrashRequest` / `createDeleteRequest`. Sistem
 *   mengisi `DATE_EXPIRES` = +30 hari saat item dibuang lalu menghapusnya
 *   permanen saat perawatan rutin. ID MediaStore tetap saat dipulihkan.
 *   Bila aplikasi punya izin "Pengelola media" (`MANAGE_MEDIA`, API 31+),
 *   sistem menyetujui permintaan tanpa dialog.
 * - API 29: hapus permanen; file milik aplikasi lain lewat
 *   `RecoverableSecurityException` (satu dialog per file).
 * - API 24–28: hapus permanen dengan izin WRITE_EXTERNAL_STORAGE.
 *
 * Hasil aksi berupa string: ok, partial, denied, notFound, failed.
 */
class MediaTrashHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val io = Executors.newSingleThreadExecutor()
    private val thumbs = Executors.newFixedThreadPool(2)
    private val main = Handler(Looper.getMainLooper())
    private val cr get() = activity.contentResolver

    /** Aksi yang menunggu jawaban dialog sistem. */
    private var pending: (() -> Unit)? = null
    private var pendingDenied: (() -> Unit)? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "info" -> result.success(info())
            "openManageMedia" -> result.success(openManageMedia())
            "list" -> io.execute {
                val items = runCatching { listTrash() }
                    .onFailure { Log.w(TAG, "daftar Sampah gagal", it) }
                    .getOrNull()
                main.post { result.success(items) }
            }
            "trashedAmong" -> {
                val ids = ids(call)
                io.execute {
                    val trashed = runCatching { trashedAmong(ids) }
                        .onFailure { Log.w(TAG, "cek Sampah gagal", it) }
                        .getOrNull()
                    main.post { result.success(trashed) }
                }
            }
            "thumbnail" -> {
                val id = call.argument<String>("id")?.toLongOrNull()
                val video = call.argument<Boolean>("video") ?: false
                val size = call.argument<Int>("size") ?: 256
                if (id == null) {
                    result.success(null)
                    return
                }
                thumbs.execute {
                    val bytes = runCatching { thumbnail(id, video, size) }.getOrNull()
                    main.post { result.success(bytes) }
                }
            }
            "trash" -> {
                val value = call.argument<Boolean>("value") ?: true
                request(ids(call), result) { uris ->
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        MediaStore.createTrashRequest(cr, uris, value).intentSender
                    } else {
                        null
                    }
                }
            }
            "delete" -> {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    request(ids(call), result) { uris ->
                        MediaStore.createDeleteRequest(cr, uris).intentSender
                    }
                } else {
                    deleteLegacy(ids(call), result)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun ids(call: MethodCall): List<Long> =
        call.argument<List<String>>("ids")?.mapNotNull { it.toLongOrNull() } ?: emptyList()

    /** Dipanggil dari [MainActivity.onActivityResult]. true = ditangani. */
    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != REQUEST_TRASH) return false
        val done = pending
        val denied = pendingDenied
        pending = null
        pendingDenied = null
        if (resultCode == Activity.RESULT_OK) done?.invoke() else denied?.invoke()
        return true
    }

    // --------------------------------------------------------------------- info

    private fun canManageMedia(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            runCatching { MediaStore.canManageMedia(activity) }.getOrDefault(false)

    private fun info(): Map<String, Any> = mapOf(
        "sdk" to Build.VERSION.SDK_INT,
        "trash" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R),
        "manageMediaSupported" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S),
        "canManageMedia" to canManageMedia(),
    )

    /**
     * Buka layar izin "Pengelola media". Sebagian ROM tidak punya layar ini
     * → buka info aplikasi. Hasil: settings, details, failed.
     */
    private fun openManageMedia(): String {
        val pkg = Uri.parse("package:${activity.packageName}")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                activity.startActivity(Intent(Settings.ACTION_REQUEST_MANAGE_MEDIA, pkg))
                return "settings"
            } catch (e: ActivityNotFoundException) {
                Log.i(TAG, "layar Pengelola media tidak ada, buka info aplikasi")
            }
        }
        return try {
            activity.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkg))
            "details"
        } catch (e: Exception) {
            Log.w(TAG, "pengaturan gagal dibuka", e)
            "failed"
        }
    }

    // ------------------------------------------------------------------- query

    private val collections
        get() = listOf(
            false to MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            true to MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
        )

    /**
     * Kueri koleksi foto & video. [trashed]: null = semua, true = hanya di
     * Sampah. Mengembalikan baris per koleksi lewat [row].
     */
    private fun query(
        projection: Array<String>,
        selection: String?,
        args: Array<String>?,
        trashed: Boolean?,
        row: (isVideo: Boolean, uri: Uri, c: android.database.Cursor) -> Unit,
    ) {
        for ((isVideo, collection) in collections) {
            val cursor = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val bundle = Bundle().apply {
                    if (selection != null) {
                        putString(ContentResolver.QUERY_ARG_SQL_SELECTION, selection)
                        putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS, args)
                    }
                    putInt(
                        MediaStore.QUERY_ARG_MATCH_TRASHED,
                        if (trashed == true) MediaStore.MATCH_ONLY else MediaStore.MATCH_INCLUDE,
                    )
                }
                cr.query(collection, projection, bundle, null)
            } else {
                cr.query(collection, projection, selection, args, null)
            }
            cursor?.use { c -> while (c.moveToNext()) row(isVideo, collection, c) }
        }
    }

    /** `_id IN (?, ?, …)` per potongan (batas variabel SQLite 999). */
    private fun chunked(ids: List<Long>, each: (selection: String, args: Array<String>) -> Unit) {
        for (part in ids.distinct().chunked(500)) {
            val marks = part.joinToString(",") { "?" }
            each("${MediaStore.MediaColumns._ID} IN ($marks)", part.map { it.toString() }.toTypedArray())
        }
    }

    /** URI item ([ids]) di koleksi foto/video, termasuk yang di Sampah. */
    private fun resolveUris(ids: List<Long>): List<Uri> {
        val uris = mutableListOf<Uri>()
        chunked(ids) { selection, args ->
            query(arrayOf(MediaStore.MediaColumns._ID), selection, args, null) { _, collection, c ->
                uris.add(ContentUris.withAppendedId(collection, c.getLong(0)))
            }
        }
        return uris
    }

    private fun trashedAmong(ids: List<Long>): List<String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || ids.isEmpty()) return emptyList()
        val found = mutableListOf<String>()
        chunked(ids) { selection, args ->
            query(arrayOf(MediaStore.MediaColumns._ID), selection, args, true) { _, _, c ->
                found.add(c.getLong(0).toString())
            }
        }
        return found
    }

    private fun listTrash(): List<Map<String, Any?>> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return emptyList()
        val projection = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.MIME_TYPE,
            MediaStore.MediaColumns.DATE_EXPIRES,
            MediaStore.MediaColumns.WIDTH,
            MediaStore.MediaColumns.HEIGHT,
            MediaStore.MediaColumns.DURATION,
            MediaStore.MediaColumns.SIZE,
        )
        val items = mutableListOf<Map<String, Any?>>()
        query(projection, null, null, true) { isVideo, _, c ->
            items.add(
                mapOf(
                    "id" to c.getLong(0).toString(),
                    "video" to isVideo,
                    "name" to c.getString(1),
                    "mime" to c.getString(2),
                    "expires" to c.getLong(3), // detik
                    "width" to c.getInt(4),
                    "height" to c.getInt(5),
                    "duration" to c.getLong(6), // ms
                    "size" to c.getLong(7),
                ),
            )
        }
        // Yang paling baru dibuang (kedaluwarsa paling lama) di depan.
        items.sortByDescending { it["expires"] as Long }
        return items
    }

    private fun thumbnail(id: Long, video: Boolean, size: Int): ByteArray? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val collection = if (video) {
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        } else {
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        }
        val bitmap = cr.loadThumbnail(ContentUris.withAppendedId(collection, id), Size(size, size), null)
        return ByteArrayOutputStream().use { out ->
            bitmap.compress(Bitmap.CompressFormat.JPEG, 85, out)
            bitmap.recycle()
            out.toByteArray()
        }
    }

    // -------------------------------------------------------------- aksi (11+)

    /** Buat permintaan sistem untuk [ids] lalu tunggu jawaban pengguna. */
    private fun request(
        ids: List<Long>,
        result: MethodChannel.Result,
        make: (List<Uri>) -> IntentSender?,
    ) {
        io.execute {
            val uris = runCatching { resolveUris(ids) }
                .onFailure { Log.w(TAG, "URI gagal dicari", it) }
                .getOrDefault(emptyList())
            main.post {
                if (uris.isEmpty()) {
                    result.success("notFound")
                    return@post
                }
                val sender = try {
                    make(uris)
                } catch (e: Exception) {
                    Log.w(TAG, "permintaan gagal dibuat", e)
                    null
                }
                if (sender == null) {
                    result.success("failed")
                    return@post
                }
                val code = if (uris.size < ids.distinct().size) "partial" else "ok"
                launch(sender, onOk = { result.success(code) }, onDenied = { result.success("denied") }) {
                    result.success("failed")
                }
            }
        }
    }

    private fun launch(
        sender: IntentSender,
        onOk: () -> Unit,
        onDenied: () -> Unit,
        onFailed: () -> Unit,
    ) {
        // Permintaan sebelumnya yang belum dijawab dianggap ditolak.
        pendingDenied?.invoke()
        pending = onOk
        pendingDenied = onDenied
        try {
            activity.startIntentSenderForResult(sender, REQUEST_TRASH, null, 0, 0, 0)
        } catch (e: Exception) {
            Log.w(TAG, "dialog sistem gagal dibuka", e)
            pending = null
            pendingDenied = null
            onFailed()
        }
    }

    // ------------------------------------------------- hapus permanen (≤ 10)

    private fun deleteLegacy(ids: List<Long>, result: MethodChannel.Result) {
        io.execute {
            val uris = runCatching { resolveUris(ids) }.getOrDefault(emptyList())
            if (uris.isEmpty()) {
                main.post { result.success("notFound") }
                return@execute
            }
            deleteFrom(uris, 0, 0, uris.size < ids.distinct().size, result)
        }
    }

    /** Hapus [uris] mulai [start]; dipanggil ulang setelah dialog izin. */
    private fun deleteFrom(
        uris: List<Uri>,
        start: Int,
        deletedSoFar: Int,
        someMissing: Boolean,
        result: MethodChannel.Result,
    ) {
        io.execute {
            var deleted = deletedSoFar
            var i = start
            while (i < uris.size) {
                try {
                    if (cr.delete(uris[i], null, null) > 0) deleted++
                    i++
                } catch (e: SecurityException) {
                    val sender = if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q &&
                        e is RecoverableSecurityException
                    ) {
                        e.userAction.actionIntent.intentSender
                    } else {
                        null
                    }
                    if (sender == null) {
                        Log.w(TAG, "tanpa izin hapus", e)
                        i++
                        continue
                    }
                    val index = i
                    val count = deleted
                    main.post {
                        launch(
                            sender,
                            onOk = { deleteFrom(uris, index, count, someMissing, result) },
                            onDenied = { result.success(if (count > 0) "partial" else "denied") },
                        ) { result.success(if (count > 0) "partial" else "failed") }
                    }
                    return@execute
                } catch (e: Exception) {
                    Log.w(TAG, "hapus gagal", e)
                    i++
                }
            }
            val code = when {
                deleted == 0 -> "failed"
                deleted < uris.size || someMissing -> "partial"
                else -> "ok"
            }
            main.post { result.success(code) }
        }
    }

    companion object {
        private const val TAG = "MediaTrash"
        const val REQUEST_TRASH = 0x6A12
    }
}
