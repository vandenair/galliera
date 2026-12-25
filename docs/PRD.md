# PRD Galliera — Fitur Galeri

Versi ringkas untuk implementasi. Sumber lengkap: dokumen PRD Galliera di claude.ai (12 Nov 2026).

## Tujuan

Galeri Android Flutter dengan UX ala One UI (referensi, bukan tiruan), pembeda utama: pemutar & alat video presisi untuk _clipper_, maraton video panjang, album virtual tanpa duplikat, dan kolase cepat. Semua data tambahan (tag, favorit, album virtual, grup, keranjang klip, progres tonton) disimpan **lokal** (`galliera.db`, saat ini **v11**: 16 tabel, 8 indeks).

Arah branding: _galeri untuk penonton dan kreator — tonton nyaman, tangkap momen per frame, rapikan tanpa duplikat, kirim ke editor berurutan._ Aksi harian harus cepat; tugas berat (GIF, kolase, edit info, render batch) harus dipandu.

## Ruang kerja inti

Bagian aplikasi berupa **layar kerja penuh dengan banyak alat dan fitur** (bukan sekadar satu aksi). Fitur baru untuk area ini masuk ke ruang kerjanya, bukan menjadi layar terpisah. Acuan mock tampilan: `docs/EDITOR.md` (sebagian sudah diperbarui: Bagikan = share sheet sistem, Presisi = Media3).

| Ruang kerja                          | Arah / target                                                               | Isi sekarang                                                                                                                                                                                                                                             | Kematangan                         |
| ------------------------------------ | --------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------- |
| **Pemutar video** (viewer + pemutar) | Penonton video presisi untuk kreator & maraton                              | Preview → pemutar, gestur kecerahan/volume, scrub per frame, ambient, ukuran tampilan, screenshot frame, GIF, Mode Sinematik (6A), Mode Kunci & kecepatan putar (6B), Keranjang Klip (F7), Lanjut Tonton & Putar Otomatis (F8), tata letak bilah atas R5 | **Matang** (acuan kualitas)        |
| **Editor video**                     | Mirip **CapCut versi lite**: timeline, potong, alat & efek dalam satu layar | 5b Potong klip (Media3 Presisi / FFmpeg Cepat) + 6A-2 tab Sinematik + 6C Ambil audio + **6D CapCut Lite** (timeline zoomable 1×–16×, scrub preview, tab Potong/Sinematik/Audio) + polesan R5                                                             | **Matang**                         |
| **Editor foto**                      | Editor foto lite: potong & putar, filter, atur, alat lain bertahap          | 5a: Potong & Putar, Filter (10 preset), Atur (4 slider), undo/redo, bandingkan, Simpan salinan / Timpa asli (cadangan 30 hari)                                                                                                                           | **Awal** (target polish di **R6**) |
| **Pembuat GIF**                      | Bagian keluarga editor video (alat tangkap dari video)                      | Trim 6 dtk, 3 mode putar, preview instan 654 px bayer                                                                                                                                                                                                    | **Cukup**                          |
| **Editor kolase**                    | Bagian keluarga editor foto                                                 | 2–12 foto, tata letak, bingkai putih/blur/tanpa, rasio                                                                                                                                                                                                   | **Cukup**                          |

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

- `-gvf` (*General Video Feature*): pemutar video, preview video, playback, subtitle, aksi harian video.
- `-gpf` (*General Photo Feature*): viewer/preview foto, zoom, EXIF/info, aksi harian foto.
- `-tsf` (*Targeted Studio Feature*): ruang kerja editor/studio (Editor Video CapCut Lite, Editor Foto 5a, Pembuat GIF, Editor Kolase, Studio).
- `-lib` (*Library & Organization*): tab Gambar, Album, Album Virtual, Grup, Tag `#`, Search, Maraton sorting, Sampah, Pembersih.
- `-core` (*Core / Platform / Data*): `galliera.db`, Backup I1, Kotlin channel, enkripsi Rust, performa platform lintas-layar.
- `-xmf` (*Cross-Media Feature*): fitur yang sengaja menyinkronkan >1 ruang kerja (mis. Editor Foto ↔ Pemutar Video).

**Aturan urutan:** satu sub-tahap fokus pada satu tag (urutan standar: `-core` → `-lib` → `-gpf`/`-gvf` → `-tsf` → `-xmf`). Wajib uji HP + commit + `SYNC NOTEBOOK` sebelum pindah ke tag berikutnya.

