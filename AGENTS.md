# Galliera — aturan proyek (`AGENTS.md`)

Galeri **Android** (Flutter, offline, tanpa backend, `minSdk = 24`) dengan UX ala One UI Gallery & alat video presisi. Bahasa UI: **Indonesia**. State: `ChangeNotifier` / Scope (tanpa Riverpod/Bloc). Fitur baru di `lib/features/<nama>/`, servis non-UI di `lib/data/` atau `lib/editor/services/`.

**Acuan wajib (sumber tunggal — jangan duplikasi riwayat):**
- `docs/PRD.md` — fitur, riwayat fase, backlog, status.
- `docs/DESIGN.md` — token MD3 (`Plus Jakarta Sans`, `material_symbols_icons` Rounded).
- `docs/ISU.md` — daftar isu tertunda & selesai.

Jika permintaan bertentangan dengan dokumen di atas, tanyakan dulu.

## Status Ringkas

- **Branch & commit terakhir:** `master` (sampai **`F13e-1-tsf`** — lolos uji HP fungsional; sebelumnya `fad7af4` `F13d-xmf`, `8b01b7d` `F13c-tsf`, `99d8dad` `F13b-gpf`, `f67141b` `F13a-lib`, `9949505` penutup paket **`F12`**, `b7f9a51` `F12a-gvf` ABI `v7`, `194887e` `I3d-core` ABI `v6`, `01312d4` penutup paket **`F11`**, `716049a` `F11c-core`, `76f32dc` Deteksi Intro Audio DB `v16`, `b3f5898` `F11b-lib`, `80cf19e` `F11a-gvf`).
- **Database & Backup:** `galliera.db` **`v17`** (22 tabel, 9 indeks; migrasi idempoten + pra-backup `I2`; `album_covers`, `album_marathon_prefs`, `episode_intros`, & `asset_notes` ikut Backup JSON `I1`, `vault_items` dikecualikan).
- **Mesin Rust:** `rust/galliera_core` **ABI `v7`** (`libgalliera_core.so` `3932.6 KB` ARM64: thumbnail paralel, luma/letterbox, GIF streaming `I3a`, `dHash`/`pHash`/blur `I3b`, enkripsi streaming `GLV1` `I3c`, korelasi audio intro FFT-256 `F11b`, deteksi *beat* `specflux+HFC` & *scene cut* `rgb24` HSV/Chroma + flash/blank-outro rejection + fallback 1 sudut `I3d-core`/v2, cache `v3`).
- **Antrean berikutnya:** **`F13e-2-tsf`** (Studio Multi-Klip: Transisi & *Speed Curve*) → **`F13e-3-tsf`** → QA & UI/UX polish (`ISU-023`–`ISU-027` + referensi Editor Foto/Video) → **`F14`** (lihat `docs/PRD.md` & `docs/ISU.md`).

## Konvensi 3 Jalur (`F/I/R`) & Tag Cakupan

- **`F`** (Fitur `1, 2, …`): fitur baru yang terlihat pengguna.
- **`I`** (Infrastruktur `I1+`): pondasi pelindung data/mesin latar belakang; boleh menyela antrean.
- **`R`** (Review `R1+`): performa, bug, polish UI, aksesibilitas; tanpa fitur baru.
- **Sufiks tag cakupan (`F9+`):** `-core` (DB/Backup/Kotlin/Rust/platform), `-lib` (Gambar/Album/Tag/Search/Sampah/Pembersih/Vault), `-gpf` (viewer/preview foto), `-gvf` (pemutar/preview video), `-tsf` (editor/studio/GIF/kolase), `-xmf` (sinkron >1 ruang kerja).
- **Urutan:** 1 sub-tahap fokus 1 tag (`-core` → `-lib` → `-gpf`/`-gvf` → `-tsf` → `-xmf`). Wajib uji HP + commit + `SYNC NOTEBOOK` sebelum pindah tag.

## Aturan Pemakaian Skill (Hemat Token)

