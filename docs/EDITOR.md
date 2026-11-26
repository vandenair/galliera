# Spesifikasi layar editor (Fase 5)

Acuan visual: kanvas "Galliera Mock" di claude.ai, baris "Fase 5" (Editor foto, Editor video, Bagikan / Kirim ke editor). Dokumen ini adalah versi tertulisnya untuk implementasi.

## Aturan umum kedua editor

- Selalu **tema gelap** (token kolom Dark di DESIGN.md), apa pun tema sistem. Area media berlatar hitam `#000000`.
- Font Poppins, ikon Material Symbols Rounded. Ikon tab aktif terisi (fill 1), tidak aktif outlined.
- Struktur vertikal (layar 390×844 dp sebagai acuan):

| Bagian | Tinggi | Isi |
| --- | --- | --- |
| Top app bar | 64 | Kiri: icon button Tutup (`close`). Kanan: split button Simpan |
| Area media | Foto 440 / Video 268 | Pratinjau langsung |
| Panel alat | sisa | Isi berganti sesuai tab |
| Tab alat | 72 | Tab tetap: ikon di atas label 12sp; aktif = warna primary + garis indikator 3dp di tepi atas; latar `surfaceContainerLow` + garis atas `outlineVariant` |

- **Split button Simpan** (MD3): dua bagian dengan jarak 2dp, tinggi 40. Kiri "Simpan" (radius 20/4/4/20) = aksi default **Simpan salinan**. Kanan ikon `expand_more` (radius 4/20/20/4) membuka menu (item tinggi minimal 48dp, latar `surfaceContainerHigh`, radius 8).
- **Tutup dengan perubahan belum disimpan** → dialog "Buang perubahan?" (Batal / Buang).
- **Slider**: `Slider` MD3 dengan label nama di kiri atas (12sp, `onSurfaceVariant`) dan nilai di kanan atas. Ketuk dua kali = reset ke default. Haptic ringan saat melewati 0.
- **Chip pilihan** (rasio, kecepatan): tinggi 32, radius 8. Terpilih = `primaryContainer`/`onPrimaryContainer` tanpa border; lainnya = border 1dp `outline`, teks `onSurfaceVariant`. Baris chip bisa digeser horizontal.
- **Tombol alat** (Putar 90°, Balik, Atur ulang): lebar 88, tinggi minimal 56, ikon di atas label 12sp.
- Setelah simpan: tutup editor, buka hasil, tampilkan thumbnail konfirmasi kiri bawah (tanpa snackbar).

## Editor foto

Top bar: Tutup · Urungkan (`undo`) · Ulangi (`redo`) · … · split button Simpan.
- Urungkan/Ulangi nonaktif (opacity 0.38) bila riwayat kosong. Riwayat maks 50 langkah; satu tarikan slider = satu langkah.
- Menu Simpan: "Simpan salinan" (✓, default) · "Timpa asli" (subteks "Foto asli diganti") → dialog konfirmasi "Timpa foto asli?" dengan tombol Batal dan Timpa (warna error).

Area media:
- Foto di tengah, `BoxFit.contain`.
- Tombol bulat 48 di kanan bawah (`compare`, latar scrim media): **tahan = tampilkan asli**, lepas = kembali. Saat ditahan, label "Asli" muncul di tengah atas.

Tab:

| Tab | Ikon | Isi panel |
| --- | --- | --- |
| Potong & Putar | `crop_rotate` | 1) Slider "Luruskan" −45°..+45° (step 1, nilai "+12°"); 2) chip rasio: Bebas, Asli, 1:1, 4:5, 3:4, 9:16, 16:9; 3) tombol Putar 90° (`rotate_90_degrees_ccw`), Balik (`flip`), Atur ulang (`restart_alt`) |
| Filter | `photo_filter` | Baris thumbnail 64×64 radius 8 + nama di bawah: Asli, Hangat, Sejuk, Pudar, Kontras, Mono, Film, Senja. Terpilih = cincin 2dp primary (jarak 2dp) + nama warna primary. Di bawahnya slider "Intensitas" 0–100 (default 80; nonaktif saat Asli) |
| Atur | `tune` | 4 alat: Kecerahan (`light_mode`), Kontras (`contrast`), Saturasi (`water_drop`), Kehangatan (`thermostat`) — lingkaran 48 (terpilih `primaryContainer`) + label + nilai kecil berwarna primary jika ≠ 0. Di bawahnya satu slider −100..+100 untuk alat terpilih |

Saat tab Potong & Putar aktif, area media menampilkan **bingkai crop**: garis tepi putih 1dp, grid sepertiga (putih 45%), sudut berbentuk L 22dp tebal 3dp, area di luar bingkai digelapkan 60%. Seret sudut untuk mengubah ukuran (rasio terkunci kecuali Bebas), seret foto untuk menggeser, pinch untuk zoom. Meluruskan otomatis memperbesar foto agar tidak ada sudut kosong. Di tab lain, foto ditampilkan sudah terpotong.

Teknis: pratinjau dengan `ColorFiltered` (matriks dari filter × intensitas + atur) dan `Transform`; render resolusi penuh hanya saat simpan, di isolate, dengan progres. Salin EXIF tanggal ambil. Nama hasil `NAMA_edit.jpg`.

