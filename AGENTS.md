# Galliera — konteks & aturan proyek (AGENTS.md)

Galliera adalah aplikasi galeri **Android** (Flutter, tanpa backend) yang meminjam pola UX Samsung One UI Gallery (sebagai referensi, bukan tiruan) dan menambahkan alat video presisi: screenshot frame, GIF kualitas tinggi, scrub per frame, keranjang klip lintas video, serta ekspor "mentahan" ke editor seperti CapCut.

Bahasa UI: **Indonesia**. Bahasa komentar kode: Indonesia boleh.

## Dokumen wajib dibaca sebelum mengerjakan fitur

- `docs/PRD.md` — fitur, kriteria selesai, fase, asumsi.
- `docs/DESIGN.md` — design system (MD3 skeleton + skin minimalis), token warna, tipe, spasi, bentuk, ikon, dan pemetaan ke Flutter.
- `docs/ISU.md` — isu yang ditunda (performa, fungsi belum jalan, alur yang perlu ditingkatkan). Masalah yang ditemukan di tengah fase dicatat di sini, lalu diselesaikan setelah fase selesai. Fitur baru tetap masuk backlog PRD.

Jika permintaan bertentangan dengan dokumen di atas, tanyakan dulu sebelum mengubah arah.

## Stack

- Flutter (SDK ^3.10), Material 3, `ThemeMode.system`.
- Font **Plus Jakarta Sans** (`assets/fonts/plus-jakarta-sans/`).
- Ikon `material_symbols_icons` (Rounded, `weight: 500` default / `600` aksi utama, `opticalSize: 24`, `fill: 0` nonaktif → `1` aktif). Catatan: jangan mengubah ikon khusus yang diminta tetap (favorit, kamera, screenshot, GIF, klip, video, plus, search).
- `photo_manager` (akses media), `media_kit` + `media_kit_video` (pemutar), `ffmpeg_kit_flutter_new_min_gpl` (GIF/klip cepat/thumbnail video), `Media3 Transformer` (klip presisi di Android native), `path_provider`, `permission_handler`, `shared_preferences`, `reorderable_grid`, `screen_brightness`, `flutter_volume_controller`.
- Database lokal: `sqflite` (`galliera.db` **v12**, 17 tabel, 8 indeks, migrasi idempoten `IF NOT EXISTS` + backup `.db` pra-migrasi otomatis di `pre_migration_backups/`).
- **Rust native (`rust/galliera_core`, ABI `v3`)**: diintegrasikan lewat `dart:ffi` + `ffi: ^2.1.3` + `cargo-ndk` (`scripts/build_rust_android.ps1` → `android/app/src/main/jniLibs/arm64-v8a/libgalliera_core.so`, toolchain Windows host `stable-x86_64-pc-windows-gnu`, NDK `28.2.13676358`).
  - Fitur aktif: engine thumbnail paralel (`image`, `fast_image_resize`, `rayon`), analyzer luma/black-bar letterbox (`FrameMetrics`) untuk `VideoThumbs` & Fase 6, **`I3a-core`** mesin GIF streaming 2-pass (`gif`, `color_quant`, delta transparency + sub-rect crop, dukungan matriks warna 4×5 & bar sinematik) & olah gambar SIMD (`image_ops.rs`), serta **`I3b-core`** analisis visual paralel (`dHash`/`pHash` 64-bit + *Variance of Laplacian*, *fault-tolerant* per file) di `media_analysis.rs`.
- State: `ChangeNotifier` (`GalleryController` + store lokal per fitur). Jangan menambah Riverpod/Bloc tanpa diminta.
- Platform: hanya Android (`minSdk = 24`). Jangan menambah kode untuk iOS/web/desktop.

## Struktur

