# PRD Galliera — Fitur Galeri

Versi ringkas untuk implementasi. Sumber lengkap: dokumen PRD Galliera di claude.ai (12 Nov 2026).

## Tujuan

Galeri Android Flutter dengan UX ala One UI (referensi, bukan tiruan), pembeda utama: alat video presisi dan kolase cepat. Semua data tambahan (tag, favorit, album virtual, grup) disimpan **lokal**.

Pengguna utama: kreator konten yang mengumpulkan klip mentah untuk CapCut. Aksi harian harus cepat; tugas berat (GIF, kolase, edit info) harus dipandu.

## Ruang kerja inti

Bagian aplikasi yang berupa **layar kerja penuh dengan banyak alat dan fitur** (bukan sekadar satu aksi). Masing-masing tumbuh bertahap dan menjadi pembeda utama Galliera; fitur baru untuk area ini masuk ke ruang kerjanya, bukan menjadi layar terpisah. Dicatat 20 Nov 2026 (arahan pemilik). Acuan mock tampilan editor foto, editor video, dan sheet Bagikan: `docs/EDITOR.md` (dari Claude chat; sebagian sudah diganti keputusan lebih baru — Bagikan = share sheet sistem, Presisi = Media3) — dipakai saat review R.

| Ruang kerja | Arah / target | Isi sekarang | Kematangan |
| --- | --- | --- | --- |
| **Pemutar video** (viewer + pemutar) | Penonton video presisi untuk kreator | Preview → pemutar, gestur kecerahan/volume, scrub per frame, ambient, ukuran tampilan, screenshot frame, GIF, menu ⋮ (Putar ulang, Potong dari sini) | **Sudah matang** (acuan kualitas untuk ruang kerja lain) |
| **Editor video** | Mirip **CapCut versi lite**: timeline, potong, alat & efek dalam satu layar | 5b Potong klip (trimmer + per frame, Presisi/Cepat) — tampilan masih sederhana, alur kurang (ISU-020) | Awal |
| **Editor foto** | Editor foto lite: potong & putar, filter, atur, alat lain bertahap | 5a: Potong & Putar, Filter, Atur, undo/redo, Simpan salinan / Timpa asli — tampilan masih tahap awal | Awal |
| **Pembuat GIF** | Bagian keluarga editor video (alat tangkap dari video) | Trim 6 dtk, 3 mode putar, preview instan | Cukup |
| **Editor kolase** | Bagian keluarga editor foto | 2–12 foto, tata letak, bingkai | Cukup |

Catatan:
- Kandidat fitur per ruang kerja sudah ada di backlog: kecepatan putar, mode kunci, efek tampilan (filter warna, cinematic bars) → **Pemutar video**; Keranjang klip, momen sinematik, Ambil audio → **Editor video**; filter bersama 5a → **Editor foto**. Ide dari diskusi lain (claude.ai) yang termasuk salah satu ruang kerja dicatat di baris yang sama.
- Pembuat GIF dan Editor kolase dipertimbangkan bergabung ke editor induknya saat editor itu dirancang ulang (review R).
- Rancangan ulang tampilan Editor video ke arah "CapCut lite" (`ISU-020`) diputuskan pemilik (25 Nov 2026) digeser ke **Fase 6**; di review R cukup polesan kecil.

## Status per fase

Konvensi jalur:
- **Fitur** (Fase angka `1, 2, 3, …`): fitur baru yang terlihat pengguna.
- **I** (`I1, I2, …`, Infrastruktur): pondasi yang melindungi data atau dibutuhkan fitur lain tanpa fitur baru yang terlihat (backup, migrasi DB, service render, izin, crash log). Boleh menyela antrean kapan saja jika melindungi data atau menjadi syarat fase berikutnya.
- **R** (`R1, R2, …`, Review): performa, bug, poles UI, aksesibilitas, review pemilik; tanpa fitur baru. Nomor tetap berurutan melanjutkan yang sudah ada (`R1–R4` selesai → berikutnya `R5`), setiap entri mencatat fase yang direview.
- Riwayat lama tidak dinomori ulang.

| Fase | Jalur | Isi | Status |
| --- | --- | --- | --- |
| 0 | Fitur | Fondasi: grid, viewer, screenshot frame, GIF trimmer awal, bottom bar floating, perbaikan performa | Selesai |
| 1 | Fitur | Tema MD3 (DESIGN.md), GIF baru, gestur kecerahan/volume, scrub presisi | Selesai, lolos uji HP (scrub, coach mark); GIF dirombak di pemolesan (654 px, bayer, preview instan) |
| P | R | Pemolesan sebelum Fase 4: isu, alur UX, performa, tampilan | **Selesai** — GIF selesai; P0 audit + ukur selesai; P1 performa (viewer foto ISU-010, refresh grid ISU-004) selesai; P2 ganti tanggal video/HEIC (ISU-001) selesai, lolos uji HP (HEIC belum diuji); P3a status izin/kosong/gagal (ISU-005, 006, 014) selesai; P3b album folder ikut berubah + cari nama semua item (ISU-009, 008) selesai; P3c seek bar pratinjau saat digeser (ISU-013) selesai — **P3 selesai**; P4 tampilan (ISU-007, 015, 016; nav bar mengambang di atas grid, menu ⋮ pemutar "Putar ulang") selesai, lolos uji HP. Review tampilan & alur pemilik dipindah ke setelah Fase 5 |
| 2 | Fitur | Database lokal, mode pilih banyak, favorit, tag + cari tag, panel info (ganti nama/tanggal) | 2a (DB + favorit), 2b (mode pilih banyak), 2c (chip filter), 2d (viewer preview), thumbnail pintar video, 2e (tag + cari tag), 2f (panel info) selesai, lolos uji HP — **Fase 2 selesai**; ganti tanggal video/HEIC menyusul di P2 (ISU-001, selesai); GIF tidak didukung (✎ disembunyikan) |
| 3 | Fitur | Halaman Album baru, buat album, grup album | 3a (halaman Album), 3b (album virtual), 3c (grup album), 3d (urutan drag) selesai, lolos uji HP — **Fase 3 selesai** |
| 4 | Fitur | Hapus (tong sampah + Urungkan), share, kolase maks 12 | 4a (Sampah), 4b (Bagikan + tata ulang bar aksi), 4c (Kolase) selesai, lolos uji HP — **Fase 4 selesai** |
| 5 | Fitur | Edit foto (potong & putar, filter, atur), potong klip video, kirim ke editor | 5c (urutan pilih + aplikasi rekomendasi di share sheet) selesai, lolos uji HP (termasuk kirim banyak file ke CapCut); 5b (Potong klip: Media3 Presisi + FFmpeg Cepat, folder Klip, Edit video & ⋮ "Potong dari sini"; bagian 2: asal klip, klip ikut album virtual video asal di kiri videonya, ikon gunting) selesai, lolos uji HP (ISU-019, ISU-020 ditunda); 5a bagian 1 (editor foto: Filter 10 preset + intensitas, Atur 4 slider, undo/redo, bandingkan, Simpan salinan native + EXIF) selesai, lolos uji HP; 5a bagian 2 (Potong & Putar: rasio, kotak potong, putar 90°, flip, luruskan ±45°) selesai, lolos uji HP; 5a bagian 3 (Timpa asli + cadangan 30 hari + Urungkan + ⋮ Kembalikan ke asli) selesai, lolos uji HP — **Fase 5 selesai** (ISU-018 Edit share sheet EMUI masih terbuka) |
| R1–R4 | R | Review tampilan & alur versi pemilik (peningkatan tahap 1) | Sedang berjalan — R1–R4 lolos uji HP |
| I1 | I | Backup kurasi lokal (Auto Backup, ekspor JSON via SAF, pulihkan) | Selesai (lolos uji HP) |
| I2 | I | Audit migrasi DB (v1→terbaru, backup otomatis sebelum migrasi, aman bila gagal) | Selesai (lolos uji HP) |
| 6 | Fitur | Mode Sinematik, mode kunci, alat clipper & Editor video "CapCut lite" | **Selesai (lolos uji HP)** — 6a Bagian 1 (Mode Sinematik di pemutar: 3 status MATI/AKTIF/DITANGGUHKAN, koreografi 500/350/150 ms, sensor rotasi, Kunci orientasi, DB v8 `cinematic_segments` + logika otomatis), **6A-2** (editor momen sinematik + deteksi letterbox Rust), **6B** (Mode Kunci Video & Kecepatan Putar 0.5×–2×), **6C** (info teknis video, "Dipotong dari", Ambil audio `.m4a`), dan **6D** (Editor Video "CapCut Lite": timeline zoomable 1×–16×, scrub langsung di preview, perbaikan `ISU-019`, panel tab Potong/Sinematik/Audio) |
| R5 | R | Review Fase 6: editor video, mode sinematik & tata letak kontrol pemutar | Dijadwalkan setelah Fase 6 — termasuk: judul video di pemutar hanya tampil sesaat di awal lalu diganti slot tombol kontrol lain (boleh kosong sementara); urutan posisi tombol sisi kiri (dekat kembali) dan sisi kanan (dekat ⋮) didiskusikan di R5 |
| 7 | Fitur | Keranjang klip di pemutar | Selesai (lolos uji HP) |
| 8 | Fitur | Maraton album | Selesai (lolos uji HP) |