### Tabel Status per Jalur

| Kode      | Jalur | Ringkasan Isi                                                                                                                                                                                                                                                                                                            | Status                                                                                                                                                                    |
| --------- | ----- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **F0**    | F     | Fondasi: grid, viewer, screenshot frame, GIF trimmer awal, bottom bar floating                                                                                                                                                                                                                                           | **Selesai**                                                                                                                                                               |
| **F1**    | F     | Tema MD3 (`DESIGN.md`), GIF kualitas tinggi, gestur kecerahan/volume, scrub presisi, Mode Ambient                                                                                                                                                                                                                        | **Selesai** (lolos uji HP)                                                                                                                                                |
| **P**     | R     | Pemolesan pra-Fase 4: perombakan GIF instan, performa grid/viewer, ganti tanggal video/HEIC, seek bar pratinjau                                                                                                                                                                                                          | **Selesai** (lolos uji HP)                                                                                                                                                |
| **F2**    | F     | DB lokal (`galliera.db`), mode pilih banyak, Favorit, chip filter, viewer preview, thumbnail pintar video, Tag `#`, cari, panel Info (rename/tanggal)                                                                                                                                                                    | **Selesai** (lolos uji HP)                                                                                                                                                |
| **F3**    | F     | Halaman Album, Album Virtual, Grup Album, urutan drag manual, pengelompokan tanggal di isi album                                                                                                                                                                                                                         | **Selesai** (lolos uji HP)                                                                                                                                                |
| **F4**    | F     | Sampah 30 hari + izin Pengelola Media, Bagikan (share sheet native), Kolase 2–12 foto                                                                                                                                                                                                                                    | **Selesai** (lolos uji HP)                                                                                                                                                |
| **F5**    | F     | Edit foto (5a), Potong klip Media3/FFmpeg + asal klip (5b), Kirim berurutan + aplikasi rekomendasi di share sheet (5c)                                                                                                                                                                                                   | **Selesai** (lolos uji HP)                                                                                                                                                |
| **R1–R4** | R     | Review tahap 1: Album asli (Salin/Pindah), grup homogen, alur "Tambahkan ke", double-tap zoom 1,5× & kunci swipe                                                                                                                                                                                                         | **Selesai** (lolos uji HP)                                                                                                                                                |
| **I1**    | I     | Backup kurasi lokal (Android Auto Backup + ekspor/pulihkan JSON via SAF)                                                                                                                                                                                                                                                 | **Selesai** (lolos uji HP)                                                                                                                                                |
| **I2**    | I     | Audit migrasi DB `galliera.db` (v1→terbaru) + auto-backup sebelum migrasi                                                                                                                                                                                                                                                | **Selesai** (lolos uji HP)                                                                                                                                                |
| **F6**    | F     | **6A-1** Mode Sinematik (3 status, koreografi animasi, DB v8), **6A-2** Editor momen sinematik + deteksi letterbox Rust, **6B** Mode Kunci Video & Kecepatan Putar, **6C** Info teknis video, "Dipotong dari", Ambil audio `.m4a`, **6D** Editor Video "CapCut Lite" (timeline zoomable 1×–16×, fix `ISU-019`/`ISU-020`) | **Selesai** (lolos uji HP)                                                                                                                                                |
| **F7**    | F     | Keranjang Klip di pemutar (tandai cepat In/Out, blok seek bar, antrean lintas video, batch render + kirim berurutan)                                                                                                                                                                                                     | **Selesai** (lolos uji HP)                                                                                                                                                |
| **F8**    | F     | Maraton Album (urut Tanggal/Nama alami/Manual per album, Lanjut Tonton ≥ 3 mnt, bilah progres thumbnail, putar otomatis)                                                                                                                                                                                                 | **Selesai** (lolos uji HP)                                                                                                                                                |
| **R5**    | R     | Review Fase 6: bilah atas pemutar portrait/landscape + judul 2,5 dtk, target sentuh 48 dp & reset zoom 1× Editor Video/Sinematik, perbaikan & optimasi filter tanggal album (`albumGroupingNotifier`, memoize section, hapus `RepaintBoundary` ganda, `GalleryGrouping.group` O(N))                                      | **Selesai** (lolos uji HP)                                                                                                                                                |
| **R6** | R | **Antrean:** `R6-tsf` audit performa & polish **Editor Foto** (setarakan UI dengan Pemutar/Editor Video), `R6-gvf` tambah opsi kecepatan putar `0.25×` pada pemutar 6B, `R6a-core` lifecycle cache & refresh rate (`ISU-017`), `R6b-lib` placeholder/decode/cache LRU album/skeleton MD3/rebuild grid (`ISU-011`) | **Sedang berjalan** — **R6a-core** & **R6b-lib** selesai (lolos uji HP); **R6-tsf** / **R6-gvf** antrean |
| **I3** | I | **Antrean (modular):** Ekspansi mesin **Rust** — **I3a-core** GIF & olah gambar hemat RAM (tutup `ISU-012`, target turun ukuran 25–30%); **I3b-core** *perceptual hash* (`pHash`/`dHash`) & deteksi buram paralel (`rayon`) untuk F10; **I3c-core** enkripsi *chunked streaming* (`chacha20poly1305`/`aes-gcm`) untuk Private Vault F10; **I3d-core** dekode audio (`symphonia`) & deteksi puncak/kontras frame (`rayon`) untuk F12 | **Belum dirancang** |
| **F9** | F | Efek Tampilan Pemutar, **Personal Preset Sync** & Menu ⋮: **F9a** Menu ⋮ utilitas harian (`Buka dengan…`, `Salin gambar`, `Jadikan wallpaper`, `Ambil audio`), **F9b-gvf** Filter Warna Pemutar GPU (`ColorFiltered`), **F9c-tsf** Ekspor dengan Efek opsional (klip/GIF, default polos), **F9d-xmf** Personal Preset Sync (`color_presets` DB v12 + Backup I1 + Editor Foto ↔ Pemutar) | **Sedang berjalan** — **F9a**, **F9b-gvf**, & **F9c-tsf** selesai (lolos uji HP); **F9d-xmf** antrean |
| **F10** | F | **Antrean:** Privasi & Pembersihan Pintar — **F10a-lib** Album tersembunyi/terkunci biometrik (didukung **I3c-core**), **F10b-lib** alur **Swipe-to-Clean** (didukung **I3b-core**), **F10c-gvf** pilih thumbnail video manual | **Belum dirancang** |
| **F11** | F | **Antrean:** Pengayaan Maraton & Pemutar Video — **F11a-gvf** kontrol track subtitle `.srt`/`.ass` + dual-audio + sinkronisasi `±0,1 dtk` (`mpv`), **F11b-lib** konfigurasi & tombol pintas **Lewati Intro** per Album Virtual, **F11c-core** / **-gvf** **Background Play** | **Belum dirancang** |
| **F12** | F | **Antrean:** Alat Clipper Otomatis — **F12-tsf** / **-gvf** **Auto-Beat & Scene Marker** di atas *seek bar* pemutar & Editor Video (didukung **I3d-core**), terhubung ke Keranjang Klip F7 | **Belum dirancang** |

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