```
lib/
  app.dart, main.dart
  core/theme/app_theme.dart          ← terjemahan token DESIGN.md (Plus Jakarta Sans, MD3)
  data/
    gallery_controller.dart          ← state + cache-first bootstrap + smart resume
    gallery_repository.dart          ← wrapper PhotoManager (pageSize 240)
    local_db.dart                    ← galliera.db v12 (idempoten + pre-migration backup)
    media_index_cache.dart           ← cache metadata 240 item terbaru di SQLite
    thumb_disk_cache.dart            ← cache disk grid_thumbs_v1 (maks 5000, Image.file sinkron)
    thumb_prewarmer.dart             ← idle pre-warmer latar belakang via Rust
    rust_bridge.dart                 ← bridge FFI lazy ke libgalliera_core.so (Isolate.run)
    media_kit_init.dart              ← lazy init MediaKit (bukan di main())
    backup_service.dart              ← backup/restore JSON v1 via SAF + Auto Backup Android
    clip_basket_store.dart           ← keranjang klip lintas video (Fase 7)
    watch_progress_store.dart        ← progres tonton video >= 3 menit (Fase 8)
    album_sort_store.dart            ← urutan natural/manual per album (Fase 8)
    cinematic_store.dart             ← segmen Mode Sinematik (Fase 6)
    color_preset_store.dart          ← preset warna kustom lintas foto/video (F9d-xmf)
    video_thumbs.dart                ← thumbnail pintar video (luma via Rust)
    media_tools.dart                 ← FFmpeg helper
  models/date_section.dart
  widgets/asset_tile.dart            ← ThumbnailCache + Image.file sinkron + ThumbLoadQueue LIFO
  features/
    shell/                           ← 4 tab floating bar: Gambar, Album, Studio, Jelajah
    pictures|albums|studio|explore/  ← Cerita berada di dalam tab Jelajah
    viewer|clip|gif|settings|...
  player/widgets/custom_video_control.dart  ← kontrol video, screenshot, Quick Mark In/Out
rust/galliera_core/                  ← crate Rust (cdylib + rlib)
scripts/build_rust_android.ps1       ← skrip build .so Android via cargo-ndk
```

Fitur baru: satu folder per fitur di `lib/features/<nama>/`; servis non-UI di `lib/data/` atau `lib/editor/services/`.

## Aturan performa & stabilitas (JANGAN dilanggar)

1. Tile grid **wajib** `key: ValueKey(asset.id)` + `findChildIndexCallback` O(1), tanpa `LayoutBuilder` per tile.
2. Change listener PhotoManager **wajib di-debounce** (±1 detik) dan refresh-nya `silent` (tanpa status loading). `refreshOnResume()` wajib melakukan *dirty check* ringan sebelum query penuh.
3. **Cache-first cold start**: jalankan `GalleryController.bootstrap()` lebih dulu sebelum store DB sekunder (agar `media_cache` tidak mengantre di executor tunggal `sqflite`). Selalu jaga guard `_controller.hasAccess` sebelum memanggil query platform (cover Favorit, album virtual, Sampah).
4. **Thumbnail grid**: gunakan `Image.file` sinkron dari `ThumbDiskCache.cachedFileSync(key)`, antrean LIFO terbatas dengan slot terpisah foto/video (`ThumbLoadQueue`: maks 6 paralel, maks 2 video, tidak membuang tile aktif saat penuh), serta `Scrollable.recommendDeferredLoadingForContext` untuk menunda fallback MediaStore saat fling cepat.
5. **Lazy init `MediaKit`**: jangan memanggil `MediaKit.ensureInitialized()` di `main()`; panggil `ensureMediaKitInitialized()` tepat saat pemutar video pertama dibuat.
6. Setiap `Player` media_kit **wajib** `dispose()`; video yang tidak aktif di PageView atau saat app `inactive`/`paused` wajib `pause()` + flush `watch_progress`.
7. **Resume seek `media_kit`**: selalu gunakan `Media(file.path, start: resume)` daripada memanggil `seek()` tepat setelah `open(..., play: false)`.
8. **Lifecycle anti-kill & 90/120Hz**: `MainActivity.kt` meminta mode refresh rate tertinggi; `app.dart` membatasi `imageCache` (`600` item / `110 MB` foreground), memangkas `imageCache` & `ThumbnailCache`, dan memanggil `ThumbPrewarmer.pause()` saat `paused`/`hidden`.
9. Gambar besar untuk preview kecil di-decode dengan `cacheWidth`/`cacheHeight`. Jangan decode resolusi penuh untuk thumbnail.
10. Simpan ke galeri di background (`unawaited`), jangan menahan UI thread.
11. `StreamBuilder` atas state player pakai `initialData` dari `player.state`.
12. Proses berat (FFmpeg, render kolase, batch Rust) jangan di main isolate; gunakan `Isolate.run` / background service dengan progres + tombol Batal bila interaktif.