## Fase 1 — Tema dan video

**Tema**: terapkan `docs/DESIGN.md` ke `app_theme.dart` (light + dark), Poppins, ikon Material Symbols Rounded. Bottom bar floating tetap, dengan label dan indikator kapsul MD3.

**GIF kualitas tinggi** — selesai; dirombak di putaran pemolesan (lihat "Pemolesan — GIF" di bawah)
- Tombol GIF → halaman preview. Rentang awal otomatis: 3 detik sebelum dan 3 detik sesudah posisi saat ini (dipotong di batas video).
- Maks **6 detik**; trimmer kiri/kanan (sudah ada, ubah batasnya).
- Mode putar: Maju, Mundur, Keduanya (ping-pong), pakai segmented button.
- Preview berulang sebelum disimpan; progres + Batal saat render.
- Kualitas lebih tinggi dari sekarang (10 fps, 480 px): pakai palette per klip (`palettegen` + `paletteuse`); fps/resolusi final diputuskan lewat uji ukuran file (mulai dari 15 fps, lebar 720 px).
- Setelah simpan: thumbnail kiri bawah (pola screenshot), bukan snackbar.

**Tampilan video** — selesai
- Video memakai seluruh layar; tombol kembali + judul di bilah atas kontrol.
- Kontrol tersembunyi saat video dibuka; saat tersembunyi mode imersif (status & navigation bar disembunyikan), dikembalikan saat keluar viewer.
- Ikon ukuran tampilan: Pas (contain) → Isi layar (cover) → Regangkan (fill), label singkat saat diganti.
- Ikon putar layar portrait ↔ landscape atas permintaan pengguna (tidak otomatis); orientasi bebas lagi saat keluar viewer.

**Folder simpan**: screenshot frame → folder album "Screenshots" yang sudah ada (mis. `DCIM/Screenshots/` sistem), bila tidak ada `Pictures/Screenshots/`; GIF → album "GIF" yang ada, bila tidak ada `Pictures/GIF/`. Hanya Android 10+ (MediaStore `RELATIVE_PATH`); Android 7–9 tetap ke Pictures.

**Lanjutan scrub (backlog)**: sensitivitas dinamis — geser pelan = per frame (6 dp sudah terasa pas), geser cepat = lompatan makin besar (akselerasi berdasarkan kecepatan jari), agar bisa pindah jauh tanpa melepas scrub.

**Lanjutan GIF**: preview instan 3 mode — selesai di "Pemolesan — GIF".

**Pemolesan — GIF** (14 Nov 2026, lolos uji HP)
- Masalah: preview video 4K ±15 detik (FFmpeg decode di CPU + render GIF ulang tiap ganti mode/rentang), preview 360 px 26 MB, trimmer mewakili ±20 detik dengan label membingungkan.
- Decoder hardware: codec dibaca FFprobe → `-c:v h264_mediacodec`/`hevc_mediacodec`/… sebelum `-i`; gagal → ulang otomatis dengan decoder CPU (`HwDecoder`, `lib/data/media_tools.dart`).
- Frame jendela 6 detik diambil **sekali** saat editor dibuka (JPEG q2, 15 fps, sisi panjang 654 px): uji HP video 4K 1,6–2 detik. Preview diputar dari frame di Flutter → ganti Maju/Mundur/Keduanya & geser trim instan; geser handle menampilkan frame di titik itu.
- Trimmer: bar = jendela 6 detik di sekitar posisi (digeser di dekat awal/akhir video; video < 6 detik = semua), strip frame video, luar rentang diredupkan, garis playhead.
- GIF akhir dirender **dari frame itu** (tanpa decode ulang video; fallback dari video). Sisi panjang **654 px** (acuan galeri One UI 654×368), 15 fps, palette per klip, dithering **`bayer:bayer_scale=3`** (uji HP 6 dtk: 14,9 MB / 3,4 dtk vs `sierra2_4a` 16,0 MB / 7,9 dtk; kualitas dinilai bagus).
- Thumbnail konfirmasi simpan dari JPEG frame kecil (bukan membaca GIF utuh).
- Perbaikan: folder GIF/Screenshot yang ada di luar `DCIM/`/`Pictures/` (mis. `SHAREit/…/GIF`) dilewati — sebelumnya simpan gagal.
- **Backlog**: kurangi ukuran GIF 25–30% tanpa penurunan kualitas yang terlihat (opsi: `bayer_scale` 4–5, 12 fps, `palettegen` `max_colors`, crop rentang sumber).

**Gestur video**
- Geser vertikal sisi kiri = kecerahan (hanya layar aplikasi, dikembalikan saat keluar viewer); sisi kanan = volume. Tampilkan indikator persen. — selesai: volume = volume media HP (sinkron dengan tombol fisik); tombol volume fisik di viewer memakai indikator aplikasi, bukan panel sistem.
- Tahan lalu geser horizontal = scrub halus per frame/milidetik (bukan per detik). Harus tidak bentrok dengan swipe antar video: aktif hanya setelah long-press. — selesai: 6 dp per frame (fps dari track, cadangan 30), overlay mm:ss.mmm + selisih frame, jeda selama scrub lalu kembali ke keadaan sebelumnya; sensitivitas disesuaikan setelah uji.
- Haptic ringan per langkah frame dan saat menyentuh batas. — selesai.
- Coach mark sekali saat pertama membuka video (bisa dilewati, disimpan di preferensi lokal). — selesai (`shared_preferences`, kunci `coach_video_gestures_v1`).
- Double-tap kiri/kanan = ±10 detik (dibatasi 0..durasi; mpv mengartikan waktu negatif sebagai "dari akhir"). Penanda "‹‹ 10 detik" / "10 detik ››" di sisi yang diketuk; double-tap tidak memunculkan kontrol, dan kontrol yang sedang tampil disembunyikan. — selesai (lolos uji HP)

**Mode ambient** — selesai (lolos uji HP)
- Bagian dari siklus tombol ukuran tampilan: Pas → **Pas + Ambient** → Isi layar → Regangkan. Pilihan ambient diingat (`shared_preferences`, kunci `video_ambient_v1`).
- Warna video "meluber" ke bar hitam, seperti ambient bioskop/YouTube. Hanya aktif di ukuran Pas dan bila memang ada bar (rasio video ≠ layar); paling terasa untuk video landscape di layar portrait (dan sebaliknya, bar kiri/kanan).
- Implementasi ringan: tiap ±0,5 detik frame kecil dari lapisan video diringkas ke grid warna 6×4 (saturasi diperkuat 1,5×), warna bergerak halus menuju sampel baru (±0,7 detik), digambar sebagai gradasi per-titik (`drawVertices`) tanpa blur per frame; opacity 55%. Pengambilan berhenti saat dijeda / halaman tidak aktif.

