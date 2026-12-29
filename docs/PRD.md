# PRD Galliera — Fitur Galeri

Versi ringkas untuk implementasi. Sumber lengkap: dokumen PRD Galliera di claude.ai (12 Nov 2026).

## Tujuan

Galeri Android Flutter dengan UX ala One UI (referensi, bukan tiruan), pembeda utama: pemutar & alat video presisi untuk _clipper_, maraton video panjang, album virtual tanpa duplikat, dan kolase cepat. Semua data tambahan (tag, favorit, album virtual, grup, keranjang klip, progres tonton) disimpan **lokal** (`galliera.db`, saat ini **v12**: 17 tabel, 8 indeks).

Arah branding: _galeri untuk penonton dan kreator — tonton nyaman, tangkap momen per frame, rapikan tanpa duplikat, kirim ke editor berurutan._ Aksi harian harus cepat; tugas berat (GIF, kolase, edit info, render batch) harus dipandu.

## Ruang kerja inti

Bagian aplikasi berupa **layar kerja penuh dengan banyak alat dan fitur** (bukan sekadar satu aksi). Fitur baru untuk area ini masuk ke ruang kerjanya, bukan menjadi layar terpisah. Acuan mock tampilan: `docs/EDITOR.md` (sebagian sudah diperbarui: Bagikan = share sheet sistem, Presisi = Media3).

| Ruang kerja                          | Arah / target                                                             | Isi sekarang                                                                                                                                                                                                                                                                                   | Kematangan                        |
| ------------------------------------ | ------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------- |
| **Pemutar video** (viewer + pemutar) | Penonton video presisi untuk kreator & maraton                            | Preview → pemutar, gestur kecerahan/volume, scrub per frame, ambient, ukuran tampilan, screenshot frame, GIF, Mode Sinematik (6A), Mode Kunci & kecepatan putar (6B), Keranjang Klip (F7), Lanjut Tonton & Putar Otomatis (F8), tata letak bilah atas R5                                       | **Matang** (acuan kualitas)       |
| **Editor Klip**                      | Editor _single-clip prep_: timeline, potong, alat & efek dalam satu layar | 5b Potong klip (Media3 Presisi / FFmpeg Cepat) + 6A-2 tab Sinematik + 6C Ambil audio + **6D** (timeline zoomable 1×–16×, scrub preview, tab Potong/Sinematik/Audio) + polesan R5 + **F9c-tsf** ekspor efek opsional. _Studio Editor Video (Multi-Klip) dipisah ke backlog `F13-tsf` / `F13+`._ | **Matang** (_single-clip prep_)   |
| **Editor foto**                      | Editor foto lite: potong & putar, filter, atur, alat lain bertahap        | 5a: Potong & Putar, Filter (10 preset + preset kustom `F9d-xmf`), Atur (4 slider), undo/redo (maks 50), tombol Bandingkan 48 dp, Simpan salinan / Timpa asli (cadangan 30 hari), polish `R6-tsf`                                                                                               | **Cukup** (dipoles di **R6-tsf**) |
| **Pembuat GIF**                      | Bagian keluarga editor video (alat tangkap dari video)                    | Trim 6 dtk, 3 mode putar, pratinjau instan 4K (`GifSlidingFrameBuffer` maks 4 `ui.Image` + `Ticker` vsync), render streaming 2-pass Rust (`I3a-core`, dukung efek `F9c-tsf`)                                                                                                                   | **Matang** (`I3a-core`)           |
| **Editor kolase**                    | Bagian keluarga editor foto                                               | 2–12 foto, tata letak, bingkai putih/blur/tanpa, rasio                                                                                                                                                                                                                                         | **Cukup**                         |

Catatan:

- Pembuat GIF dan Editor kolase dipertimbangkan bergabung ke editor induknya saat ada perombakan ruang kerja terkait.

---

## Konvensi Jalur & Status Proyek

Seluruh pekerjaan di Galliera hanya menggunakan **3 jalur resmi** (istilah ad-hoc seperti "Selipan" dilebur ke jalur **I** atau **R** sesuai sifatnya):

- **F (Fitur — Fase angka `0, 1, 2, …`):** Fitur baru atau perubahan alur yang langsung terlihat dan dipakai pengguna.
- **I (Infrastruktur — `I1, I2, …`):** Pondasi teknis pelindung data atau mesin latar belakang tanpa fitur UI baru (backup, migrasi DB, _cache-first_, integrasi Rust, _foreground service_, izin). **Boleh menyela antrean kapan saja** bila melindungi data atau menjadi syarat fase berikutnya.
- **R (Review — `R1, R2, …`):** Optimasi performa, perbaikan bug (`ISU-*`), poles UI/MD3, aksesibilitas, dan hasil review pemilik; **tanpa fitur baru**. Nomor terus berurutan (`P` adalah kode historis jalur `R` sebelum Fase 4).

### Sufiks Tag Cakupan (Mulai `F9` ke depan)

Pendamping jalur `F/I/R` agar satu sub-tahap selalu fokus pada satu ruang kerja (riwayat `F0`–`F8`, `I1`–`I2`, dan `R1`–`R5` tidak dinomori ulang):

- `-gvf` (_General Video Feature_): pemutar video, preview video, playback, subtitle, aksi harian video.
- `-gpf` (_General Photo Feature_): viewer/preview foto, zoom, EXIF/info, aksi harian foto.
- `-tsf` (_Targeted Studio Feature_): ruang kerja editor/studio (Editor Video CapCut Lite, Editor Foto 5a, Pembuat GIF, Editor Kolase, Studio).
- `-lib` (_Library & Organization_): tab Gambar, Album, Album Virtual, Grup, Tag `#`, Search, Maraton sorting, Sampah, Pembersih.
- `-core` (_Core / Platform / Data_): `galliera.db`, Backup I1, Kotlin channel, enkripsi Rust, performa platform lintas-layar.
- `-xmf` (_Cross-Media Feature_): fitur yang sengaja menyinkronkan >1 ruang kerja (mis. Editor Foto ↔ Pemutar Video).