## Aturan UX

- Tidak ada popup/snackbar sukses. Konfirmasi simpan = thumbnail berborder putih di kiri bawah (pola screenshot yang sudah ada).
- Snackbar hanya untuk error atau aksi yang bisa diurungkan ("Urungkan"). Pada Material 3, `SnackBar` dengan `SnackBarAction` default `persist: true` (tidak hilang otomatis) → selalu set `persist: false` atau gunakan overlay pill in-player.
- Viewer = mode preview untuk foto dan video: video tampil sebagai gambar diam + tombol ▶ di tengah; bar atas (kembali, judul) dan bar bawah (ikon aksi: Favorit, Tag, Info, lalu Edit/Bagikan/Hapus sesuai fasenya). Tap gambar = sembunyikan/tampilkan bar.
- Setelah ▶ diketuk: pemutar layar penuh, kontrol tersembunyi; muncul saat di-tap. Kembali dari pemutar = kembali ke preview item yang sama (frame posisi terakhir), bukan keluar viewer.
- Ganti item dengan swipe (tidak ada tombol prev/next). Cakupan swipe = daftar asal (Gambar + filter aktif, atau satu album), tidak meluber ke konten lain.
- Aksi destruktif: konfirmasi + bisa diurungkan.
- Target sentuh minimal 48dp; ikon tombol wajib punya `tooltip`/semantics.

## Konvensi jalur & fase

- **Fitur (Fase angka: `1, 2, 3, …`)** — fitur baru yang terlihat pengguna.
- **Infrastruktur (`I<n>`, mulai `I1`)** — pondasi yang melindungi data atau dibutuhkan fitur lain tanpa fitur baru yang terlihat (backup, migrasi DB, service render, izin, crash log). Boleh menyela antrean kapan saja jika melindungi data atau menjadi syarat fase berikutnya.
- **Review (`R<n>`, berurutan melanjutkan yang sudah ada: `R1–R5` selesai → berikutnya `R6`)** — performa, bug, poles UI, aksesibilitas, review pemilik; tanpa fitur baru. Setiap entri mencatat fase yang direview.
- **Sufiks tag cakupan** (pendamping jalur `F/I/R`; berlaku mulai `F9` ke depan, riwayat lama tidak dinomori ulang):
  - `-gvf` (*General Video Feature*): pemutar video, preview video, playback, subtitle, aksi harian video.
  - `-gpf` (*General Photo Feature*): viewer/preview foto, zoom, EXIF/info, aksi harian foto.
  - `-tsf` (*Targeted Studio Feature*): ruang kerja editor/studio (Editor Video CapCut Lite, Editor Foto 5a, Pembuat GIF, Editor Kolase, Studio).
  - `-lib` (*Library & Organization*): tab Gambar, Album, Album Virtual, Grup, Tag `#`, Search, Maraton sorting, Sampah, Pembersih.
  - `-core` (*Core / Platform / Data*): `galliera.db`, Backup I1, Kotlin channel, enkripsi Rust, performa platform lintas-layar.
  - `-xmf` (*Cross-Media Feature*): fitur yang sengaja menyinkronkan >1 ruang kerja (mis. Editor Foto ↔ Pemutar Video).
