package com.example.galliera

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.os.Parcelable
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
 * Argumen `share`: `ids` (id MediaStore, urutan = urutan kirim). Jenis
 * foto/video dicek di sini; item yang sudah tidak ada dilewati. Aplikasi
 * rekomendasi yang terpasang ([RECOMMENDED]) ditaruh paling depan di share
 * sheet sistem (EXTRA_INITIAL_INTENTS).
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
                    // Kueri PackageManager juga di thread latar.
                    val intent = entries.takeIf { it.isNotEmpty() }?.let {
                        runCatching { buildIntent(it) }
                            .onFailure { e -> Log.w(TAG, "intent gagal", e) }
                            .getOrNull()
                    }
                    val initial = intent?.let {
                        runCatching { recommended(it) }
                            .onFailure { e -> Log.w(TAG, "rekomendasi gagal", e) }
                            .getOrDefault(emptyList())
                    }.orEmpty()
                    main.post {
                        result.success(
                            runCatching { share(intent, initial) }
                                .onFailure { Log.w(TAG, "bagikan gagal", it) }
                                .getOrDefault("failed"),
                        )
                    }
                }
            }
            "openWith" -> {
                val id = call.argument<String>("id")?.toLongOrNull()
                if (id == null) {
                    result.success("failed")
                    return
                }
                io.execute {
                    val entry = runCatching { resolve(listOf(id)) }
                        .onFailure { Log.w(TAG, "kueri openWith gagal", it) }
                        .getOrDefault(emptyList())
                        .firstOrNull()
                    if (entry == null) {
                        main.post { result.success("failed") }
                        return@execute
                    }
                    val (uri, isVideo) = entry
                    val mime = activity.contentResolver.getType(uri)
                        ?: if (isVideo) "video/*" else "image/*"
                    main.post {
                        result.success(openWith(uri, mime))
                    }
                }
            }
            "copyImage" -> {
                val id = call.argument<String>("id")?.toLongOrNull()
                if (id == null) {
                    result.success("failed")
                    return
                }
                io.execute {
                    val entry = runCatching { resolve(listOf(id)) }
                        .onFailure { Log.w(TAG, "kueri copyImage gagal", it) }
                        .getOrDefault(emptyList())
                        .firstOrNull()
                    if (entry == null || entry.second) {
                        main.post { result.success("failed") }
                        return@execute
                    }
                    main.post {
                        result.success(copyImage(entry.first))
                    }
                }
            }
            "setWallpaper" -> {
                val id = call.argument<String>("id")?.toLongOrNull()
                if (id == null) {
                    result.success("failed")
                    return
                }
                io.execute {
                    val entry = runCatching { resolve(listOf(id)) }
                        .onFailure { Log.w(TAG, "kueri setWallpaper gagal", it) }
                        .getOrDefault(emptyList())
                        .firstOrNull()
                    if (entry == null || entry.second) {
                        main.post { result.success("failed") }
                        return@execute
                    }
                    val uri = entry.first
                    val mime = activity.contentResolver.getType(uri) ?: "image/*"
                    main.post {
                        result.success(setWallpaper(uri, mime))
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

    /**
     * Salinan [intent] yang diarahkan ke activity penerima tiap aplikasi
     * [RECOMMENDED] yang terpasang (urutan daftar). Activity pertama per
     * paket; aplikasi yang tidak menerima jenis file ini dilewati.
     */
    private fun recommended(intent: Intent): List<Intent> {
        val pm = activity.packageManager
        return RECOMMENDED.mapNotNull { pkg ->
            val info = runCatching {
                pm.queryIntentActivities(Intent(intent).setPackage(pkg), 0)
            }.getOrNull()?.firstOrNull()?.activityInfo ?: return@mapNotNull null
            Intent(intent).setClassName(info.packageName, info.name)
        }
    }

    /** Intent SEND / SEND_MULTIPLE untuk [entries] (belum ada target). */
    private fun buildIntent(entries: List<Pair<Uri, Boolean>>): Intent {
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
        return intent
    }

    private fun share(intent: Intent?, initial: List<Intent>): String {
        if (intent == null) return "failed"
        val chooser = Intent.createChooser(intent, null)
        if (initial.isNotEmpty()) {
            chooser.putExtra(Intent.EXTRA_INITIAL_INTENTS, initial.toTypedArray<Parcelable>())
        }
        activity.startActivity(chooser)
        return "ok"
    }

    private fun openWith(uri: Uri, mime: String): String {
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return try {
            activity.startActivity(Intent.createChooser(intent, "Buka dengan"))
            "ok"
        } catch (_: ActivityNotFoundException) {
            "no_app"
        } catch (e: Exception) {
            Log.w(TAG, "openWith gagal", e)
            "failed"
        }
    }

    private fun copyImage(uri: Uri): String {
        return try {
            val clipboard = activity.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            val clip = ClipData.newUri(activity.contentResolver, "Gambar", uri)
            clipboard.setPrimaryClip(clip)
            "ok"
        } catch (e: Exception) {
            Log.w(TAG, "copyImage gagal", e)
            "failed"
        }
    }

    private fun setWallpaper(uri: Uri, mime: String): String {
        val intent = Intent(Intent.ACTION_ATTACH_DATA).apply {
            addCategory(Intent.CATEGORY_DEFAULT)
            setDataAndType(uri, mime)
            putExtra("mimeType", mime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return try {
            activity.startActivity(Intent.createChooser(intent, "Jadikan wallpaper"))
            "ok"
        } catch (_: ActivityNotFoundException) {
            "no_app"
        } catch (e: Exception) {
            Log.w(TAG, "setWallpaper gagal", e)
            "failed"
        }
    }

    private companion object {
        const val TAG = "MediaShare"

        /** Aplikasi rekomendasi di depan share sheet (urutan tampil). */
        val RECOMMENDED = listOf(
            "com.whatsapp",
            "com.whatsapp.w4b", // WhatsApp Business
            "com.lemon.lvoverseas", // CapCut
            "com.instagram.android",
            "com.facebook.katana", // Facebook
            "com.facebook.orca", // Messenger
            "com.instagram.barcelona", // Threads
            "com.zhiliaoapp.musically", // TikTok
            "com.ss.android.ugc.trill", // TikTok (varian regional)
            "org.telegram.messenger",
        )
    }
}