## Editor video

Top bar: Tutup · judul "Edit video" · … · split button Simpan. Menu Simpan: "Simpan salinan" (✓, default) · "Simpan & kirim ke editor" (subteks "Ke CapCut (terakhir dipakai)") → simpan lalu buka sheet Bagikan.

Area media (tinggi 268, hitam): video 16:9 di tengah; tombol putar 56 di tengah (scrim); kiri bawah posisi playhead `00:12.40` (angka tabular); kanan bawah info `1080p · 30 fps`.

Tab:

| Tab | Ikon | Isi panel | Status |
| --- | --- | --- | --- |
| Potong | `content_cut` | Lihat di bawah | **Fase 5** |
| Kecepatan | `speed` | Judul "Kecepatan 1×" + "Durasi hasil 15,45 dtk"; chip 0,25× · 0,5× · 1× · 1,5× · 2×; switch "Pertahankan nada suara" (default on) | Usulan, boleh backlog |
| Audio | `volume_up` | Switch "Bisukan audio"; slider Volume 0–200% (nonaktif bila bisu); tombol outlined "Ambil audio (.m4a)" (`music_note`) | Usulan, boleh backlog |
| Putar | `crop_rotate` | Chip rasio: Asli, 9:16, 1:1, 4:5, 16:9; tombol Putar 90°, Balik, Atur ulang | Usulan, boleh backlog |
| Sinematik | `theaters` | Tandai segmen sinematik di filmstrip (trimmer sama dengan Potong), atur `barPct` per segmen, pratinjau langsung; disimpan ke `cinematic_segments` (DB v8). Ekspor dibakar vs polos = keputusan terbuka (usul: pilihan di menu Simpan, default polos) | Backlog Fase 6 (model data & logika pemutar sudah siap di 6a Bagian 1) |

Bila hanya Potong yang dikerjakan di Fase 5, sembunyikan bar tab dan tampilkan panel Potong saja.

**Panel Potong** (dari atas ke bawah):
1. Rentang `00:12.40 – 00:27.85` (20sp, medium, angka tabular) dan di bawahnya "Durasi klip 15,45 dtk".
2. **Filmstrip + trimmer** tinggi 64: 10 frame thumbnail; handle kiri dan kanan 16dp warna primary dengan grip 3×20 (`onPrimary`); garis atas-bawah 2dp primary di antara handle; area di luar rentang digelapkan 60%; playhead garis putih 2dp sedikit melewati tinggi strip. Seret handle untuk mengubah titik; seret strip untuk scrub.
3. Slider posisi playhead per frame (0..jumlah frame).
4. Baris presisi: kiri "Awal di sini" (`first_page`), tengah tombol outlined bulat 48 `chevron_left` / label "1 frame" / `chevron_right`, kanan "Akhir di sini" (`last_page`). Durasi klip minimal 1 detik.
5. **Segmented button** Mode simpan (tinggi 40, border `outline`): "Presisi" (default) | "Cepat"; segmen terpilih `primaryContainer` + ikon check. Teks bantuan di bawahnya:
   - Presisi: "Render ulang dengan kualitas tinggi. Potongan tepat di frame yang dipilih."
   - Cepat: "Tanpa render ulang, jauh lebih cepat. Potongan menempel ke keyframe terdekat, bisa meleset ±1–2 dtk."

Teknis: Presisi = FFmpeg re-encode (resolusi & fps sama, CRF rendah, audio copy); Cepat = `-c copy`. Simpan ke folder "Klip". Progres + Batal selama render.

## Sheet Bagikan / Kirim ke editor

Dipicu tombol Bagikan (preview, mode pilih) dan "Simpan & kirim ke editor". Tema mengikuti aplikasi (mock: terang).

- Latar: mode pilih dengan **badge nomor urut** (1, 2, 3) di pojok kanan atas item terpilih (lingkaran 22, primary, angka putih); item terpilih sedikit mengecil (scale 0.9). Scrim 32%.
- **Bottom sheet** MD3: radius atas 28, latar `surfaceContainerLow`, drag handle 32×4.
  1. Judul "Bagikan 3 item" (22sp) + subteks "Dikirim sesuai nomor pilihan, file asli tanpa kompresi".
  2. **Tombol utama** lebar penuh, tinggi minimal 80, radius 16, `primaryContainer`: ikon/logo aplikasi 48 (radius 12) · "Kirim ke CapCut" (16sp) + "Terakhir dipakai" · ikon `send`. Satu ketukan langsung mengirim.
  3. Label "Editor lain" + baris aplikasi editor yang **terpasang** (ikon 56 radius 16 + nama): mis. VN, InShot, KineMaster. Memilih salah satu langsung mengirim dan menjadikannya "terakhir dipakai".
  4. Divider, lalu list item "Lainnya…" (`share`) + "Semua aplikasi (share sheet Android)".
- Pakai ikon aplikasi asli dari `PackageManager` (mock memakai huruf awal sebagai pengganti).
- Bila tidak ada editor terpasang: tombol utama disembunyikan, langsung tampilkan "Lainnya…".
