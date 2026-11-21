package com.example.galliera

import android.app.Activity
import android.content.ContentUris
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.exifinterface.media.ExifInterface
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileOutputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Channel `galliera/photo_render` (Fase 5a — editor foto): render hasil edit
 * resolusi penuh di thread latar.
 *
 * - `render` {id, matrix (20 angka, format `ColorFilter.matrix` Flutter),
 *   geometry (opsional: quarterTurns, flipH, angle, crop 0..1), format
 *   (jpeg | png | webp; bawaan jpeg), output}:
 *   decode foto (orientasi EXIF diterapkan; maks [MAX_PIXELS], atau
 *   [MAX_PIXELS_GEOMETRY] bila ada geometri karena butuh bitmap kedua),
 *   terapkan matriks warna per baris di tempat, lalu putar 90° → flip →
 *   luruskan (diperbesar menutup bingkai) → potong — urutan sama dengan
 *   pratinjau Flutter. Tulis JPEG, salin EXIF asli (tanggal ambil, kamera,
 *   lokasi) dengan orientasi normal. Hasil: ok, cancelled, failed.
 * - `progress`: 0–100. `cancel`: hentikan render (dicek per potongan baris).
 */
class PhotoRenderHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    @Volatile
    private var cancelled = false

    @Volatile
    private var progress = 0

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "render" -> {
                cancelled = false
                progress = 0
                val id = call.argument<String>("id")?.toLongOrNull()
                val matrix = call.argument<List<Number>>("matrix")?.map { it.toFloat() }
                val output = call.argument<String>("output")
                val geometry = call.argument<Map<String, Any?>>("geometry")?.let(Geometry::from)
                val format = call.argument<String>("format") ?: "jpeg"
                if (id == null || matrix == null || matrix.size != 20 || output == null) {
                    return result.error("args", "argumen tidak lengkap", null)
                }
                io.execute {
                    // Throwable: OutOfMemoryError juga dilaporkan sebagai gagal.
                    val r = try {
                        render(id, matrix.toFloatArray(), geometry, format, output)
                    } catch (t: Throwable) {
                        Log.w(TAG, "render foto gagal", t)
                        "failed"
                    }
                    main.post { result.success(r) }
                }
            }
            "progress" -> result.success(progress)
            "cancel" -> {
                cancelled = true
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Geometri edit (lihat `PhotoGeometry` di Dart). */
    private class Geometry(
        val quarterTurns: Int,
        val flipH: Boolean,
        val angle: Float,
        val crop: FloatArray,
    ) {
        companion object {
            fun from(m: Map<String, Any?>) = Geometry(
                quarterTurns = ((m["quarterTurns"] as? Number)?.toInt() ?: 0) % 4,
                flipH = m["flipH"] as? Boolean ?: false,
                angle = (m["angle"] as? Number)?.toFloat() ?: 0f,
                crop = (m["crop"] as? List<*>)?.map { (it as Number).toFloat() }?.toFloatArray()
                    ?: floatArrayOf(0f, 0f, 1f, 1f),
            )
        }
    }

    private fun render(
        id: Long,
        m: FloatArray,
        geometry: Geometry?,
        format: String,
        output: String,
    ): String {
        val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
        var bmp = decode(uri, if (geometry == null) MAX_PIXELS else MAX_PIXELS_GEOMETRY)
            ?: return "failed"
        try {
            if (cancelled) return "cancelled"
            if (!isIdentity(m)) {
                if (!applyMatrix(bmp, m)) return "cancelled"
            }
            if (geometry != null) {
                if (cancelled) return "cancelled"
                val out = transform(bmp, geometry)
                bmp.recycle()
                bmp = out
            }
            progress = 95
            // Timpa asli memakai format file aslinya (JPEG/PNG/WebP).
            val (compress, quality) = when (format) {
                "png" -> Bitmap.CompressFormat.PNG to 100
                "webp" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    Bitmap.CompressFormat.WEBP_LOSSY to 95
                } else {
                    @Suppress("DEPRECATION")
                    Bitmap.CompressFormat.WEBP to 95
                }
                else -> Bitmap.CompressFormat.JPEG to 95
            }
            FileOutputStream(output).use { bmp.compress(compress, quality, it) }
        } finally {
            bmp.recycle()
        }
        if (cancelled) return "cancelled"
        copyExif(uri, output)
        progress = 100
        return "ok"
    }

    private fun isIdentity(m: FloatArray): Boolean {
        for (i in 0 until 20) {
            val expected = if (i == 0 || i == 6 || i == 12 || i == 18) 1f else 0f
            if (m[i] != expected) return false
        }
        return true
    }

    /**
     * Matriks warna di tempat, per potongan baris (±1 juta piksel) agar
     * memori tambahan kecil. false = dibatalkan.
     */
    private fun applyMatrix(bmp: Bitmap, m: FloatArray): Boolean {
        val w = bmp.width
        val h = bmp.height
        val rows = max(1, 1_000_000 / w)
        val buf = IntArray(w * rows)
        var y = 0
        while (y < h) {
            if (cancelled) return false
            val n = min(rows, h - y)
            bmp.getPixels(buf, 0, w, 0, y, w, n)
            for (i in 0 until w * n) {
                val c = buf[i]
                val a = (c ushr 24).toFloat()
                val r = ((c shr 16) and 0xFF).toFloat()
                val g = ((c shr 8) and 0xFF).toFloat()
                val b = (c and 0xFF).toFloat()
                val nr = clamp(m[0] * r + m[1] * g + m[2] * b + m[3] * a + m[4])
                val ng = clamp(m[5] * r + m[6] * g + m[7] * b + m[8] * a + m[9])
                val nb = clamp(m[10] * r + m[11] * g + m[12] * b + m[13] * a + m[14])
                buf[i] = (c and 0xFF000000.toInt()) or (nr shl 16) or (ng shl 8) or nb
            }
            bmp.setPixels(buf, 0, w, 0, y, w, n)
            y += n
            progress = (y * 90L / h).toInt()
        }
        return true
    }

    /**
     * Putar 90° → flip → luruskan (diperbesar agar menutup bingkai) → potong.
     * Koordinat: foto berpusat di titik asal, lalu dipindah ke bingkai dan
     * digeser sebesar sudut kiri atas kotak potong.
     */
    private fun transform(src: Bitmap, g: Geometry): Bitmap {
        val odd = g.quarterTurns % 2 == 1
        val fw = (if (odd) src.height else src.width).toFloat()
        val fh = (if (odd) src.width else src.height).toFloat()
        val (l, t, r, b) = g.crop.toList()
        val ow = max(1, ((r - l) * fw).roundToInt())
        val oh = max(1, ((b - t) * fh).roundToInt())

        val rad = Math.toRadians(kotlin.math.abs(g.angle).toDouble())
        val c = kotlin.math.cos(rad).toFloat()
        val s = kotlin.math.sin(rad).toFloat()
        val cover = max((fw * c + fh * s) / fw, (fw * s + fh * c) / fh)

        val matrix = Matrix().apply {
            postTranslate(-src.width / 2f, -src.height / 2f)
            postRotate(90f * g.quarterTurns)
            if (g.flipH) postScale(-1f, 1f)
            postRotate(g.angle)
            postScale(cover, cover)
            postTranslate(fw / 2f, fh / 2f)
            postTranslate(-l * fw, -t * fh)
        }
        val out = Bitmap.createBitmap(ow, oh, Bitmap.Config.ARGB_8888)
        Canvas(out).drawBitmap(
            src,
            matrix,
            Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG),
        )
        return out
    }

    private fun clamp(v: Float): Int = when {
        v <= 0f -> 0
        v >= 255f -> 255
        else -> (v + 0.5f).toInt()
    }

    // -------------------------------------------------------------------------
    // Decode (tegak, resolusi penuh sampai [MAX_PIXELS])
    // -------------------------------------------------------------------------

    private fun decode(uri: Uri, maxPixels: Long): Bitmap? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            decodeP(uri, maxPixels)
        } else {
            decodeLegacy(uri, maxPixels)
        }

    private fun capScale(w: Int, h: Int, maxPixels: Long): Float {
        val pixels = w.toLong() * h
        if (pixels <= maxPixels) return 1f
        Log.i(TAG, "foto ${w}x$h melebihi batas, diperkecil")
        return sqrt(maxPixels.toFloat() / pixels)
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private fun decodeP(uri: Uri, maxPixels: Long): Bitmap {
        val source = ImageDecoder.createSource(activity.contentResolver, uri)
        return ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.isMutableRequired = true
            val f = capScale(info.size.width, info.size.height, maxPixels)
            if (f < 1f) {
                decoder.setTargetSize(
                    max(1, (info.size.width * f).roundToInt()),
                    max(1, (info.size.height * f).roundToInt()),
                )
            }
        }
    }

    private fun decodeLegacy(uri: Uri, maxPixels: Long): Bitmap? {
        val cr = activity.contentResolver
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val f = capScale(bounds.outWidth, bounds.outHeight, maxPixels)
        var sample = 1
        while (sample * 2 <= 1f / f) sample *= 2
        val opts = BitmapFactory.Options().apply {
            inSampleSize = sample
            inMutable = true
        }
        val bmp = cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) }
            ?: return null
        val orientation = cr.openInputStream(uri)?.use {
            ExifInterface(it).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        } ?: ExifInterface.ORIENTATION_NORMAL
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.postScale(-1f, 1f)
            }
            else -> return bmp
        }
        val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, matrix, true)
        if (rotated !== bmp) bmp.recycle()
        return if (rotated.isMutable) rotated else rotated.copy(Bitmap.Config.ARGB_8888, true)
            .also { rotated.recycle() }
    }

    // -------------------------------------------------------------------------
    // EXIF
    // -------------------------------------------------------------------------

    /** Salin metadata penting dari foto asli; orientasi = normal (sudah tegak). */
    private fun copyExif(uri: Uri, output: String) {
        try {
            val src = activity.contentResolver.openInputStream(uri)?.use { ExifInterface(it) }
                ?: return
            val dst = ExifInterface(output)
            for (tag in EXIF_TAGS) {
                src.getAttribute(tag)?.let { dst.setAttribute(tag, it) }
            }
            dst.setAttribute(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL.toString(),
            )
            dst.saveAttributes()
        } catch (e: Exception) {
            Log.w(TAG, "salin EXIF gagal", e)
        }
    }

    private companion object {
        const val TAG = "PhotoRender"

        /** ±48 MP: bitmap ARGB ±190 MB. Foto lebih besar diperkecil. */
        const val MAX_PIXELS = 48_000_000L

        /** Dengan geometri ada bitmap kedua (hasil): total ≤ ±240 MB. */
        const val MAX_PIXELS_GEOMETRY = 30_000_000L

        val EXIF_TAGS = listOf(
            ExifInterface.TAG_DATETIME,
            ExifInterface.TAG_DATETIME_ORIGINAL,
            ExifInterface.TAG_DATETIME_DIGITIZED,
            ExifInterface.TAG_OFFSET_TIME,
            ExifInterface.TAG_OFFSET_TIME_ORIGINAL,
            ExifInterface.TAG_OFFSET_TIME_DIGITIZED,
            ExifInterface.TAG_SUBSEC_TIME,
            ExifInterface.TAG_SUBSEC_TIME_ORIGINAL,
            ExifInterface.TAG_SUBSEC_TIME_DIGITIZED,
            ExifInterface.TAG_MAKE,
            ExifInterface.TAG_MODEL,
            ExifInterface.TAG_F_NUMBER,
            ExifInterface.TAG_EXPOSURE_TIME,
            ExifInterface.TAG_PHOTOGRAPHIC_SENSITIVITY,
            ExifInterface.TAG_FOCAL_LENGTH,
            ExifInterface.TAG_FOCAL_LENGTH_IN_35MM_FILM,
            ExifInterface.TAG_WHITE_BALANCE,
            ExifInterface.TAG_FLASH,
            ExifInterface.TAG_GPS_LATITUDE,
            ExifInterface.TAG_GPS_LATITUDE_REF,
            ExifInterface.TAG_GPS_LONGITUDE,
            ExifInterface.TAG_GPS_LONGITUDE_REF,
            ExifInterface.TAG_GPS_ALTITUDE,
            ExifInterface.TAG_GPS_ALTITUDE_REF,
            ExifInterface.TAG_GPS_TIMESTAMP,
            ExifInterface.TAG_GPS_DATESTAMP,
        )
    }
}