**Mode kunci video (6B — selesai, lolos uji HP)** — "mode tangkap": menonton bersih tanpa sentuhan tak sengaja, tapi alat tangkap tetap siap.
- Masuk: tombol kunci di baris bawah kontrol (bilah atas sudah penuh); kontrol langsung disembunyikan.
- Tetap aktif saat terkunci: tombol **Screenshot**, **GIF**, dan **Play/Pause** kecil semi-transparan yang selalu tampil di tepi layar (target sentuh tetap 48dp; hanya di mode kunci agar menonton biasa tetap bersih), dan **scrub** tahan-lalu-geser.
- Dikunci: tap tampil kontrol, double-tap ±10 detik, swipe ganti video, geser kecerahan/volume, ukuran tampilan, putar layar (orientasi dikunci seperti saat itu), tombol kembali Android (agar geser-kembali tidak menutup viewer).
- Buka kunci dua langkah: tap layar → tombol buka kunci muncul ±3 detik → ketuk tombol itu.
- Diputuskan pemilik: setelah scrub di mode kunci video **tetap dijeda** di frame itu (agar screenshot/GIF tepat); tombol **Play/Pause** kecil ikut tampil di samping Screenshot/GIF (satu-satunya cara memutar lagi tanpa buka kunci).

## Fase 2 — Data lokal dan organisasi

**Cadangkan & pulihkan data lokal (backlog, belum dikerjakan)** — favorit, tag, album virtual, grup album, dan urutan album hanya ada di database aplikasi; uninstall menghapus semuanya (kejadian 16 Nov 2026: `flutter run` uninstall otomatis setelah pemasangan gagal).
- Ekspor ke satu file (mis. `Download/Galliera/galliera-backup-YYYYMMDD.json`), lalu pulihkan dari file itu. Berguna juga saat ganti HP.
- Kunci item = `AssetEntity.id` (ID MediaStore), yang berubah bila file dipindai ulang di perangkat lain. Cadangan perlu menyimpan juga kunci cadangan (nama file + ukuran + tanggal) untuk mencocokkan ulang.
- Opsional: cadangan otomatis berkala (mis. tiap ada perubahan, simpan 1 file terbaru).

- Database lokal (mis. `sqflite`/`drift`) terikat ke `AssetEntity.id`: tag, favorit, album virtual, grup.
- **Mode pilih banyak**: tekan lama untuk masuk; tekan lama + geser untuk memilih berderet; pilih semua; top app bar kontekstual + toolbar aksi.
  - **2b — selesai** (lolos uji HP): masuk lewat tekan lama thumbnail atau tombol Pilih (Gambar dan isi album). Tekan lama + geser = pilih berderet (mulai dari item terpilih = batalkan berderet), auto-scroll di tepi, haptic per item. Ketuk = pilih/batal saat mode aktif; tombol kembali keluar dari mode. Bilah atas: Tutup, "N dipilih", Pilih semua. Toolbar mengambang menggantikan nav bar; aksi 2b hanya Favorit / Hapus Favorit massal + snackbar "Urungkan" 5 detik. Kode di `lib/features/selection/`.
  - Catatan: "Pilih semua" di Gambar hanya mencakup item yang sudah dimuat (paging 120). Slot toolbar untuk Tag, Bagikan, Hapus diisi di fasenya.
- **Favorit**: tombol hati (toggle) di viewer dan mode pilih; ikon hati kecil di thumbnail; album Favorit otomatis.
  - **2a — selesai** (lolos uji HP): `sqflite`, satu file `galliera.db` dengan migrasi per versi (v1 = tabel `favorites(asset_id, added_at)`; tabel lain ditambah lewat migrasi saat fiturnya dikerjakan). Tombol hati di AppBar foto dan bilah atas kontrol video (haptic, tanpa snackbar); ikon hati putih kiri bawah thumbnail; album "Favorit" otomatis di posisi kedua setelah "Semua", urut terakhir ditambahkan; favorit yang file-nya sudah dihapus dibersihkan saat album Favorit dibuka.
  - 2b: favorit massal dari mode pilih banyak — selesai.
  - **2c — selesai** (lolos uji HP): chip Semua · Foto · Video · Favorit di Gambar. Semua/Foto/Video punya feed paging sendiri (MediaStore per jenis), dimuat di background setelah galeri tampil → ganti chip instan + fade 180 ms, posisi paging diingat per filter. Favorit = semua favorit (bukan hanya yang termuat), urut tanggal dibuat, dimuat di background setelah izin galeri pasti ada. Cerita selalu memakai feed Semua. Chip disembunyikan selama mode pilih; chip tag ditambahkan di 2e.
- **Viewer preview + bar bawah (2d) — selesai** (lolos uji HP) — mengikuti pola galeri umum:
  - Foto dan video dibuka dalam mode preview. Video = gambar diam + tombol ▶ besar di tengah; pemutar mpv baru dibuat saat ▶ diketuk (lebih ringan daripada membuka pemutar untuk tiap video yang di-swipe).
  - Bar atas: kembali + judul. Bar bawah: ikon aksi berjejer — ♡ Favorit (pindah dari AppBar foto), 🏷 Tag (2e), ⓘ Info (2f), lalu Edit/Bagikan/Hapus saat fasenya selesai. Tap gambar = sembunyikan/tampilkan bar (imersif).
  - ▶ → pemutar yang sekarang (layar penuh, kontrol tersembunyi dulu, gestur, ambient, screenshot, GIF). Kembali dari pemutar → preview item yang sama dengan frame posisi terakhir.
  - Cakupan swipe = daftar asal: dari Gambar = semua item filter aktif (viewer ikut memuat halaman berikutnya saat mendekati ujung), dari album = hanya isi album itu.
  - Tampilan: saat bar tampil, latar (termasuk sisa rasio) dan bar atas/bawah solid warna tema (putih di tema terang), nama file `titleMedium`; tap = bar hilang + latar hitam + imersif. Pemutar selalu hitam.
  - Isi album folder kini dipaging per 120 (sebelumnya terpotong di 200 item); viewer dari album ikut memuat lanjutan.
  - Dicatat (keputusan ditunda): perilaku swipe saat video berputar yang sekarang disukai pemilik — saat swipe ditahan pelan, halaman yang dominan (lebih dari setengah) yang berputar, yang lain diam. Di 2d: swipe dari pemutar membawa ke item tujuan dalam mode preview; perilaku "dominan berputar" ditinjau ulang setelah preview jadi.
- **Thumbnail pintar video — selesai** (lolos uji HP): seperti galeri One UI, video yang diawali layar hitam tidak lagi ber-thumbnail hitam.
  - Urutan: thumbnail sistem bila tidak gelap (rata-rata luma ≥ 0,10; diukur dari gambar yang sudah dimuat tile, tanpa FFmpeg — Android 10+ sudah memakai sampul tertanam untuk thumbnail sistem) → bila gelap, sampul tertanam (ffprobe `attached_pic`, mis. unduhan YouTube) → bila tidak ada, FFmpeg mencoba frame detik 1, 3, 10%, 25%, 50% durasi dan memilih yang terang & berisi (luma ≥ 0,12, sebaran ≥ 0,05; bila tidak ada, skor terbaik).
  - Diperiksa sekali per video, di background, satu pekerjaan sekaligus, tile yang baru terlihat didahulukan; tile berganti saat hasil siap. Pemeriksaan ditunda 500 ms dan hanya untuk tile yang masih terlihat; antrean maks 12 (yang lewat saat scroll cepat dibuang, diperiksa lagi saat terlihat). Perbaikan setelah uji: sebelumnya FFprobe dijalankan untuk setiap video yang lewat sehingga scroll Semua/album berat. Preview viewer memakai versi besar yang sama.
  - Frame pertama yang lolos dimajukan 0,5 detik bila frame itu juga lolos (melewati sisa fade-in hitam; pemolesan 15 Nov 2026).
  - Cache `getApplicationCacheDirectory()/video_thumbs_v2` (versi naik bila aturan pemilihan berubah; folder versi lama dihapus), kunci `<id>_<modified>`: `_s.jpg` (grid ±400 px), `_l.jpg` (preview ±1080 px), `.none` (pakai sistem). Log debug `[Thumb] nama: alasan (ms)`. Kode: `lib/data/video_thumbs.dart`.
  - Uji HP: 136 video diperiksa ±1 menit, 15 diganti. Backlog: pilih thumbnail video manual.