- Muat (`read_file` `SKILL.md`) **maksimal 1–2 skill** yang benar-benar relevan dengan tag cakupan aktif (`-lib` / `-gpf` / `-gvf` / `-tsf` / `-core`).
- **Jangan** memuat skill Dart/Flutter untuk tugas commit, dokumentasi, atau pekerjaan Rust/Kotlin murni.

## Guardrails Teknis & UX Kritis

- **Grid & Memori:** Tile wajib `key: ValueKey(asset.id)` + `findChildIndexCallback` O(1), tanpa `LayoutBuilder` per tile. Gunakan `Image.file` sinkron dari `ThumbDiskCache` + `ThumbLoadQueue` LIFO. Decode preview kecil pakai `cacheWidth`/`cacheHeight`. Jalankan `GalleryController.bootstrap()` sebelum store DB sekunder; listener PhotoManager debounce ±1 dtk (`silent`) + guard `hasAccess`; simpan ke galeri via `unawaited`.
- **Video & `media_kit`:** Lazy `ensureMediaKitInitialized()` (jangan di `main()`). Wajib `dispose()` tiap `Player`, serta `pause()` + flush `watch_progress` saat tak aktif. Resume pakai `Media(path, start: resume)`. `StreamBuilder` wajib `initialData: player.state`. **Jangan** pakai `vf` `mpv` untuk filter warna — pakai GPU `ColorFiltered` agar *hardware decoder* tetap aktif.
- **Isolate & FFI Rust:** Proses berat di luar main isolate (progres + Batal bila interaktif). Panggil `Isolate.run` **wajib lewat fungsi *top-level*** agar closure tidak menangkap `this`/`DynamicLibrary`/`State`. Nolkan kunci & bebaskan memori FFI (`zeroize`, `calloc.free`, `galliera_core_free_string`) di blok `try / finally`. Bungkus entry FFI & worker batch Rust dengan `catch_unwind`.
- **Database & Backup (`I1`/`I2`):** Migrasi `galliera.db` wajib idempoten (`IF NOT EXISTS`) dengan backup `.db` pra-migrasi. Tabel kurasi permanen baru wajib didaftarkan ke ekspor/pulihkan JSON `I1`.
- **UX & MD3:** Tanpa snackbar sukses (konfirmasi simpan = thumbnail kiri bawah). Snackbar hanya untuk error atau aksi `"Urungkan"` (`persist: false`). Target sentuh ≥ `48 dp`, ikon wajib punya `tooltip`/`Semantics`. Pertahankan ikon khusus yang dikunci di `docs/DESIGN.md`.

## Verifikasi, Build/Install & Aturan Berhenti

- **Dart/Flutter (utamakan MCP `flutter_dart-mcp-server`):** `add_roots` → `dart_format`, `analyze_files` (wajib `No errors`), `run_tests`.
- **Rust (`rust/galliera_core/`):**
  1. `$env:Path = "$env:USERPROFILE\.cargo\bin;$env:Path"` (bila perlu)
  2. `cargo test --manifest-path rust/galliera_core/Cargo.toml`
  3. `powershell -ExecutionPolicy Bypass -File scripts/build_rust_android.ps1` (tambah `-AllAbis` untuk release; `.so` di-ignore `.gitignore`).
- **Install ke HP:** **dilarang `flutter run`** (lindungi `galliera.db`). Selalu **minta izin pengguna dulu** sebelum menjalankan `flutter build apk --debug` atau `adb install -r build/app/outputs/flutter-apk/app-debug.apk`.
- Kerjakan 1 tahap per sesi, jangan ubah file di luar cakupan, dan perbarui status `docs/PRD.md` saat tahap selesai.

## SYNC NOTEBOOK (Wajib di Akhir Tahap / Commit)

- Commit terakhir & branch
- Versi `galliera.db` saat ini
- Fase/task yang baru diselesaikan
- Isu yang ditutup / baru muncul
- Antrean fase/task berikutnya