- **R6 (Prioritas Review Berikutnya):**
  - **`R6-tsf`:** Polish UI & alur **Editor Foto (5a)** agar setara dengan Pemutar & Editor Video.
  - **`R6-gvf`:** Perluas opsi kecepatan putar pemutar (6B) agar mencakup **`0.25×`** untuk membantu *clipper* mencari titik *action cut*.
  - **`R6-core`:** Verifikasi tutup `ISU-017` (refresh rate 60/90 Hz di `MainActivity.kt`).
  - **`R6-lib`:** Evaluasi sisa isu rendah: `ISU-011` (memo grid `pictures_page.dart`), `ISU-003` (hot restart debug `mpv`), `ISU-018` (Edit share sheet EMUI).
- **Backlog R Lainnya:**
  - Sensitivitas dinamis scrub video (pelan = per frame, cepat = akselerasi).
  - Drop album langsung ke kartu grup; menu urutkan otomatis di "Album saya".
  - Eksplorasi template kolase asimetris & opsi > 12 foto.
  - Uji banding `kCinematicBarPct = 0.10` vs rasio target `2.39:1`.

### Jalur I (Infrastruktur & Mesin Rust)

- **I3 (Modular — dikerjakan bertahap sesuai fitur yang membutuhkannya agar ukuran APK tetap ramping):**
  - **I3a-core — Mesin GIF & Olah Gambar Rust:** *Streaming* per frame & `fast_image_resize` untuk menutup `ISU-012` sekaligus mengecilkan ukuran GIF ~25–30% tanpa penurunan kualitas terlihat.
  - **I3b-core — Engine Deteksi Duplikat & Buram Rust:** `pHash`/`dHash` serta deteksi foto buram paralel (`rayon`) sebagai pondasi **Swipe-to-Clean (F10b-lib)**.
  - **I3c-core — Enkripsi Streaming Rust:** `chacha20poly1305` / `aes-gcm` *chunked streaming* dengan RAM konstan untuk file besar di **Private Vault (F10a-lib)**.
  - **I3d-core — Engine Auto-Beat & Scene Marker Rust:** Dekode audio ringan (`symphonia`) + analisis amplitudo/FFT serta kontras antar-frame (`rayon`) untuk **F12**.