- **Tag #** (2e): banyak tag per item; saran saat mengetik; tag massal dari mode pilih; chip tag sering dipakai.
  - Aturan nama: huruf kecil, spasi → `_`, hanya huruf/angka/`_`, **maks 25 karakter** (mis. "Liburan Bali" → `#liburan_bali`).
  - DB migrasi v2: `tags(id, name UNIQUE, created_at)` + `asset_tags(asset_id, tag_id, PK(asset_id, tag_id))`, indeks `tag_id`. `TagStore` dengan pola sama seperti favorit.
  - Sheet Tag dari ikon 🏷 di bar bawah viewer (foto dan video) dan tombol Tag di toolbar mode pilih (massal + "Urungkan").
  - **2e — selesai** (lolos uji HP):
    - `TagStore` (`lib/data/tag_store.dart`): dimuat sekali ke memori, UI langsung berubah, tulis DB di background berurutan; tag tanpa item dihapus dari DB; item yang file-nya sudah dihapus dibersihkan saat daftar tag dimuat (setelah izin galeri ada). Disediakan lewat `TagScope` (InheritedWidget di atas `MaterialApp`), bukan dioper lewat konstruktor.
    - Sheet Tag (`lib/features/tags/tag_sheet.dart`): chip tag item (✕ hapus), kolom ketik + petunjuk "Disimpan sebagai #…", saran cocok awalan (paling sering dipakai dulu) + "Buat #…", baris "Sering dipakai". Massal: tag yang baru dipakai sebagian item tampil `#tag · 2/5`, ketuk = pasang ke semua. Ikon 🏷 di viewer terisi bila item punya tag. Tutup sheet massal dengan perubahan → keluar mode pilih + snackbar "Tag N item diperbarui · Urungkan"; tanpa perubahan mode pilih tetap aktif.
    - Chip Gambar: **3** tag paling sering dipakai setelah Favorit (tag aktif tetap tampil walau di luar 3 teratas); tag lain lewat cari `#`. Daftar item per tag lengkap (bukan paging), urut tanggal dibuat; swipe viewer terbatas pada tag itu.
    - Migrasi v2 memakai `IF NOT EXISTS`: hot restart/crash saat migrasi pernah meninggalkan tabel tanpa versi naik → DB gagal dibuka dan favorit tampak hilang.
    - Perbaikan setelah uji: listener "muat berikutnya" grid Gambar hanya bereaksi pada scroll vertikal (geser horizontal baris chip sebelumnya memicu `loadMore` + rebuild grid di Semua/Foto/Video).
- **Cari**: search bar menerima nama file dan `#tag`; mengetik `#` menampilkan daftar tag + jumlah. — selesai (2e): `#tag` yang cocok persis menyaring grid, selain itu daftar tag cocok awalan; hint "Cari di Galeri atau #tag".
- **Panel info** (2f, ikon ⓘ di bar bawah viewer): nama, tanggal, ukuran, resolusi, durasi, folder. Ganti nama (ekstensi tetap) dan tanggal (date + time picker). Android 11+ memunculkan dialog izin sistem — tangani alurnya.
  - **2f — selesai** (lolos uji HP):
    - Ikon ⓘ setelah 🏷 di bar bawah viewer (foto & video) → sheet Info (`lib/features/info/info_sheet.dart`): Nama, Tanggal, Ukuran, Resolusi (+ MP foto), Durasi (video), Folder. Sheet punya `ScaffoldMessenger` sendiri agar snackbar error tampil di atas sheet.
    - Channel Kotlin `galliera/media_edit` (`MediaEditHandler.kt`, servis Dart `lib/data/media_edit.dart`): `photo_manager` tidak punya rename, dan `updateCreationDate`-nya tidak meminta izin. Operasi dicoba langsung; bila `SecurityException` → `createWriteRequest` (API 30+) / `RecoverableSecurityException` (API 29) → ulangi sekali. Ditolak = diam; gagal = snackbar; sukses = nilai baris langsung berubah (tanpa popup).
    - Ganti nama: dialog, ekstensi tampil sebagai suffix tetap; validasi (kosong, titik awal, `\ / : * ? " < > |`, maks 255 byte) dan "Nama sudah dipakai di folder ini" tampil di bawah kolom. API 30+ lewat `DISPLAY_NAME`; API 24–29 `File.renameTo` + update `DATA`.
    - Ganti tanggal: Android 11+ mengabaikan update `DATE_TAKEN` dari aplikasi → foto JPEG/PNG/WebP ditulis ke EXIF (`DateTimeOriginal` + offset), file dipindai ulang, lalu `DATE_TAKEN` dibaca balik untuk memastikan. Video/HEIC/GIF di Android 11+: snackbar "Tanggal file ini belum bisa diubah" (ISU-001). API 24–29: `DATE_TAKEN` ditulis langsung (belum diuji di perangkat).
    - Urutan galeri kini `COALESCE(NULLIF(datetaken,0), date_added*1000) DESC` (sama dengan tanggal yang ditampilkan/dikelompokkan; sebelumnya `DATE_ADDED`), dengan fallback ke urutan bawaan bila MediaProvider menolaknya. Item yang tanggalnya diubah ikut pindah posisi.
    - ID MediaStore tidak berubah → favorit & tag tetap melekat. Viewer mengganti entitas item saat itu agar judul langsung berubah; grid lewat change listener (debounce, silent).
    - Lokal aplikasi `id` (`flutter_localizations`): date/time picker dan tooltip bawaan berbahasa Indonesia.

## Fase 3 — Album

- Halaman Album: section "Album penting" (Terbaru, Favorit, Kamera, Screenshot, Video, Download) + "Lihat semua"; lalu "Album saya". Grid 3 kolom; nama dan jumlah di bawah cover.
- Buat, ganti nama, hapus album (album **virtual**; hapus album tidak menghapus file).
- Grup album: kartu bertumpuk; satu album hanya di satu grup.
- Urutan album manual: tahan lalu drag untuk memindah posisi; album "Semua" tetap di posisi pertama (tidak bisa dipindah). Urutan disimpan di database lokal. Interaksi tekan lama diselaraskan dengan mode pilih banyak (Fase 2b).
- **Keputusan pemilik (14 Nov 2026)**:
  - Sub-fase: 3a halaman Album (tanpa DB), 3b album virtual (DB v3), 3c grup (v4), 3d urutan drag (v5).
  - "Terbaru" = album "Semua" sebelumnya; Video = semua video lintas folder. Urutan Album penting tetap; drag (3d) hanya di "Album saya" — "Semua/Terbaru tetap pertama" terpenuhi karena berada di section tetap.
  - "Album saya" = folder perangkat selain album penting + album virtual dalam satu daftar; semuanya bisa digrup dan diurutkan.
  - Tambah item ke album virtual: toolbar mode pilih ("Tambah ke album"), ikon di bar bawah viewer, dan pemilih item langsung setelah album baru diberi nama.
  - "Lihat semua" = grid semua folder perangkat (termasuk yang penting, nama asli, urut abjad) + album otomatis.
  - Album penting yang kosong / foldernya tidak ada disembunyikan; Favorit tetap tampil walau 0.
- **3a — selesai** (lolos uji HP): section "Album penting" (Terbaru, Favorit, Kamera, Screenshot, Video, Download; ikon jenis di lingkaran scrim kanan atas cover) + "Lihat semua", lalu "Album saya" (folder lain, jumlah album di kanan). Folder penting dicocokkan dari nama (`Camera`, `Screenshots`/`Screenshot`, `Download`/`Downloads`, tanpa beda huruf); nama sama di beberapa bucket → isi terbanyak jadi album penting, sisanya di "Album saya". Kode: `lib/data/album_sections.dart`, `lib/features/albums/` (`albums_page`, `album_card`, `album_entries`, `album_detail_page`, `all_albums_page`).