**Aturan urutan:** satu sub-tahap fokus pada satu tag (urutan standar: `-core` → `-lib` → `-gpf`/`-gvf` → `-tsf` → `-xmf`). Wajib uji HP + commit + `SYNC NOTEBOOK` sebelum pindah ke tag berikutnya.

### Tabel Status per Jalur

| Kode      | Jalur | Ringkasan Isi                                                                                                                                                                                                                                                                                                                                                                                                                                                                              | Status                                                                                                                                        |
| --------- | ----- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | --------------------------------------------------------------------------------------------------------------------------------------------- |
| **F0**    | F     | Fondasi: grid, viewer, screenshot frame, GIF trimmer awal, bottom bar floating                                                                                                                                                                                                                                                                                                                                                                                                             | **Selesai**                                                                                                                                   |
| **F1**    | F     | Tema MD3 (`DESIGN.md`), GIF kualitas tinggi, gestur kecerahan/volume, scrub presisi, Mode Ambient                                                                                                                                                                                                                                                                                                                                                                                          | **Selesai** (lolos uji HP)                                                                                                                    |
| **P**     | R     | Pemolesan pra-Fase 4: perombakan GIF instan, performa grid/viewer, ganti tanggal video/HEIC, seek bar pratinjau                                                                                                                                                                                                                                                                                                                                                                            | **Selesai** (lolos uji HP)                                                                                                                    |
| **F2**    | F     | DB lokal (`galliera.db`), mode pilih banyak, Favorit, chip filter, viewer preview, thumbnail pintar video, Tag `#`, cari, panel Info (rename/tanggal)                                                                                                                                                                                                                                                                                                                                      | **Selesai** (lolos uji HP)                                                                                                                    |
| **F3**    | F     | Halaman Album, Album Virtual, Grup Album, urutan drag manual, pengelompokan tanggal di isi album                                                                                                                                                                                                                                                                                                                                                                                           | **Selesai** (lolos uji HP)                                                                                                                    |
| **F4**    | F     | Sampah 30 hari + izin Pengelola Media, Bagikan (share sheet native), Kolase 2–12 foto                                                                                                                                                                                                                                                                                                                                                                                                      | **Selesai** (lolos uji HP)                                                                                                                    |
| **F5**    | F     | Edit foto (5a), Potong klip Media3/FFmpeg + asal klip (5b), Kirim berurutan + aplikasi rekomendasi di share sheet (5c)                                                                                                                                                                                                                                                                                                                                                                     | **Selesai** (lolos uji HP)                                                                                                                    |
| **R1–R4** | R     | Review tahap 1: Album asli (Salin/Pindah), grup homogen, alur "Tambahkan ke", double-tap zoom 1,5× & kunci swipe                                                                                                                                                                                                                                                                                                                                                                           | **Selesai** (lolos uji HP)                                                                                                                    |
| **I1**    | I     | Backup kurasi lokal (Android Auto Backup + ekspor/pulihkan JSON via SAF)                                                                                                                                                                                                                                                                                                                                                                                                                   | **Selesai** (lolos uji HP)                                                                                                                    |
| **I2**    | I     | Audit migrasi DB `galliera.db` (v1→terbaru) + auto-backup sebelum migrasi                                                                                                                                                                                                                                                                                                                                                                                                                  | **Selesai** (lolos uji HP)                                                                                                                    |
| **F6**    | F     | **6A-1** Mode Sinematik (3 status, koreografi animasi, DB v8), **6A-2** Editor momen sinematik + deteksi letterbox Rust, **6B** Mode Kunci Video & Kecepatan Putar, **6C** Info teknis video, "Dipotong dari", Ambil audio `.m4a`, **6D** Editor Video "CapCut Lite" (timeline zoomable 1×–16×, fix `ISU-019`/`ISU-020`)                                                                                                                                                                   | **Selesai** (lolos uji HP)                                                                                                                    |
| **F7**    | F     | Keranjang Klip di pemutar (tandai cepat In/Out, blok seek bar, antrean lintas video, batch render + kirim berurutan)                                                                                                                                                                                                                                                                                                                                                                       | **Selesai** (lolos uji HP)                                                                                                                    |
| **F8**    | F     | Maraton Album (urut Tanggal/Nama alami/Manual per album, Lanjut Tonton ≥ 3 mnt, bilah progres thumbnail, putar otomatis)                                                                                                                                                                                                                                                                                                                                                                   | **Selesai** (lolos uji HP)                                                                                                                    |
| **R5**    | R     | Review Fase 6: bilah atas pemutar portrait/landscape + judul 2,5 dtk, target sentuh 48 dp & reset zoom 1× Editor Video/Sinematik, perbaikan & optimasi filter tanggal album (`albumGroupingNotifier`, memoize section, hapus `RepaintBoundary` ganda, `GalleryGrouping.group` O(N))                                                                                                                                                                                                        | **Selesai** (lolos uji HP)                                                                                                                    |
| **R6**    | R     | `R6a-core` lifecycle cache & refresh rate (`ISU-017`), `R6b-lib` placeholder/decode/cache LRU album/skeleton MD3/rebuild grid (`ISU-011`), `R6-gvf` opsi kecepatan putar `0.25×` pada pemutar 6B, `R6-tsf` audit performa & polish **Editor Foto** (setarakan UI dengan Pemutar/Editor Klip)                                                                                                                                                                                               | **Selesai** (lolos uji HP)                                                                                                                    |
| **R7**    | R     | **Quick Wins hasil audit 25 referensi:** **R7a-core** rombak `SettingsPage` MD3 + Tentang + Kelola Cache; **R7b-lib** angkat pref grid/album + Kelola `#Tag` + Detail ukuran Mode Pilih Banyak + Urutkan album otomatis; **R7c-gvf** angkat pref pemutar + Loop video default                                                                                                                                                                                                              | **Selesai** (lolos uji HP)                                                                                                                    |
| **I3**    | I     | **Ekspansi mesin Rust:** **I3a-core** GIF & olah gambar hemat RAM (tutup `ISU-012`), **I3b-core** _perceptual hash_ (`pHash`/`dHash`) & deteksi buram paralel (`rayon`) untuk F10, **I3c-core** enkripsi _chunked streaming_ (`chacha20poly1305`) untuk Private Vault F10, **I3d-core** deteksi puncak audio (_specflux+HFC+RMS_ FFT-256) & _scene cut_ (`rgb24` HSV/Chroma + flash/blank-outro rejection + fallback 1 sudut paralel `rayon`) ABI `v7` (`3932.6 KB` ARM64, cache `v3`) tanpa crate baru untuk F12                                                        | **Selesai (lolos uji HP)** (`I3a`–`I3c` + **`I3d-core`**, ABI `v7`)              |
| **F9**    | F     | Efek Tampilan Pemutar, **Personal Preset Sync** & Menu ⋮: **F9a** Menu ⋮ utilitas harian (`Buka dengan…`, `Salin gambar`, `Jadikan wallpaper`, `Ambil audio`), **F9b-gvf** Filter Warna Pemutar GPU (`ColorFiltered`), **F9c-tsf** Ekspor dengan Efek opsional (klip/GIF, default polos), **F9d-xmf** Personal Preset Sync (`color_presets` DB v12 + Backup I1 + Editor Foto ↔ Pemutar)                                                                                                    | **Selesai** (lolos uji HP)                                                                                                                    |
| **F10**   | F     | **Antrean:** Privasi & Pembersihan Pintar — **F10a-lib** Album tersembunyi/terkunci biometrik (didukung **I3c-core**), **F10b-lib** alur **Swipe-to-Clean** (didukung **I3b-core**), **F10c-gvf** pilih thumbnail video manual, **Pilih Sampul Album** (`album_covers` DB `v14` + Backup `I1`)                                                                                                                                                                                             | **Selesai** (lolos uji HP: `F10a-lib`, `F10b-lib`, `F10c-gvf`, & Pilih Sampul Album, DB `v14`)                                                |
| **F11**   | F     | **Pengayaan Maraton & Pemutar Video:** **F11a-gvf** kontrol track subtitle `.srt`/`.ass` + dual-audio + sinkronisasi `±0,1 dtk` (`mpv`), **F11b-lib** konfigurasi & tombol pintas **Lewati Intro** (hybrid 2 lapis → 3 lapis dengan **Deteksi Intro Audio Offline** FFmpeg 8 kHz + Rust `rayon` ABI `v5`, DB `v16` + Backup `I1`), **F11c-core** / **-gvf** **Background Play + In-App Floating Mini-Player & Auto System PiP + Connect to Devices (CTD)**                                                                 | **Selesai (lolos uji HP):** `F11a-gvf` (`80cf19e`), `F11b-lib` (`b3f5898`), Deteksi Intro Audio (`76f32dc`, DB `v16` / ABI `v5`), `F11c-core` (`716049a`), & `F11c-gvf` |
| **F12**   | F     | **Alat Clipper Otomatis:** **F12a-gvf** **Auto-Beat & Scene Marker** di pemutar video (menu `⋮`, pill progres non-blokir `0–100%`, penanda warna di _seek bar_, navigasi `‹ Momen` / `+ Klip` → `F7` / `Momen ›`), **F12b-tsf** integrasi penanda, waveform mini (FFmpeg PCM 8 kHz), marker editable (tambah/geser/hapus + persistensi cache `v3`), & snap-to-marker (`≤ 12 dp` lintas zoom `1×–16×`) di Editor Klip (`6D`)                                                                                                                                                                                                                                                                                                  | **Selesai (lolos uji HP):** `F12a-gvf` (`b7f9a51`) & `F12b-tsf` (`9949505`)                                                                                                                           |
| **F13a-lib** | F  | **Filter & Utilitas Grid Harian:** chip filter `Screenshot`, `Belum di album`, & `Diedit` (`original_backups` / `clip_origins` / pola `MediaSaver`), toggle *Sembunyikan Screenshot di tab Gambar*, *Exclude Folder* (Pengaturan & menu `⋮` album folder), filter file `< 1 KB` (SQL + *fail-safe*), & opsi *Rasio petak grid* (`1:1` / `3:4` / `4:5`) — semuanya di `SharedPreferences` (`galliera.db` tetap `v16`)                                                                                                                                                                                                                                                                                | **Selesai (lolos uji HP):** `f67141b`                                                                                                                           |
| **F13b-gpf** | F  | **Pengayaan Preview Foto & Menu `⋮`:** *Filmstrip* thumbnail lazy 2 arah (`cacheWidth/Height: 120`, ikon video), *Tayangan Slide* (*crossfade*, lewati video, `FLAG_KEEP_SCREEN_ON`, interval `2–10 dtk` di Pengaturan), *Cetak / Simpan PDF* (`PrintManager` native + downsampling anti-OOM + guard Private Vault), & *Orientasi preview foto* sementara (terpisah dari Mode Sinematik `6A`)                                                                                                                                                                                                                                                                                | **Selesai (lolos uji HP):** `99d8dad`                                                                                                                           |
| **F13c-tsf** | F  | **Editor Foto Lanjutan:** 4 slider baru (`Sorotan`, `Bayangan`, `Ketajaman` via Isolate throttled, `Rona` GPU), 4 alat lokal (**Mosaik / Buramkan** kuas & kotak, **Coretan** Bezier, **Teks / Label** geser/skala/putar, **Bingkai** warna pastel & rasio sosmed), koordinat normalisasi `[0..1]`, komposisi pratinjau = ekspor native (`PhotoRenderHandler.kt`), `galliera.db` tetap `v16` & `F9d-xmf` kompatibel penuh                                                                                                                                                                                                                                                                                | **Selesai (lolos uji HP; 3 catatan polish: `ISU-023`–`ISU-025`)**                                                                                                                           |
| **F13d-xmf** | F  | **Catatan Lokal per Media:** tabel `asset_notes` (`galliera.db` **`v17`**, 22 tabel, migrasi idempoten + pra-backup `I2`) + Backup JSON `I1` (ekspor otomatis debounce 10 dtk, pulihkan kompatibel mundur), kartu **Catatan** MD3 di panel **Info** (editor ramah keyboard maks 1.000 karakter, hapus + *Urungkan*), pencarian catatan *case-insensitive* di tab Gambar (`ISU-008` + exclude Sampah `ISU-021`), & guard privasi Private Vault (`F10a-lib`)                                                                                                                                                                                                                                                                                | **Selesai (lolos uji HP)**                                                                                                                           |
| **F13+**  | F     | **Backlog (hasil audit referensi):** Studio Editor Video Multi-Klip (`F13e-tsf`) | **Belum dirancang**                                                                                                                           |
| **F14**   | F     | **Antrean (Monetisasi):** **Special Collection / Digital Photobook** — **F14a-xmf** sampul pastel & _Spine View_ di tab Album, Mode Baca Buku (_page-flip_ bersih), tabel `special_books` (DB + Backup I1, buat dari `#Tag` / Mode Pilih Banyak / Studio); **F14b-tsf** ekspor Video _Animated Book_ (MP4 9:16 & 4:5) + PDF siap cetak (300 DPI) & tier monetisasi (Gratis / Rewarded Ads 24 jam / Pro)                                                                                    | **Belum dirancang**                                                                                                                           |