- **Aturan Sinkronisasi Backup I1:** Setiap tabel kurasi permanen baru pada **F9d-xmf** (`color_presets`) dan **F11b-lib** (preferensi `intro_skip_ms` / bahasa audio-sub per album) wajib ikut didaftarkan ke skema ekspor/pulihkan JSON **I1**.

### Jalur F (Fitur Baru)

- **F9 — Efek Tampilan Pemutar, Preset Kustom & Lengkapi Menu ⋮:**
  - **F9a (selesai, lolos uji HP):** *Lengkapi Menu ⋮* — preview foto: `Tag, Tambahkan ke › | Buka dengan…, Salin gambar, Jadikan wallpaper`; preview video: `Tag, Tambahkan ke › | Buka dengan…, Ambil audio`.
  - **F9b-gvf (selesai, lolos uji HP):** *Filter warna pemutar:* `ColorFiltered` (matriks warna GPU Flutter, berbagi 10 preset + intensitas & 4 slider Atur dari `lib/editor/` 5a; tanpa `vf` `mpv` agar *hardware decoder* tetap aktif).
  - **F9c-tsf (selesai, lolos uji HP):** *Ekspor dengan efek:* opsi centang *Filter warna* & *Bar sinematik* (default polos) di Editor Video & Pembuat GIF, otomatis beralih `Cepat → Presisi` bila efek dibakar (FFmpeg `lut3d` 3D LUT + `drawbox`).
  - **F9d-xmf:** *Personal Preset Sync:* simpan racikan 4 slider warna di Editor Foto (5a) sebagai **Preset Kustom** (tabel `color_presets` DB v12 + Backup I1) agar langsung muncul dan bisa dipakai di Filter Warna Pemutar Video.
- **F10 — Privasi & Pembersihan Pintar:**
  - **F10a-lib:** *Album tersembunyi / terkunci biometrik (Private Vault):* lindungi folder/album virtual dengan sidik jari/PIN dan sembunyikan dari tab Gambar (enkripsi file besar memanfaatkan **I3c-core**).
  - **F10b-lib:** *Alur Swipe-to-Clean:* kelompokkan **video mentah besar (`> 200 MB`)**, **screenshot lama (`> 30 hari`)**, dan **foto mirip/buram** (memanfaatkan **I3b-core**) ke dalam antarmuka kartu *swipe*: geser kiri = masuk Sampah, geser kanan = pertahankan, geser atas = masukkan ke Album Virtual.
  - **F10c-gvf:** *Pilih thumbnail video manual* (backlog Fase 2).
- **F11 — Pengayaan Maraton & Pemutar Video Lanjutan:**
  - **F11a-gvf:** *Kontrol Track Subtitle & Dual-Audio:* pemilih *soft-subtitle* (`.srt`/`.ass` bawaan MKV maupun eksternal), ganti bahasa audio, dan tombol geser sinkronisasi cepat `±0,1 dtk` memanfaatkan `mpv`.
  - **F11b-lib:** *Tombol Pintas "Lewati Intro":* konfigurasi durasi intro kustom per Album Virtual maraton (melengkapi F8); tampilkan tombol mengambang *"Lewati Intro"* di 3 menit pertama episode berikutnya.
  - **F11c-core / -gvf:** *Background Play:* opsi melanjutkan audio video saat layar dikunci atau keluar aplikasi dengan kontrol notifikasi media Android.
- **F12 — Auto-Beat & Scene Marker untuk Clippers:**
  - **F12-tsf / -gvf:** Tombol **"Deteksi Momen"** pada pemutar/Editor Video yang memanggil **I3d-core** untuk meletakkan titik penanda puncak audio atau perubahan adegan langsung di atas *seek bar*.
  - Pengguna dapat melompat antar penanda lalu menandainya langsung ke **Keranjang Klip (F7)** untuk *batch render* berurutan ke CapCut.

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