- **3b — selesai** (lolos uji HP): album virtual.
  - DB migrasi v3 (`IF NOT EXISTS`): `valbums(id, name, created_at)` (id = ms epoch dibuat aplikasi) + `valbum_items(album_id, asset_id, added_at, PK)`, indeks `asset_id`. `VirtualAlbumStore` (`lib/data/virtual_album_store.dart`) pola Favorit/Tag; disediakan lewat `VirtualAlbumScope`. Item yang file-nya sudah dihapus dibersihkan saat isi album dimuat.
  - Buat: tombol + di bilah atas Album → dialog nama (wajib diisi, maks 50 karakter, tidak boleh kembar antar album virtual tanpa beda huruf) → isi album terbuka dengan pemilih item (grid Terbaru, mode pilih, "Tambah (N)") di atasnya; Batal = album kosong tetap ada.
  - Isi album memakai `AlbumDetailPage`: + Tambah item (item yang sudah ada tampil tercentang), menu ⋮ Ganti nama / Hapus album (konfirmasi → snackbar "Urungkan"; file tidak dihapus). Isi urut tanggal dibuat; cover = item terbaru (otomatis).
  - Tambah ke album: aksi "Ke album" di toolbar mode pilih (Gambar & isi album) → sheet daftar album + "Album baru" → snackbar "N item ditambahkan · Urungkan"; ikon `library_add` di bar bawah viewer setelah Info (terisi bila item ada di album virtual, tanpa snackbar). Aksi "Keluarkan" di mode pilih isi album virtual (+ Urungkan).
  - "Album saya": album virtual (terbaru dibuat dulu, ikon penanda `collections_bookmark`) di depan folder perangkat sampai urutan drag (3d). Tidak tampil di "Lihat semua". Album virtual kosong tetap tampil.
  - Catatan: album virtual hanya ada di Galliera (tidak terlihat aplikasi lain, hilang bila data aplikasi dihapus).

- **3c — selesai** (lolos uji HP): grup album.
  - DB migrasi v4 (`IF NOT EXISTS`): `album_groups(id, name, created_at)` (id = ms epoch) + `album_group_members(member_key PK, group_id, added_at)`, indeks `group_id`. `member_key` = `folder:<bucket id>` (`AssetPathEntity.id`) atau `valbum:<id>`; PK menjamin satu album hanya di satu grup. `AlbumGroupStore` (`lib/data/album_group_store.dart`) + `AlbumGroupScope`; UI di `lib/features/album_groups/`.
  - Tombol + di Album → menu "Album baru / Grup baru". Grup baru: dialog nama (wajib, maks 50, tidak kembar antar grup tanpa beda huruf; boleh sama dengan nama album) → halaman grup + pemilih album di atasnya; Batal = grup kosong tetap ada.
  - Pemilih album: grid album "Album saya" yang tidak di grup lain, centang di kiri atas; anggota tampil tercentang, hapus centang = keluarkan. Tanpa tekan lama (dicadangkan untuk drag 3d).
  - Kartu grup: cover album pertama + dua lapisan kartu di belakang, ikon `folder` di scrim, teks "N album". Grup kosong tetap tampil. Halaman grup: grid album, ⋮ Atur album / Ganti nama / Hapus grup (konfirmasi → album kembali ke "Album saya", tidak ada file/album yang dihapus → snackbar "Urungkan").
  - "Album saya": grup (terbaru dulu) → album virtual → folder sampai drag (3d); label "X grup · Y album". Tidak bersarang; album penting tidak bisa digrup (folder yang menjadi album penting tampil di sana, keanggotaannya tetap tersimpan). Folder yang hilang tetap tercatat, tidak ditampilkan/dihitung. Album virtual yang dihapus keluar dari grupnya; "Urungkan" mengembalikannya. "Lihat semua" tidak berubah.
  - Catatan: bucket id berubah bila folder diganti nama/dipindah → folder keluar dari grup.

- **3d — selesai** (lolos uji HP): urutan album manual (drag).
  - DB migrasi v5 (`IF NOT EXISTS`): `album_order(item_key PK, position)`; item_key = member key album atau `group:<id>`. Satu tabel untuk semua daftar ("Album saya" dan isi tiap grup), karena satu album hanya ada di satu daftar. Setelah drag, posisi item yang tampil di daftar itu ditulis ulang 0…n-1. Logika di `AlbumGroupStore` (`sortByPosition`, `reorder`).
  - Paket `reorderable_grid` (`SliverReorderableGrid`): tekan lama = angkat kartu (getar, membesar + bayangan elevation-3), kartu lain bergeser, auto-scroll di tepi; ketuk tetap membuka. Berlaku di "Album saya" (grup dan album bebas bercampur) dan di dalam grup; Album penting & "Lihat semua" tidak bisa diurutkan.

- **Tambahan setelah Fase 4 — selesai** (lolos uji HP): isi album (folder, virtual, Favorit) dikelompokkan per tanggal seperti Gambar; ikon filter kanan atas = Hari / Bulan / Tahun (diingat di preferensi, berlaku untuk semua album). Swipe viewer dan seleksi seret mengikuti urutan grid; Favorit ikut urut tanggal. Perbaikan: album virtual & Favorit dimuat ulang dengan entitas baru saat galeri berubah, sehingga ganti tanggal langsung memindah posisi item.
  - Item tanpa posisi (baru dibuat, baru masuk/keluar grup, belum pernah di-drag) tampil paling depan dengan urutan bawaan (grup → album virtual → folder). Hapus grup → anggotanya kembali ke "Album saya" di depan; "Urungkan" mengembalikan posisi grup dan urutan isinya. Posisi folder yang hilang / album virtual yang dihapus dibiarkan (agar "Urungkan" kembali ke tempatnya).
  - Tanpa snackbar/Urungkan (mengubah urutan tidak destruktif).
- **Backlog Fase 3**: drop album ke kartu grup untuk memasukkannya; menu urutkan otomatis (Nama / Terbaru / kembalikan urutan bawaan).

## Fase 4 — Hapus, share, kolase

- Hapus: konfirmasi → tong sampah 30 hari bila didukung + snackbar "Urungkan" 5 detik.
  - **Rencana 4a (disetujui 16 Nov 2026; selesai 17 Nov 2026, lolos uji HP):** Android 11+ memakai Sampah sistem (`MediaStore.createTrashRequest`; sistem mengisi `DATE_EXPIRES` = +30 hari lalu menghapus permanen saat perawatan rutin — durasi tidak bisa diubah; ID MediaStore tetap → favorit/tag aman saat dipulihkan). Android ≤ 10: hapus permanen dengan konfirmasi, tanpa Urungkan.
  - Izin: **tawarkan "Pengelola media"** (`MANAGE_MEDIA`, cek `MediaStore.canManageMedia()`) saat pertama kali Hapus — "Buka Pengaturan" / "Nanti saja", tidak diulang terus, bisa dibuka lagi dari halaman Sampah. Diizinkan → konfirmasi Galliera + Urungkan/Pulihkan instan; tidak → dialog sistem tiap aksi.
  - Titik masuk: tombol Hapus di bar preview viewer (lalu pindah ke item berikutnya / tutup bila terakhir) dan toolbar mode pilih. Snackbar "N item dipindah ke Sampah · Urungkan" 5 detik.
  - Album **Sampah** di halaman Album: sisa hari per item (dari `DATE_EXPIRES`), Pulihkan, Hapus permanen, Kosongkan Sampah (dengan konfirmasi).
  - File: `android/.../MediaTrashHandler.kt` (baru), `lib/data/media_trash.dart`, `lib/features/trash/`; ubah viewer, toolbar mode pilih, halaman Album.
  - Catatan implementasi: favorit, tag, dan isi album virtual milik item di Sampah **tidak dibersihkan** (dicek ke MediaStore sebelum membersihkan id yang "hilang"), jadi kembali utuh saat dipulihkan. Item di Sampah belum bisa dibuka di viewer (photo_manager tidak bisa mengambilnya) — ketuk = pilih.
