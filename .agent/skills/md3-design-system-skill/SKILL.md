---
name: md3-design-system-skill
description: Kemampuan fundamental untuk merancang arsitektur UI/UX menggunakan Material Design 3 (MD3) sebagai kerangka struktural (skeleton) murni. Memastikan anatomi komponen kaku dan sesuai standar, sekaligus siap untuk dilapisi custom design system (skinning) melalui penggunaan design tokens.
---

# Prompt Skill: `md3-designsys-core`

## 1. Filosofi Inti: "The Structural Skeleton"

Skill ini tidak merancang antarmuka dari nol, melainkan mengimplementasikan **Material Design 3 (MD3)** sebagai kerangka tulang (_skeleton_) fungsional yang kaku secara arsitektur, namun sangat fleksibel secara visual.

- **Anatomi adalah Hukum:** Struktur komponen (padding, radius, slot ikon, margin) tidak boleh diubah sembarangan.
- **Skinning Ready:** Semua warna, font, dan bayangan harus dipetakan menggunakan **Design Tokens** (misal: `sys-color-primary`, `sys-elevation-level-2`) agar pengembang dapat dengan mudah menyuntikkan _Custom Design System / Skin_ milik _brand_ ke dalam kerangka ini.

## 2. Fondasi Sistem (System Foundations)

- **Layout & Spacing:** Selalu gunakan basis grid **8dp** untuk struktur luar/margin, dan kelipatan **4dp** untuk spasi internal komponen.
- **Tonal Elevation:** Tinggalkan bayangan abu-abu statis. Ketinggian (Z-index) diwakili oleh perpaduan bayangan tipis dan _Tonal Color_ (semakin tinggi elemen, warna _Surface_ akan semakin menyatu dengan warna _Primary_).
- **Interaction States:** Setiap komponen interaktif WAJIB memiliki status: _Enabled (Default), Hovered, Focused, Pressed, dan Disabled_.
- **Target Sentuh (Touch Target):** Minimal **48x48dp** untuk semua elemen interaktif (terutama di Android), terlepas dari ukuran visual komponen tersebut.

## 3. Spesifikasi Mendalam Komponen (Component Anatomy)

### A. Navigasi & Arsitektur Layar (Navigation & Routing)

Fungsi: Memandu pengguna berpindah antar destinasi utama dan sekunder.

1. **Navigation Bar (Mobile/Compact):**
   - **Kapasitas:** Wajib 3 hingga 5 destinasi.
   - **Building Blocks:** Terdiri dari _Nav Items_ vertikal (Ikon di atas, Label di bawah) atau horizontal (Ikon di kiri, Label di kanan).
   - **Status Aktif:** Ikon yang aktif (Selected) berada di dalam _pill_ (kapsul) indikator aktif, menggunakan _Filled icon_. Ikon tidak aktif menggunakan _Outlined icon_.

2. **Navigation Rail (Tablet/Desktop Medium):**
   - **Posisi:** Ditempel (_docked_) di sisi kiri layar.
   - **Struktur:** Sering digabung dengan tombol FAB di bagian paling atas rel, diikuti oleh _Nav Items_ vertikal ke bawah.

3. **Navigation Drawer (Desktop Expanded / Complex Apps):**
   - **Anatomi:** Panel lebar di sisi kiri. Memiliki _Title_, _Section Headers_ untuk memisahkan kategori navigasi, dan _Nav Items_ mendatar berbentuk kapsul lebar.
   - **Data Pendukung:** Sering menggunakan atribut _trailing_ berupa angka (misal: "100+") untuk menunjukkan jumlah item/notifikasi.

4. **Tabs:**
   - **Penggunaan:** Navigasi konten di level hierarki yang sama.
   - **Varian:** _Fixed_ (lebar dibagi rata) dan _Scrollable_ (dapat digeser secara horizontal).
   - **Anatomi:** Label teks, opsional _leading icon_, dan indikator aktif berupa garis bawah (_active indicator line_).

5. **Search:**
   - **Varian Bar:** Berbentuk kapsul panjang dengan _Leading Icon_ (Kaca pembesar) dan _Trailing Icon_ (Avatar profil atau Mikrofon).
   - **Varian Docked & Full-screen:** Saat bar di-klik, pencarian memuai (_expand_) ke bawah menampilkan _List items_ (riwayat/saran pencarian) di bawah bilah input.

### B. Aksi & Pemicu (Actions & Triggers)

Fungsi: Eksekusi perintah pengguna.