---

## Ringkasan Implementasi Selesai (F0–F8, I1–I2, R1–R5)

### F1 — Tema, GIF, Gestur & Ambient

- **Tema:** MD3 (`docs/DESIGN.md`, light + dark), `Poppins` (siap diganti bila diputuskan di R6), `material_symbols_icons` Rounded, _floating bottom bar_.
- **GIF:** Jendela 6 dtk, decode hardware (`HwDecoder`), ekstraksi frame sekali (654 px, 15 fps, `bayer:bayer_scale=3`), preview instan 3 mode (Maju/Mundur/Ping-pong), simpan ke folder `GIF`.
- **Gestur & Tampilan:** Kecerahan kiri / volume kanan (sinkron tombol fisik), _long-press_ scrub per frame (6 dp/frame + haptic), double-tap ±10 dtk, coach mark, ukuran tampilan (Pas → Pas + Ambient → Isi layar → Regangkan), putar layar manual.
- **Mode Ambient:** Grid warna 6×4 (`drawVertices`, opacity 55%, saturasi 1,5×) khusus saat ada bar hitam.

### F2 — Data Lokal & Organisasi

- **DB Lokal (`sqflite`):** Favorit (2a), Mode Pilih Banyak + seret berderet (2b), Chip Filter Semua/Foto/Video/Favorit + 3 Tag teratas (2c/2e), Viewer Preview + bar bawah (2d), Thumbnail Pintar Video anti-frame-hitam (`video_thumbs_v2`), Tag `#` maks 25 karakter + cari nama/`#tag` (2e), Panel Info dengan rename & ganti tanggal EXIF/MediaStore (2f).