- Urutan Fase 4: 4a Hapus → 4b Bagikan → 4c Kolase.
- Share: share sheet Android, satu atau banyak item.
  - **4b selesai 17 Nov 2026, lolos uji HP:** URI MediaStore dikirim langsung ke share sheet (`ACTION_SEND`/`ACTION_SEND_MULTIPLE` + izin baca sementara), tanpa menyalin file; jenis foto/video dicek di native dari id. Maks 500 item sekali bagikan. Tanpa konfirmasi sukses; mode pilih tetap aktif setelah share sheet terbuka. File: `MediaShareHandler.kt` (channel `galliera/media_share`), `lib/data/media_share.dart`.
  - Tata ulang bar aksi (permintaan pemilik): bar bawah preview = Bagikan · Favorit · Info · Edit (ikon nonaktif sampai Fase 5) · Hapus; Tag dan Tambah ke album pindah ke menu ⋮ bar atas preview. Toolbar mode pilih = Bagikan · Favorit · Buat (ikon nonaktif sampai kolase 4c) · Ke album · Hapus; Tag (dan Keluarkan di album virtual) pindah ke menu ⋮ bilah atas mode pilih.
- Kolase 2–12 foto: tata letak sesuai jumlah, slider ketebalan border, borderless, latar putih atau blur foto. Simpan sebagai gambar baru; render pada resolusi terkontrol (tidak OOM dengan 12 foto).
  - **Rencana 4c (disetujui 17 Nov 2026; selesai 17 Nov 2026, lolos uji HP):** mode pilih → 2–12 foto (lebih dari 12 dipertimbangkan nanti) → ketuk **Buat** → editor kolase layar penuh (pratinjau langsung, thumbnail kecil).
  - Toolbar bawah editor: kiri **Bingkai** (ketuk berputar: Putih → Blur foto → Tanpa; blur memakai foto di sel pertama), tengah **Rasio** (berputar: 1:1, 4:5, 3:4, 9:16, 16:9), kanan **Tata letak** (deretan template sesuai jumlah foto). Slider ketebalan bingkai tampil saat bingkai aktif. Simpan di bar atas.
  - Per sel: geser + zoom (cubit) foto; tekan lama lalu seret ke sel lain = tukar posisi.
  - Render di native (thread latar): sisi panjang 2160 px, bingkai 0,5–2,5 % sisi pendek kanvas, tiap foto di-decode seukuran kebutuhan sel (maks 12 MP sementara, langsung dibuang), JPEG 92; progres + Batal. Simpan ke folder Collage yang ada (atau `Pictures/Collage/`), lalu editor diganti viewer yang menampilkan kolase baru.
  - File: `lib/features/collage/` (collage_page, collage_layouts), `lib/data/collage_renderer.dart`, `android/.../CollageRenderer.kt`; ubah toolbar mode pilih, `media_saver.dart`, `MainActivity.kt`.
- **Backlog Fase 4**: eksplorasi template kolase lain (mis. sel besar + kecil, bobot baris tidak rata) dan rasio lain; kolase > 12 foto dipertimbangkan.

## Fase 5 — Edit dan ekspor

Ruang lingkup diperbarui dari hasil diskusi UX 17 Nov 2026.

**5a — Edit foto**
- 3 tab: Potong & Putar | Filter | Atur. Bar atas: Batal · Simpan (split button: bawaan "Simpan salinan", dropdown "Timpa asli" + konfirmasi).
- Timpa asli (keputusan 20 Nov 2026): file asli disalin dulu ke penyimpanan internal aplikasi, lalu ditimpa (dialog izin sistem bila perlu); snackbar "Urungkan" mengembalikan file asli. Cadangan disimpan 30 hari (dibersihkan otomatis setelahnya); selama itu menu ⋮ preview foto berisi "Kembalikan ke asli".
- Keputusan 20 Nov 2026 (lintas sub-fase): urutan kirim = urutan pilih (nomor badge di thumbnail mode pilih, berlaku juga untuk Bagikan & Kolase); Bagikan = bottom sheet 5c; urutan pengerjaan **5c → 5b → 5a**.
- Tekan lama foto = bandingkan dengan asli. Undo/redo; reset per alat dan reset semua.
- Potong: Bebas, Asli, 1:1, 4:5, 3:4, 9:16, 16:9; putar 90°, flip, luruskan ±45° (haptic di 0°).
- Filter: 8–12 filter + slider intensitas.
- Atur: kecerahan, kontras, saturasi (+ kehangatan); slider −100..100 berpusat di 0; ketuk dua kali = reset.
- Pratinjau lewat matriks `ColorFilter` (GPU); render resolusi penuh saat simpan di isolate + progres.
- Salinan: EXIF (tanggal ambil) ikut disalin; nama `NAMA_edit.jpg`; setelah simpan buka salinan + thumbnail kiri bawah.
- Keluar tanpa simpan = dialog "Buang perubahan?".
- Implementasi bagian 1 (21 Nov 2026, lolos uji HP): `lib/editor/` (matriks warna, preset, `PhotoEdit` + riwayat), `PhotoRenderHandler.kt` (decode ≤48 MP, matriks per potongan baris di tempat, JPEG 95, salin EXIF, orientasi normal). Salinan disisipkan sebelum foto asli di viewer + thumbnail konfirmasi. Tampilan editor masih tahap awal (fungsi jalan) — dirapikan bersama review R / ruang kerja Editor foto.
- Implementasi bagian 2 (21 Nov 2026, lolos uji HP): `PhotoGeometry` (putar 90° → flip → luruskan dengan perbesaran menutup bingkai → potong 0..1), urutan sama di pratinjau Flutter (`geometry_view.dart`) dan render native (`Matrix` + `Canvas`); dengan geometri batas decode 30 MP (bitmap kedua).
- Implementasi bagian 3 (21 Nov 2026, lolos uji HP; keputusan pemilik): Timpa asli **hanya JPEG/PNG/WebP**, ditimpa dengan format yang sama (HEIC & lainnya tidak bisa ditimpa; menu nonaktif "Hanya untuk JPEG, PNG, WebP"; Simpan salinan tetap bisa); GIF tanpa tombol Edit. Split button Simpan sesuai `docs/EDITOR.md`. Cadangan = file paling asli (satu per foto) di `files/originals/`, tabel `original_backups` (DB v7), dibersihkan setelah 30 hari saat aplikasi dibuka. Tulis ulang lewat `MediaEditHandler.writeFrom` (alur izin sama dengan ganti nama/tanggal; id tetap).

**5b — Potong klip (baru)**
- Tombol Edit di preview video membuka Potong klip (foto → editor foto).
- Trimmer + scrub presisi (pakai ulang komponen GIF).
- Mode simpan: **Presisi** (bawaan; re-encode kualitas tinggi, resolusi & fps sama, audio disalin) / **Cepat** (tanpa render, menempel ke keyframe, label "bisa meleset ±1–2 detik").
- Simpan ke folder "Klip", thumbnail kiri bawah, tombol "Kirim ke editor" di halaman yang sama.

- Implementasi bagian 1 (20 Nov 2026): Presisi = Media3 Transformer 1.8.0 (encoder hardware, *trim optimization*, bitrate ±1,2× sumber; cadangan FFmpeg x264 bila gagal); Cepat = FFmpeg `-c copy`. Handle aktif (ketuk label Awal/Akhir) digeser per frame dengan ‹ ›. Klip ke folder Klip (`Movies/Klip/` bila belum ada), nama `<nama video>_klip.mp4`. Uji HP: klip ±28 detik selesai cepat (Media3, tanpa cadangan).
- Bagian 2 (keputusan 20 Nov 2026, selesai & lolos uji HP): tanggal klip = waktu simpan; bila video asal ada di album virtual, klip otomatis ikut masuk album itu dan di dalam album diurutkan/dikelompokkan memakai tanggal video asal (tabel `clip_origins`). Thumbnail klip diberi ikon gunting (menggantikan ▶ di badge durasi). Tanggal sama: klip di **kiri** video asalnya, klip terbaru paling kiri. Klip lama (dibuat sebelum bagian 2) tidak punya catatan asal.

