package com.example.galliera

import android.app.Activity
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.RectF
import android.os.Bundle
import android.os.CancellationSignal
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import android.print.pdf.PrintedPdfDocument
import androidx.exifinterface.media.ExifInterface
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import kotlin.math.max
import kotlin.math.min

/**
 * Channel ringan `galliera/print` untuk **Cetak / Simpan PDF** (`F13b-gpf`)
 * memakai `android.print.PrintManager` + `PrintedPdfDocument` native Android
 * tanpa dependensi PDF pihak ketiga.
 */
class MediaPrintHandler(private val activity: Activity) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "printPhoto" -> {
                val filePath = call.argument<String>("filePath")?.trim().orEmpty()
                val jobName = call.argument<String>("jobName")?.trim().orEmpty()
                    .ifEmpty { "Galliera Foto" }
                handlePrintPhoto(filePath, jobName, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun handlePrintPhoto(
        filePath: String,
        jobName: String,
        result: MethodChannel.Result,
    ) {
        if (filePath.isEmpty()) {
            result.error("FILE_NOT_FOUND", "Lokasi file foto kosong.", null)
            return
        }
        val file = File(filePath)
        if (!file.exists() || !file.canRead()) {
            result.error("FILE_NOT_FOUND", "File foto tidak ditemukan atau tidak dapat dibaca.", null)
            return
        }
        // Validasi cepat header gambar sebelum membuka dialog cetak sistem.
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
            result.error("UNSUPPORTED_FORMAT", "Format foto tidak didukung untuk dicetak.", null)
            return
        }

        val printManager = activity.getSystemService(Context.PRINT_SERVICE) as? PrintManager
        if (printManager == null) {
            result.error("PRINT_FAILED", "Layanan cetak Android tidak tersedia.", null)
            return
        }

        val safeJobName = jobName.replace(Regex("[/\\\\:*?\"<>|]"), "_").take(80)
        val initialAttributes = PrintAttributes.Builder()
            .setColorMode(PrintAttributes.COLOR_MODE_COLOR)
            .setMediaSize(
                if (bounds.outWidth > bounds.outHeight) {
                    PrintAttributes.MediaSize.ISO_A4.asLandscape()
                } else {
                    PrintAttributes.MediaSize.ISO_A4.asPortrait()
                }
            )
            .build()

        runCatching {
            printManager.print(
                safeJobName,
                PhotoPrintDocumentAdapter(activity, file, safeJobName),
                initialAttributes,
            )
        }.onSuccess {
            result.success(true)
        }.onFailure { e ->
            result.error("PRINT_FAILED", e.message ?: "Gagal membuka dialog cetak.", null)
        }
    }
}

private class PhotoPrintDocumentAdapter(
    private val context: Context,
    private val file: File,
    private val jobName: String,
) : PrintDocumentAdapter() {

    private var printAttributes: PrintAttributes? = null

    override fun onLayout(
        oldAttributes: PrintAttributes?,
        newAttributes: PrintAttributes,
        cancellationSignal: CancellationSignal?,
        callback: LayoutResultCallback,
        extras: Bundle?,
    ) {
        if (cancellationSignal?.isCanceled == true) {
            callback.onLayoutCancelled()
            return
        }
        printAttributes = newAttributes
        val info = PrintDocumentInfo.Builder("$jobName.pdf")
            .setContentType(PrintDocumentInfo.CONTENT_TYPE_PHOTO)
            .setPageCount(1)
            .build()
        callback.onLayoutFinished(info, newAttributes != oldAttributes)
    }

    override fun onWrite(
        pages: Array<out PageRange>?,
        destination: ParcelFileDescriptor,
        cancellationSignal: CancellationSignal?,
        callback: WriteResultCallback,
    ) {
        if (cancellationSignal?.isCanceled == true) {
            callback.onWriteCancelled()
            return
        }
        val attributes = printAttributes
        if (attributes == null) {
            callback.onWriteFailed("Atribut cetak belum siap.")
            return
        }

        var pdfDocument: PrintedPdfDocument? = null
        var bitmap: Bitmap? = null
        try {
            pdfDocument = PrintedPdfDocument(context, attributes)
            val page = pdfDocument.startPage(0)
            if (cancellationSignal?.isCanceled == true) {
                callback.onWriteCancelled()
                return
            }

            bitmap = decodeOrientedSampledBitmap(file, maxLongEdge = 2400)
            if (bitmap == null) {
                callback.onWriteFailed("Gagal memuat bitmap foto.")
                return
            }

            val canvas = page.canvas
            canvas.drawColor(Color.WHITE)

            // Gunakan margin tipis agar tidak terpotong di printer fisik maupun PDF.
            val margin = 18f
            val availW = max(1f, canvas.width - margin * 2f)
            val availH = max(1f, canvas.height - margin * 2f)
            val scale = min(availW / bitmap.width.toFloat(), availH / bitmap.height.toFloat())
            val drawW = bitmap.width * scale
            val drawH = bitmap.height * scale
            val left = (canvas.width - drawW) / 2f
            val top = (canvas.height - drawH) / 2f

            canvas.drawBitmap(bitmap, null, RectF(left, top, left + drawW, top + drawH), null)
            pdfDocument.finishPage(page)

            if (cancellationSignal?.isCanceled == true) {
                callback.onWriteCancelled()
                return
            }

            FileOutputStream(destination.fileDescriptor).use { out ->
                pdfDocument.writeTo(out)
            }
            callback.onWriteFinished(arrayOf(PageRange.ALL_PAGES))
        } catch (oom: OutOfMemoryError) {
            callback.onWriteFailed("Memori tidak cukup untuk memproses foto resolusi tinggi.")
        } catch (e: Exception) {
            callback.onWriteFailed(e.message ?: "Gagal menulis dokumen PDF.")
        } finally {
            bitmap?.recycle()
            pdfDocument?.close()
        }
    }

    private fun decodeOrientedSampledBitmap(source: File, maxLongEdge: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(source.absolutePath, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

        var sampleSize = 1
        val longEdge = max(bounds.outWidth, bounds.outHeight)
        while ((longEdge / sampleSize) > maxLongEdge) {
            sampleSize *= 2
        }

        val decodeOpts = BitmapFactory.Options().apply {
            inSampleSize = sampleSize
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val raw = BitmapFactory.decodeFile(source.absolutePath, decodeOpts) ?: return null
        val matrix = exifOrientationMatrix(source)
        if (matrix.isIdentity) return raw

        return try {
            val rotated = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true)
            if (rotated !== raw) raw.recycle()
            rotated
        } catch (_: OutOfMemoryError) {
            raw
        }
    }

    private fun exifOrientationMatrix(source: File): Matrix {
        val matrix = Matrix()
        val orientation = runCatching {
            ExifInterface(source.absolutePath).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)

        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> {
                matrix.setRotate(180f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.setRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.setRotate(-90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(-90f)
        }
        return matrix
    }
}
