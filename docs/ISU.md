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

### Audit P0 — pemolesan (15 Nov 2026)

Audit statis per layar (Gambar, Album, viewer, pemutar, GIF, Info, Tag, mode
pilih) terhadap aturan CLAUDE.md, DESIGN.md, status kosong/gagal/izin, mode
gelap, dan font besar. Prioritas: **Tinggi** = rusak/terasa setiap hari,
**Sedang** = terasa di kasus tertentu, **Rendah** = rapikan. Angka ukur HP
ditambahkan setelah sesi ukur (lihat ISU-010 s.d. ISU-012).

Yang sudah sesuai: semua `IconButton` punya `tooltip` (24/24); tile grid
memakai `ValueKey` + `findChildIndexCallback`; change listener di-debounce
1 detik + `silent`; `Player` di-`dispose()` dan dijeda lewat
`didUpdateWidget`; `StreamBuilder` pemutar memakai `initialData`; simpan
screenshot/GIF `unawaited`; snackbar hanya untuk gagal/Urungkan;
`flutter analyze` bersih.

**Hasil ukur HP (15 Nov 2026, `flutter run --profile`, Impeller/Vulkan):**

| Skenario | Frame > 16,7 ms | Memori (PSS) | Catatan |
| --- | --- | --- | --- |
| A scroll Gambar | ±2% (puncak 6%) | 200–290 MB | mulus → ISU-011 Rendah |
| B swipe foto | 4–6%, raster maks 52 ms | +90 MB (foto kamera) | ISU-010 Tinggi |
| C video 4K + kontrol | 0–1% | +140 MB (decoder mpv) | mulus |
| D editor GIF 4K | 0–3% | puncak 571 MB, sesaat | ISU-012 Rendah |

- Galliera berjalan di **60 Hz** walau layar HP 90 Hz (SurfaceFlinger: mode
  60 fps saat aplikasi aktif) — kemungkinan kebijakan Huawei untuk aplikasi
  pihak ketiga. Dicatat sebagai ISU-017 (Rendah).
- Tidak ada kebocoran: keluar viewer → memori kembali ±210–295 MB.

**Rencana ukur HP (sudah dijalankan, hasil di atas):**

- Aplikasi terpasang = build debug → angka jank tidak bermakna. Ukur dengan
  `flutter run --profile`.
- `dumpsys gfxinfo` hanya pembanding kasar (frame Flutter digambar di
  surface sendiri). Ukuran utama: pencatat frame **sementara** di `main.dart`
  (`SchedulerBinding.addTimingsCallback`, tiap 2 detik ke logcat: jumlah
  frame, p90 build/raster, % frame > 16 ms) — tidak di-commit, dihapus
  setelah ukur. Perlu persetujuan pemilik sebelum dipasang.
- Per skenario: `dumpsys gfxinfo com.example.galliera reset` → aksi → baca
  gfxinfo; `dumpsys meminfo com.example.galliera` sebelum/sesudah.
  Rekam log dulu (`adb logcat -G 16M` + capture background).
- Skenario (pemilik melakukan satu per satu setelah aba-aba):
  - **A** scroll cepat Gambar ±10 detik sampai jauh (beberapa loadMore) →
    ISU-011.
  - **B** swipe 10 foto besar di viewer → ISU-010.
  - **C** buka video, ▶, munculkan kontrol, geser seek bar → ISU-013.
  - **D** buka editor GIF pada video 4K → ISU-012.

**Usulan sub-sesi (menunggu persetujuan + keluhan tambahan pemilik):**

- **P1 Performa — selesai 15 Nov 2026:** ISU-010 + ISU-004 (lihat bagian
  Selesai). ISU-011, ISU-012, ISU-017 Rendah — dikerjakan bila waktu cukup.
- **P2 — selesai 16 Nov 2026:** ISU-001 (tanggal video/HEIC).
- **P3 Alur:** dipecah — **P3a selesai 16 Nov 2026** (ISU-005, 006, 014);
  **P3b selesai 16 Nov 2026** (ISU-009, 008); **P3c selesai 16 Nov
  2026** (ISU-013). **P3 selesai.**
