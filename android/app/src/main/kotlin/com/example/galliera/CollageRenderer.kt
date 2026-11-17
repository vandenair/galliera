package com.example.galliera

import android.app.Activity
import android.content.ContentUris
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileOutputStream
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * Channel `galliera/collage`: render kolase di thread latar.
 *
 * Tiap foto di-decode seukuran kebutuhan selnya (orientasi EXIF diterapkan,
 * maks [MAX_PIXELS] sementara), digambar, lalu langsung dibuang — puncak
 * memori ≈ bitmap hasil + satu foto, berapa pun jumlah fotonya.
 *
 * `render` → ok / cancelled / failed. `cancel` menghentikan render yang
 * berjalan (dicek antar foto).
 */
class CollageRenderer(private val activity: Activity) : MethodChannel.MethodCallHandler {

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    @Volatile
    private var cancelled = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "render" -> {
                cancelled = false
                val args = call.arguments as Map<*, *>
                io.execute {
                    // Throwable: OutOfMemoryError juga dilaporkan sebagai gagal.
                    val r = try {
                        render(args)
                    } catch (t: Throwable) {
                        Log.w(TAG, "render kolase gagal", t)
                        "failed"
                    }
                    main.post { result.success(r) }
                }
            }
            "cancel" -> {
                cancelled = true
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun render(args: Map<*, *>): String {
        val width = (args["width"] as Number).toInt()
        val height = (args["height"] as Number).toInt()
        val output = args["output"] as String
        val cells = args["cells"] as List<*>
        val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)

        val out = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        try {
            val canvas = Canvas(out)
            canvas.drawColor(Color.WHITE)
            val blurId = (args["blurId"] as? String)?.toLongOrNull()
            if (blurId != null) {
                drawBlur(canvas, blurId, rectF(args["blurCrop"]), width, height, paint)
            }
            for (cell in cells) {
                if (cancelled) return "cancelled"
                val m = cell as Map<*, *>
                val id = (m["id"] as String).toLong()
                val dst = rectF(m["dst"])
                val crop = rectF(m["crop"])
                val bmp = decode(id, dst.width() / crop.width(), dst.height() / crop.height())
                    ?: return "failed"
                try {
                    canvas.drawBitmap(bmp, srcRect(crop, bmp), dst, paint)
                } finally {
                    bmp.recycle()
                }
            }
            if (cancelled) return "cancelled"
            FileOutputStream(output).use { out.compress(Bitmap.CompressFormat.JPEG, 92, it) }
            return "ok"
        } finally {
            out.recycle()
        }
    }

    /** Latar blur: foto dikecilkan ke ±64 px, di-blur, lalu dibesarkan halus. */
    private fun drawBlur(canvas: Canvas, id: Long, crop: RectF, width: Int, height: Int, paint: Paint) {
        val sw = if (width >= height) BLUR_SIZE else max(1, BLUR_SIZE * width / height)
        val sh = if (height >= width) BLUR_SIZE else max(1, BLUR_SIZE * height / width)
        val bmp = decode(id, sw / crop.width(), sh / crop.height()) ?: return
        val small = Bitmap.createBitmap(sw, sh, Bitmap.Config.ARGB_8888)
        try {
            try {
                Canvas(small).drawBitmap(bmp, srcRect(crop, bmp), Rect(0, 0, sw, sh), paint)
            } finally {
                bmp.recycle()
            }
            boxBlur(small, radius = 2, passes = 3)
            canvas.drawBitmap(small, null, Rect(0, 0, width, height), paint)
        } finally {
            small.recycle()
        }
    }

    private fun srcRect(crop: RectF, bmp: Bitmap) = Rect(
        (crop.left * bmp.width).roundToInt(),
        (crop.top * bmp.height).roundToInt(),
        (crop.right * bmp.width).roundToInt().coerceAtLeast(1),
        (crop.bottom * bmp.height).roundToInt().coerceAtLeast(1),
    )

    private fun rectF(value: Any?): RectF {
        val l = value as List<*>
        return RectF(
            (l[0] as Number).toFloat(),
            (l[1] as Number).toFloat(),
            (l[2] as Number).toFloat(),
            (l[3] as Number).toFloat(),
        )
    }

