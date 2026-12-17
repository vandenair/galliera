# Galliera Design System

Kerangka **Material Design 3**, skin **netral minimalis dengan satu aksen**, ikon **Material Symbols Rounded**. Sumber: artifact "Galliera Design System" dan mock "Galliera Mock — Gambar & Album" di claude.ai.

## Prinsip

- Konten dulu: permukaan netral, foto yang membawa warna. Tanpa gradien dekoratif.
- Satu aksen (`primary`) hanya untuk yang interaktif atau aktif.
- Anatomi MD3 tidak diubah (padding, slot ikon, 48dp, state). Yang diganti hanya token.
- Elevasi tonal; bayangan hanya untuk yang mengambang (nav bar, FAB, menu).
- Grid foto rapat: gap 2dp, sudut 4dp.
- Viewer: mode preview dengan bar tampil mengikuti tema — latar (termasuk sisa rasio) dan bar atas/bawah solid `surface`, teks/ikon `onSurface`, nama file `titleMedium`. Bar disembunyikan (tap) atau pemutar video = latar hitam, imersif.

## Warna (light / dark)

Semua pasangan teks lolos kontras 4.5:1.

| Token (MD3 role) | Light | Dark | Dipakai untuk |
| --- | --- | --- | --- |
| primary | #2B5FD9 | #A8C3F5 | Tombol utama, centang pilihan, handle trimmer, link |
| onPrimary | #FFFFFF | #0B2A5E | Teks/ikon di atas primary |
| primaryContainer | #E3EBFB | #1E3A75 | Kapsul nav aktif, tombol tonal, chip terpilih |
| onPrimaryContainer | #0F2C66 | #DCE6FB | Ikon/teks di atas primaryContainer |
| surface | #FAFAFA | #0E0E10 | Latar halaman |
| surfaceContainerLow | #F4F4F5 | #161618 | Search bar, placeholder thumbnail |
| surfaceContainer | #EEEEF0 | #1C1C1F | Kartu, bottom sheet |
| surfaceContainerHigh | #FFFFFF | #26262A | Nav bar mengambang, menu, dialog |
| onSurface | #18181B | #F4F4F5 | Teks utama |
| onSurfaceVariant | #52525B | #A1A1AA | Teks sekunder, ikon tidak aktif |
| outline | #71717A | #8B8B93 | Border tombol/field outlined |
| outlineVariant | #D4D4D8 | #3F3F46 | Divider |
| error | #B3261E | #F2B8B5 | Hapus, render gagal |
| inverseSurface | #27272A | #F4F4F5 | Snackbar |
| onInverseSurface | #F4F4F5 | #18181B | Teks snackbar |
| media-scrim (custom) | rgba(0,0,0,.55) | sama | Badge durasi, latar ikon di atas foto |
| on-media (custom) | #FFFFFF | sama | Teks/ikon di atas media |

## Tipografi (Plus Jakarta Sans, skala MD3)

| Style | Ukuran / tinggi baris / weight | Dipakai untuk |
| --- | --- | --- |
| headlineMedium | 28 / 36 / 500 | Cadangan (tidak dipakai untuk judul tab — tab utama memakai app bar kecil) |
| titleLarge | 22 / 28 / 500 | Judul app bar (termasuk tab Gambar/Album/Studio/Jelajah), judul sheet |
| titleMedium | 16 / 24 / 500 | Header tanggal, judul section |
| bodyLarge | 16 / 24 / 400 | Input cari, list |
| bodyMedium | 14 / 20 / 400 | Teks isi, status kosong |
| labelLarge | 14 / 20 / 500 | Tombol, nama album |
| labelMedium | 12 / 16 / 500 | Jumlah item, chip |
| labelSmall | 11 / 16 / 500 | Badge durasi, label fast scroller |

## Spasi dan bentuk

- Spasi: 4 (dalam komponen), 8, 12 (gap grid album), 16 (margin layar), 24 (antar section); gap grid foto 2.
- Radius: xs 4 (thumbnail, badge), sm 8 (chip, menu), md 12 (kartu/cover album), lg 16 (FAB, sheet), xl 28 (nav bar mengambang, dialog), full (tombol, search bar, kapsul nav).
- Bayangan: elevation-3 halus = `0 4 16 rgba(0,0,0,.10)` untuk nav bar mengambang; kartu memakai tonal elevation (`surfaceContainerLow` / `surfaceContainer` / `secondaryContainer`) tanpa drop shadow tebal.

## Komponen per layar

