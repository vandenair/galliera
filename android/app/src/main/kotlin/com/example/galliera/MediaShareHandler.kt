package com.example.galliera

import android.app.Activity
import android.content.ClipData
import android.content.ContentUris
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Channel `galliera/media_share`: share sheet Android untuk item MediaStore.
 *
 * URI MediaStore dikirim langsung (dengan izin baca sementara untuk
 * penerima), jadi file tidak disalin ke cache: video besar langsung siap dan
 * kualitasnya asli.
 *
 * Argumen `share`: `ids` (id MediaStore); jenis foto/video dicek di sini.
 * Item yang sudah tidak ada dilewati.
 * Hasil: ok, failed.
 */
class MediaShareHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "share" -> {
                val ids = call.argument<List<String>>("ids").orEmpty()
                    .mapNotNull { it.toLongOrNull() }
                // Kueri jenis file di thread latar; startActivity di main.
                io.execute {
                    val entries = runCatching { resolve(ids) }
                        .onFailure { Log.w(TAG, "kueri jenis gagal", it) }
                        .getOrDefault(emptyList())
                    main.post {
                        result.success(
                            runCatching { share(entries) }
                                .onFailure { Log.w(TAG, "bagikan gagal", it) }
                                .getOrDefault("failed"),
                        )
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    /** id → (URI Images/Video, video?), urutan [ids] dipertahankan. */
    private fun resolve(ids: List<Long>): List<Pair<Uri, Boolean>> {
        val isVideo = HashMap<Long, Boolean>(ids.size)
        // Batas variabel SQLite (999): kueri per potongan.
        ids.chunked(500).forEach { chunk ->
            activity.contentResolver.query(
                MediaStore.Files.getContentUri("external"),
                arrayOf(MediaStore.Files.FileColumns._ID, MediaStore.Files.FileColumns.MEDIA_TYPE),
                "${MediaStore.Files.FileColumns._ID} IN (${chunk.joinToString(",") { "?" }})",
                chunk.map { it.toString() }.toTypedArray(),
                null,
            )?.use { c ->
                while (c.moveToNext()) {
                    isVideo[c.getLong(0)] =
                        c.getInt(1) == MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO
                }
            }
        }
        return ids.mapNotNull { id ->
            val video = isVideo[id] ?: return@mapNotNull null
            val base = if (video) {
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            } else {
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            }
            ContentUris.withAppendedId(base, id) to video
        }
    }

    private fun share(entries: List<Pair<Uri, Boolean>>): String {
        if (entries.isEmpty()) return "failed"
        val uris = entries.map { it.first }

        // Jenis sesuai isi agar daftar aplikasi tujuan relevan: satu item =
        // MIME persisnya, semua foto = image/*, semua video = video/*,
        // campuran = */*.
        val mime = when {
            uris.size == 1 -> activity.contentResolver.getType(uris[0])
                ?: if (entries[0].second) "video/*" else "image/*"
            entries.all { it.second } -> "video/*"
            entries.none { it.second } -> "image/*"
            else -> "*/*"
        }

        val intent = if (uris.size == 1) {
            Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, uris[0])
        } else {
            Intent(Intent.ACTION_SEND_MULTIPLE)
                .putParcelableArrayListExtra(Intent.EXTRA_STREAM, ArrayList<Uri>(uris))
        }
        intent.type = mime
        // ClipData: izin baca sementara berlaku untuk semua URI.
        intent.clipData = ClipData.newRawUri(null, uris[0]).apply {
            uris.drop(1).forEach { addItem(ClipData.Item(it)) }
        }
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        activity.startActivity(Intent.createChooser(intent, null))
        return "ok"
    }

    private companion object {
        const val TAG = "MediaShare"
    }
}