- **P4 Tampilan — selesai 16 Nov 2026:** ISU-007, 015, 016.
- **Pemolesan ditutup 16 Nov 2026** (keputusan pemilik): lanjut Fase 4–5.
- **Review tampilan & alur versi pemilik** dipindah ke **setelah Fase 5**
  (tahap peningkatan); keluhan dicatat sebagai ISU baru saat itu.

### ISU-011 — Grid Gambar dibangun ulang penuh tiap notifikasi controller

- **Jenis:** Performa · **Prioritas:** Sedang · **Status:** Selesai (`R6b-lib`, lolos uji HP)
- **Penyebab:** `ListenableBuilder(controller)` membungkus seluruh grid; tiap
  `notifyListeners` (loadMore 2×/halaman, ringkasan album, ketik cari, ganti
  kolom) menghitung ulang `GalleryGrouping.byDay` untuk semua item, peta
  index, dan `selection.universe` (O(n)). `findChildIndexCallback` di Gambar
  memakai `indexWhere` (O(n) per tile; isi album sudah memakai peta).
  `AlbumDetailPage` ikut dibangun ulang tiap notifikasi controller hanya demi
  `gridColumns`.
- **Solusi (`R6b-lib`):** memo hasil pengelompokan + `assetIndex` +
  `selection.universe` + peta id → index per section (`findChildIndexCallback`
  O(1)); isolasi `gridColumnsNotifier` & `albumGroupingNotifier` tanpa
  `notifyListeners()` global; `cacheWidth` (`160..256`) + `cacheHeight`
  untuk foto vertikal ekstrem; `cacheExtent` 1000/900; antrean
  *viewport-first*; `AlbumMemoryCache` LRU 8 album + skeleton MD3.

### ISU-017 — Aplikasi berjalan 60 Hz di layar 90 Hz

- **Jenis:** Performa · **Prioritas:** Rendah · **Status:** Terbuka (dipantau OEM)
- **Gejala (ukur 15 Nov 2026):** ±115–120 frame per 2 detik saat scroll;
  SurfaceFlinger menunjukkan mode 60 fps walau mode 90 Hz tersedia dan
  dipakai sistem.
- **Pembaruan (uji HP release ARM64 `R6a-core`, 24 Des 2026):**
  `MainActivity.kt` kini menyetel `preferredDisplayModeId` **dan**
  `preferredRefreshRate = bestMode.refreshRate` pada `window.attributes` di
  `onCreate` & `onResume`. Pada uji HP di perangkat, scroll pelan–sedang
  sudah terasa lancar; pembatasan ROM/whitelist OEM pada aplikasi pihak
  ketiga tetap dipantau (sisa *fling* cepat ditangani di `R6b-lib`).

---

### ISU-018 — Tombol "Edit" di share sheet → "tidak menemukan…"

- **Jenis:** Alur · **Status:** Terbuka · **Prioritas:** rendah
- **Gejala (uji HP 20 Nov 2026, Fase 5c):** share sheet sistem menampilkan
  tombol "Edit"; diketuk → kembali ke Galliera (halaman Semua) dengan pesan
  "tidak menemukan…".
- **Penyebab (dugaan):** tombol itu bawaan share sheet EMUI, bukan dari
  Galliera. Ia mengirim `ACTION_EDIT` ke editor bawaan sistem
  (`com.huawei.photos`, `SinglePhotoActivity`), yang gagal membuka URI dari
  aplikasi yang berjalan di user 10. Tombol ini tidak bisa disembunyikan
  lewat API chooser.
- **Usulan:** tinjau di 5a: Galliera mendaftarkan `ACTION_EDIT` sendiri
  (editor foto 5a) sehingga bisa jadi pilihan editor; cek ulang apakah
  pesan berasal dari Huawei Gallery (logcat saat tombol diketuk).

### ISU-019 — Potong klip: preview kadang tidak ikut handle; loading saat putar

