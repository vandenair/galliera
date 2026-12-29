package com.example.galliera

import android.app.Activity
import android.content.ContentUris
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.Typeface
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
                val advanced = call.argument<Map<String, Any?>>("advanced")?.let(Advanced::from)
                val format = call.argument<String>("format") ?: "jpeg"
                if (id == null || matrix == null || matrix.size != 20 || output == null) {
                    return result.error("args", "argumen tidak lengkap", null)
                }
                io.execute {
                    // Throwable: OutOfMemoryError juga dilaporkan sebagai gagal.
                    val r = try {
                        render(id, matrix.toFloatArray(), geometry, advanced, format, output)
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

    private class Advanced(
        val highlights: Float,
        val shadows: Float,
        val sharpen: Float,
        val mosaics: List<Map<String, Any?>>,
        val doodles: List<Map<String, Any?>>,
        val texts: List<Map<String, Any?>>,
        val frame: Map<String, Any?>?,
    ) {
        @Suppress("UNCHECKED_CAST")
        companion object {
            fun from(m: Map<String, Any?>) = Advanced(
                highlights = (m["highlights"] as? Number)?.toFloat() ?: 0f,
                shadows = (m["shadows"] as? Number)?.toFloat() ?: 0f,
                sharpen = (m["sharpen"] as? Number)?.toFloat() ?: 0f,
                mosaics = (m["mosaics"] as? List<*>)?.mapNotNull { it as? Map<String, Any?> }
                    ?: emptyList(),
                doodles = (m["doodles"] as? List<*>)?.mapNotNull { it as? Map<String, Any?> }
                    ?: emptyList(),
                texts = (m["texts"] as? List<*>)?.mapNotNull { it as? Map<String, Any?> }
                    ?: emptyList(),
                frame = m["frame"] as? Map<String, Any?>,
            )
        }
    }

    private fun render(
        id: Long,
        m: FloatArray,
        geometry: Geometry?,
        advanced: Advanced?,
        format: String,
        output: String,
    ): String {
        val uri = ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
        val maxPixels = when {
            advanced != null -> MAX_PIXELS_ADVANCED
            geometry != null -> MAX_PIXELS_GEOMETRY
            else -> MAX_PIXELS
        }
        var bmp = decode(uri, maxPixels) ?: return "failed"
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
            if (advanced != null) {
                if (advanced.highlights != 0f || advanced.shadows != 0f) {
                    if (!applyHighlightsShadows(bmp, advanced.highlights, advanced.shadows)) {
                        return "cancelled"
                    }
                }
                if (advanced.sharpen > 0f) {
                    if (!applySharpen(bmp, advanced.sharpen)) return "cancelled"
                }
                if (advanced.mosaics.isNotEmpty()) {
                    if (!applyMosaics(bmp, advanced.mosaics)) return "cancelled"
                }
                if (advanced.doodles.isNotEmpty()) {
                    drawDoodles(bmp, advanced.doodles)
                }
                if (advanced.texts.isNotEmpty()) {
                    drawTexts(bmp, advanced.texts)
                }
                val frame = advanced.frame
                if (frame != null && (frame["enabled"] as? Boolean == true)) {
                    val framed = applyFrame(bmp, frame)
                    bmp.recycle()
                    bmp = framed
                }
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

    /** Mask kuadratik Rec. 709 selaras dengan `adjustHighlightsShadowsPixel` di Dart. */
    private fun applyHighlightsShadows(bmp: Bitmap, highlights: Float, shadows: Float): Boolean {
        val w = bmp.width
        val h = bmp.height
        val rows = max(1, 500_000 / w)
        val buf = IntArray(w * rows)
        val hScale = (highlights / 100f) * 90f
        val sScale = (shadows / 100f) * 90f
        var y = 0
        while (y < h) {
            if (cancelled) return false
            val n = min(rows, h - y)
            bmp.getPixels(buf, 0, w, 0, y, w, n)
            for (i in 0 until w * n) {
                val c = buf[i]
                val r = (c shr 16) and 0xFF
                val g = (c shr 8) and 0xFF
                val b = c and 0xFF
                val luma = (0.2126f * r + 0.7152f * g + 0.0722f * b) / 255f
                val inv = 1f - luma
                val delta = sScale * (inv * inv) + hScale * (luma * luma)
                val nr = clamp(r + delta)
                val ng = clamp(g + delta)
                val nb = clamp(b + delta)
                buf[i] = (c and 0xFF000000.toInt()) or (nr shl 16) or (ng shl 8) or nb
            }
            bmp.setPixels(buf, 0, w, 0, y, w, n)
            y += n
            progress = 50 + (y * 20L / h).toInt()
        }
        return true
    }

    /** Unsharp mask 3×3 selaras dengan `applyAdvancedPixelsRgba` di Dart. */
    private fun applySharpen(bmp: Bitmap, sharpen: Float): Boolean {
        val w = bmp.width
        val h = bmp.height
        if (w < 3 || h < 3) return true
        val amount = (sharpen.coerceIn(0f, 100f) / 100f) * 1.4f
        val src = IntArray(w * h)
        val dst = IntArray(w * h)
        bmp.getPixels(src, 0, w, 0, 0, w, h)
        System.arraycopy(src, 0, dst, 0, src.size)
        for (y in 1 until h - 1) {
            if (y % 64 == 0 && cancelled) return false
            val rowOff = y * w
            for (x in 1 until w - 1) {
                val idx = rowOff + x
                val c = src[idx]
                val up = src[idx - w]
                val dn = src[idx + w]
                val lt = src[idx - 1]
                val rt = src[idx + 1]

                val cr = (c shr 16) and 0xFF
                val cg = (c shr 8) and 0xFF
                val cb = c and 0xFF

                val nr = clamp(cr + (cr - (((up shr 16) and 0xFF) + ((dn shr 16) and 0xFF) + ((lt shr 16) and 0xFF) + ((rt shr 16) and 0xFF)) * 0.25f) * amount)
                val ng = clamp(cg + (cg - (((up shr 8) and 0xFF) + ((dn shr 8) and 0xFF) + ((lt shr 8) and 0xFF) + ((rt shr 8) and 0xFF)) * 0.25f) * amount)
                val nb = clamp(cb + (cb - ((up and 0xFF) + (dn and 0xFF) + (lt and 0xFF) + (rt and 0xFF)) * 0.25f) * amount)
                dst[idx] = (c and 0xFF000000.toInt()) or (nr shl 16) or (ng shl 8) or nb
            }
        }
        bmp.setPixels(dst, 0, w, 0, 0, w, h)
        progress = 75
        return true
    }

    private fun applyMosaics(bmp: Bitmap, strokes: List<Map<String, Any?>>): Boolean {
        val w = bmp.width
        val h = bmp.height
        val minDim = min(w, h).toFloat()
        val canvas = Canvas(bmp)

        var pixelCache: Pair<Float, Bitmap>? = null
        var blurCache: Pair<Float, Bitmap>? = null
        try {
            for (s in strokes) {
                if (cancelled) return false
                val style = s["style"] as? String ?: "pixelate"
                val shape = s["shape"] as? String ?: "brush"
                val radiusNorm = ((s["radius"] as? Number)?.toFloat() ?: 0.045f).coerceIn(0.015f, 0.14f)
                val strength = ((s["strength"] as? Number)?.toFloat() ?: 0.65f).coerceIn(0.2f, 1.0f)
                val rawPts = (s["points"] as? List<*>) ?: continue
                val pts = rawPts.mapNotNull { entry ->
                    val pair = entry as? List<*> ?: return@mapNotNull null
                    if (pair.size < 2) return@mapNotNull null
                    val nx = (pair[0] as? Number)?.toFloat() ?: return@mapNotNull null
                    val ny = (pair[1] as? Number)?.toFloat() ?: return@mapNotNull null
                    Pair(nx.coerceIn(0f, 1f) * w, ny.coerceIn(0f, 1f) * h)
                }
                if (pts.isEmpty()) continue

                val effectBmp = if (style == "blur") {
                    val prev = blurCache
                    if (prev != null && kotlin.math.abs(prev.first - strength) < 0.05f) {
                        prev.second
                    } else {
                        prev?.second?.recycle()
                        val b = createBlurredCopy(bmp, strength)
                        blurCache = strength to b
                        b
                    }
                } else {
                    val prev = pixelCache
                    if (prev != null && kotlin.math.abs(prev.first - strength) < 0.05f) {
                        prev.second
                    } else {
                        prev?.second?.recycle()
                        val p = createPixelatedCopy(bmp, strength)
                        pixelCache = strength to p
                        p
                    }
                }

                canvas.save()
                if (shape == "rect" && pts.size >= 2) {
                    val p0 = pts.first()
                    val p1 = pts.last()
                    val rect = RectF(
                        min(p0.first, p1.first),
                        min(p0.second, p1.second),
                        max(p0.first, p1.first),
                        max(p0.second, p1.second),
                    )
                    canvas.clipRect(rect)
                } else {
                    val path = Path()
                    val rPx = max(6f, radiusNorm * minDim)
                    if (pts.size == 1) {
                        path.addCircle(pts[0].first, pts[0].second, rPx, Path.Direction.CW)
                    } else {
                        for (pt in pts) {
                            path.addCircle(pt.first, pt.second, rPx, Path.Direction.CW)
                        }
                    }
                    canvas.clipPath(path)
                }
                canvas.drawBitmap(effectBmp, 0f, 0f, null)
                canvas.restore()
            }
        } finally {
            pixelCache?.second?.recycle()
            blurCache?.second?.recycle()
        }
        progress = 85
        return true
    }

    private fun createPixelatedCopy(src: Bitmap, strength: Float): Bitmap {
        val blockFactor = (0.012f + strength * 0.032f).coerceIn(0.012f, 0.05f)
        val blockPx = max(6, (min(src.width, src.height) * blockFactor).roundToInt())
        val sw = max(2, src.width / blockPx)
        val sh = max(2, src.height / blockPx)
        val tiny = Bitmap.createScaledBitmap(src, sw, sh, true)
        return try {
            Bitmap.createScaledBitmap(tiny, src.width, src.height, false)
        } finally {
            if (tiny !== src) tiny.recycle()
        }
    }

    private fun createBlurredCopy(src: Bitmap, strength: Float): Bitmap {
        // Downscale agresif lalu upscale bilinear menghasilkan Gaussian blur
        // lembut yang sangat cepat dan hemat memori untuk foto 12–18 MP.
        val divisor = (8f + strength * 28f).coerceIn(8f, 36f)
        val sw = max(4, (src.width / divisor).roundToInt())
        val sh = max(4, (src.height / divisor).roundToInt())
        val tiny = Bitmap.createScaledBitmap(src, sw, sh, true)
        return try {
            Bitmap.createScaledBitmap(tiny, src.width, src.height, true)
        } finally {
            if (tiny !== src) tiny.recycle()
        }
    }

    private fun drawDoodles(bmp: Bitmap, doodles: List<Map<String, Any?>>) {
        val w = bmp.width.toFloat()
        val h = bmp.height.toFloat()
        val minDim = min(w, h)
        val canvas = Canvas(bmp)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        for (d in doodles) {
            val color = (d["color"] as? Number)?.toLong()?.toInt() ?: Color.WHITE
            val widthNorm = ((d["width"] as? Number)?.toFloat() ?: 0.012f).coerceIn(0.003f, 0.05f)
            val rawPts = (d["points"] as? List<*>) ?: continue
            val pts = rawPts.mapNotNull { entry ->
                val pair = entry as? List<*> ?: return@mapNotNull null
                if (pair.size < 2) return@mapNotNull null
                val nx = (pair[0] as? Number)?.toFloat() ?: return@mapNotNull null
                val ny = (pair[1] as? Number)?.toFloat() ?: return@mapNotNull null
                Pair(nx.coerceIn(0f, 1f) * w, ny.coerceIn(0f, 1f) * h)
            }
            if (pts.isEmpty()) continue
            paint.color = color
            paint.strokeWidth = max(2f, widthNorm * minDim)
            val path = Path()
            if (pts.size == 1) {
                paint.style = Paint.Style.FILL
                canvas.drawCircle(pts[0].first, pts[0].second, paint.strokeWidth / 2f, paint)
                paint.style = Paint.Style.STROKE
            } else {
                path.moveTo(pts[0].first, pts[0].second)
                for (i in 1 until pts.size - 1) {
                    val midX = (pts[i].first + pts[i + 1].first) / 2f
                    val midY = (pts[i].second + pts[i + 1].second) / 2f
                    path.quadTo(pts[i].first, pts[i].second, midX, midY)
                }
                path.lineTo(pts.last().first, pts.last().second)
                canvas.drawPath(path, paint)
            }
        }
    }

    private fun drawTexts(bmp: Bitmap, texts: List<Map<String, Any?>>) {
        val w = bmp.width.toFloat()
        val h = bmp.height.toFloat()
        val minDim = min(w, h)
        val canvas = Canvas(bmp)
        val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textAlign = Paint.Align.CENTER
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        }
        val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }

        for (t in texts) {
            val content = (t["text"] as? String)?.trim().orEmpty()
            if (content.isEmpty()) continue
            val nx = ((t["x"] as? Number)?.toFloat() ?: 0.5f).coerceIn(0f, 1f)
            val ny = ((t["y"] as? Number)?.toFloat() ?: 0.5f).coerceIn(0f, 1f)
            val scale = ((t["scale"] as? Number)?.toFloat() ?: 1f).coerceIn(0.4f, 3.5f)
            val rotationRad = (t["rotation"] as? Number)?.toFloat() ?: 0f
            val color = (t["color"] as? Number)?.toLong()?.toInt() ?: Color.WHITE
            val badge = t["badge"] as? String ?: "none"

            val fontSize = max(14f, minDim * 0.055f * scale)
            textPaint.textSize = fontSize
            textPaint.color = color
            if (badge == "none") {
                textPaint.setShadowLayer(fontSize * 0.14f, 0f, fontSize * 0.04f, Color.argb(170, 0, 0, 0))
            } else {
                textPaint.clearShadowLayer()
            }

            val lines = content.split('\n')
            val fm = textPaint.fontMetrics
            val lineH = fm.descent - fm.ascent
            val totalH = lineH * lines.size
            val maxLineW = lines.maxOfOrNull { textPaint.measureText(it) } ?: 0f

            canvas.save()
            canvas.translate(nx * w, ny * h)
            canvas.rotate(Math.toDegrees(rotationRad.toDouble()).toFloat())

            if (badge == "darkPill" || badge == "lightPill") {
                val padX = fontSize * 0.52f
                val padY = fontSize * 0.28f
                val rect = RectF(
                    -maxLineW / 2f - padX,
                    -totalH / 2f - padY,
                    maxLineW / 2f + padX,
                    totalH / 2f + padY,
                )
                bgPaint.color = if (badge == "darkPill") {
                    Color.argb(210, 18, 18, 18)
                } else {
                    Color.argb(232, 248, 248, 248)
                }
                val radius = fontSize * 0.45f
                canvas.drawRoundRect(rect, radius, radius, bgPaint)
            }

            var baseline = -totalH / 2f - fm.ascent
            for (line in lines) {
                canvas.drawText(line, 0f, baseline, textPaint)
                baseline += lineH
            }
            canvas.restore()
        }
    }

    private fun applyFrame(src: Bitmap, frame: Map<String, Any?>): Bitmap {
        val pw = src.width.toFloat()
        val ph = src.height.toFloat()
        val color = (frame["color"] as? Number)?.toLong()?.toInt() ?: Color.WHITE
        val thickness = ((frame["thickness"] as? Number)?.toFloat() ?: 0.05f).coerceIn(0f, 0.22f)
        val aspect = frame["aspect"] as? String ?: "original"

        val pad = min(pw, ph) * thickness
        var cw = pw + pad * 2f
        var ch = ph + pad * 2f
        val targetRatio = when (aspect) {
            "square" -> 1f
            "r4x5" -> 4f / 5f
            "r9x16" -> 9f / 16f
            else -> null
        }
        if (targetRatio != null) {
            val currentRatio = cw / ch
            if (currentRatio < targetRatio) {
                cw = ch * targetRatio
            } else if (currentRatio > targetRatio) {
                ch = cw / targetRatio
            }
        }

        val outW = max(1, cw.roundToInt())
        val outH = max(1, ch.roundToInt())
        val out = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        canvas.drawColor(color)
        val left = (outW - src.width) / 2f
        val top = (outH - src.height) / 2f
        canvas.drawBitmap(src, left, top, null)
        return out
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

        /** Dengan efek lanjutan (mosaik/blur/sharpen/bingkai): batas aman OOM. */
        const val MAX_PIXELS_ADVANCED = 16_000_000L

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