**5c — Kirim ke editor**
- Rancangan awal (bottom sheet "Kirim ke <editor terakhir>" + daftar editor + "Lainnya…") dicoba di HP 20 Nov 2026 lalu **diganti** atas masukan pemilik (membingungkan): Bagikan = share sheet sistem biasa, dengan aplikasi rekomendasi yang terpasang ditaruh paling depan (`EXTRA_INITIAL_INTENTS`): WhatsApp (+ Business), CapCut, Instagram, Facebook, Messenger, Threads, TikTok, Telegram. Tidak ada tombol baru di toolbar.
- `ACTION_SEND`/`ACTION_SEND_MULTIPLE`, URI MediaStore asli, `FLAG_GRANT_READ_URI_PERMISSION` (jalur 4b).
- Urutan kirim = urutan pilih: nomor di badge (lingkaran 22 dp di kiri atas; putih + teks hitam di mode terang, kebalikannya di mode gelap). Badge hanya di grid Gambar dan isi album (Sampah & pemilih item tetap centang); Pilih semua / seret-pilih menambah di belakang (seret = arah jari); batal pilih → nomor di belakangnya maju. Kolase ikut urutan pilih; Hapus/Favorit/Ke album tetap urut grid.
- Chip filter Gambar tetap tampil (redup, tidak bisa diketuk) selama mode pilih agar tinggi bilah atas tidak berubah (sebelumnya grid melompat ke atas saat seret-pilih dari baris teratas).
- Uji di HP: aplikasi rekomendasi tampil di depan; CapCut menerima banyak file dan urutannya benar.
- Nanti: editor/aplikasi lain milik pengguna di luar daftar rekomendasi.

## Fase R — Review tampilan & alur (mulai 25 Nov 2026)

Keputusan cakupan: rombakan Editor video ke arah "CapCut lite" (`ISU-020`) digeser ke **Fase 6**; di Fase R Editor video cukup dipoles kecil (seperti `ISU-019`). Pengerjaan dilakukan bertahap per kelompok temuan review agar kualitas terjaga.

| ID | Area | Masukan / masalah | Solusi | Prioritas | Status |
| --- | --- | --- | --- | --- | --- |
| R1 | Album | Baru ada album virtual; pengguna juga ingin bisa membuat **album asli** yang tersimpan sebagai folder di perangkat | Menu `+` Album → *Album baru* (folder `DCIM/<Nama>/`), *Album virtual baru*, *Grup baru*. Menambah item ke album asli selalu menanyakan **Salin** atau **Pindah** (`MediaFolderHandler.kt`: API 29+ Pindah via update `RELATIVE_PATH` sehingga ID/favorit/tag utuh; Salin via insert MediaStore) | Tinggi | Selesai (lolos uji HP) |
| R2 | Album (Grup) | Grup album sebelumnya boleh mencampur album asli (folder) dan album virtual | Grup homogen: hanya boleh berisi **album asli saja** ATAU **album virtual saja**. Di pemilih anggota grup, jenis grup **otomatis mengunci** mengikuti album pertama yang dipilih (terbuka lagi bila semua pilihan dihapus); guard defensif di `AlbumGroupStore` | Tinggi | Selesai (lolos uji HP) |
| R3 | Viewer ⋮ & Mode pilih | "Tambah ke album" / "Ke album" sebelumnya hanya menuju album virtual | Dimodifikasi menjadi **"Tambahkan ke ›"** (menu ⋮ preview) dan **"Tambah ke"** (toolbar mode pilih) yang membuka 4 opsi: *Album yang sudah ada (asli)*, *Album virtual*, *Album baru (asli)*, *Album virtual baru* (`add_to_album_flow.dart`) | Tinggi | Selesai (lolos uji HP) |
| R4 | Viewer (foto) | Zoom foto hanya bisa pakai cubit; saat posisi zoom-in digeser malah langsung pindah ke foto sebelah | Double-tap cepat zoom-in halus (1,5×) tepat di posisi jari & double-tap lagi kembali 1× (`_ImageView`); kunci swipe `PageView` selama skala > 1,02× agar geser jari sepenuhnya pan area foto | Tinggi | Selesai (lolos uji HP) |

## Fase 6 — kandidat (belum dirancang; dicatat 21 Nov 2026)

Arah branding (diskusi pemilik 21 Nov 2026): *galeri untuk penonton dan kreator — tonton nyaman, tangkap momen per frame, rapikan tanpa duplikat, kirim ke editor berurutan.* Fase 6 menutup celah antara klaim itu dan isi aplikasi. Belum ada sub-fase, kriteria selesai, atau urutan; dirumuskan bersama pemilik setelah review R.

- **Mode kunci video** — rancangan sudah ada (lihat "Mode kunci video" di Fase 1): Screenshot, GIF, Play/Pause, dan scrub tetap aktif saat terkunci.
- **Cinematic mode (6a)** — Mode Sinematik di pemutar video + persiapan timeline otomatis:
  - **6a Bagian 1 (selesai 26 Nov 2026, lolos uji HP):**
    - Posisi tombol terpisah dari ukuran tampilan: saat **landscape** di bar atas pemutar (`theaters_rounded`), saat **portrait** tetap di menu **⋮** (*Mode sinematik*). Menimpa ukuran tampilan saat aktif & kembali ke pilihan pengguna saat mati; memilih ukuran tampilan saat sinematik aktif mematikan sinematik (override manual sesi).
    - Tampilan & 3 status: **MATI** (ukuran tampilan pilihan pengguna, ikon outlined), **AKTIF** (menyala & orientasi cocok → `BoxFit.cover` + bar hitam `#000000` `kCinematicBarPct = 0.10` atas-bawah, ikon filled), **DITANGGUHKAN** (menyala tapi orientasi tidak cocok → ukuran tampilan pilihan pengguna tanpa zoom/ambient khusus, ikon outlined + badge titik + tooltip arahan rotasi). Mode immersive penuh selama AKTIF.
    - Rotasi & animasi menurut pemicu: tap tombol MATI → AKTIF memakai koreografi staggered `kCinematicEnterMs = 500 ms` (`Easing.emphasizedDecelerate`: zoom `0..0.9`, bar `Transform.translate` dari tepi `0.24..1.0`); tap AKTIF → MATI `kCinematicExitMs = 350 ms` (`Easing.emphasizedAccelerate`: bar keluar `0..0.7`, zoom `0.15..1.0`); rotasi → DITANGGUHKAN instan; rotasi → AKTIF lagi zoom instan + bar fade-in `kCinematicResumeFadeMs = 150 ms`; `Video`, bar, dan kontrol di `RepaintBoundary` terpisah; hormati `disableAnimations`. Auto-rotate NYALA: layar bebas ikut sensor (tanpa tombol putar); auto-rotate MATI: tombol `screen_rotation` 48dp ~3 dtk saat HP diputar berlawanan; tap saat DITANGGUHKAN → MATI tanpa memutar layar. Segmen otomatis hanya jalan saat orientasi cocok.
    - Keluar manual: animasi zoom + bar keluar `350 ms` **dulu**, baru pulihkan orientasi berdasarkan `Settings.System.ACCELEROMETER_ROTATION` (`galliera/system_settings`: nyala = lepas kunci sensor, mati = kembali ke orientasi tersimpan). Back ke galeri selalu kembali ke portrait + pulihkan system UI.
    - Persiapan timeline otomatis: DB v8 tabel `cinematic_segments(id, asset_id, start_ms, end_ms, bar_pct, transition_ms)` + `CinematicStore`/`CinematicScope`; pemutar otomatis masuk/keluar segmen tanpa memutar layar; override manual sesi; 3 status ikon (outlined / filled / outlined + badge titik).
  - **Backlog 6a (belum dikerjakan):**
    - Tab **"Sinematik"** di editor video: tandai segmen di filmstrip (memakai trimmer yang sama dengan Potong), `barPct` per segmen, pratinjau langsung.
    - Keputusan terbuka: saat ekspor/kirim ke editor, sinematik dibakar ke video atau dikirim polos (usul: pilihan di menu Simpan, default polos).
    - Uji banding: `kCinematicBarPct = 0.10` vs rasio target `2.39:1` untuk video landscape.