- **Jenis:** Alur / Performa · **Status:** Selesai (Tahap 6D, lolos uji HP) · **Prioritas:** sedang
- **Gejala (uji HP 20 Nov 2026, 5b bagian 1):** saat handle trimmer
  digeser, frame preview umumnya ikut berubah, tapi sesekali tidak berubah;
  ketuk putar sesudahnya sempat loading. Kemungkinan saat handle digeser
  sangat cepat.
- **Penyebab (dugaan):** seek berantai media_kit (`_requestSeek`) — seek
  terakhir bisa tertinggal/terlewat saat target berubah cepat, dan mpv
  masih men-decode dari keyframe (video panjang/4K) saat putar diminta.
- **Usulan:** pastikan seek terakhir selalu dijalankan setelah drag selesai
  (`onChangeEnd` → seek final); saat drag cepat tampilkan frame strip
  terdekat dulu, lalu frame tepat setelah seek selesai; ukur waktu seek di
  video 4K.

### ISU-020 — Potong klip: tampilan mirip editor GIF, alur kurang

- **Jenis:** Alur · **Status:** Selesai (Tahap 6D, lolos uji HP) · **Prioritas:** sedang
- **Masukan pemilik (20 Nov 2026):** tampilan editor klip mirip editor GIF
  dan alurnya kurang; tidak menghalangi 5b, diperbaiki ke depan (bahas di
  review pemilik, baris R PRD).
- **Usulan:** rancang ulang bersama review R (mis. trimmer bisa di-zoom
  untuk video panjang, scrub langsung di preview, alur simpan → kirim).

### ISU-023 — Pratinjau slider Bayangan & Ketajaman di Editor Foto tampak tidak berefek

- **Jenis:** Fungsi / Alur · **Status:** Terbuka (target: QA & UI/UX Polish pra-refaktor Editor Foto/Video) · **Prioritas:** sedang
- **Gejala (uji HP 29 Des 2026, `F13c-tsf`):** menggeser slider **Bayangan** dan **Ketajaman** di tab *Atur* Editor Foto terasa tidak menghasilkan perubahan yang jelas pada pratinjau layar.
- **Penyebab (dugaan):** pratinjau piksel saat ini mengandalkan decode ulang `ui.instantiateImageCodec(..., targetWidth: 720)` + `Isolate.run` dengan throttle `90 ms`, serta bobot *unsharp mask* 3×3 di resolusi kecil 720 px terlalu halus dibanding hasil ekspor penuh (`PhotoRenderHandler.kt`).
- **Usulan:** selaraskan pemetaan pratinjau *real-time* (atau *shader*/LUT ringan & kalibrasi *sharpen radius/amount* untuk skala preview) sekaligus evaluasi ulang alur tab *Atur* bersama referensi editor foto pemilik.

### ISU-024 — Pratinjau Mosaik di Editor Foto masih tampak seperti overlay kuas/kotak pola

- **Jenis:** Alur / Tampilan · **Status:** Terbuka (target: QA & UI/UX Polish pra-refaktor Editor Foto/Video) · **Prioritas:** sedang
- **Gejala (uji HP 29 Des 2026, `F13c-tsf`):** pada mode **Mosaik**, pratinjau di layar terasa seperti menggambar kuas/kotak pola di atas gambar alih-alih memburamkan/mem-pikselasi piksel asli foto.
- **Penyebab:** lapisan pratinjau `PhotoAdvancedOverlay` masih memakai `BackdropFilter` blur + `_PixelGridOverlayPainter` semi-transparan sebagai aproksimasi, belum memakai *true pixelate* dari piksel foto asli seperti yang sudah diterapkan di ekspor native `PhotoRenderHandler.kt`.
- **Usulan:** render bitmap *pixelate* asli (downscale + nearest-neighbor upscale sekali per kekuatan) pada pratinjau lalu *clip* ke path goresan/kotak sehingga tampilan layar 1:1 dengan hasil ekspor.

### ISU-025 — Coretan di Editor Foto: sentuhan pertama jadi titik, sentuhan kedua baru mulus

