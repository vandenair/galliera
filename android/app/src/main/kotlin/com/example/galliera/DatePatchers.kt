package com.example.galliera

import android.system.Os
import android.util.Log
import androidx.exifinterface.media.ExifInterface
import java.io.FileDescriptor
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * Ganti tanggal di dalam file **di tempat** (in-place): hanya byte tanggal
 * yang ditimpa, panjang dan struktur file tetap. Tanpa file sementara, jadi
 * tidak ada risiko file setengah tersalin, dan ID MediaStore tetap (favorit,
 * tag, album virtual tetap melekat).
 *
 * Android 11+ menghitung `DATE_TAKEN` dari metadata ini saat memindai file
 * (lihat ISU-001); pemanggil memindai ulang lalu membaca balik.
 *
 * Kedua patcher memeriksa semuanya lebih dulu dan baru menulis bila semua
 * posisi valid; bila tidak, kembalikan false tanpa menyentuh file.
 */
private const val TAG = "MediaEdit"

private fun preadFully(fd: FileDescriptor, buf: ByteArray, offset: Long): Boolean {
    var done = 0
    while (done < buf.size) {
        val n = Os.pread(fd, buf, done, buf.size - done, offset + done)
        if (n <= 0) return false
        done += n
    }
    return true
}

private fun pwriteFully(fd: FileDescriptor, buf: ByteArray, offset: Long) {
    var done = 0
    while (done < buf.size) {
        val n = Os.pwrite(fd, buf, done, buf.size - done, offset + done)
        if (n <= 0) throw IllegalStateException("pwrite gagal di $offset")
        done += n
    }
}

/**
 * Video MP4/3GP/MOV (ISO BMFF): `creation_time` + `modification_time` di
 * `moov/mvhd`, `moov/trak/tkhd`, dan `moov/trak/mdia/mdhd` (detik sejak
 * 1 Jan 1904, UTC). Pemindai Android membaca tanggal video dari `mvhd`
 * (`METADATA_KEY_DATE`); tkhd/mdhd ikut diganti agar konsisten untuk
 * aplikasi lain.
 */
object Mp4DatePatcher {
    /** Detik antara 1904-01-01 dan 1970-01-01. */
    private const val EPOCH_1904 = 2082844800L

    private class TimeField(val offset: Long, val wide: Boolean)

    fun patch(fd: FileDescriptor, fileSize: Long, millis: Long): Boolean {
        val fields = mutableListOf<TimeField>()
        var hasMvhd = false
        val header = ByteArray(16)

        /** Telusuri kotak di [start, end); [depth] membatasi rekursi. */
        fun walk(start: Long, end: Long, depth: Int) {
            var pos = start
            while (pos + 8 <= end) {
                if (!preadFully(fd, header, pos)) return
                val buf = ByteBuffer.wrap(header).order(ByteOrder.BIG_ENDIAN)
                var size = buf.getInt(0).toLong() and 0xFFFFFFFFL
                val type = String(header, 4, 4, Charsets.ISO_8859_1)
                var headerSize = 8L
                if (size == 1L) {
                    size = buf.getLong(8)
                    headerSize = 16L
                } else if (size == 0L) {
                    size = end - pos
                }
                if (size < headerSize || pos + size > end) return // rusak
                val body = pos + headerSize
                when (type) {
                    "moov", "trak", "mdia" ->
                        if (depth < 4) walk(body, pos + size, depth + 1)
                    "mvhd", "tkhd", "mdhd" -> {
                        val v = ByteArray(1)
                        if (preadFully(fd, v, body)) {
                            val wide = v[0].toInt() == 1
                            // version(1) + flags(3), lalu creation & modification.
                            val need = 4 + if (wide) 16 else 8
                            if (size - headerSize >= need) {
                                fields += TimeField(body + 4, wide)
                                if (type == "mvhd") hasMvhd = true
                            }
                        }
                    }
                }
                pos += size
            }
        }

        walk(0, fileSize, 0)
        if (!hasMvhd) {
            Log.i(TAG, "mp4: mvhd tidak ditemukan")
            return false
        }

        val seconds = millis / 1000 + EPOCH_1904
        for (field in fields) {
            val bytes = if (field.wide) {
                ByteBuffer.allocate(16).putLong(seconds).putLong(seconds).array()
            } else {
                if (seconds > 0xFFFFFFFFL) return false // > tahun 2040
                val v = seconds.toInt()
                ByteBuffer.allocate(8).putInt(v).putInt(v).array()
            }
            pwriteFully(fd, bytes, field.offset)
        }
        Log.i(TAG, "mp4: ${fields.size} kolom waktu ditulis")
        return true
    }
}