### F3 — Album, Virtual & Grup

- **Halaman Album:** Section _Album penting_ + _Lihat semua_, lalu _Album saya_ (grid 3 kolom).
- **Album Virtual & Grup:** Buat/ubah/hapus album virtual tanpa memindah file (3b), Grup album bertumpuk (3c), drag-and-drop urutan manual (3d), pengelompokan tanggal Hari/Bulan/Tahun di isi album.

### F4 — Hapus, Bagikan & Kolase

- **Sampah (4a):** Sampah sistem 30 hari Android 11+ (`MANAGE_MEDIA` opsional), pulihkan/hapus permanen; data lokal aman selama item di Sampah.
- **Bagikan (4b):** URI MediaStore langsung tanpa salin file (maks 500 item).
- **Kolase (4c):** 2–12 foto, bingkai (Putih/Blur/Tanpa + ketebalan), rasio, tukar sel drag, render native 2160 px.

### F5 — Edit Foto, Potong Klip & Kirim Berurutan

- **Edit Foto (5a):** Potong & Putar, 10 Filter + intensitas, Atur 4 slider, undo/redo, tekan lama bandingkan, Simpan salinan (salin EXIF) / Timpa asli (JPEG/PNG/WebP + cadangan asli 30 hari di `original_backups`).
- **Potong Klip (5b):** Presisi (Media3 Transformer) / Cepat (FFmpeg `-c copy`), simpan ke folder `Klip`, catat asal di `clip_origins`, otomatis ikut album virtual video asal, ikon gunting.
- **Kirim Berurutan (5c):** Nomor urut pilih pada badge thumbnail; urutan kirim ke share sheet (dengan `EXTRA_INITIAL_INTENTS` WhatsApp, CapCut, IG, TikTok, dll.) & Kolase mengikuti urutan pilih.

### R1–R4 — Review Tahap 1

- **R1:** Tambah pembuatan **Album Asli** (folder `DCIM/<Nama>/`) dengan opsi Salin atau Pindah (`MediaFolderHandler.kt`).
- **R2:** **Grup Homogen** (hanya sesama album asli atau sesama album virtual; otomatis mengunci mengikuti pilihan pertama).
- **R3:** Alur **"Tambahkan ke ›"** 4 opsi (album asli ada/baru, album virtual ada/baru).
- **R4:** Double-tap zoom 1,5× pada titik jari di viewer foto + kunci swipe selama zoom > 1,02×.