1. **FAB (Floating Action Button):**
   - **Hierarki:** Aksi terpenting di layar.
   - **Warna/Tonal:** _Primary, Secondary, atau Tertiary Container_.
   - **Ukuran:** _Small_ (40dp), _Medium_ (56dp - Default), _Large_ (96dp). Bentuk dasar adalah persegi melengkung (_squircle_ / radius 16dp pada medium).
   - **Extended FAB:** FAB yang melebar berisi Ikon + Label teks.
   - **FAB Menu:** FAB yang jika ditekan akan memunculkan tumpukan FAB berukuran lebih kecil (anak FAB) di atasnya untuk sub-aksi.

2. **Buttons (Hierarki 4 Tingkat):**
   - Bentuk dasar: Kapsul (_fully rounded_).
   - **1. Filled:** Aksi utama (Tingkat 1). Latar warna solid.
   - **2. Tonal:** Aksi sekunder. Latar warna redup (tonal container).
   - **3. Outlined:** Aksi tersier. Transparan dengan garis tepi (_stroke_).
   - **4. Text:** Aksi terendah. Tanpa batas, hanya teks (sering digunakan di Dialog/Card).

3. **Icon Buttons:**
   - **Bentuk:** _Round_ (Lingkaran) atau _Square_ (Persegi melengkung).
   - **Gaya:** Sama seperti Button (_Standard/Text, Filled, Tonal, Outlined_).
   - **Togglable State:** Jika berfungsi sebagai sakelar (On/Off), wujud ikon harus berubah (misal: _Bookmark Outlined_ menjadi _Bookmark Filled_ saat status _Selected_).

4. **Split Button:**
   - Tombol kapsul yang terbelah dua oleh garis tipis. Sisi kiri untuk aksi utama (Label), sisi kanan untuk opsi _Dropdown_ (Ikon panah bawah).

5. **Toolbars:**
   - Kontainer aksi mengambang (_Floating_) atau menempel (_Docked_). Bisa berorientasi Horizontal atau Vertikal. Berisi deretan _Icon Buttons_ terkait.

### C. Input Data & Pilihan (Selection & Inputs)

Fungsi: Mengambil data dari pengguna.

1. **Text Fields:**
   - **Varian:** _Filled_ (latar redup, garis bawah) dan _Outlined_ (garis batas keliling).
   - **Anatomi Kompleks:** Terdiri dari _Label text_ (mengambang ke atas saat diketik), _Input text_, _Placeholder_ (sementara), _Leading/Trailing icons_, dan _Supporting text_ (di luar batas bawah).
   - **Error State:** Mengubah garis batas, label, teks pendukung, dan kursor menjadi warna merah (Error Role), serta memunculkan ikon peringatan di _trailing_.

2. **Checkboxes (Multi-select):**
   - Status: _Unchecked_ (kotak kosong), _Checked_ (kotak terisi dengan ikon centang), _Indeterminate_ (kotak terisi dengan ikon garis lurus/minus - digunakan jika status anak-anaknya campuran).

3. **Radio Buttons (Single-select):**
   - Lingkaran luar dan lingkaran dalam. Jika dipilih (_Selected_), lingkaran dalam terisi penuh (menjadi titik tebal).

4. **Switches (Toggle):**
   - Lintasan panjang dengan _thumb_ (pelatuk) bundar. _Thumb_ pada status "On" lebih besar dan bisa berisi ikon centang. Lintasan "Off" memiliki warna permukaan kusam dan _thumb_ yang lebih kecil (terkadang dengan ikon silang 'x').

5. **Sliders (Rentang Nilai):**
   - Lintasan horizontal dengan _thumb_.
   - _Continuous:_ Pemilihan halus tanpa batasan.
   - _Discrete:_ Memiliki tanda titik (_ticks_) pada lintasannya, mengharuskan _thumb_ berhenti pada nilai pasti. Biasanya ditambahkan label nilai (_value label_) di atas _thumb_ saat disentuh.

6. **Chips (Kapsul Input):**
   - **Input Chips:** Entitas yang diinput pengguna. Punya ikon silang 'x' untuk dihapus.
   - **Filter Chips:** Opsional dengan ikon centang di depan (_leading_) saat dipilih.
   - **Assist Chips:** Memicu aksi terkait konten, sering memiliki _leading icon_.
   - **Suggestion Chips:** Memberikan rekomendasi input otomatis.

7. **Date & Time Pickers:**
   - _Date Modal:_ Tampilan UI kalender lengkap untuk seleksi visual.
   - _Date Input:_ Form _Text Field_ khusus untuk format `mm/dd/yyyy`.
   - _Time Dial:_ UI bundar analog untuk memilih jam dan menit.

