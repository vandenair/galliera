# Galliera — konteks untuk Claude Code

Galliera adalah aplikasi galeri **Android** (Flutter, tanpa backend) yang meminjam pola UX Samsung One UI Gallery (sebagai referensi, bukan tiruan) dan menambahkan alat video presisi: screenshot frame, GIF kualitas tinggi, scrub per frame, serta ekspor "mentahan" ke editor seperti CapCut.

Bahasa UI: **Indonesia**. Bahasa komentar kode: Indonesia boleh.

## Dokumen wajib dibaca sebelum mengerjakan fitur

- `docs/PRD.md` — fitur, kriteria selesai, fase, asumsi.
- `docs/DESIGN.md` — design system (MD3 skeleton + skin minimalis), token warna, tipe, spasi, bentuk, ikon, dan pemetaan ke Flutter.
- `docs/ISU.md` — isu yang ditunda (performa, fungsi belum jalan, alur yang perlu ditingkatkan). Masalah yang ditemukan di tengah fase dicatat di sini, lalu diselesaikan setelah fase selesai. Fitur baru tetap masuk backlog PRD.

Jika permintaan bertentangan dengan dokumen di atas, tanyakan dulu sebelum mengubah arah.

## Stack

- Flutter (SDK ^3.10), Material 3, `ThemeMode.system`. Font Poppins (bundel `assets/fonts`), ikon `material_symbols_icons` (Rounded).
- `photo_manager` (akses media), `media_kit` + `media_kit_video` (pemutar), `ffmpeg_kit_flutter_new_min_gpl` (GIF/klip), `path_provider`, `permission_handler`.
- State: `ChangeNotifier` (`GalleryController`). Jangan menambah Riverpod/Bloc tanpa diminta.
- Platform: hanya Android. Jangan menambah kode untuk iOS/web/desktop.

## Struktur

```
lib/
  app.dart, main.dart
  core/theme/app_theme.dart      ← terjemahan token DESIGN.md
  data/gallery_controller.dart   ← state + debounce change listener
  data/gallery_repository.dart   ← wrapper PhotoManager (pageSize 120)
  data/media_tools.dart          ← FFmpeg helper
  models/date_section.dart
  widgets/asset_tile.dart
  features/shell|pictures|albums|stories|viewer/
  player/widgets/custom_video_control.dart  ← kontrol video, screenshot, GifEditorPage
```

Fitur baru: satu folder per fitur di `lib/features/<nama>/`; servis non-UI di `lib/data/` atau `lib/editor/services/`.

## Aturan performa (JANGAN dilanggar — semuanya hasil perbaikan bug nyata)

1. Tile grid **wajib** `key: ValueKey(asset.id)` + `findChildIndexCallback`, agar thumbnail tidak di-decode ulang saat list bergeser.
2. Change listener PhotoManager **wajib di-debounce** (±1 detik) dan refresh-nya `silent` (tanpa status loading). Menyimpan file (screenshot, GIF, kolase) memicu listener ini.
3. Setiap `Player` media_kit **wajib** `dispose()`; video yang tidak aktif di PageView di-`pause()` lewat `didUpdateWidget`.
4. Gambar besar untuk preview kecil di-decode dengan `cacheWidth`/`cacheHeight`. Jangan decode resolusi penuh untuk thumbnail.
5. Simpan ke galeri di background (`unawaited`), jangan menahan UI thread.
6. `StreamBuilder` atas state player pakai `initialData` dari `player.state`.
7. Proses berat (FFmpeg, render kolase) jangan di main isolate bila bisa; tampilkan progres + tombol Batal.

## Aturan UX

- Tidak ada popup/snackbar sukses. Konfirmasi simpan = thumbnail berborder putih di kiri bawah (pola screenshot yang sudah ada).
- Snackbar hanya untuk error atau aksi yang bisa diurungkan ("Urungkan").
- Viewer = mode preview untuk foto dan video: video tampil sebagai gambar diam + tombol ▶ di tengah; bar atas (kembali, judul) dan bar bawah (ikon aksi: Favorit, Tag, Info, lalu Edit/Bagikan/Hapus sesuai fasenya). Tap gambar = sembunyikan/tampilkan bar.
- Setelah ▶ diketuk: pemutar layar penuh, kontrol tersembunyi; muncul saat di-tap. Kembali dari pemutar = kembali ke preview item yang sama (frame posisi terakhir), bukan keluar viewer.
- Ganti item dengan swipe (tidak ada tombol prev/next). Cakupan swipe = daftar asal (Gambar + filter aktif, atau satu album), tidak meluber ke konten lain.
- Aksi destruktif: konfirmasi + bisa diurungkan.
- Target sentuh minimal 48dp; ikon tombol wajib punya `tooltip`/semantics.

## Konvensi jalur & fase

- **Fitur (Fase angka: `1, 2, 3, …`)** — fitur baru yang terlihat pengguna.
- **Infrastruktur (`I<n>`, mulai `I1`)** — pondasi yang melindungi data atau dibutuhkan fitur lain tanpa fitur baru yang terlihat (backup, migrasi DB, service render, izin, crash log). Boleh menyela antrean kapan saja jika melindungi data atau menjadi syarat fase berikutnya.
- **Review (`R<n>`, berurutan melanjutkan yang sudah ada: `R1–R4` selesai → berikutnya `R5`)** — performa, bug, poles UI, aksesibilitas, review pemilik; tanpa fitur baru. Setiap entri mencatat fase yang direview (mis. `R5 — review Fase 6`).
- Riwayat fase lama tidak dinomori ulang.

## Cara bekerja

- Kerjakan **satu fase / satu fitur per sesi**. Mulai dengan rencana singkat (file yang diubah + langkah), tunggu persetujuan untuk perubahan besar.
- Setelah perubahan: jalankan `flutter analyze` (harus bersih) dan sebutkan apa yang perlu dites manual di HP.
- Jangan mengubah file di luar cakupan tugas. Jangan hardcode path perangkat.
- Commit per fitur dengan pesan jelas (bila repo git sudah ada).
- Perbarui `docs/PRD.md` (kolom status) saat fitur selesai.