- **Jenis:** Fungsi / Alur · **Status:** Terbuka (target: QA & UI/UX Polish pra-refaktor Editor Foto/Video) · **Prioritas:** sedang
- **Gejala (uji HP 29 Des 2026, `F13c-tsf`):** saat menggambar **Coretan**, sentuhan pertama hanya menghasilkan titik meski jari digerakkan; baru pada sentuhan kedua garis tergambar mulus.
- **Penyebab (dugaan):** bentrok *gesture arena* / *rebuild* pada sentuhan pertama saat `GestureDetector` menggambar aktif di dalam `PhotoAdvancedOverlay`, sehingga `onPanCancel` sempat memutus goresan pertama sebelum `onPanUpdate` berjalan.
- **Usulan:** isolasi state goresan aktif ke `ValueNotifier` / `Listener` pointer mentah (bebas arena & tanpa *rebuild* parent `PhotoEditorPage` di awal drag) agar goresan pertama langsung mulus 100%.

### ISU-026 — Tata letak Studio Editor Video Multi-Klip saat orientasi landscape kurang optimal

- **Jenis:** Alur / Tampilan · **Status:** Terbuka (target: QA & UI/UX Polish) · **Prioritas:** sedang
- **Gejala (uji HP 29 Des 2026, `F13e-1-tsf`):** saat perangkat diputar ke orientasi *landscape*, proporsi area pratinjau, timeline, dan bilah alat bawah di `StudioMultiClipPage` belum tertata optimal.
- **Usulan:** evaluasi ulang tata letak responsif *landscape* (mis. panel samping atau tinggi timeline/bar ringkas) bersama fase QA & UI/UX polish pasca-`F13`.

### ISU-027 — Tampilan trimmer/timeline Studio Multi-Klip terlalu zoom besar & kontrol zoom 1×–4× belum berpengaruh

- **Jenis:** Fungsi / Tampilan · **Status:** Terbuka (target: QA & UI/UX Polish) · **Prioritas:** sedang
- **Gejala (uji HP 29 Des 2026, `F13e-1-tsf`):** tampilan awal timeline di Studio Multi-Klip tampak terlalu besar dan tombol zoom `1×–4×` belum terasa mengubah skala tampilan sebagaimana mestinya.
- **Usulan:** audit perhitungan `_kBasePxPerSec` / `_kMinClipWidth` terhadap durasi klip dan *auto-fit* layar awal pada `StudioTimeline` saat fase QA & UI/UX polish pasca-`F13`.

### ISU-028 — Timeline Studio Multi-Klip belum bisa diciutkan (*fit-to-screen*) & *playhead* harus ditarik dari ujung kanan

- **Jenis:** Alur · **Status:** Terbuka (target: QA & UI/UX Polish) · **Prioritas:** sedang
- **Gejala (uji HP 29 Des 2026, `F13e-2-tsf`):** opsi dan durasi transisi, kecepatan konstan, *speed curve*, serta *split* berjalan sesuai (draf lama uji sebelumnya sudah terhapus sehingga diasumsikan normal, belum diuji ulang). Namun *trimmer*/timeline belum dapat diciutkan seperti alur CapCut sehingga video berdurasi panjang harus digulir jauh ke kanan, serta jarum posisi pemutaran (*playhead*) harus ditarik dari pojok kanan ke durasi tujuan.
- **Keterkaitan:** erat dengan **`ISU-027`** (skala *zoom* awal & kontrol *zoom* `1×–4×` pada `StudioTimeline`).
- **Usulan:** evaluasi pola ***fit-to-screen timeline*** (skala ciut otomatis menyesuaikan durasi total) dan ***fixed center playhead*** (jarum posisi diam di tengah sementara jalur klip yang digulir) bersama perbaikan `ISU-027` pada fase QA & UI/UX polish pasca-`F13`.

## Selesai

### ISU-012 — Editor GIF menahan ±90 frame terdekode di memori

- **Jenis:** Performa · **Status:** Selesai (`I3a-core`, 25 Des 2026, lolos uji HP)
- **Penyebab:** 6 detik × 15 fps = 90 `ui.Image` 654 px (±1 MB tiap frame,
  ±90 MB). Pemutar preview memakai `Timer.periodic`, bukan vsync.