- **Aturan urutan:** satu sub-tahap fokus pada satu tag (urutan standar: `-core` → `-lib` → `-gpf`/`-gvf` → `-tsf` → `-xmf`). Wajib uji HP + commit + `SYNC NOTEBOOK` sebelum pindah ke tag berikutnya.
- Riwayat fase lama tidak dinomori ulang.

## Posisi proyek saat ini

- **Selesai & ter-commit di `master` (`origin` = `https://github.com/vandenair/galliera.git`):**
  - Fase 1–5 (dasar galeri, album virtual, grup, tag, edit foto, klip, GIF, kolase, sampah)
  - `I1` — Backup kurasi lokal (Android Auto Backup + SAF JSON v1)
  - `I2` — Audit migrasi DB idempoten + backup `.db` pra-migrasi
  - Fase 7 — Alur Checkout Klip (`clip_basket` + Quick Mark In/Out)
  - Navigasi 4 Tab (`Gambar`, `Album`, `Studio`, `Jelajah`) & Polish MD3 (`Plus Jakarta Sans`)
  - Fase 8 — Maraton Album (`watch_progress`, `album_sort_prefs`, `album_item_order`, Lanjut Tonton)
  - Selipan 1A–1B — 90/120Hz, anti-kill lifecycle, smart resume, cache-first cold start (`media_cache` DB v11), `ThumbDiskCache`, lazy `MediaKit`, antrean LIFO
  - Selipan 2A–2C — Crate Rust `galliera_core`, parallel thumbnail engine + `ThumbPrewarmer`, `Image.file` sinkron, pixel/black-bar analyzer (`VideoThumbs` + fondasi Fase 6)
  - Fase 6 — **6A-1** Mode Sinematik (DB v8), **6A-2** Editor momen sinematik + deteksi letterbox Rust, **6B** Mode Kunci Video & Kecepatan Putar, **6C** Info teknis video / "Dipotong dari" / Ambil audio `.m4a`, **6D** Editor Video "CapCut Lite" (`zoomable_timeline`, fix `ISU-019`/`ISU-020`)
  - **R5** — Review Fase 6 (tata letak bilah atas pemutar portrait/landscape + judul 2,5 dtk, target sentuh 48 dp & reset zoom 1× Editor Video/Sinematik, perbaikan & optimasi performa filter tanggal album)
  - **F9** — **F9a** Menu `⋮` utilitas harian, **`F9b-gvf`** Filter Warna Pemutar GPU (`ColorFiltered`) + konvensi tag cakupan, **`F9c-tsf`** Ekspor klip/GIF dengan efek filter warna (`lut3d`) / bar sinematik (`drawbox`) opsional (default polos, auto-switch Cepat→Presisi), & **`F9d-xmf`** Personal Preset Sync (`color_presets` DB v12 + Backup I1 + Editor Foto ↔ Pemutar)
  - **`R6`** — selesai penuh & lolos uji HP:
    - **`R6a-core`** — Lifecycle `imageCache` anti-putih, `warmIndexInBackground` lebih awal, `preferredRefreshRate`, & fix lint Auto Backup (`backup_rules.xml` / `data_extraction_rules.xml`)
    - **`R6b-lib`** — `imageCache` 750/128 MB, `ThumbnailCache` 1200, antrean *viewport-first*, placeholder tonal + fade-in khusus MediaStore, `cacheHeight`, `AlbumMemoryCache` LRU 8 album, feed instan `Terbaru`/`Video`, skeleton grid MD3, isolasi `gridColumnsNotifier` (tutup `ISU-011`)
    - **`R6-gvf`** — Opsi kecepatan putar `0.25×` (`0.25×`–`2×`, target sentuh 48 dp, label anti-potong, guard `setRate`)
    - **`R6-tsf`** — Audit performa & polish Editor Foto `5a` (isolasi `ListenableBuilder`, cache `ResizeImage`, batas riwayat 50 langkah, *evenOdd* overlay potong, tombol Bandingkan 48 dp, chip Atur tonal + ikon, aksesibilitas MD3)
  - **`R7`** — selesai penuh & lolos uji HP (Quick Wins hasil audit referensi, tanpa migrasi DB):
    - **`R7a-core`** — Rombak `SettingsPage` MD3 tonal, seksi **Tentang** (`galliera.db v12`), & **Penyimpanan & Cache** (`ThumbDiskCache` + `video_thumbs_v2`)
    - **`R7b-lib`** — Angkat pref grid/album/sampah ke Pengaturan, **Kelola `#Tag`**, **Detail ukuran** Mode Pilih Banyak, & **Urutkan album otomatis**
    - **`R7c-gvf`** — Angkat pref pemutar (`PlayerPrefs`: putar otomatis, Ambient, reset panduan gestur) & **Loop video default**
  - **`I3a-core`** — selesai & lolos uji HP (Mesin GIF streaming 2-pass & olah gambar SIMD Rust ABI `v2`, `GifSlidingFrameBuffer` maks 4 `ui.Image` + `Ticker` vsync, pratinjau 4K instan + ekstraksi `fast_bilinear`/`-q:v 4`, tutup `ISU-012`)
  - **`I3b-core`** — selesai & lolos uji HP (`6d4ee55`, engine `dHash`/`pHash` 64-bit & skor ketajaman paralel Rust ABI `v3`, *fault-tolerant* + `catch_unwind` per file, `PhotoSimilarityService` *complete-linkage* anti *over-chaining*)
  - **`F10b-lib`** — selesai & lolos uji HP (Pembersih Pintar *Swipe-to-Clean*: Video Besar > 200 MB, Screenshot Lama > 30 hari, Foto Mirip & Buram *on-demand* via `I3b-core`, antrean hapus *staging* `F4a`, *kept list* `SharedPreferences`, Album Virtual, *Undo* instan; plus fix *top-level* `Isolate.run` spawner di `RustBridge`)