- **Alat clipper lanjutan** (memudahkan editor/clipper): Info klip "Dipotong dari", Ambil audio, kecepatan putar, info teknis video — lihat backlog. *(Keranjang klip masuk **Fase 7** dan Maraton album masuk **Fase 8**.)*
- **Keputusan pemilik (25 Nov 2026)**: rancangan ulang Editor video "CapCut lite" (ISU-020) dikerjakan di **Fase 6** bersama alat clipper (di review R cukup polesan kecil).

## Infrastruktur (I1, I2) — dicatat 26 Nov 2026

### I1 — Backup kurasi lokal (menyela Fase 6)
- **Android Auto Backup:** `allowBackup` + aturan backup yang menyertakan `galliera.db` dan `SharedPreferences`. Uji restore setelah uninstall/install (termasuk instal di luar Play Store).
- **Ekspor JSON via SAF:** pengguna pilih lokasi sekali; ekspor ulang otomatis, debounce 10 dtk setelah perubahan album/grup/tag/urutan/favorit; simpan 3 versi terakhir.
- **Isi JSON:** album virtual, grup, urutan, tag, favorit, segmen sinematik. Kunci item = path relatif + nama file + ukuran + tanggal ambil (+ asset id sebagai petunjuk).
- **Instal baru & DB kosong:** kartu *"Punya cadangan Galliera? Pulihkan"* → pemilih file → pencocokan → ringkasan *"182 dari 190 item ditemukan"*.
- **Pengaturan:** *"Cadangan terakhir: \<waktu relatif\>"*, tombol **Cadangkan sekarang** / **Pulihkan**.
- **Batasan izin:** jangan pakai `MANAGE_EXTERNAL_STORAGE`.

### I2 — Audit migrasi DB
- Audit migrasi `galliera.db` (v1→terbaru): pastikan upgrade dari setiap versi lama ke versi terbaru teruji.
- Backup otomatis `galliera.db` sebelum migrasi; gagal migrasi tidak menghapus data pengguna.
- Jika semua sudah terpenuhi, catat temuan dan tandai selesai.

## Fase 7 — Keranjang klip di pemutar (dirancang 26 Nov 2026)

- **Tombol "Tandai" di overlay kontrol:** tap 1 = titik awal (otomatis mundur 2 dtk, bisa diatur), tombol berubah jadi *"Selesai tandai"*; tap 2 = titik akhir. Tekan lama = klip 10 dtk terakhir.
- **Visual seek bar:** rentang tertandai tampil sebagai blok berwarna di seek bar. Saat titik awal menunggu, indikator kecil tetap terlihat walau kontrol tersembunyi.
- **Chip "N klip" dekat seek bar** → bottom sheet: thumbnail, durasi, hapus, urutkan ulang, *"Rapikan"* (buka trimmer klip itu).
- **Persistensi:** keranjang lintas video, disimpan di DB lokal, bertahan saat aplikasi ditutup.
- **"Kirim semua":** render batch di foreground service + notifikasi progres (pengguna tetap bisa menonton), mode Presisi/Cepat seperti Potong klip, lalu sheet Bagikan dengan urutan keranjang.
- **Batasan UX:** tanpa gestur baru. *"Potong dari sini"* di menu ⋮ tetap ada.

## Fase 8 — Maraton album (dirancang 26 Nov 2026)

- **Urutan per album:** Tanggal / Nama (alami) / Manual, diingat per album. Urut Nama / Manual → tanpa header tanggal.
- **Lanjut tonton:** hanya video ≥ 3 menit; simpan posisi tiap ~5 dtk + saat jeda/keluar; lanjut otomatis jika posisi > 30 dtk dan sisa > 30 dtk; snackbar *"Diputar dari 12:40 · Mulai dari awal"*.
- **Penanda progres:** bilah progres 3dp warna `primary` di bawah thumbnail untuk video yang sudah ditonton sebagian.
- **Putar otomatis berikutnya:** hanya jika pemutar dibuka dari album/grup, mengikuti urutan album; hitung mundur 5 dtk *"Berikutnya: \<nama\>"* + Batal; toggle di menu ⋮ pemutar.

## Menu ⋮ — rencana isi (diskusi UX 17 Nov 2026)

Item diaktifkan saat fiturnya dikerjakan; `|` = pemisah grup.

- Preview foto: Tag, Tambah ke album | Buka dengan…, Salin gambar, Jadikan wallpaper.
- Preview video: Tag, Tambah ke album | Buka dengan…, Ambil audio.
- Pemutar video: Kecepatan putar (0.25/0.5/1/1.5/2×), Putar ulang ✓, Kunci layar | Potong dari sini, Info video.

## Backlog lintas fase (urut prioritas)

- **Tinggi**: kecepatan putar; info teknis video di panel info (fps, resolusi, codec, bitrate).
- **Sedang**: panel Info klip: baris "Dipotong dari: <nama video>" (ketuk = buka video asal); Ambil audio (.m4a). *(Keranjang klip dipindah ke **Fase 7**.)*
- **Efek tampilan pemutar (paket, prioritas belum ditentukan; diskusi 20 Nov 2026)**:
  - *Filter warna*: `ColorFiltered` (matriks warna GPU) di atas `Video` — mono, sepia, warm/cool, kecerahan/kontras/saturasi/fade, preset + intensitas; berbagi preset & kode dengan filter 5a. Jangan pakai `vf` mpv (CPU, memutus decoder hardware). Efek non-warna (vignette, grain, LUT) butuh fragment shader.
  - *Cinematic bars (letterbox)*: dua pita hitam meluncur masuk/keluar (ease-in-out ±0,5–0,8 dtk) ke rasio 2.39:1 (16:9 → pita ±13% tinggi atas & bawah); pemicu manual atau titik masuk/keluar yang ditandai di timeline. Video tegak: target 1:1/4:5 atau hanya untuk video mendatar; pita mengikuti area video (mode Isi layar).
  - Tempat UI: menu ⋮ pemutar. Ekspor: screenshot ikut otomatis; klip/GIF butuh efek sendiri (Media3 efek GPU / FFmpeg `drawbox` berekspresi `t`) — tentukan apakah efek hanya untuk menonton atau ikut ke hasil.
  - *Hasil uji coba cinematic bars (20 Nov 2026, kode sudah di-revert)*: animasi pita (0,7 dtk, easeInOutCubic) dan pemicu otomatis dari momen yang ditandai **terasa bagus**, ringan. Perbaikan untuk versi sungguhan:
    - **Tampilan sinematik = selebar layar, pita hanya atas & bawah** (seperti cutscene game / bioskop; tidak boleh ada bar kiri-kanan). Di landscape, mode Pas punya bar kiri-kanan bawaan (video 16:9 di layar ±20:9) → saat sinematik aktif, tampilan otomatis *fit width* dan pita dihitung dari layar (area terlihat 2.39:1 penuh). Mode Ambient / Isi layar / Regangkan dialihkan sementara, dikembalikan saat sinematik dimatikan.
    - **Menandai momen jangan memakai trimmer potong klip** (membingungkan: satu timeline untuk dua tugas). Pisahkan: mode/tab "Sinematik" sendiri atau baris timeline kedua berisi blok momen (tambah, geser, hapus per momen).
- **Rendah**: album tersembunyi/terkunci; bersihkan foto mirip/duplikat.

## Status kosong, error, aksesibilitas

- Setiap layar punya status kosong/gagal/izin ditolak dengan satu aksi lanjut.
- Target sentuh 48dp, semantics label pada ikon, dukung font besar dan mode gelap.

## Asumsi (konfirmasi ke pemilik bila ragu)

- "Keduanya" pada reverse = ping-pong.
- Album buatan pengguna: bisa **album asli** (folder di `DCIM/<Nama>/`) atau **album virtual** (lokal Galliera).
- Tag tidak ikut terbawa bersama file.

## Metrik

- Ketuk GIF → tersimpan < 20 detik.
- Tidak ada frame drop berarti saat scroll grid dan saat screenshot (cek Flutter DevTools, mode profile).
- Buka video → klip terkirim ke CapCut < 30 detik.
- Porsi kirim yang memakai tombol 1 ketukan ("Kirim ke <editor terakhir>").
- Jumlah "Buang perubahan?" di editor foto.
