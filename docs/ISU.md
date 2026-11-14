# Isu Galliera

Daftar masalah yang **ditunda**: performa, fungsi yang belum jalan, dan alur
yang perlu ditingkatkan. Diselesaikan setelah fase berjalan selesai, bukan di
tengah fase. Fitur baru tetap dicatat di backlog `docs/PRD.md`, bukan di sini.

Format: satu bagian per isu dengan ID, jenis (Fungsi / Performa / Alur),
status (Terbuka / Dikerjakan / Selesai), gejala, penyebab (bila sudah
diketahui), dan usulan solusi. Isu yang selesai dipindah ke bagian "Selesai"
beserta commit-nya.

---

## Terbuka

### ISU-001 — Ganti tanggal video & HEIC tidak bisa di Android 11+

- **Jenis:** Fungsi · **Status:** Terbuka · **Asal:** Fase 2f (panel Info)
- **Gejala:** ganti tanggal video/HEIC/GIF di panel Info tampil snackbar
  "Tanggal file ini belum bisa diubah". Sebelum diperbaiki sebagian, foto pun
  gagal ("Gagal mengubah tanggal").
- **Penyebab:** di Android 11+ MediaProvider mengabaikan perubahan kolom
  `DATE_TAKEN` dari aplikasi biasa (diam-diam, `update` = 0 baris). Nilainya
  selalu dihitung sistem dari metadata di dalam file saat dipindai.
  `PhotoManager.editor.android.updateCreationDate` terkena masalah yang sama.
- **Sudah dilakukan (foto lolos uji HP, Fase 2f):** foto JPEG/PNG/WebP → tulis EXIF
  `DateTimeOriginal` + `OffsetTimeOriginal`, pindai ulang file
  (`MediaScannerConnection`), baca balik `DATE_TAKEN`; sukses hanya bila
  nilainya cocok. Android 7–10 masih menulis `DATE_TAKEN` langsung (belum
  dites di perangkat). Kode: `android/.../MediaEditHandler.kt` (`doSetDate`).
- **Belum:**
  - **Video:** usulan — FFmpeg `-map 0 -c copy -metadata creation_time=…`
    ke file sementara, lalu salin balik ke file asli lewat file descriptor
    `rw` (ID MediaStore tetap → favorit & tag aman), pindai ulang. Perlu
    progres + Batal dan cadangan sementara agar file tidak rusak bila proses
    terputus saat menyalin balik.
  - **HEIC:** ExifInterface tidak bisa menulis HEIC. Perlu cari pustaka
    lain, atau tombol ✎ Tanggal disembunyikan untuk HEIC.
  - **GIF:** tidak punya metadata tanggal → kemungkinan tidak didukung
    (sembunyikan ✎).
  - Pertimbangkan menyembunyikan ✎ Tanggal untuk format yang tidak didukung
    alih-alih menampilkan snackbar setelah dipilih.

### ISU-003 — Hot restart (debug) membuat aplikasi crash

- **Jenis:** Alur (pengembangan) · **Status:** Terbuka · **Prioritas:** rendah
- **Gejala:** saat `R` (hot restart) di `flutter run`, aplikasi tertutup dan
  koneksi debug putus ("Lost connection to device").
- **Penyebab (dari logcat 14 Nov 2026):** native abort
  `runtime_entry.cc: Callback invoked after it has been deleted`, salah satunya
  di thread `mpv/mpv core`. Hot restart membuang isolate Dart tanpa
  `dispose()`, sementara instance mpv (media_kit) masih hidup dan memanggil
  callback FFI yang sudah dihapus. Tidak terjadi di pemakaian normal.
- **Sementara:** pakai hot reload (`r`); untuk restart, hentikan lalu
  `flutter run` ulang.
- **Usulan:** cek apakah versi media_kit lebih baru menangani hot restart;
  bila tidak, biarkan (khusus debug).

---

## Selesai

### ISU-002 — Preview trim GIF lama loading

- **Jenis:** Alur / Performa · **Status:** Selesai (pemolesan GIF, 14 Nov 2026)
- **Gejala:** layar trim di editor GIF menunggu loading sebelum preview
  tampil.
- **Penyebab:** FFmpeg (ffmpeg-kit) men-decode video di CPU — video 4K
  ±15 detik per preview — dan preview GIF dirender ulang tiap ganti
  mode/rentang.
- **Solusi:** decoder hardware MediaCodec + frame jendela 6 detik diambil
  sekali (1,6–2 detik), preview diputar dari frame di Flutter, GIF akhir
  dirender dari frame yang sama. Detail: PRD "Pemolesan — GIF".