- **Solusi (`I3a-core`):**
  - `GifSlidingFrameBuffer` (`lib/features/gif/gif_frame_buffer.dart`)
    menyimpan bytes JPEG terkompresi di memori (~2–3 MB) dan hanya menahan
    maks **4 `ui.Image`** preview (LRU dengan *pinned* frame aktif + prefetch
    2 frame) serta ≤ **12** thumbnail strip kecil (`targetHeight: 112`).
  - Pemutar preview beralih dari `Timer.periodic` ke **`Ticker` vsync**
    (`SingleTickerProviderStateMixin`), mulus tanpa patah-patah.
  - Pratinjau 4K instan sejak frame pertama (`initialPreviewBytes` dari
    `_captureScreenPreview` pemutar), `HwDecoder` dipanaskan lebih awal,
    ekstraksi 4K → 654 px memakai `fast_bilinear` + `-q:v 4` + `-threads 0`
    + pemantau kesiapan file 75 ms.
  - Render GIF dari frame memakai engine **2-pass streaming Rust**
    (`rust/galliera_core/src/gif_engine.rs`, ABI `v2`: palet global 255 warna
    + LUT RGB666 + Bayer 4×4 + delta transparency bebas *drift* + sub-rect
    crop, mendukung matriks warna 4×5 & bar sinematik `#000000` murni) dengan
    fallback otomatis ke FFmpeg.

### ISU-021 — Item di Sampah tetap tampil di album virtual / Favorit / Tag

- **Jenis:** Fungsi · **Status:** Selesai (5b bagian 2, 20 Nov 2026, lolos uji HP)
- **Gejala:** klip yang dihapus (ke Sampah) masih ada & bisa diputar di album
  virtual, tapi tidak ada di Gambar/album folder; hilang setelah hapus permanen.
- **Penyebab:** `AssetEntity.fromId` (photo_manager) memakai
  `includeTrashed = true`, jadi item di Sampah tetap ditemukan; cek
  `MediaTrash.trashedIds` sebelumnya hanya melewati cache entitas.
- **Solusi:** item di `trashedIds` tidak dicari sama sekali (tidak tampil,
  catatan tetap → kembali saat dipulihkan); jumlah item kartu album virtual
  tanpa isi Sampah; sampul dihitung ulang saat Sampah berubah.

### ISU-022 — Album virtual: ganti tanggal baru terlihat setelah keluar-masuk album

- **Jenis:** Fungsi · **Status:** Selesai (5b bagian 2, 20 Nov 2026, lolos uji HP)
- **Gejala:** ganti tanggal item dari album virtual → posisi tidak berubah dan
  Info yang dibuka lagi masih menampilkan tanggal lama; album folder aman.
- **Penyebab (dipastikan dengan log diagnostik):** muat ulang `fresh` setelah
  galeri berubah langsung disusul 1–2 muat ulang biasa (store album memberi
  tahu sampul berubah, dll.) yang memakai entitas lama; hasil `fresh` dibuang
  karena generasinya kalah.
- **Solusi:** `AlbumDetailPage._freshPending` — selama muat ulang fresh belum
  terpakai, muat ulang yang menyusul ikut fresh. Plus `MediaEdit.changes`:
  ganti nama/tanggal lewat Galliera langsung memicu `refreshNow` (tidak
  menunggu notifikasi MediaStore).

### ISU-007 — Badge durasi tanpa jam

- **Jenis:** Fungsi · **Status:** Selesai (P4, 16 Nov 2026, lolos uji HP)
- **Solusi:** `_DurationBadge` → `h:mm:ss` bila ≥ 1 jam (`1:05:00`).

### ISU-015 — Ikon `Icons.*` dan gaya di luar token DESIGN.md

- **Jenis:** Tampilan · **Status:** Selesai (P4, 16 Nov 2026, lolos uji HP)
- **Solusi:** ikon pemutar (±10 detik, putar/jeda) dan cari/tutup Gambar →
  `Symbols.*_rounded`. Judul kartu Cerita & `SectionHeader` w700 → token
  (500); subjudul Cerita `onSurfaceVariant`; spasi Cerita ke skala token.