### I1–I2 — Infrastruktur Data

- **I1:** Android Auto Backup + ekspor otomatis JSON via SAF (debounce 10 dtk, simpan 3 versi) + deteksi & pulihkan cadangan saat DB kosong.
- **I2:** Audit migrasi `galliera.db` v1→terbaru + backup otomatis DB sebelum versi naik agar aman dari kegagalan migrasi.

### F6 — Sinematik, Kunci, Alat Clipper & Editor Video "CapCut Lite"

- **6A-1 & 6A-2:** Mode Sinematik 3 status (`MATI`/`AKTIF`/`DITANGGUHKAN`), koreografi animasi 500/350/150 ms, `cinematic_segments` (DB v8), tab Sinematik di editor video + deteksi letterbox berbasis Rust.
- **6B:** Mode Kunci Video ("mode tangkap": tombol mikro Screenshot, GIF, Play/Pause & scrub tetap aktif; buka kunci 2 langkah) + Kecepatan Putar (0.5×–2×).
- **6C:** Info teknis video (fps, codec, bitrate), tautan _"Dipotong dari"_ di panel Info klip, dan Ambil Audio (`.m4a`).
- **6D:** Rombakan Editor Video "CapCut Lite" — timeline _zoomable_ 1×–16×, scrub langsung di preview, panel tab Potong/Sinematik/Audio, perbaikan `ISU-019` & `ISU-020`.

### F7 — Keranjang Klip di Pemutar

- Tandai cepat In/Out (atau tekan lama 10 dtk terakhir) langsung dari pemutar, blok visual di seek bar, chip `"N klip"` → bottom sheet antrean lintas video (drag reorder, hapus, rapikan di trimmer), batch render di _foreground service_ (Presisi/Cepat) → share sheet berurutan.

### F8 — Maraton Album

- Urut per album: Tanggal / Nama alami (`Ep 2` sebelum `Ep 10`) / Manual.
- Lanjut Tonton otomatis untuk video ≥ 3 menit (posisi > 30 dtk & sisa > 30 dtk) + bilah progres 3 dp di thumbnail + putar otomatis episode berikutnya (hitung mundur 5 dtk) dalam konteks Album/Grup.

### R5 — Review Fase 6

- Tata letak bilah atas pemutar (portrait: 5 ikon kanan; landscape: kiri Mode Sinematik + 2 slot cadangan, kanan 5 ikon) + judul tampil sesaat 2,5 dtk.
- Target sentuh 48 dp & tap angka zoom untuk reset ke `1×` di Editor Video/Sinematik.
- Fix & optimasi performa filter tanggal album (`albumGroupingNotifier`, memoize section, hapus `RepaintBoundary` ganda di `AssetTile`, `GalleryGrouping.group` O(N)).

---

## Rencana & Backlog Terpetakan (Jalur R, I, F)

### Jalur R (Performa, Bug & Polish UI)

- **R6 (Selesai, lolos uji HP):**
  - **`R6a-core`:** Lifecycle `imageCache` anti-putih, `warmIndexInBackground` lebih awal, `preferredRefreshRate`, & fix lint Auto Backup (`ISU-017` dipantau OEM).
  - **`R6b-lib`:** `imageCache` 750/128 MB, `ThumbnailCache` 1200, antrean _viewport-first_, `AlbumMemoryCache` LRU 8 album, feed instan, skeleton MD3, isolasi `gridColumnsNotifier` (tutup `ISU-011`).
  - **`R6-gvf` (selesai, lolos uji HP):** Perluas opsi kecepatan putar pemutar (6B) agar mencakup **`0.25×`** (`0.25×`–`2×`, target sentuh 48 dp, label anti-potong, guard `setRate`) untuk membantu _clipper_ mencari titik _action cut_.
  - **`R6-tsf` (selesai, lolos uji HP):** Polish UI, isolasi _rebuild_, batas riwayat 50 langkah, tombol Bandingkan 48 dp, optimasi _evenOdd_ overlay potong, & aksesibilitas **Editor Foto (5a)** agar setara dengan Pemutar & Editor Klip.
- **R7 (Selesai, lolos uji HP — Quick Wins hasil audit 25 referensi, tanpa migrasi DB):**
  - **`R7a-core` (selesai, lolos uji HP):** Rombak kerangka `SettingsPage` MD3 (tonal elevation), seksi **Tentang** (versi app & `galliera.db v12`), dan **Penyimpanan & Cache** (hitung & bersihkan `ThumbDiskCache` + `video_thumbs_v2`).
  - **`R7b-lib` (selesai, lolos uji HP):** Angkat pref grid/album (`_gridColumnsKey`, `_albumGroupingKey`, `TrashPrefs`), **Kelola `#Tag`**, **Detail ukuran** di Mode Pilih Banyak, dan **Urutkan album otomatis**.
  - **`R7c-gvf` (selesai, lolos uji HP):** Angkat pref pemutar (`auto_play_next_v1`, `AmbientPrefs`, `VideoCoachMarkPrefs`, `CinematicPrefs`) + tambah **Loop video default**.
- **Backlog R Lainnya:**
  - Sensitivitas dinamis scrub video (pelan = per frame, cepat = akselerasi).
  - Drop album langsung ke kartu grup; menu urutkan otomatis di "Album saya".
  - Eksplorasi template kolase asimetris & opsi > 12 foto.
  - Uji banding `kCinematicBarPct = 0.10` vs rasio target `2.39:1`.

### Jalur I (Infrastruktur & Mesin Rust)