- **Berikutnya:** **`I3c-core`** (enkripsi streaming Private Vault `F10a-lib`) → **`F10a-lib`** / **`F10c-gvf`** sesuai `docs/PRD.md`.

## Cara bekerja & aturan build/install

- Kerjakan **satu fase / satu tahap per sesi**. Mulai dengan rencana singkat (file yang diubah + langkah), tunggu persetujuan untuk perubahan besar.
- **Jangan pernah memakai `flutter run`** untuk memasang ke HP (agar `galliera.db` aman); selalu gunakan:
  `flutter build apk --debug` lalu `adb install -r build/app/outputs/flutter-apk/app-debug.apk`.
- **Selalu kabari & minta izin pengguna terlebih dahulu** sebelum menjalankan `flutter build apk --debug` atau `adb install -r` (pengguna kadang memantau chat via remote dari HP).
- **Jika mengubah kode Rust (`rust/galliera_core/`):**
  1. Awali perintah shell dengan `$env:Path = "$env:USERPROFILE\.cargo\bin;$env:Path"` bila cargo belum ada di PATH sesi baru.
  2. Jalankan `cargo test --manifest-path rust/galliera_core/Cargo.toml`.
  3. Rebuild library Android via `powershell -ExecutionPolicy Bypass -File scripts/build_rust_android.ps1` (tambah `-AllAbis` untuk release). File `.so` diabaikan di `.gitignore`.
- Setelah perubahan Dart: jalankan `flutter analyze` (harus bersih) dan `flutter test`, lalu sebutkan apa yang perlu dites manual di HP.
- Jangan mengubah file di luar cakupan tugas. Jangan hardcode path perangkat.
- Commit per fitur/tahap dengan pesan jelas.
- Perbarui `docs/PRD.md` (kolom status) saat fitur selesai.

## Aturan Sinkronisasi Notebook

Setiap kali selesai mengerjakan 1 tahap/fase atau setelah melakukan commit, selalu akhiri laporan dengan blok ringkas bertajuk **"SYNC NOTEBOOK"** berisi:
- Commit terakhir & branch
- Versi galliera.db saat ini
- Fase/task yang baru diselesaikan
- Isu yang ditutup / baru muncul
- Antrean fase/task berikutnya