- **Keputusan pemilik:** (1) app bar **tetap kecil** (DESIGN.md
  diperbarui). (2) grid **mengalir di belakang** nav bar mengambang
  (`Scaffold.extendBody` di shell; tiap tab menambah ruang setinggi bar di
  akhir scroll; zona auto-scroll mode pilih di atas toolbar).

### ISU-016 — Font besar & landscape belum teruji

- **Jenis:** Tampilan · **Status:** Selesai (P4, 16 Nov 2026, lolos uji HP)
- **Uji HP:** font 1.3 (`settings --user 10 put system font_scale 1.3`,
  dikembalikan) + landscape (`cmd window user-rotation lock 1`,
  dikembalikan ke `lock 0`). Gambar 5 kolom, pemutar potret/landscape,
  sheet Info, mode pilih, editor GIF potret/landscape.
- **Diperbaiki:** editor GIF landscape — preview mengecil jadi ±0 → tata
  letak baris (preview kiri, kontrol kanan, bisa di-scroll); badge durasi
  hampir meluap di 5 kolom → `MediaQuery.withClampedTextScaling` maks
  1,15×.
- **Bilah atas pemutar (keputusan pemilik):** Favorit dihapus dari bilah
  atas pemutar (tetap di bar preview); diganti menu ⋮ di pojok kanan,
  sementara berisi "Putar ulang" (`PlaylistMode.single`, per video). Judul
  potret tetap pendek (6 tombol) — bila perlu dibahas di P5.
- **Belum diuji khusus:** mode gelap.

### ISU-013 — Seek bar pemutar: tanpa pratinjau saat digeser

- **Jenis:** Alur · **Status:** Selesai (P3c, 16 Nov 2026, lolos uji HP)
- **Gejala:** frame tidak berubah sampai jari dilepas; angka waktu bergoyang
  (`TextStyle` mentah, tanpa angka tabular); area sentuh slider ±28 dp.
- **Solusi** (`custom_video_control.dart`): seek berantai saat digeser
  (`_requestSeek`, sama dengan scrub), video dijeda selama digeser lalu
  diputar lagi bila sebelumnya berputar; lepas jari menunggu seek terakhir
  selesai (slider tidak melompat balik). Label `labelMedium` + angka
  tabular, label kiri = posisi yang sedang digeser. `overlayRadius` 24 →
  tinggi slider 48 dp.

### ISU-009 — Isi album folder tidak ikut berubah; gagal muat = "Album kosong"

- **Jenis:** Fungsi / Alur · **Status:** Selesai (P3b, 16 Nov 2026, lolos uji HP)
- **Gejala:** album folder yang sedang dibuka tidak menampilkan file baru /
  yang dihapus aplikasi lain sampai dibuka ulang; gagal muat tampil "Album
  kosong"; panel Info gagal muat menampilkan "…" terus.
- **Solusi:** `GalleryController.libraryChanges` (naik tiap refresh silent:
  perubahan MediaStore ter-debounce atau resume) menjadi `reloadOn` album
  folder — terpisah dari `notifyListeners` (ketik cari / ganti kolom tidak
  memicu muat ulang). Muat ulang mengambil semua halaman yang sudah termuat
  (`loadCount`, `getAssetListRange`, pola ISU-004). Gagal muat pertama →
  "Album tidak bisa dimuat" + Coba lagi; gagal muat ulang → isi lama tetap.
  Info gagal → "—".

### ISU-008 — Cari nama file hanya di item yang sudah dimuat

- **Jenis:** Fungsi · **Status:** Selesai (P3b, 16 Nov 2026, lolos uji HP)
- **Gejala:** item di luar halaman yang sudah di-scroll tidak muncul di hasil
  cari nama; `loadMore` diblokir selama ada kata kunci.