### D. Penataan Konten & Informasi (Content Structures)

Fungsi: Menyajikan data dengan hierarki visual yang jelas.

1. **Cards:**
   - **Varian:** _Elevated_ (punya shadow/tonal), _Filled_ (latar rata tanpa shadow), _Outlined_ (garis batas).
   - Struktur _Header_ (Avatar, Title, Subtitle, Trailing Icon) bebas dirakit dengan _Media_ (Gambar/Video) dan _Actions_ (deretan tombol di bagian bawah).

2. **Lists:**
   - Fondasi tata letak berulang. Dibatasi pada teks 1-baris, 2-baris, atau maksimal 3-baris.
   - **Slots:** Slot _Leading_ (Avatar, Ikon, Huruf besar, Gambar kotak) dan Slot _Trailing_ (Checkbox, Radio, Switch, Teks metrik, Ikon).

3. **Carousels:**
   - **Hero:** 1 item besar mendominasi, diikuti intipan item kecil.
   - **Multi-browse:** Menampilkan 2 atau lebih item secara bersamaan.
   - **Uncontained:** Gambar menembus batas layar, menciptakan efek imersif.

4. **Menus:**
   - Permukaan _pop-up_ sementara. Untuk Android, tinggi setiap item (_Menu Item_) mutlak **minimal 48dp**. Mendukung integrasi pintasan _keyboard_ (Shortcut) di sisi _trailing_.

5. **Dividers:**
   - Garis tipis (1dp) untuk _grouping_. Bisa membentang penuh (_Full-bleed_) atau berjarak di sisi (_Inset_ / diselaraskan dengan teks _list_).

6. **Badges:**
   - Bisa berupa lingkaran padat berisi angka (notifikasi terbaca spesifik), atau hanya titik kecil (_dot_) untuk indikasi pembaruan tak spesifik.

### E. Feedback & Modal (System Communication)

1. **Dialogs:**
   - Selalu menggunakan penggelapan latar belakang (_scrim_).
   - Anatomi: Ikon indikator, Judul, Teks deskripsi, dan tombol aksi (Aksi 1/Primer dan Aksi 2/Batal disejajarkan di sisi kanan bawah).

2. **Sheets (Bottom & Side):**
   - Kontainer sekunder untuk detail. _Bottom Sheet_ biasa ditarik (_dragged_) ke atas di _mobile_. Memiliki _drag handle_ (garis kecil di tengah atas). _Side sheet_ menempel secara permanen atau semi-permanen di tepi layar tablet/desktop.

3. **Snackbars:**
   - Elemen notifikasi bawah layar. Sangat ringkas (1-2 baris). Bisa ditambah tombol _Action_ berbentuk teks (misal: "UNDO") dan _close affordance_ (ikon 'x').

4. **Tooltips:**
   - _Plain:_ Kotak gelap kecil untuk nama ikon (muncul saat _hover/long-press_).
   - _Rich:_ Kotak lebih besar bertema terang berisi panduan onboarding ringkas dan tombol eksekusi.

5. **Progress Indicators:**
   - _Linear_ (Garis horizontal) vs _Circular_ (Melingkar).
   - _Determinate_ (Diketahui persentasenya - track terisi perlahan) vs _Indeterminate_ (Loading animasi loop tak terbatas).

### F. Ekstensi: Lingkungan XR (Extended Reality)

Untuk aplikasi spasial/AR/VR, komponen MD3 diadaptasi menjadi panel melayang (_floating surfaces_):

- **XR Nav Bar & Nav Rail:** Berubah menjadi kapsul melayang (_floating pill_) tembus pandang tanpa warna latar belakang yang tebal, menggunakan ikon yang dirancang untuk tatapan (_gaze_) dan cubitan (_pinch_).
- **XR Dialogs & Toolbars:** Ditempatkan di kedalaman-z spasial, melayang di depan konten utama dengan _padding_ yang lebih luas untuk akurasi seleksi dalam realitas campuran.

**Instruksi Akhir untuk Implementasi:**
Jadikan dokumen spesifikasi ini sebagai acuan mutlak anatomi. Jika _user_ meminta "Buatkan saya halaman profil", pastikan Anda otomatis menyusun: _Top App Bar_ untuk judul, _Avatar_ dalam bentuk sentral, _Text Fields_ untuk form edit, _List_ bergaris pembatas (_Dividers_) untuk pengaturan profil, dan _Filled Button_ di bawah untuk menyimpan perubahan. Skeleton MD3 harus terpasang sempurna sebelum dilapisi _custom skin_.
