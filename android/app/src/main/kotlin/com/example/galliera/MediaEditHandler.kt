package com.example.galliera

import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.ContentUris
import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import androidx.exifinterface.media.ExifInterface
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors

/**
 * Channel `galliera/media_edit`: info file, ganti nama, dan ganti tanggal
 * item MediaStore.
 *
 * Alur izin: operasi dicoba langsung. Bila ditolak karena file milik
 * aplikasi lain, minta izin ke pengguna lalu coba sekali lagi:
 * - API 30+: `MediaStore.createWriteRequest` (dialog sistem).
 * - API 29: `RecoverableSecurityException.userAction`.
 * - API 24–28: izin WRITE_EXTERNAL_STORAGE (sudah diminta saat izin galeri).
 *
 * Hasil `rename`/`setDate` berupa string: ok, denied, conflict, invalid,
 * notFound, unsupported, failed.
 *
 * Timpa asli (5a bagian 3):
 * - `backup` {id, dest}: salin isi file asli ke [dest] (penyimpanan internal
 *   aplikasi). Hanya baca, tanpa dialog izin.
 * - `writeFrom` {id, source}: tulis ulang isi file asli dari [source]
 *   (id tetap sama), lalu pindai ulang. Memakai alur izin di atas.
 */
class MediaEditHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val cr get() = activity.contentResolver

    /** Operasi yang menunggu jawaban dialog izin sistem. */
    private var pending: (() -> Unit)? = null
    private var pendingDenied: (() -> Unit)? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")?.toLongOrNull()
        val isVideo = call.argument<Boolean>("video") ?: false
        if (id == null) {
            result.error("bad_args", "id kosong", null)
            return
        }
        val uri = ContentUris.withAppendedId(collection(isVideo), id)
        when (call.method) {
            "getInfo" -> io.execute {
                val info = runCatching { queryInfo(uri) }.getOrNull()
                main.post { result.success(info) }
            }
            "rename" -> {
                val name = call.argument<String>("name") ?: ""
                runEdit(uri, result) { doRename(uri, name) }
            }
            "setDate" -> {
                val millis = call.argument<Number>("millis")?.toLong()
                if (millis == null) {
                    result.error("bad_args", "millis kosong", null)
                    return
                }
                runEdit(uri, result) { doSetDate(uri, millis) }
            }
            "backup" -> {
                val dest = call.argument<String>("dest")
                if (dest == null) {
                    result.error("bad_args", "dest kosong", null)
                    return
                }
                io.execute {
                    val r = try {
                        cr.openInputStream(uri)?.use { input ->
                            File(dest).outputStream().use { input.copyTo(it) }
                            "ok"
                        } ?: "notFound"
                    } catch (e: Exception) {
                        Log.w(TAG, "cadangan gagal", e)
                        File(dest).delete()
                        "failed"
                    }
                    main.post { result.success(r) }
                }
            }
            "writeFrom" -> {
                val source = call.argument<String>("source")
                if (source == null) {
                    result.error("bad_args", "source kosong", null)
                    return
                }
                runEdit(uri, result) { doWriteFrom(uri, File(source)) }
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Tulis ulang isi [uri] dari [source] ("wt" = dipotong dulu), lalu pindai
     * ulang agar ukuran/dimensi di MediaStore ikut berubah.
     * SecurityException → dialog izin, lalu diulang.
     */
    private fun doWriteFrom(uri: Uri, source: File): String {
        if (!source.exists()) return "failed"
        val written = cr.openOutputStream(uri, "wt")?.use { out ->
            source.inputStream().use { it.copyTo(out) }
            true
        } ?: return "notFound"
        if (!written) return "failed"
        val path = dataPath(uri)
        val mime = cr.getType(uri) ?: "image/jpeg"
        if (path != null) scanAndWait(path, mime)
        Log.i(TAG, "writeFrom: ${source.length()} byte ($mime)")
        return "ok"
    }

    /** Dipanggil dari [MainActivity.onActivityResult]. true = ditangani. */
    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != REQUEST_WRITE) return false
        val retry = pending
        val denied = pendingDenied
        pending = null
        pendingDenied = null
        if (resultCode == Activity.RESULT_OK) retry?.invoke() else denied?.invoke()
        return true
    }

    private fun collection(isVideo: Boolean): Uri =
        if (isVideo) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        else MediaStore.Images.Media.EXTERNAL_CONTENT_URI

    // ---------------------------------------------------------------- alur izin

    /**
     * Jalankan [op] di thread IO. Bila gagal karena izin, minta izin lewat
     * dialog sistem lalu jalankan sekali lagi (tanpa meminta izin ulang).
     */
    private fun runEdit(uri: Uri, result: MethodChannel.Result, op: () -> String) {
        io.execute {
            val first: String? = try {
                op()
            } catch (e: SecurityException) {
                main.post { requestWrite(uri, e, result, op) }
                null
            } catch (e: Exception) {
                Log.w(TAG, "edit gagal", e)
                "failed"
            }
            if (first != null) main.post { result.success(first) }
        }
    }

    private fun requestWrite(
        uri: Uri,
        error: SecurityException,
        result: MethodChannel.Result,
        op: () -> String,
    ) {
        val sender = try {
            when {
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.R ->
                    MediaStore.createWriteRequest(cr, listOf(uri)).intentSender
                Build.VERSION.SDK_INT == Build.VERSION_CODES.Q &&
                    error is RecoverableSecurityException ->
                    error.userAction.actionIntent.intentSender
                else -> null
            }
        } catch (e: Exception) {
            Log.w(TAG, "write request gagal dibuat", e)
            null
        }
        if (sender == null) {
            Log.w(TAG, "tanpa izin tulis", error)
            result.success("failed")
            return
        }
        // Permintaan sebelumnya yang belum dijawab dianggap ditolak.
        pendingDenied?.invoke()
        pending = {
            io.execute {
                val second = try {
                    op()
                } catch (e: Exception) {
                    Log.w(TAG, "edit gagal setelah izin", e)
                    "failed"
                }
                main.post { result.success(second) }
            }
        }
        pendingDenied = { result.success("denied") }
        try {
            activity.startIntentSenderForResult(sender, REQUEST_WRITE, null, 0, 0, 0)
        } catch (e: Exception) {
            Log.w(TAG, "dialog izin gagal dibuka", e)
            pending = null
            pendingDenied = null
            result.success("failed")
        }
    }

    // --------------------------------------------------------------------- info

    private fun queryInfo(uri: Uri): Map<String, Any?>? {
        val columns = buildList {
            add(MediaStore.MediaColumns.DISPLAY_NAME)
            add(MediaStore.MediaColumns.SIZE)
            add(MediaStore.MediaColumns.DATA)
            add(MediaStore.MediaColumns.MIME_TYPE)
            add(MediaStore.MediaColumns.DATE_ADDED)
            add(MediaStore.Images.ImageColumns.DATE_TAKEN)
            add(MediaStore.Images.ImageColumns.BUCKET_DISPLAY_NAME)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                add(MediaStore.MediaColumns.RELATIVE_PATH)
            }
        }.toTypedArray()
        cr.query(uri, columns, null, null, null)?.use { c ->
            if (!c.moveToFirst()) return null
            fun str(col: String) = c.getColumnIndex(col).let { if (it < 0) null else c.getString(it) }
            fun long(col: String) = c.getColumnIndex(col).let { if (it < 0) 0L else c.getLong(it) }
            val data = str(MediaStore.MediaColumns.DATA)
            val relative = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                str(MediaStore.MediaColumns.RELATIVE_PATH)
            } else {
                relativeFromData(data)
            }
            return mapOf(
                "name" to str(MediaStore.MediaColumns.DISPLAY_NAME),
                "size" to long(MediaStore.MediaColumns.SIZE),
                "path" to data,
                "relativePath" to relative?.trimEnd('/'),
                "bucket" to str(MediaStore.Images.ImageColumns.BUCKET_DISPLAY_NAME),
                "mime" to str(MediaStore.MediaColumns.MIME_TYPE),
                "dateTaken" to long(MediaStore.Images.ImageColumns.DATE_TAKEN),
                "dateAdded" to long(MediaStore.MediaColumns.DATE_ADDED) * 1000,
                "canSetDate" to canSetDate(str(MediaStore.MediaColumns.MIME_TYPE)),
            )
        }
        return null
    }

    /** `/storage/emulated/0/DCIM/Camera/a.jpg` → `DCIM/Camera`. */
    private fun relativeFromData(data: String?): String? {
        if (data == null) return null
        val parent = File(data).parent ?: return null
        val marker = Regex("^/storage/[^/]+/(\\d+/)?").find(parent) ?: return parent
        return parent.substring(marker.range.last + 1)
    }

    private fun dataPath(uri: Uri): String? =
        cr.query(uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }

    // --------------------------------------------------------------- ganti nama

    private fun doRename(uri: Uri, newName: String): String {
        if (newName.isBlank() || newName.contains('/') || newName.startsWith(".")) {
            return "invalid"
        }
        val path = dataPath(uri) ?: return "notFound"
        val file = File(path)
        if (file.name == newName) return "ok"
        val target = File(file.parentFile, newName)
        // Beda huruf besar/kecil saja (a.jpg → A.jpg) tetap boleh.
        if (target.exists() && !target.name.equals(file.name, ignoreCase = true)) {
            return "conflict"
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Android 11+: MediaProvider ikut mengganti nama file di disk.
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, newName)
            }
            return if (cr.update(uri, values, null, null) > 0) "ok" else "failed"
        }

        // Android 7–10: ganti nama file sendiri, lalu perbarui baris MediaStore.
        // Cek izin dulu lewat update kosong agar API 29 non-legacy memicu
        // RecoverableSecurityException sebelum file disentuh.
        if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q) {
            cr.update(uri, ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
            }, null, null)
        }
        if (!file.renameTo(target)) return "failed"
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DATA, target.absolutePath)
            put(MediaStore.MediaColumns.DISPLAY_NAME, newName)
            put(MediaStore.MediaColumns.TITLE, newName.substringBeforeLast('.'))
        }
        return try {
            if (cr.update(uri, values, null, null) > 0) "ok" else {
                target.renameTo(file)
                "failed"
            }
        } catch (e: Exception) {
            target.renameTo(file)
            throw e
        }
    }

    // ------------------------------------------------------------ ganti tanggal

    private fun doSetDate(uri: Uri, millis: Long): String {
        val mime = cr.getType(uri) ?: ""
        var metadataWritten = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            (mime in HEIF || mime in MP4_VIDEO)
        ) {
            // Ditimpa di tempat (DatePatchers.kt). SecurityException →
            // dialog izin, lalu diulang.
            val patched = cr.openFileDescriptor(uri, "rw")?.use { pfd ->
                if (mime in HEIF) {
                    HeicDatePatcher.patch(pfd.fileDescriptor, millis)
                } else {
                    Mp4DatePatcher.patch(pfd.fileDescriptor, pfd.statSize, millis)
                }
            } ?: return "notFound"
            if (!patched) return "unsupported"
            metadataWritten = true
        } else if (mime in EXIF_WRITABLE) {
            try {
                writeExifDate(uri, millis)
                metadataWritten = true
            } catch (e: SecurityException) {
                throw e // → dialog izin, lalu diulang
            } catch (e: Exception) {
                Log.w(TAG, "EXIF gagal ditulis ($mime)", e)
            }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Android 11+: DATE_TAKEN tidak bisa diubah aplikasi lewat
            // ContentResolver (diabaikan diam-diam). Nilainya dihitung sistem
            // dari metadata file → tulis EXIF, pindai ulang, lalu pastikan.
            if (!metadataWritten) {
                Log.i(TAG, "setDate: format $mime tidak didukung di API ${Build.VERSION.SDK_INT}")
                return "unsupported"
            }
            val path = dataPath(uri) ?: return "notFound"
            scanAndWait(path, mime)
            val taken = queryDateTaken(uri)
            Log.i(TAG, "setDate: target=$millis hasil=$taken ($mime)")
            return if (taken != null && kotlin.math.abs(taken - millis) < 1000) "ok" else "failed"
        }

        // Android 7–10: DATE_TAKEN masih bisa ditulis langsung.
        val values = ContentValues().apply {
            put(MediaStore.Images.ImageColumns.DATE_TAKEN, millis)
        }
        val count = cr.update(uri, values, null, null)
        Log.i(TAG, "setDate: update DATE_TAKEN → $count baris ($mime)")
        return if (count > 0) "ok" else "failed"
    }

    /** Pindai ulang [path] agar MediaStore membaca metadata baru. */
    private fun scanAndWait(path: String, mime: String) {
        val latch = java.util.concurrent.CountDownLatch(1)
        android.media.MediaScannerConnection.scanFile(
            activity.applicationContext,
            arrayOf(path),
            arrayOf(mime),
        ) { _, _ -> latch.countDown() }
        if (!latch.await(10, java.util.concurrent.TimeUnit.SECONDS)) {
            Log.w(TAG, "scan tidak selesai dalam 10 detik: $path")
        }
    }

    private fun queryDateTaken(uri: Uri): Long? =
        cr.query(uri, arrayOf(MediaStore.Images.ImageColumns.DATE_TAKEN), null, null, null)
            ?.use { c -> if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else null }

    private fun writeExifDate(uri: Uri, millis: Long) {
        val tz = TimeZone.getDefault()
        val date = SimpleDateFormat("yyyy:MM:dd HH:mm:ss", Locale.US).apply {
            timeZone = tz
        }.format(Date(millis))
        val offsetMinutes = tz.getOffset(millis) / 60000
        val sign = if (offsetMinutes < 0) "-" else "+"
        val abs = kotlin.math.abs(offsetMinutes)
        val offset = String.format(Locale.US, "%s%02d:%02d", sign, abs / 60, abs % 60)

        fun apply(exif: ExifInterface) {
            exif.setAttribute(ExifInterface.TAG_DATETIME_ORIGINAL, date)
            exif.setAttribute(ExifInterface.TAG_DATETIME_DIGITIZED, date)
            exif.setAttribute(ExifInterface.TAG_OFFSET_TIME_ORIGINAL, offset)
            exif.setAttribute(ExifInterface.TAG_OFFSET_TIME_DIGITIZED, offset)
            exif.saveAttributes()
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            // SecurityException di sini memicu dialog izin, lalu diulang.
            cr.openFileDescriptor(uri, "rw")?.use { pfd ->
                apply(ExifInterface(pfd.fileDescriptor))
            } ?: throw IllegalStateException("file tidak bisa dibuka")
        } else {
            val path = dataPath(uri) ?: throw IllegalStateException("path kosong")
            apply(ExifInterface(path))
        }
    }

    companion object {
        private const val TAG = "MediaEdit"
        const val REQUEST_WRITE = 0x6A11
        private val EXIF_WRITABLE = setOf("image/jpeg", "image/png", "image/webp")
        private val HEIF = setOf("image/heic", "image/heif")
        private val MP4_VIDEO = setOf(
            "video/mp4", "video/3gpp", "video/3gpp2", "video/quicktime", "video/x-m4v",
        )

        /** Format yang tanggalnya bisa diubah di perangkat ini. */
        fun canSetDate(mime: String?): Boolean =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.R ||
                mime in EXIF_WRITABLE || mime in HEIF || mime in MP4_VIDEO
    }
}