/**
 * HEIC/HEIF: `ExifInterface` bisa membaca tapi tidak bisa menulis HEIC.
 * Posisi byte tag tanggal diambil dari [ExifInterface.getAttributeRange],
 * lalu ditimpa dengan teks yang panjangnya sama:
 * - `DateTimeOriginal` (+ `DateTimeDigitized` bila ada): `yyyy:MM:dd HH:mm:ss`
 * - `OffsetTimeOriginal` (+ `OffsetTimeDigitized` bila ada): `+07:00`
 *
 * `OffsetTimeOriginal` wajib ada: tanpanya pemindai Android menebak zona
 * waktu dari waktu GPS / waktu ubah file, yang tidak lagi cocok dengan
 * tanggal baru → `DATE_TAKEN` kosong.
 */
object HeicDatePatcher {
    private class Slot(val tag: String, val offset: Long, val text: String)

    fun patch(fd: FileDescriptor, millis: Long): Boolean {
        val tz = TimeZone.getDefault()
        val date = SimpleDateFormat("yyyy:MM:dd HH:mm:ss", Locale.US).apply {
            timeZone = tz
        }.format(Date(millis))
        val offsetMinutes = tz.getOffset(millis) / 60000
        val sign = if (offsetMinutes < 0) "-" else "+"
        val abs = kotlin.math.abs(offsetMinutes)
        val offset = String.format(Locale.US, "%s%02d:%02d", sign, abs / 60, abs % 60)

        val exif = ExifInterface(fd)
        val slots = mutableListOf<Slot>()

        /** Tag ASCII [tag] dengan isi [text] + NUL; null bila tidak cocok. */
        fun slot(tag: String, text: String): Slot? {
            val current = exif.getAttribute(tag) ?: return null
            val range = try {
                exif.getAttributeRange(tag)
            } catch (e: Exception) {
                Log.w(TAG, "heic: range $tag gagal", e)
                null
            } ?: return null
            val (start, length) = range[0] to range[1]
            if (length != (text.length + 1).toLong() || current.length != text.length) {
                Log.i(TAG, "heic: $tag panjang tidak cocok ($length, '$current')")
                return null
            }
            // Pastikan posisi benar: byte di file = nilai yang dibaca.
            val onDisk = ByteArray(text.length)
            if (!preadFully(fd, onDisk, start) ||
                String(onDisk, Charsets.US_ASCII) != current
            ) {
                Log.w(TAG, "heic: isi di posisi $tag tidak cocok")
                return null
            }
            return Slot(tag, start, text)
        }

        slots += slot(ExifInterface.TAG_DATETIME_ORIGINAL, date) ?: return false
        slots += slot(ExifInterface.TAG_OFFSET_TIME_ORIGINAL, offset) ?: return false
        // Opsional: ikut diganti bila ada dan cocok.
        slot(ExifInterface.TAG_DATETIME_DIGITIZED, date)?.let { slots += it }
        slot(ExifInterface.TAG_OFFSET_TIME_DIGITIZED, offset)?.let { slots += it }

        for (s in slots) {
            pwriteFully(fd, s.text.toByteArray(Charsets.US_ASCII), s.offset)
        }
        Log.i(TAG, "heic: ${slots.size} tag ditulis")
        return true
    }
}