- **I3 (Modular — dikerjakan bertahap sesuai fitur yang membutuhkannya agar ukuran APK tetap ramping):**
  - **`I3a-core` (selesai, lolos uji HP) — Mesin GIF & Olah Gambar Rust:** _Streaming_ 2-pass per frame (`gif` + `color_quant` + `fast_image_resize`, ABI `v2`), pratinjau 4K instan + `GifSlidingFrameBuffer` maks 4 `ui.Image` & `Ticker` vsync (tutup `ISU-012`), serta olah gambar SIMD (`image_ops.rs`).
  - **`I3b-core` (selesai, lolos uji HP) — Engine Deteksi Duplikat & Buram Rust:** `dHash` / `pHash` 64-bit & skor ketajaman _Variance of Laplacian_ paralel (`rayon`, ABI `v3`, _fault-tolerant_ per file + `catch_unwind`, `galliera_core_free_string`), plus `PhotoSimilarityService` (_complete-linkage_ anti _over-chaining_, Hamming bitwise 64-bit).
  - **`I3c-core` (selesai, terverifikasi host — siap dipakai `F10a-lib`) — Enkripsi Streaming Rust:** format biner `GLV1` (`ChaCha20-Poly1305`, chunk 256 KiB, nonce unik + AAD header/`chunk_index`/`is_final`, `zeroize` key, _fail-fast clean-up_, PBKDF2-HMAC-SHA256 PIN KDF & CSPRNG `getrandom`, ABI `v4`).
  - **I3d-core — Engine Auto-Beat & Scene Marker Rust:** Dekode audio ringan (`symphonia`) + analisis amplitudo/FFT serta kontras antar-frame (`rayon`) untuk **F12**.
- **Aturan Sinkronisasi Backup I1:** Setiap tabel kurasi permanen baru pada **F9d-xmf** (`color_presets`), **F11b-lib** (preferensi `intro_skip_ms` / bahasa audio-sub per album), dan **F14a-xmf** (`special_books`) wajib ikut didaftarkan ke skema ekspor/pulihkan JSON **I1**.

### Jalur F (Fitur Baru)

- **F9 — Efek Tampilan Pemutar, Preset Kustom & Lengkapi Menu ⋮:**
  - **F9a (selesai, lolos uji HP):** _Lengkapi Menu ⋮_ — preview foto: `Tag, Tambahkan ke › | Buka dengan…, Salin gambar, Jadikan wallpaper`; preview video: `Tag, Tambahkan ke › | Buka dengan…, Ambil audio`.
  - **F9b-gvf (selesai, lolos uji HP):** _Filter warna pemutar:_ `ColorFiltered` (matriks warna GPU Flutter, berbagi 10 preset + intensitas & 4 slider Atur dari `lib/editor/` 5a; tanpa `vf` `mpv` agar _hardware decoder_ tetap aktif).
  - **F9c-tsf (selesai, lolos uji HP):** _Ekspor dengan efek:_ opsi centang _Filter warna_ & _Bar sinematik_ (default polos) di Editor Video & Pembuat GIF, otomatis beralih `Cepat → Presisi` bila efek dibakar (FFmpeg `lut3d` 3D LUT + `drawbox`).
  - **F9d-xmf (selesai, lolos uji HP):** _Personal Preset Sync:_ simpan racikan 4 slider warna di Editor Foto (5a) sebagai **Preset Kustom** (tabel `color_presets` DB v12 + Backup I1) agar langsung muncul dan bisa dipakai di Filter Warna Pemutar Video.
- **F10 — Privasi & Pembersihan Pintar:**
  - **`F10a-lib` (selesai, lolos uji HP — DB `v13`):** _Private Vault (Brankas Pribadi):_ enkripsi _chunked streaming_ `GLV1` (`I3c-core`), PIN 4–6 digit (_key-wrapping_ Encrypt-then-MAC + **Ganti PIN** _re-wrap_), **Biometrik** (`BiometricPrompt` + Android Keystore fallback PIN), `FLAG_SECURE`, auto-lock + _zeroize_ kunci & bersihkan `vault_tmp` saat background/startup, tabel `vault_items` (`v13`, dikecualikan dari Backup JSON `I1`), serta _fallback_ aman saat _restore_ dari folder album kosong/tidak diizinkan Scoped Storage (`DCIM/Galliera/` / `Movies/Galliera/` → default sistem). Pintu masuk: tab Album, Jelajah, menu `⋮` preview, & Mode Pilih Banyak.
  - **`F10b-lib` (selesai, lolos uji HP):** _Alur Swipe-to-Clean:_ **Pembersih Pintar** (pintu masuk di tab Jelajah & Pengaturan → Penyimpanan & Cache) dengan 3 kategori: **video besar (`> 200 MB`)**, **screenshot lama (`> 30 hari`)**, dan **foto mirip/buram** (_on-demand_ via **I3b-core**, progres + Batal, kecualikan screenshot dari kandidat buram). Antarmuka kartu _swipe_ 3 arah (kiri = antrean hapus `F4a`, kanan = pertahankan di `SharedPreferences`, atas = Album Virtual) + tombol aksesibilitas ≥ 48 dp + _Undo_ instan.
  - **`F10c-gvf` (selesai, lolos uji HP):** _Pilih thumbnail video manual:_ menu `⋮` pemutar → **Pilih sampul video** membuka lembar pemilih frame dengan pratinjau langsung, slider _scrub_, tombol cepat **Posisi pemutar**, **Tetapkan sampul**, dan **Kembalikan bawaan**. Sampul manual disimpan persisten di `video_custom_thumbs` (`applicationSupportDirectory`, kebal `clearCache()` `R7a-core`), selalu memprioritaskan diri di atas Thumbnail Pintar (`F2`), dan langsung memperbarui grid Gambar, Album, serta poster viewer lewat `VideoThumbs.customCoverChanges`.
  - **Pilih Sampul Album (selesai, lolos uji HP — DB `v14`):** menu `⋮` halaman isi album → **Pilih sampul album** (dan **Kembalikan sampul bawaan** jika aktif) membuka `AlbumCoverPickerPage` untuk memilih dari foto maupun thumbnail video yang ada di dalam album tersebut (otomatis menghormati sampul video manual `F10c-gvf`), tersimpan di tabel `album_covers` (`galliera.db` `v14`, 19 tabel) dan ikut cadangan JSON **I1**.