    // -------------------------------------------------------------------------
    // Decode
    // -------------------------------------------------------------------------

    /**
     * Foto [id] (sudah tegak) sekecil mungkin dengan lebar ≥ [needW] dan
     * tinggi ≥ [needH] piksel (ukuran foto penuh yang dibutuhkan sel).
     */
    private fun decode(id: Long, needW: Float, needH: Float): Bitmap? {
        val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            decodeP(uri, needW, needH)
        } else {
            decodeLegacy(uri, needW, needH)
        }
    }

    /**
     * Faktor skala untuk foto [w]×[h]. Orientasi bisa menukar lebar/tinggi,
     * jadi kebutuhan diambil dari kedua kemungkinan; dibatasi [MAX_PIXELS].
     */
    private fun scaleFor(w: Int, h: Int, needW: Float, needH: Float): Float {
        val need = maxOf(needW / w, needH / h, needW / h, needH / w).coerceAtMost(1f)
        val cap = sqrt(MAX_PIXELS.toFloat() / (w.toFloat() * h))
        return minOf(need, cap)
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private fun decodeP(uri: Uri, needW: Float, needH: Float): Bitmap {
        val source = ImageDecoder.createSource(activity.contentResolver, uri)
        // ImageDecoder menerapkan orientasi EXIF sendiri. Skala seragam,
        // jadi aman baik ukuran info sebelum maupun sesudah diputar.
        return ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val w = info.size.width
            val h = info.size.height
            val f = scaleFor(w, h, needW, needH)
            if (f < 1f) {
                decoder.setTargetSize(max(1, (w * f).roundToInt()), max(1, (h * f).roundToInt()))
            }
        }
    }

    private fun decodeLegacy(uri: Uri, needW: Float, needH: Float): Bitmap? {
        val cr = activity.contentResolver
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        cr.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, bounds) }
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        val f = scaleFor(bounds.outWidth, bounds.outHeight, needW, needH)
        var sample = 1
        while (sample * 2 <= 1f / f) sample *= 2
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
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
        return rotated
    }

    // -------------------------------------------------------------------------
    // Blur (bitmap kecil, jadi box blur sederhana cukup cepat)
    // -------------------------------------------------------------------------

    private fun boxBlur(bmp: Bitmap, radius: Int, passes: Int) {
        val w = bmp.width
        val h = bmp.height
        val px = IntArray(w * h)
        val tmp = IntArray(w * h)
        bmp.getPixels(px, 0, w, 0, 0, w, h)
        repeat(passes) {
            blurPass(px, tmp, w, h, radius, horizontal = true)
            blurPass(tmp, px, w, h, radius, horizontal = false)
        }
        bmp.setPixels(px, 0, w, 0, 0, w, h)
    }

    private fun blurPass(src: IntArray, dst: IntArray, w: Int, h: Int, r: Int, horizontal: Boolean) {
        val lines = if (horizontal) h else w
        val len = if (horizontal) w else h
        for (line in 0 until lines) {
            for (i in 0 until len) {
                var a = 0
                var red = 0
                var green = 0
                var blue = 0
                for (k in -r..r) {
                    val j = (i + k).coerceIn(0, len - 1)
                    val p = src[if (horizontal) line * w + j else j * w + line]
                    a += p ushr 24
                    red += (p shr 16) and 0xff
                    green += (p shr 8) and 0xff
                    blue += p and 0xff
                }
                val n = 2 * r + 1
                dst[if (horizontal) line * w + i else i * w + line] =
                    ((a / n) shl 24) or ((red / n) shl 16) or ((green / n) shl 8) or (blue / n)
            }
        }
    }

    private companion object {
        const val TAG = "CollageRenderer"

        /** Batas piksel satu foto yang di-decode (12 MP ≈ 48 MB). */
        const val MAX_PIXELS = 12_000_000

        /** Sisi panjang bitmap latar blur sebelum dibesarkan. */
        const val BLUR_SIZE = 64
    }
}