- **Solusi:** feed cari nama sendiri di controller: kueri MediaStore
  `_display_name LIKE '%…%' ESCAPE ''` (kutip digandakan, `% _ \`
  di-escape) + syarat jenis media/`_size > 0` + urutan grid, dipaging 120,
  debounce 300 ms, hasil usang dibuang (generation). Mengikuti chip
  Semua/Foto/Video dan refresh galeri. Selagi menunggu: saringan lokal;
  bila kosong → spinner (tanpa kedip "Tidak ada yang cocok"). Kueri gagal →
  saringan lokal. `#tag`, Favorit, Tag tetap alur lamanya.

### ISU-005 — Izin ditolak: tidak pulih dari Pengaturan, teks menyebut merek lain

- **Jenis:** Fungsi / Alur · **Status:** Selesai (P3a, 16 Nov 2026, lolos uji HP)
- **Gejala:** izin diberikan lewat Pengaturan → tetap layar "Izinkan akses";
  ditolak permanen → tombol "Izinkan" tidak berbuat apa-apa; teks menyebut
  merek lain; ikon/tipe di luar token.
- **Solusi:** `refreshOnResume` dengan status `denied` → cek izin tanpa
  dialog (`PhotoManager.getPermissionState`) lalu muat galeri. Layar izin:
  "Izinkan" + "Buka Pengaturan" (selalu tampil — Android tidak memberi cara
  andal mengetahui tolak permanen), teks netral, `Symbols` + `titleLarge`.
  Cover Favorit & album virtual dimuat saat galeri pertama kali siap
  (`app.dart`), termasuk lewat jalur Pengaturan.

### ISU-006 — Video gagal putar / foto gagal decode tanpa status gagal

- **Jenis:** Fungsi · **Status:** Selesai (P3a, 16 Nov 2026, lolos uji HP)
- **Gejala:** video rusak/codec tak didukung → layar hitam tanpa pesan; foto
  rusak tanpa `errorBuilder`; poster gagal → area kosong; tile grid file
  rusak melempar `PlatformException` tak tertangani.
- **Solusi:** foto → `errorBuilder` "Foto ini tidak bisa ditampilkan" +
  Kembali. Video → `player.stream.error` sebelum video terbaca, dicek ulang
  1,5 detik kemudian (error mpv bisa tidak fatal, mis. hwdec → CPU), plus
  batas buka 8 detik → pemutar dilepas, "Video ini tidak bisa diputar" +
  Kembali. Poster gagal → ikon film redup. Tile grid: try/catch thumbnail →
  ikon redup. Uji HP dengan file acak di Download (dibuat lewat
  `content insert/write --user 10`, dihapus setelah tes).

### ISU-014 — Status kosong/gagal tanpa aksi lanjut

- **Jenis:** Alur · **Status:** Selesai (P3a, 16 Nov 2026, lolos uji HP)
- **Gejala:** status kosong hanya teks; error galeri = `error.toString()`
  bahasa Inggris tanpa "Coba lagi"; tooltip ✕ tetap "Cari".
- **Solusi:** `EmptyGalleryView` = ikon opsional + `bodyMedium`
  `onSurfaceVariant` + satu aksi (`FilledButton.tonal`). Galeri gagal →
  "Galeri tidak bisa dimuat" + Coba lagi (detail hanya di log). Filter
  kosong → Lihat semua; cari nama/tag tanpa hasil → Hapus pencarian
  (pesan menyebut kata kunci). Tooltip ✕ = "Tutup pencarian".

### ISU-001 — Ganti tanggal video & HEIC tidak bisa di Android 11+

- **Jenis:** Fungsi · **Status:** Selesai (P2, 16 Nov 2026, lolos uji HP —
  HEIC belum diuji) · **Asal:** Fase 2f (panel Info)
- **Gejala:** ganti tanggal video/HEIC/GIF di panel Info → snackbar
  "Tanggal file ini belum bisa diubah".
- **Penyebab:** Android 11+ membuang kolom `DATE_TAKEN` dari `update`
  aplikasi biasa (hanya kolom tertentu yang boleh diubah; izin tulis hanya
  membuka file). Nilainya dihitung sistem dari metadata di dalam file saat
  dipindai. `ExifInterface` hanya bisa menulis JPEG/PNG/WebP, jadi video dan
  HEIC langsung dikembalikan `unsupported`.
- **Solusi:** tanggal di dalam file ditimpa **di tempat** (panjang & struktur
  file tetap, tanpa file sementara, ID MediaStore tetap → favorit/tag aman),
  lalu pindai ulang + baca balik `DATE_TAKEN` (alur foto yang sudah ada).
  Kode: `android/.../DatePatchers.kt`, `MediaEditHandler.kt`.
  - **Video MP4/3GP/MOV:** `creation_time`/`modification_time` di
    `moov/mvhd`, `trak/tkhd`, `mdia/mdhd` (detik sejak 1904, UTC). Uji HP:
    2 video MP4 → 5 kolom ditulis, `DATE_TAKEN` cocok, video tetap bisa
    diputar, posisi grid ikut pindah, favorit/tag tetap.
  - **HEIC/HEIF:** posisi `DateTimeOriginal` + `OffsetTimeOriginal` dari
    `ExifInterface.getAttributeRange`, dicek dengan membaca byte di posisi
    itu, lalu ditimpa teks sepanjang sama. Tanpa `OffsetTimeOriginal` →
    `unsupported` (pemindai menebak zona dari GPS/waktu ubah file).
    **Belum diuji di HP** (pemilik tidak punya file HEIC).
  - **GIF / format lain:** ✎ Tanggal disembunyikan (`canSetDate` dari
    `getInfo`), bukan snackbar setelah memilih tanggal.
- **Sisa risiko:** video yang juga menyimpan tanggal di `udta/©day` bisa
  terbaca dari sana oleh pemindai → baca balik tidak cocok → "Gagal" (file
  sudah tertimpa, tapi tanpa kerusakan). Tangani bila ditemukan.

### ISU-010 — Viewer foto: spinner tiap swipe, decode resolusi penuh

- **Jenis:** Performa · **Status:** Selesai (P1, 15 Nov 2026, lolos uji HP)
- **Gejala:** tiap swipe ke foto, spinner tampil sebelum gambar; foto 48 MP
  di-decode penuh (±190 MB RGBA); 4–6% frame > 16,7 ms, raster maks 52 ms.
- **Solusi** (`lib/features/viewer/media_viewer_page.dart`):
  - Thumbnail grid (`ThumbnailCache`, rasio asli) tampil seketika sebagai
    placeholder; juga untuk poster video selama poster besar dimuat.
  - Foto di-decode pas ukuran layar di orientasi sekarang (`ResizeImage`
    fit, foto 4:3 di layar potret → 1152×864 ±4 MB). Percobaan pertama
    memakai kotak sisi-panjang × sisi-panjang → 615 MB; jangan diulang.
  - Zoom > 1,5× → versi kotak 4096 px (histeresis: kembali di ±1×); zoom
    di-reset saat halaman ditinggalkan.
  - Halaman ±1 disiapkan (`allowImplicitScrolling`); future file disimpan di
    State.
  - Gambar yang di-decode viewer dibuang dari image cache saat viewer
    ditutup (tanpa ini memori tertahan ±100 MB setelah keluar).
- **Ukur ulang (profile):** swipe 10 foto lama 0% frame > 16,7 ms, raster
  maks 9 ms; tanpa spinner. Memori di grid 248 MB → keluar viewer 237 MB
  (GL kembali 34 MB).
- **Catatan:** pemutar video yang dijeda tetap hidup selama halamannya
  tetangga (±1) halaman aktif — dibuang setelah 2 swipe menjauh.
  Swipe tepat setelah memotret 10 foto baru: 8–25% jank (refresh grid +
  HP hangat setelah kamera); tidak terulang pada foto lama. Pantau saja.

### ISU-004 — Refresh memotong grid Gambar ke 120 item

- **Jenis:** Fungsi · **Status:** Selesai (P1, 15 Nov 2026, lolos uji HP)
- **Gejala:** setelah scroll jauh, kembali dari aplikasi lain / simpan
  screenshot memotong grid ke 120 item dan posisi scroll melompat.
- **Solusi:** `_loadFirstPage` → `_reloadFeed`: feed yang sudah termuat
  memuat ulang `(page + 1) × 120` item dalam satu kueri
  (`GalleryRepository.loadRange`, `getAssetListRange`), `page`/`hasMore`
  dipertahankan. Berlaku untuk feed aktif dan feed Foto/Video yang
  di-prefetch.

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
