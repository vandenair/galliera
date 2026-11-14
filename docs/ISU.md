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

### ISU-002 — Preview trim GIF lama loading

- **Jenis:** Alur / Performa · **Status:** Terbuka
- **Gejala:** layar trim di editor GIF menunggu loading sebelum preview
  tampil.
- **Penyebab:** belum diselidiki.
- **Usulan:** ukur dulu bagian yang lambat (ekstrak frame vs. render
  preview); terkait backlog "preview GIF instan 3 mode" di PRD.

---

## Selesai

(belum ada)