| Layar | Komponen |
| --- | --- |
| Gambar | App bar kecil menempel (judul + icon button Cari, Pilih, Pengaturan), Search bar "Cari di Galeri atau #tag", filter chips pill penuh tonal (`StadiumBorder`, `surfaceContainerHigh` nonaktif / `secondaryContainer` aktif tanpa border), header tanggal + jumlah item, grid 4 kolom (bisa pinch 3/4/5), badge durasi video, ikon hati favorit, fast scroller dengan label bulan |
| Album | App bar kecil menempel (Buat), section "Album penting" + text button "Lihat semua", grid 3 kolom kartu (cover radius 12, empty state ikon samar di tengah, nama + jumlah di bawah, ikon jenis di atas scrim), section "Album saya" dengan kartu grup bertumpuk |
| Studio | Pusat kerja kreator: kartu Keranjang Klip aktif (menuju Checkout Klip), akses cepat Kolase Foto, riwayat Klip & GIF terbaru |
| Jelajah | Eksplorasi & utilitas: Lanjut Tonton (persiapan Fase 8), carousel Cerita, daftar cepat `#Tag`, Sampah, dan Pengaturan |
| Navigasi | Navigation bar MD3 versi mengambang: margin samping 20, bawah 16, tinggi 68, radius 28, `surfaceContainerHigh` + elevation-3 halus; 4 destinasi berlabel (Gambar, Album, Studio, Jelajah); aktif = ikon terisi (`fill: 1, weight: 600`) dalam kapsul 64×32 `secondaryContainer`; label aktif semi-bold `onSurface`, tidak aktif `onSurfaceVariant`. Konten tab mengalir di belakang bar (`Scaffold.extendBody`); tiap tab menambah ruang setinggi bar di akhir scroll |
| Pilih banyak | Top app bar kontekstual, checkbox di sudut thumbnail, bottom toolbar |
| GIF / kolase | Full screen, segmented button (Maju/Mundur/Keduanya), slider (border), linear progress + Batal |
| Hapus | Dialog konfirmasi → Snackbar "Urungkan" |

## Ikon (Material Symbols Rounded, opsz 24, wght 500 default / 600 aktif, grade 0)

Tidak aktif = outlined (fill 0, weight 500); aktif/toggle on = filled (fill 1, weight 600). Ikon bawaan favorit, kamera, screenshot, GIF, klip, video, plus, dan search dipertahankan; ikon tab bawah (Studio `movie_edit`, Jelajah `explore`) dan ikon utilitas lainnya memakai Material Symbols Rounded MD3.

| Aksi | Ikon |
| --- | --- |
| Tab Gambar / Album / Studio / Jelajah | photo_library / photo_album / movie_edit / explore |
| Cari, Tambah, Lainnya | search, add, more_vert |
| Favorit (toggle) | favorite |
| Hapus, Bagikan, Edit | delete, share, edit |
| Info / tag | info / sell |
| Kolase | dashboard |
| Screenshot frame, GIF | photo_camera, gif_box |
| Badge video | play_arrow |
| Grup album | folder |

## Implementasi Flutter

- Paket ikon: `material_symbols_icons` (varian Rounded = akhiran `_rounded`, mis. `Symbols.photo_library_rounded`; `Icon(..., fill: 1, weight: 600)` saat aktif, `weight: 500, opticalSize: 24` default). Fallback: `Icons.*_rounded` / `Icons.*_outlined`.
- Font: **Plus Jakarta Sans** dibundel di `assets/fonts/plus-jakarta-sans/` (didaftarkan di `pubspec.yaml` per weight: 400, 500, 600, 700 + italic; mudah ditukar lewat `AppTheme.fontFamily`). Tanpa `google_fonts` (aplikasi harus jalan offline). Setiap style memakai `leadingDistribution: TextLeadingDistribution.even` agar teks di tengah vertikal di chip/tombol; ukuran dan tinggi baris tetap dari tabel tipografi.
- Bottom bar: `NavigationBar` bawaan dibungkus wadah mengambang (lihat Komponen → Navigasi).
- `ColorScheme` dibuat **eksplisit** dari tabel di atas (bukan `fromSeed`), agar palet netral tidak tercampur warna seed:

```dart
const lightScheme = ColorScheme(
  brightness: Brightness.light,
  primary: Color(0xFF2B5FD9),
  onPrimary: Color(0xFFFFFFFF),
  primaryContainer: Color(0xFFE3EBFB),
  onPrimaryContainer: Color(0xFF0F2C66),
  secondary: Color(0xFF52525B),
  onSecondary: Color(0xFFFFFFFF),
  secondaryContainer: Color(0xFFE3EBFB),
  onSecondaryContainer: Color(0xFF0F2C66),
  error: Color(0xFFB3261E),
  onError: Color(0xFFFFFFFF),
  surface: Color(0xFFFAFAFA),
  onSurface: Color(0xFF18181B),
  onSurfaceVariant: Color(0xFF52525B),
  surfaceContainerLowest: Color(0xFFFFFFFF),
  surfaceContainerLow: Color(0xFFF4F4F5),
  surfaceContainer: Color(0xFFEEEEF0),
  surfaceContainerHigh: Color(0xFFFFFFFF),
  surfaceContainerHighest: Color(0xFFE7E7EA),
  outline: Color(0xFF71717A),
  outlineVariant: Color(0xFFD4D4D8),
  inverseSurface: Color(0xFF27272A),
  onInverseSurface: Color(0xFFF4F4F5),
  inversePrimary: Color(0xFFA8C3F5),
  surfaceTint: Colors.transparent, // elevasi tonal tanpa semburat biru
);
```

Buat `darkScheme` dengan cara yang sama dari kolom Dark. Simpan `media-scrim` dan `on-media` sebagai `ThemeExtension` (`GallieraColors` di `app_theme.dart`). Token spasi, radius, ukuran nav, dan bayangan: `AppSpacing`, `AppRadius`, `AppSizes`, `AppShadows`.