- **F11 — Pengayaan Maraton & Pemutar Video Lanjutan:**
  - **`F11a-gvf` (selesai, lolos uji HP):** _Kontrol Track Subtitle & Dual-Audio:_ menu `⋮` → **Audio & Subtitle** (_Modal Bottom Sheet_ MD3, 2 segmen, anti-_overflow_ _landscape_, titik indikator di ikon `⋮` saat sub aktif) membaca track bawaan MKV/MP4 + _fallback_ `NativePlayer.getProperty('track-list')` saat _resume_, muat `.srt`/`.ass`/`.ssa`/`.vtt` eksternal via SAF (`galliera/subtitle_picker`, batas 25 MB, hapus temp saat `dispose`), deteksi sidecar lokal _fail-safe_, overlay subtitle menempel di bawah _frame_ video (`_VideoSubtitleOverlay` + `computeSubtitleLayout`, bebas filter GPU), serta sinkronisasi cepat `±0,1 dtk` (`sub-delay`/`audio-delay`, reset otomatis antar video). _(Catatan: di Android 11+ tanpa `MANAGE_EXTERNAL_STORAGE`, file sidecar buatan aplikasi lain dibatasi Scoped Storage; gunakan **Muat file .srt/.ass…**.)_
  - **`F11b-lib` (selesai, lolos uji HP — DB `v15`):** _Tombol Pintas "Lewati Intro" Hybrid 2 Lapis & Preferensi Bahasa per Album:_ tabel `album_marathon_prefs` (`galliera.db` `v15`, 20 tabel, ikut Backup JSON `I1` & kompatibel mundur), sheet MD3 **Pengaturan Maraton** di menu `⋮` album (preset `0:45`/`1:00`/`1:30`/`2:00`/kustom, toggle **Aktifkan Lewati Intro**, toggle **Deteksi otomatis Chapter MKV**, bahasa audio & subtitle bawaan termasuk **Mati**). Deteksi otomatis Lapis 1 lewat `chapter-list` `mpv` (anti _false positive_ `Prologue`/`Episode`) → fallback Lapis 2 _Relative Skip_ di 5 menit pertama untuk video `≥ 3 menit`, pill gelap transparan **`Lewati Intro`** (tanpa teks durasi) di kiri tombol **Tandai** (hanya tampil saat kontrol video terlihat & tersembunyi saat Mode Kunci `6B`), baris debug **Chapter** di panel Info video di bawah **Format video**, serta _auto-apply_ bahasa audio/subtitle per episode tanpa menimpa pilihan manual pengguna.
  - **Deteksi Intro Otomatis Lintas Episode — Lapis 1b (selesai, lolos uji HP — DB `v16`, Rust ABI `v5`):** _on-demand_ dari kartu **Deteksi Intro Otomatis (Audio)** di sheet **Pengaturan Maraton** (progres + Batal): mengekstrak 6 menit pertama tiap video `≥ 3 menit` ke PCM mono 8 kHz (`s16le`) via `FFmpegKit` (hapus temp PCM di `finally`), lalu menjalankan FFT 256-sample + korelasi 16 band logaritmik paralel (`rayon`) di `rust/galliera_core` (`intro_detector.rs`, ABI `v5`, tanpa crate tambahan). Hasil `[start_ms, end_ms]` disimpan di tabel **`episode_intros`** (`galliera.db` `v16`, 21 tabel, ikut Backup JSON `I1`). Prioritas pemutar: **Lapis 1a** (Chapter MKV) → **Lapis 1b** (Intro Audio Rust, _lead-in_ `1000 ms`) → **Lapis 2** (_Relative Skip_).
  - **`F11c-core` (diimplementasikan, siap uji HP / sambung `F11c-gvf`):** _Pondasi Native Background Play, PiP & CTD:_ izin `FOREGROUND_SERVICE` / `FOREGROUND_SERVICE_MEDIA_PLAYBACK` / `POST_NOTIFICATIONS` + `supportsPictureInPicture="true"`, `MediaPlaybackService.kt` (`MediaSession` + `Notification.MediaStyle` + Audio Focus + `ACTION_AUDIO_BECOMING_NOISY`), `MediaPlaybackHandler.kt` (`galliera/media_playback`), `PipHandler.kt` (`galliera/pip`, clamp `[100/239, 239/100]` + `RemoteAction` Play/Pause), `CtdHandler.kt` (`galliera/ctd`, Media Output Switcher & Cast/Wireless Display *fail-safe*), dan jembatan Dart [media_playback_bridge.dart](file:///e:/galliera/lib/data/media_playback_bridge.dart) lengkap dengan guard **Private Vault (`F10a-lib`)** & **auto-pause (`R6a-core`)**.
  - **F11c-gvf:** _UI Pemutar Background Play + PiP + Connect to Devices (CTD):_ sambungkan `MediaPlaybackBridge` ke pemutar & perluas bilah kiri atas pemutar saat **landscape** menjadi **4 slot** (**Mode Sinematik**, **Filter Warna**, **PiP**, **CTD**) dengan _responsive fallback_ ke menu `⋮` jika lebar layar sempit/split-screen; saat **portrait**, Filter Warna, PiP, dan CTD tetap diakses rapi sesuai ruang (atau via `⋮`).
- **F12 — Auto-Beat & Scene Marker untuk Clippers:**
  - **F12-tsf / -gvf:** Tombol **"Deteksi Momen"** pada pemutar/Editor Klip yang memanggil **I3d-core** untuk meletakkan titik penanda puncak audio atau perubahan adegan langsung di atas _seek bar_.
  - Pengguna dapat melompat antar penanda lalu menandainya langsung ke **Keranjang Klip (F7)** untuk _batch render_ berurutan ke CapCut.
- **F13+ — Backlog Hasil Audit Referensi (tanpa AI/cloud berat):**
  - **Studio Editor Video (Multi-Klip) (`F13-tsf`):** penggabungan banyak klip, _split_ & hapus bagian tengah, transisi, teks/caption, _speed curve_, dan _track_ audio terpisah — terpisah dari **Editor Klip** (_single-clip prep_ 6D).
  - **Editor Foto lanjutan (`-tsf`):** slider `Sorotan`, `Bayangan`, `Ketajaman`, `Rona`, serta alat lokal `Mosaik/Buramkan` (sensor screenshot), `Coretan`, `Teks/Label`, `Bingkai`.
  - **Preview & Menu `⋮` (`-gpf`):** `Filmstrip` navigasi cepat, `Tayangan slide` (+ interval di Pengaturan), `Cetak / Ekspor PDF` (PrintManager native), dan `Orientasi preview foto` (dipisahkan dari `R7` agar tidak bentrok dengan rotasi Mode Sinematik `6A`).
  - **Grid & Filter (`-lib`):** filter/toggle `Screenshot` & `Sembunyikan Screenshot`, `Filter file kecil (< 1 KB)` / `Exclude Folder` (dipisahkan dari `R7` agar tidak mengganggu optimasi `R6b-lib`), `Belum di album`, `Diedit`, dan `Aspect Ratio Grid`.
  - **Kurasi DB `v14+` (`-xmf` / `-lib`, wajib daftar ke Backup `I1`):** `Catatan lokal per media` (`asset_notes`).
- **F14 — Special Collection / Digital Photobook (Pilar Monetisasi):**
  - **F14a-xmf (Sampul Pastel, Spine View & Mode Baca Buku):**
    - _Pintu masuk:_ Buat langsung dari `#Tag`, Mode Pilih Banyak (_Tambahkan ke ›_ / _Buat Special Album_), atau tab **Studio** / tombol `+` di Album — memanfaatkan Album Virtual tanpa menduplikasi file media asli.
    - _Tampilan di tab Album:_ Kartu sampul buku warna pastel dengan tipografi judul/tahun bersih dan ilustrasi vektor ringan (SVG/`CustomPainter` agar ukuran APK tetap ramping), dilengkapi opsi tampilan **Spine View** (rak/tumpukan punggung buku pastel).
    - _Mode Baca Buku:_ Preview layar penuh editorial bersih tanpa gangguan UI dengan gestur _page-flip_ / _scroll_ ala buku, plus tombol kecil ke mode grid untuk mengubah urutan halaman atau menambah catatan singkat.
    - _Data lokal:_ Tabel `special_books` (`valbum_id`, warna sampul & aksen, `motif_id`, gaya tipografi, subjudul/tahun, konfigurasi tata letak) pada migrasi DB mendatang — wajib didaftarkan ke ekspor/pulihkan JSON **I1**.
  - **F14b-tsf (Ekspor Animated Book & Tier Monetisasi):**
    - _Ekspor Video Animated Book:_ Render animasi buku (sampul terbuka → halaman membalik mulus → sampul menutup) ke MP4 rasio `9:16` (Reels/TikTok/Story) dan `4:5` (Feed) memakai pipeline Media3/FFmpeg.
    - _Ekspor PDF Siap Cetak:_ Render halaman buku ke PDF 300 DPI via `PdfDocument`/`PrintManager` Android.
    - _Skema Monetisasi:_ **Gratis** (1–2 Special Album, 4 palet pastel dasar, motif standar, Mode Baca Buku); **Rewarded Ads / Tiket 24 Jam** (akses sementara seluruh tema/motif & ekspor MP4 1080p tanpa watermark); **Pro / Lifetime** (album tak terbatas, semua paket tema, _Spine View_, ekspor 60 fps + musik lokal, dan PDF cetak 300 DPI).

---

## Status Kosong, Error, Aksesibilitas & Asumsi

- Setiap layar wajib punya status kosong/gagal/izin ditolak dengan satu aksi lanjut.
- Target sentuh minimal 48 dp, `Semantics` label pada ikon, dukung font besar dan mode gelap.
- Asumsi tetap: "Keduanya" pada GIF = ping-pong; album buatan pengguna = **album asli** (`DCIM/<Nama>/`) atau **album virtual** (lokal); tag tidak ikut terbawa bersama file.

## Metrik Acuan

- Ketuk GIF → tersimpan < 20 detik.
- Tidak ada _frame drop_ berarti saat scroll grid & screenshot (cek Flutter DevTools mode profile).
- Buka video → klip terkirim ke CapCut < 30 detik.
- Jumlah _"Buang perubahan?"_ di editor foto seminimal mungkin.

### Pembaruan Ruang Kerja Inti (Editor Video → Editor Klip)

- **Editor Klip** (sebelumnya disebut "CapCut lite"): Fokus pada _single-clip prep_ — potong Presisi/Cepat, timeline zoomable 1×–16×, tab Potong/Sinematik/Audio, ambil audio `.m4a`, dan ekspor efek opsional (`F9c-tsf`). Kematangan: **Matang** (khusus fungsi persiapan klip).
- **Studio Editor Video (Multi-Klip)** → dipisahkan ke **`F13-tsf`** (belum dirancang): gabung banyak klip, _split_ & hapus bagian tengah, transisi, teks/caption, _speed curve_, dan _track_ audio terpisah. ruang kerja inti pada video editor kedepannya akan selalu update sampai matang
