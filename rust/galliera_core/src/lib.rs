mod gif_engine;
mod image_ops;
mod intro_detector;
mod media_analysis;
mod moment_detector;
mod vault_crypto;

use std::ffi::{c_char, CStr, CString};
use std::fs;
use std::panic::catch_unwind;
use std::path::Path;
use std::slice;
use std::sync::atomic::{AtomicUsize, Ordering};

use fast_image_resize::images::Image as FirImage;
use fast_image_resize::{FilterType, PixelType, ResizeAlg, ResizeOptions, Resizer};
use image::codecs::jpeg::JpegEncoder;
use image::imageops::{self, FilterType as ImageFilterType};
use image::metadata::Orientation;
use image::{DynamicImage, ExtendedColorType, GenericImageView, ImageDecoder, ImageReader, RgbImage};
use rayon::prelude::*;
use rayon::ThreadPoolBuilder;

/// Versi ABI publik `galliera_core` untuk verifikasi kompatibilitas FFI.
#[no_mangle]
pub extern "C" fn galliera_core_abi_version() -> u32 {
    7
}

/// Fungsi smoke test FFI untuk memastikan jembatan Dart -> Rust berjalan.
#[no_mangle]
pub extern "C" fn galliera_core_add_smoke(a: i32, b: i32) -> i32 {
    a.wrapping_add(b)
}

/// Buat thumbnail persegi JPEG secara paralel untuk daftar pasangan
/// `<input_path>\t<output_path>\n`.
///
/// Mengembalikan jumlah file baru yang berhasil ditulis, atau `-1` bila
/// pointer null / UTF-8 tidak valid / terjadi error fatal.
#[no_mangle]
pub extern "C" fn galliera_core_generate_thumbs_batch(
    pairs_utf8: *const c_char,
    size: u32,
    quality: u8,
    max_threads: u32,
) -> i32 {
    if pairs_utf8.is_null() {
        return -1;
    }
    let result = catch_unwind(|| {
        let raw = unsafe { CStr::from_ptr(pairs_utf8) };
        let text = match raw.to_str() {
            Ok(s) => s,
            Err(_) => return -1,
        };
        let pairs: Vec<(&str, &str)> = text
            .lines()
            .filter_map(|line| {
                let line = line.trim_end_matches('\r');
                let (input, output) = line.split_once('\t')?;
                if input.is_empty() || output.is_empty() {
                    return None;
                }
                Some((input, output))
            })
            .collect();
        if pairs.is_empty() {
            return 0;
        }
        generate_thumbs_batch_inner(&pairs, size, quality, max_threads as usize) as i32
    });
    result.unwrap_or(-1)
}

fn generate_thumbs_batch_inner(
    pairs: &[(&str, &str)],
    size: u32,
    quality: u8,
    max_threads: usize,
) -> usize {
    let target_size = size.clamp(64, 1024);
    let jpeg_quality = quality.clamp(40, 95);
    let threads = max_threads.clamp(1, 4);

    let created = AtomicUsize::new(0);
    let run = || {
        pairs.par_iter().for_each(|(input_path, output_path)| {
            if process_one_thumb(input_path, output_path, target_size, jpeg_quality) {
                created.fetch_add(1, Ordering::Relaxed);
            }
        });
    };

    if let Ok(pool) = ThreadPoolBuilder::new().num_threads(threads).build() {
        pool.install(run);
    } else {
        for (input_path, output_path) in pairs {
            if process_one_thumb(input_path, output_path, target_size, jpeg_quality) {
                created.fetch_add(1, Ordering::Relaxed);
            }
        }
    }

    created.load(Ordering::Relaxed)
}

fn process_one_thumb(input_path: &str, output_path: &str, size: u32, quality: u8) -> bool {
    let out = Path::new(output_path);
    if let Ok(meta) = fs::metadata(out) {
        if meta.len() > 0 {
            return false;
        }
    }

    let reader = match ImageReader::open(input_path).and_then(|r| r.with_guessed_format()) {
        Ok(r) => r,
        Err(_) => return false,
    };
    let mut decoder = match reader.into_decoder() {
        Ok(d) => d,
        Err(_) => return false,
    };
    let orientation = decoder
        .orientation()
        .unwrap_or(Orientation::NoTransforms);
    let mut img = match DynamicImage::from_decoder(decoder) {
        Ok(img) => img,
        Err(_) => return false,
    };
    img.apply_orientation(orientation);

    let (w, h) = img.dimensions();
    if w == 0 || h == 0 {
        return false;
    }
    let side = w.min(h);
    let x = (w - side) / 2;
    let y = (h - side) / 2;
    let cropped = img.crop_imm(x, y, side, side).to_rgb8();

    let resized = resize_square_rgb(cropped, side, size);

    let mut jpeg_bytes = Vec::with_capacity((size as usize * size as usize) / 4);
    if JpegEncoder::new_with_quality(&mut jpeg_bytes, quality)
        .encode(&resized, size, size, ExtendedColorType::Rgb8)
        .is_err()
    {
        return false;
    }

    if let Some(parent) = out.parent() {
        if !parent.as_os_str().is_empty() {
            let _ = fs::create_dir_all(parent);
        }
    }

    let tmp_path = format!("{output_path}.tmp");
    if fs::write(&tmp_path, &jpeg_bytes).is_err() {
        let _ = fs::remove_file(&tmp_path);
        return false;
    }
    if fs::rename(&tmp_path, out).is_err() {
        let _ = fs::remove_file(&tmp_path);
        return false;
    }
    true
}

fn resize_square_rgb(cropped: RgbImage, side: u32, target: u32) -> Vec<u8> {
    if side == target {
        return cropped.into_raw();
    }
    let raw = cropped.into_raw();
    if let Ok(src) = FirImage::from_vec_u8(side, side, raw.clone(), PixelType::U8x3) {
        let mut dst = FirImage::new(target, target, PixelType::U8x3);
        let mut resizer = Resizer::new();
        let options =
            ResizeOptions::new().resize_alg(ResizeAlg::Convolution(FilterType::Bilinear));
        if resizer.resize(&src, &mut dst, &options).is_ok() {
            return dst.into_vec();
        }
    }
    let fallback = RgbImage::from_raw(side, side, raw).expect("ukuran buffer RGB tidak valid");
    imageops::resize(&fallback, target, target, ImageFilterType::Triangle).into_raw()
}

/// Hasil analisis piksel (luma + deteksi black-bar letterbox) dari satu frame.
#[repr(C)]
#[derive(Debug, Clone, Copy)]
pub struct FrameMetrics {
    pub ok: i32,
    pub luma_mean: f64,
    pub luma_std: f64,
    pub top_bar_pct: f64,
    pub bottom_bar_pct: f64,
}

impl FrameMetrics {
    const fn failed() -> Self {
        Self {
            ok: 0,
            luma_mean: 0.0,
            luma_std: 0.0,
            top_bar_pct: 0.0,
            bottom_bar_pct: 0.0,
        }
    }
}

/// Hitung statistik luma (BT.709) dan persentase bar hitam atas/bawah dari
/// bytes gambar terkompresi (JPEG/PNG/WebP/dll.) di memori.
#[no_mangle]
pub extern "C" fn galliera_core_analyze_frame_bytes(data: *const u8, len: usize) -> FrameMetrics {
    if data.is_null() || len == 0 {
        return FrameMetrics::failed();
    }
    catch_unwind(|| {
        let bytes = unsafe { slice::from_raw_parts(data, len) };
        analyze_frame_inner(bytes).unwrap_or_else(FrameMetrics::failed)
    })
    .unwrap_or_else(|_| FrameMetrics::failed())
}

#[inline]
fn pixel_luma(r: u8, g: u8, b: u8) -> f64 {
    (0.2126 * r as f64 + 0.7152 * g as f64 + 0.0722 * b as f64) / 255.0
}

fn analyze_frame_inner(bytes: &[u8]) -> Option<FrameMetrics> {
    let img = image::load_from_memory(bytes).ok()?.to_rgb8();
    let (w, h) = img.dimensions();
    if w == 0 || h == 0 {
        return None;
    }
    let raw = img.as_raw();
    let w_usize = w as usize;
    let h_usize = h as usize;

    // Hitung luma rata-rata & simpangan baku dengan stride ringan (maks ~64x64).
    let step_x = (w_usize / 64).max(1);
    let step_y = (h_usize / 64).max(1);
    let mut sum = 0.0;
    let mut sum_sq = 0.0;
    let mut count = 0usize;
    let mut y = 0usize;
    while y < h_usize {
        let row_offset = y * w_usize * 3;
        let mut x = 0usize;
        while x < w_usize {
            let idx = row_offset + x * 3;
            let luma = pixel_luma(raw[idx], raw[idx + 1], raw[idx + 2]);
            sum += luma;
            sum_sq += luma * luma;
            count += 1;
            x += step_x;
        }
        y += step_y;
    }
    if count == 0 {
        return None;
    }
    let mean = sum / count as f64;
    let variance = (sum_sq / count as f64 - mean * mean).max(0.0);
    let std = variance.sqrt();

    // Deteksi black-bar letterbox (maks 45% tinggi dari atas & bawah).
    let max_scan = (h_usize * 45) / 100;
    let x_step_bar = (w_usize / 96).max(1);

    let is_black_row = |row: usize| -> bool {
        let row_offset = row * w_usize * 3;
        let mut row_sum = 0.0;
        let mut dark_count = 0usize;
        let mut row_samples = 0usize;
        let mut x = 0usize;
        while x < w_usize {
            let idx = row_offset + x * 3;
            let luma = pixel_luma(raw[idx], raw[idx + 1], raw[idx + 2]);
            row_sum += luma;
            if luma < 0.08 {
                dark_count += 1;
            }
            row_samples += 1;
            x += x_step_bar;
        }
        if row_samples == 0 {
            return false;
        }
        let row_mean = row_sum / row_samples as f64;
        let dark_ratio = dark_count as f64 / row_samples as f64;
        row_mean < 0.06 && dark_ratio >= 0.95
    };

    let mut top_rows = 0usize;
    while top_rows < max_scan && is_black_row(top_rows) {
        top_rows += 1;
    }

    let mut bottom_rows = 0usize;
    while bottom_rows < max_scan && is_black_row(h_usize - 1 - bottom_rows) {
        bottom_rows += 1;
    }

    Some(FrameMetrics {
        ok: 1,
        luma_mean: mean,
        luma_std: std,
        top_bar_pct: top_rows as f64 / h_usize as f64,
        bottom_bar_pct: bottom_rows as f64 / h_usize as f64,
    })
}

/// Olah satu file gambar (orientasi EXIF -> resize proporsional -> matriks
/// warna 4x5 opsional -> tulis atomik JPEG/PNG).
///
/// Mengembalikan `1` bila sukses, `0` bila gagal, atau `-1` bila argumen tidak valid.
#[no_mangle]
pub extern "C" fn galliera_core_process_image_file(
    input_utf8: *const c_char,
    output_utf8: *const c_char,
    max_long_side: u32,
    quality: u8,
    color_matrix_20: *const f32,
) -> i32 {
    if input_utf8.is_null() || output_utf8.is_null() {
        return -1;
    }
    catch_unwind(|| {
        let input = match unsafe { CStr::from_ptr(input_utf8) }.to_str() {
            Ok(s) if !s.is_empty() => s,
            _ => return -1,
        };
        let output = match unsafe { CStr::from_ptr(output_utf8) }.to_str() {
            Ok(s) if !s.is_empty() => s,
            _ => return -1,
        };
        let matrix_opt = if color_matrix_20.is_null() {
            None
        } else {
            let s = unsafe { slice::from_raw_parts(color_matrix_20, 20) };
            let mut arr = [0.0f32; 20];
            arr.copy_from_slice(s);
            Some(arr)
        };
        if image_ops::process_image_file_inner(
            input,
            output,
            max_long_side,
            quality,
            matrix_opt.as_ref(),
        ) {
            1
        } else {
            0
        }
    })
    .unwrap_or(-1)
}

/// Encode daftar frame (`<path>` atau `<path>\t<bar_pct>` per baris) menjadi
/// GIF animasi 2-pass streaming hemat RAM.
///
/// Mengembalikan: `1` = sukses, `0` = dibatalkan, `-1` = gagal.
#[no_mangle]
pub extern "C" fn galliera_core_gif_encode_frames(
    job_id: u32,
    frames_spec_utf8: *const c_char,
    output_utf8: *const c_char,
    fps: u32,
    max_long_side: u32,
    color_matrix_20: *const f32,
) -> i32 {
    if frames_spec_utf8.is_null() || output_utf8.is_null() {
        return -1;
    }
    catch_unwind(|| {
        let frames_spec = match unsafe { CStr::from_ptr(frames_spec_utf8) }.to_str() {
            Ok(s) if !s.is_empty() => s,
            _ => return -1,
        };
        let output = match unsafe { CStr::from_ptr(output_utf8) }.to_str() {
            Ok(s) if !s.is_empty() => s,
            _ => return -1,
        };
        let matrix_opt = if color_matrix_20.is_null() {
            None
        } else {
            let s = unsafe { slice::from_raw_parts(color_matrix_20, 20) };
            let mut arr = [0.0f32; 20];
            arr.copy_from_slice(s);
            Some(arr)
        };
        gif_engine::encode_gif_frames_inner(
            job_id,
            frames_spec,
            output,
            fps,
            max_long_side,
            matrix_opt.as_ref(),
        )
    })
    .unwrap_or(-1)
}

/// Progres encode GIF terakhir dalam skala permil `0..=1000`.
#[no_mangle]
pub extern "C" fn galliera_core_gif_get_progress() -> i32 {
    gif_engine::get_progress_permille()
}

/// Batalkan job encode GIF yang sedang berjalan.
#[no_mangle]
pub extern "C" fn galliera_core_gif_cancel(job_id: u32) {
    gif_engine::cancel_job(job_id);
}

/// Analisis visual paralel (`dHash`, `pHash`, skor ketajaman) untuk daftar
/// path foto dipisah `\n`. Mengembalikan pointer string UTF-8 TSV:
/// `<idx>\t<dhash_hex>\t<phash_hex>\t<blur_score>\n`.
///
/// File yang gagal/korup/format tak didukung dilewati tanpa menggagalkan batch.
/// Pointer non-null **wajib** dibebaskan lewat `galliera_core_free_string`.
/// Mengembalikan null bila dibatalkan, argumen tidak valid, atau error fatal.
#[no_mangle]
pub extern "C" fn galliera_core_analyze_photos_batch(
    job_id: u32,
    paths_utf8: *const c_char,
    max_threads: u32,
) -> *mut c_char {
    if paths_utf8.is_null() {
        return std::ptr::null_mut();
    }
    catch_unwind(|| {
        let paths = match unsafe { CStr::from_ptr(paths_utf8) }.to_str() {
            Ok(s) => s,
            Err(_) => return std::ptr::null_mut(),
        };
        let tsv = match media_analysis::analyze_photos_batch_inner(
            job_id,
            paths,
            max_threads as usize,
        ) {
            Some(s) => s,
            None => return std::ptr::null_mut(),
        };
        match CString::new(tsv) {
            Ok(c) => c.into_raw(),
            Err(_) => std::ptr::null_mut(),
        }
    })
    .unwrap_or(std::ptr::null_mut())
}

/// Bebaskan string hasil alokasi Rust (`galliera_core_analyze_photos_batch`).
#[no_mangle]
pub extern "C" fn galliera_core_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            drop(CString::from_raw(ptr));
        }
    }
}

/// Progres batch analisis foto terakhir dalam skala permil `0..=1000`.
#[no_mangle]
pub extern "C" fn galliera_core_analysis_get_progress() -> i32 {
    media_analysis::get_analysis_progress_permille()
}

/// Batalkan job analisis foto yang sedang berjalan.
#[no_mangle]
pub extern "C" fn galliera_core_analysis_cancel(job_id: u32) {
    media_analysis::cancel_analysis_job(job_id);
}

/// Deteksi segmen intro bersama lintas episode dari daftar path file PCM mono
/// `i16` little-endian (dipisah `\n`).
///
/// Mengembalikan pointer string TSV `<index>\t<start_ms>\t<end_ms>\t<confidence>\n`
/// yang **wajib** dibebaskan lewat `galliera_core_free_string`, atau null bila
/// dibatalkan / argumen tidak valid / error fatal.
#[no_mangle]
pub extern "C" fn galliera_core_detect_intros_batch(
    job_id: u32,
    pcm_paths_utf8: *const c_char,
    sample_rate: u32,
    max_threads: u32,
) -> *mut c_char {
    if pcm_paths_utf8.is_null() {
        return std::ptr::null_mut();
    }
    catch_unwind(|| {
        let paths = match unsafe { CStr::from_ptr(pcm_paths_utf8) }.to_str() {
            Ok(s) => s,
            Err(_) => return std::ptr::null_mut(),
        };
        let tsv = match intro_detector::detect_intros_batch_inner(
            job_id,
            paths,
            sample_rate,
            max_threads as usize,
        ) {
            Some(s) => s,
            None => return std::ptr::null_mut(),
        };
        match CString::new(tsv) {
            Ok(c) => c.into_raw(),
            Err(_) => std::ptr::null_mut(),
        }
    })
    .unwrap_or(std::ptr::null_mut())
}

/// Progres batch deteksi intro terakhir dalam skala permil `0..=1000`.
#[no_mangle]
pub extern "C" fn galliera_core_intro_get_progress() -> i32 {
    intro_detector::get_intro_progress_permille()
}

/// Batalkan job deteksi intro yang sedang berjalan.
#[no_mangle]
pub extern "C" fn galliera_core_intro_cancel(job_id: u32) {
    intro_detector::cancel_intro_job(job_id);
}

/// Deteksi puncak audio (*beat*) dan/atau perubahan adegan (*scene cut*) dari
/// file PCM mono `i16` little-endian dan/atau file raw luma grayscale (`u8`).
///
/// `mode`: `0` = all, `1` = beatOnly, `2` = sceneOnly.
/// Mengembalikan pointer string TSV `<timestamp_ms>\t<kind>\t<strength>\n`
/// yang **wajib** dibebaskan lewat `galliera_core_free_string`, atau null bila
/// dibatalkan / argumen tidak valid / error fatal.
#[no_mangle]
pub extern "C" fn galliera_core_detect_moments(
    job_id: u32,
    pcm_path_utf8: *const c_char,
    sample_rate: u32,
    luma_path_utf8: *const c_char,
    frame_w: u32,
    frame_h: u32,
    luma_fps: f32,
    mode: u32,
    min_cooldown_ms: u32,
    sensitivity: f32,
) -> *mut c_char {
    catch_unwind(|| {
        let pcm_path = if pcm_path_utf8.is_null() {
            ""
        } else {
            match unsafe { CStr::from_ptr(pcm_path_utf8) }.to_str() {
                Ok(s) => s,
                Err(_) => return std::ptr::null_mut(),
            }
        };
        let luma_path = if luma_path_utf8.is_null() {
            ""
        } else {
            match unsafe { CStr::from_ptr(luma_path_utf8) }.to_str() {
                Ok(s) => s,
                Err(_) => return std::ptr::null_mut(),
            }
        };
        let tsv = match moment_detector::detect_moments_inner(
            job_id,
            pcm_path,
            sample_rate,
            luma_path,
            frame_w,
            frame_h,
            luma_fps,
            mode,
            min_cooldown_ms as u64,
            sensitivity,
        ) {
            Some(s) => s,
            None => return std::ptr::null_mut(),
        };
        match CString::new(tsv) {
            Ok(c) => c.into_raw(),
            Err(_) => std::ptr::null_mut(),
        }
    })
    .unwrap_or(std::ptr::null_mut())
}

/// Versi ABI `v7`: deteksi momen dengan dukungan `frame_channels`
/// (`1` = grayscale `gray`, `3` = `rgb24` untuk skor **HSV/Chroma + Luma**
/// dan **flash rejection** 1 frame).
#[no_mangle]
pub extern "C" fn galliera_core_detect_moments_v2(
    job_id: u32,
    pcm_path_utf8: *const c_char,
    sample_rate: u32,
    frame_path_utf8: *const c_char,
    frame_w: u32,
    frame_h: u32,
    frame_channels: u32,
    frame_fps: f32,
    mode: u32,
    min_cooldown_ms: u32,
    sensitivity: f32,
) -> *mut c_char {
    catch_unwind(|| {
        let pcm_path = if pcm_path_utf8.is_null() {
            ""
        } else {
            match unsafe { CStr::from_ptr(pcm_path_utf8) }.to_str() {
                Ok(s) => s,
                Err(_) => return std::ptr::null_mut(),
            }
        };
        let frame_path = if frame_path_utf8.is_null() {
            ""
        } else {
            match unsafe { CStr::from_ptr(frame_path_utf8) }.to_str() {
                Ok(s) => s,
                Err(_) => return std::ptr::null_mut(),
            }
        };
        let tsv = match moment_detector::detect_moments_v2_inner(
            job_id,
            pcm_path,
            sample_rate,
            frame_path,
            frame_w,
            frame_h,
            frame_channels,
            frame_fps,
            mode,
            min_cooldown_ms as u64,
            sensitivity,
        ) {
            Some(s) => s,
            None => return std::ptr::null_mut(),
        };
        match CString::new(tsv) {
            Ok(c) => c.into_raw(),
            Err(_) => std::ptr::null_mut(),
        }
    })
    .unwrap_or(std::ptr::null_mut())
}

/// Progres job deteksi momen (`0..=1000`).
#[no_mangle]
pub extern "C" fn galliera_core_moment_get_progress(job_id: u32) -> i32 {
    moment_detector::get_moment_progress_permille(job_id)
}

/// Batalkan job deteksi momen yang sedang berjalan.
#[no_mangle]
pub extern "C" fn galliera_core_moment_cancel(job_id: u32) {
    moment_detector::cancel_moment_job(job_id);
}

/// Enkripsi file secara *chunked streaming* (`GLV1`, `ChaCha20-Poly1305`).
///
/// Mengembalikan: `1` = ok, `0` = batal, `-1` = argumen, `-2` = I/O,
/// `-3` = format, `-4` = autentikasi.
#[no_mangle]
pub extern "C" fn galliera_core_vault_encrypt_file(
    job_id: u32,
    input_utf8: *const c_char,
    output_utf8: *const c_char,
    key_32: *const u8,
    key_len: usize,
    chunk_size: u32,
) -> i32 {
    if input_utf8.is_null()
        || output_utf8.is_null()
        || key_32.is_null()
        || key_len != vault_crypto::KEY_LEN
    {
        return vault_crypto::VAULT_ERR_ARGS;
    }
    catch_unwind(|| {
        let input = match unsafe { CStr::from_ptr(input_utf8) }.to_str() {
            Ok(s) if !s.is_empty() => s,
            _ => return vault_crypto::VAULT_ERR_ARGS,
        };
        let output = match unsafe { CStr::from_ptr(output_utf8) }.to_str() {
            Ok(s) if !s.is_empty() => s,
            _ => return vault_crypto::VAULT_ERR_ARGS,
        };
        let key_slice = unsafe { slice::from_raw_parts(key_32, vault_crypto::KEY_LEN) };
        let mut key = [0u8; vault_crypto::KEY_LEN];
        key.copy_from_slice(key_slice);
        let rc = vault_crypto::encrypt_file_inner(job_id, input, output, &key, chunk_size);
        zeroize::Zeroize::zeroize(&mut key);
        rc
    })
    .unwrap_or(vault_crypto::VAULT_ERR_IO)
}

/// Dekripsi file `GLV1` secara *chunked streaming* (`ChaCha20-Poly1305`).
///
/// Mengembalikan: `1` = ok, `0` = batal, `-1` = argumen, `-2` = I/O,
/// `-3` = format, `-4` = autentikasi (kunci salah/rusak/truncated/reordered).
#[no_mangle]
pub extern "C" fn galliera_core_vault_decrypt_file(
    job_id: u32,
    input_utf8: *const c_char,
    output_utf8: *const c_char,
    key_32: *const u8,
    key_len: usize,
) -> i32 {
    if input_utf8.is_null()
        || output_utf8.is_null()
        || key_32.is_null()
        || key_len != vault_crypto::KEY_LEN
    {
        return vault_crypto::VAULT_ERR_ARGS;
    }
    catch_unwind(|| {
        let input = match unsafe { CStr::from_ptr(input_utf8) }.to_str() {
            Ok(s) if !s.is_empty() => s,
            _ => return vault_crypto::VAULT_ERR_ARGS,
        };
        let output = match unsafe { CStr::from_ptr(output_utf8) }.to_str() {
            Ok(s) if !s.is_empty() => s,
            _ => return vault_crypto::VAULT_ERR_ARGS,
        };
        let key_slice = unsafe { slice::from_raw_parts(key_32, vault_crypto::KEY_LEN) };
        let mut key = [0u8; vault_crypto::KEY_LEN];
        key.copy_from_slice(key_slice);
        let rc = vault_crypto::decrypt_file_inner(job_id, input, output, &key);
        zeroize::Zeroize::zeroize(&mut key);
        rc
    })
    .unwrap_or(vault_crypto::VAULT_ERR_IO)
}

/// Progres job enkripsi/dekripsi vault dalam skala permil `0..=1000`.
#[no_mangle]
pub extern "C" fn galliera_core_vault_get_progress(job_id: u32) -> i32 {
    vault_crypto::get_vault_progress(job_id)
}

/// Batalkan job enkripsi/dekripsi vault yang sedang berjalan.
#[no_mangle]
pub extern "C" fn galliera_core_vault_cancel(job_id: u32) {
    vault_crypto::cancel_vault_job(job_id);
}

/// Derivasi kunci 32 byte dari PIN memakai `PBKDF2-HMAC-SHA256`.
/// Mengembalikan `1` bila sukses, `-1` bila argumen tidak valid.
#[no_mangle]
pub extern "C" fn galliera_core_vault_derive_pin_key(
    pin_ptr: *const u8,
    pin_len: usize,
    salt_ptr: *const u8,
    salt_len: usize,
    iterations: u32,
    out_key_32: *mut u8,
) -> i32 {
    if pin_ptr.is_null() || salt_ptr.is_null() || out_key_32.is_null() || pin_len == 0 {
        return vault_crypto::VAULT_ERR_ARGS;
    }
    catch_unwind(|| {
        let pin = unsafe { slice::from_raw_parts(pin_ptr, pin_len) };
        let salt = unsafe { slice::from_raw_parts(salt_ptr, salt_len) };
        let mut out_key = [0u8; vault_crypto::KEY_LEN];
        let ok = vault_crypto::derive_pin_key_pbkdf2(pin, salt, iterations, &mut out_key);
        if ok {
            let dst = unsafe { slice::from_raw_parts_mut(out_key_32, vault_crypto::KEY_LEN) };
            dst.copy_from_slice(&out_key);
        }
        zeroize::Zeroize::zeroize(&mut out_key);
        if ok {
            vault_crypto::VAULT_OK
        } else {
            vault_crypto::VAULT_ERR_ARGS
        }
    })
    .unwrap_or(vault_crypto::VAULT_ERR_ARGS)
}

/// Isi buffer dengan byte acak kriptografis (`getrandom`).
/// Mengembalikan `1` bila sukses, `-1` bila gagal/argumen tidak valid.
#[no_mangle]
pub extern "C" fn galliera_core_vault_random_bytes(out_ptr: *mut u8, out_len: usize) -> i32 {
    if out_ptr.is_null() || out_len == 0 {
        return vault_crypto::VAULT_ERR_ARGS;
    }
    catch_unwind(|| {
        let dst = unsafe { slice::from_raw_parts_mut(out_ptr, out_len) };
        if vault_crypto::fill_random_bytes(dst) {
            vault_crypto::VAULT_OK
        } else {
            vault_crypto::VAULT_ERR_IO
        }
    })
    .unwrap_or(vault_crypto::VAULT_ERR_IO)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn abi_version_is_seven() {
        assert_eq!(galliera_core_abi_version(), 7);
    }

    #[test]
    fn add_smoke_works_and_wraps() {
        assert_eq!(galliera_core_add_smoke(2, 3), 5);
        assert_eq!(galliera_core_add_smoke(-7, 4), -3);
        assert_eq!(galliera_core_add_smoke(i32::MAX, 1), i32::MIN);
    }

    #[test]
    fn generate_thumbs_batch_crops_resizes_and_skips_existing() {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("galliera_core_test_{stamp}"));
        fs::create_dir_all(&dir).unwrap();

        let in_png = dir.join("wide.png");
        let in_jpg = dir.join("tall.jpg");
        let out_png = dir.join("wide_thumb.jpg");
        let out_jpg = dir.join("tall_thumb.jpg");

        let wide = RgbImage::from_pixel(600, 300, image::Rgb([220, 80, 40]));
        wide.save(&in_png).unwrap();
        let tall = RgbImage::from_pixel(300, 600, image::Rgb([40, 120, 220]));
        tall.save(&in_jpg).unwrap();

        let payload = format!(
            "{}\t{}\n{}\t{}\n",
            in_png.to_string_lossy(),
            out_png.to_string_lossy(),
            in_jpg.to_string_lossy(),
            out_jpg.to_string_lossy()
        );
        let c_payload = CString::new(payload).unwrap();

        // Pemanggilan pertama membuat 2 thumbnail baru 256x256.
        let created_first = galliera_core_generate_thumbs_batch(c_payload.as_ptr(), 256, 78, 2);
        assert_eq!(created_first, 2);

        for out in [&out_png, &out_jpg] {
            let decoded = ImageReader::open(out)
                .unwrap()
                .with_guessed_format()
                .unwrap()
                .decode()
                .unwrap();
            assert_eq!(decoded.dimensions(), (256, 256));
        }

        // Pemanggilan kedua harus melewati keduanya karena output sudah ada.
        let created_second = galliera_core_generate_thumbs_batch(c_payload.as_ptr(), 256, 78, 2);
        assert_eq!(created_second, 0);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn generate_thumbs_batch_handles_null_pointer() {
        assert_eq!(galliera_core_generate_thumbs_batch(std::ptr::null(), 256, 78, 2), -1);
    }

    #[test]
    fn analyze_frame_bytes_bright_plain_frame() {
        let img = RgbImage::from_pixel(128, 128, image::Rgb([200, 200, 200]));
        let mut buf = Vec::new();
        img.write_to(&mut std::io::Cursor::new(&mut buf), image::ImageFormat::Png)
            .unwrap();

        let m = galliera_core_analyze_frame_bytes(buf.as_ptr(), buf.len());
        assert_eq!(m.ok, 1);
        assert!((m.luma_mean - 0.784).abs() < 0.01);
        assert!(m.luma_std < 0.01);
        assert_eq!(m.top_bar_pct, 0.0);
        assert_eq!(m.bottom_bar_pct, 0.0);
    }

    #[test]
    fn analyze_frame_bytes_letterbox_frame() {
        let w = 320u32;
        let h = 200u32;
        let mut img = RgbImage::from_pixel(w, h, image::Rgb([200, 200, 200]));
        for y in 0..20 {
            for x in 0..w {
                img.put_pixel(x, y, image::Rgb([0, 0, 0]));
                img.put_pixel(x, h - 1 - y, image::Rgb([0, 0, 0]));
            }
        }
        let mut buf = Vec::new();
        img.write_to(&mut std::io::Cursor::new(&mut buf), image::ImageFormat::Png)
            .unwrap();

        let m = galliera_core_analyze_frame_bytes(buf.as_ptr(), buf.len());
        assert_eq!(m.ok, 1);
        assert!((m.top_bar_pct - 0.10).abs() < 0.01);
        assert!((m.bottom_bar_pct - 0.10).abs() < 0.01);
        assert!(m.luma_mean > 0.5);
    }

    #[test]
    fn analyze_frame_bytes_handles_null_or_corrupt() {
        assert_eq!(galliera_core_analyze_frame_bytes(std::ptr::null(), 0).ok, 0);
        let corrupt = [1u8, 2, 3, 4, 5];
        assert_eq!(
            galliera_core_analyze_frame_bytes(corrupt.as_ptr(), corrupt.len()).ok,
            0
        );
    }

    #[test]
    fn process_image_file_resizes_without_upscale_and_applies_color_matrix() {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("galliera_img_ops_{stamp}"));
        fs::create_dir_all(&dir).unwrap();

        // Uji downscale proporsional + matriks penguat biru.
        let large_in = dir.join("large.png");
        let large_out = dir.join("large_out.png");
        let src_large = RgbImage::from_pixel(400, 200, image::Rgb([100, 100, 100]));
        src_large.save(&large_in).unwrap();

        #[rustfmt::skip]
        let matrix: [f32; 20] = [
            0.5, 0.0, 0.0, 0.0, 0.0,
            0.0, 1.0, 0.0, 0.0, 0.0,
            0.0, 0.0, 1.0, 0.0, 50.0,
            0.0, 0.0, 0.0, 1.0, 0.0,
        ];
        let c_in = CString::new(large_in.to_string_lossy().as_ref()).unwrap();
        let c_out = CString::new(large_out.to_string_lossy().as_ref()).unwrap();
        let ok = galliera_core_process_image_file(c_in.as_ptr(), c_out.as_ptr(), 200, 90, matrix.as_ptr());
        assert_eq!(ok, 1);

        let decoded = ImageReader::open(&large_out)
            .unwrap()
            .with_guessed_format()
            .unwrap()
            .decode()
            .unwrap()
            .to_rgb8();
        assert_eq!(decoded.dimensions(), (200, 100));
        let px = decoded.get_pixel(100, 50);
        assert!((px[0] as i32 - 50).abs() <= 2);
        assert!((px[1] as i32 - 100).abs() <= 2);
        assert!((px[2] as i32 - 150).abs() <= 2);

        // Gambar kecil tidak boleh di-upscale.
        let small_in = dir.join("small.png");
        let small_out = dir.join("small_out.jpg");
        RgbImage::from_pixel(120, 80, image::Rgb([80, 160, 200])).save(&small_in).unwrap();
        let c_small_in = CString::new(small_in.to_string_lossy().as_ref()).unwrap();
        let c_small_out = CString::new(small_out.to_string_lossy().as_ref()).unwrap();
        let ok_small = galliera_core_process_image_file(
            c_small_in.as_ptr(),
            c_small_out.as_ptr(),
            654,
            85,
            std::ptr::null(),
        );
        assert_eq!(ok_small, 1);
        let decoded_small = ImageReader::open(&small_out)
            .unwrap()
            .with_guessed_format()
            .unwrap()
            .decode()
            .unwrap();
        assert_eq!(decoded_small.dimensions(), (120, 80));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn gif_encode_frames_valid_multiframe_with_pure_black_cinematic_bars() {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("galliera_gif_bars_{stamp}"));
        fs::create_dir_all(&dir).unwrap();

        let mut spec = String::new();
        for i in 0..4u8 {
            let path = dir.join(format!("f_{i}.png"));
            let mut img = RgbImage::from_pixel(160, 120, image::Rgb([180, 120, 60]));
            for y in 40..80 {
                let x0 = (20 + i as u32 * 20).min(120);
                for x in x0..(x0 + 20) {
                    img.put_pixel(x, y, image::Rgb([30, 200, 240]));
                }
            }
            img.save(&path).unwrap();
            spec.push_str(&format!("{}\t0.15\n", path.to_string_lossy()));
        }

        // Matriks sengaja menaikkan brightness agar bila urutan salah bar akan abu-abu.
        #[rustfmt::skip]
        let bright_matrix: [f32; 20] = [
            1.0, 0.0, 0.0, 0.0, 60.0,
            0.0, 1.0, 0.0, 0.0, 60.0,
            0.0, 0.0, 1.0, 0.0, 60.0,
            0.0, 0.0, 0.0, 1.0, 0.0,
        ];
        let out_gif = dir.join("out.gif");
        let c_spec = CString::new(spec).unwrap();
        let c_out = CString::new(out_gif.to_string_lossy().as_ref()).unwrap();

        let rc = galliera_core_gif_encode_frames(
            101,
            c_spec.as_ptr(),
            c_out.as_ptr(),
            15,
            100,
            bright_matrix.as_ptr(),
        );
        assert_eq!(rc, 1);
        assert_eq!(galliera_core_gif_get_progress(), 1000);
        assert!(!dir.join("out.gif.tmp").exists());

        // Decode ulang seluruh frame & verifikasi ukuran + bar sinematik hitam murni.
        let file = fs::File::open(&out_gif).unwrap();
        let mut options = gif::DecodeOptions::new();
        options.set_color_output(gif::ColorOutput::RGBA);
        let mut decoder = options.read_info(file).unwrap();
        assert_eq!(decoder.width(), 100);
        assert_eq!(decoder.height(), 75);

        let mut frame_count = 0usize;
        let mut first_frame_rgba = Vec::new();
        while let Some(frame) = decoder.read_next_frame().unwrap() {
            if frame_count == 0 {
                first_frame_rgba = frame.buffer.to_vec();
            }
            frame_count += 1;
        }
        assert_eq!(frame_count, 4);
        // Baris atas & bawah wajib #000000 murni (alpha 255).
        assert_eq!(&first_frame_rgba[0..4], &[0, 0, 0, 255]);
        let bottom_px = (74 * 100 + 50) * 4;
        assert_eq!(&first_frame_rgba[bottom_px..bottom_px + 4], &[0, 0, 0, 255]);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn gif_encode_frames_delta_compression_and_cancel() {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("galliera_gif_delta_{stamp}"));
        fs::create_dir_all(&dir).unwrap();

        let mut static_spec = String::new();
        let mut noisy_spec = String::new();
        let mut seed: u32 = 0x1234_5678;
        let mut next_u8 = || -> u8 {
            seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
            (seed >> 24) as u8
        };

        for i in 0..20u32 {
            // Skenario 1: latar gradien statis + kotak kecil bergerak.
            let p_static = dir.join(format!("s_{i}.png"));
            let mut img_s = RgbImage::from_fn(120, 90, |x, y| {
                image::Rgb([(x * 2) as u8, (y * 2) as u8, ((x + y) % 255) as u8])
            });
            let bx = (i * 4).min(108);
            for y in 40..50 {
                for x in bx..(bx + 10) {
                    img_s.put_pixel(x, y, image::Rgb([255, 240, 40]));
                }
            }
            img_s.save(&p_static).unwrap();
            static_spec.push_str(&format!("{}\n", p_static.to_string_lossy()));

            // Skenario 2: noise penuh berubah setiap frame.
            let p_noisy = dir.join(format!("n_{i}.png"));
            let img_n = RgbImage::from_fn(120, 90, |_, _| {
                image::Rgb([next_u8(), next_u8(), next_u8()])
            });
            img_n.save(&p_noisy).unwrap();
            noisy_spec.push_str(&format!("{}\n", p_noisy.to_string_lossy()));
        }

        let static_gif = dir.join("static.gif");
        let noisy_gif = dir.join("noisy.gif");
        assert_eq!(
            galliera_core_gif_encode_frames(
                201,
                CString::new(static_spec.as_str()).unwrap().as_ptr(),
                CString::new(static_gif.to_string_lossy().as_ref()).unwrap().as_ptr(),
                15,
                120,
                std::ptr::null(),
            ),
            1
        );
        assert_eq!(
            galliera_core_gif_encode_frames(
                202,
                CString::new(noisy_spec.as_str()).unwrap().as_ptr(),
                CString::new(noisy_gif.to_string_lossy().as_ref()).unwrap().as_ptr(),
                15,
                120,
                std::ptr::null(),
            ),
            1
        );

        let static_size = fs::metadata(&static_gif).unwrap().len();
        let noisy_size = fs::metadata(&noisy_gif).unwrap().len();
        assert!(
            static_size * 2 < noisy_size,
            "delta compression kurang efisien: static={static_size}, noisy={noisy_size}"
        );

        // Uji pembatalan sebelum mulai -> return 0 tanpa menulis output / .tmp.
        let cancelled_gif = dir.join("cancelled.gif");
        galliera_core_gif_cancel(999);
        let rc_cancel = galliera_core_gif_encode_frames(
            999,
            CString::new(static_spec.as_str()).unwrap().as_ptr(),
            CString::new(cancelled_gif.to_string_lossy().as_ref()).unwrap().as_ptr(),
            15,
            120,
            std::ptr::null(),
        );
        assert_eq!(rc_cancel, 0);
        assert!(!cancelled_gif.exists());
        assert!(!dir.join("cancelled.gif.tmp").exists());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn photo_analysis_sharp_vs_blurry_and_hashes() {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("galliera_analysis_{stamp}"));
        fs::create_dir_all(&dir).unwrap();

        // Pola papan catur tajam untuk menguji ketajaman vs blur.
        let sharp = RgbImage::from_fn(256, 256, |x, y| {
            let block = ((x / 16) + (y / 16)) % 2;
            let v = if block == 0 { 230 } else { 25 };
            image::Rgb([v, v, v])
        });
        let blurry = imageops::blur(&sharp, 4.5);

        let sharp_path = dir.join("sharp.png");
        let blurry_path = dir.join("blurry.png");
        sharp.save(&sharp_path).unwrap();
        blurry.save(&blurry_path).unwrap();

        let a_sharp = media_analysis::analyze_photo_file(&sharp_path).unwrap();
        let a_blurry = media_analysis::analyze_photo_file(&blurry_path).unwrap();
        assert!(
            a_sharp.blur_score > a_blurry.blur_score * 5.0,
            "skor tajam ({}) harus jauh > buram ({})",
            a_sharp.blur_score,
            a_blurry.blur_score
        );

        // Gambar struktur diagonal yang diubah ukuran + sedikit lebih terang
        // harus menghasilkan jarak Hamming kecil dibanding gambar struktur berbeda.
        let base = RgbImage::from_fn(240, 180, |x, y| {
            let r = ((x as u32 * 255) / 240) as u8;
            let g = ((y as u32 * 255) / 180) as u8;
            let b = if x > y { 210 } else { 35 };
            image::Rgb([r, g, b])
        });
        let brighter_resized = {
            let mut tmp = imageops::resize(&base, 120, 90, ImageFilterType::Triangle);
            for px in tmp.pixels_mut() {
                px[0] = px[0].saturating_add(18);
                px[1] = px[1].saturating_add(12);
                px[2] = px[2].saturating_add(10);
            }
            tmp
        };
        let different = RgbImage::from_fn(240, 180, |x, y| {
            let stripe = (y / 12) % 2 == 0;
            if stripe {
                image::Rgb([20, 220 - ((x * 2) % 180) as u8, 240])
            } else {
                image::Rgb([220, 40, ((x + y) % 100) as u8])
            }
        });

        let p_base = dir.join("base.png");
        let p_sim = dir.join("similar.png");
        let p_diff = dir.join("different.png");
        base.save(&p_base).unwrap();
        brighter_resized.save(&p_sim).unwrap();
        different.save(&p_diff).unwrap();

        let h_base = media_analysis::analyze_photo_file(&p_base).unwrap();
        let h_sim = media_analysis::analyze_photo_file(&p_sim).unwrap();
        let h_diff = media_analysis::analyze_photo_file(&p_diff).unwrap();

        let d_sim = (h_base.dhash ^ h_sim.dhash).count_ones();
        let p_sim_dist = (h_base.phash ^ h_sim.phash).count_ones();
        let d_diff = (h_base.dhash ^ h_diff.dhash).count_ones();
        let p_diff_dist = (h_base.phash ^ h_diff.phash).count_ones();

        assert!(d_sim <= 8, "dHash similar terlalu jauh: {d_sim}");
        assert!(p_sim_dist <= 8, "pHash similar terlalu jauh: {p_sim_dist}");
        assert!(
            d_diff >= 16 || p_diff_dist >= 16,
            "hash gambar berbeda terlalu dekat: d={d_diff}, p={p_diff_dist}"
        );

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn analyze_photos_batch_fault_tolerant_and_cancel() {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("galliera_batch_analysis_{stamp}"));
        fs::create_dir_all(&dir).unwrap();

        let ok1 = dir.join("ok1.png");
        let ok2 = dir.join("ok2.jpg");
        let corrupt = dir.join("corrupt.jpg");
        let missing = dir.join("missing.png");

        RgbImage::from_pixel(128, 128, image::Rgb([50, 100, 180])).save(&ok1).unwrap();
        RgbImage::from_pixel(128, 128, image::Rgb([200, 80, 40])).save(&ok2).unwrap();
        fs::write(&corrupt, b"bukan file gambar valid").unwrap();

        let payload = format!(
            "{}\n{}\n{}\n{}\n",
            ok1.to_string_lossy(),
            corrupt.to_string_lossy(),
            missing.to_string_lossy(),
            ok2.to_string_lossy()
        );
        let c_payload = CString::new(payload).unwrap();

        let raw_ptr = galliera_core_analyze_photos_batch(301, c_payload.as_ptr(), 2);
        assert!(!raw_ptr.is_null());
        let output = unsafe { CStr::from_ptr(raw_ptr) }.to_str().unwrap().to_string();
        galliera_core_free_string(raw_ptr);

        assert_eq!(galliera_core_analysis_get_progress(), 1000);
        let lines: Vec<&str> = output.lines().collect();
        assert_eq!(lines.len(), 2, "harus berisi 2 hasil valid, dapat: {output}");
        assert!(lines[0].starts_with("0\t"));
        assert!(lines[1].starts_with("3\t"));

        // Uji pembatalan sebelum mulai -> return null.
        galliera_core_analysis_cancel(404);
        let cancelled_ptr = galliera_core_analyze_photos_batch(404, c_payload.as_ptr(), 2);
        assert!(cancelled_ptr.is_null());

        // free_string pada null pointer wajib aman.
        galliera_core_free_string(std::ptr::null_mut());

        let _ = fs::remove_dir_all(&dir);
    }

    fn make_pattern_bytes(len: usize) -> Vec<u8> {
        let mut seed: u32 = 0x9e37_79b9;
        (0..len)
            .map(|i| {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                ((seed >> 24) as u8).wrapping_add(i as u8)
            })
            .collect()
    }

    #[test]
    fn vault_round_trip_empty_small_exact_and_multichunk() {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("galliera_vault_rt_{stamp}"));
        fs::create_dir_all(&dir).unwrap();

        let key = [0x42u8; vault_crypto::KEY_LEN];
        let cases: &[(usize, u32, &str)] = &[
            (0, 0, "empty"),
            (1337, 0, "small"),
            (16_384, 16_384, "exact_1_chunk"),
            (32_768, 16_384, "exact_2_chunks"),
            (1_200_000, 0, "over_1mb_default_256k"),
        ];

        for (i, &(size, chunk_size, label)) in cases.iter().enumerate() {
            let plain_path = dir.join(format!("{label}.bin"));
            let enc_path = dir.join(format!("{label}.glv"));
            let dec_path = dir.join(format!("{label}.dec"));
            let original = make_pattern_bytes(size);
            fs::write(&plain_path, &original).unwrap();

            let c_plain = CString::new(plain_path.to_string_lossy().as_ref()).unwrap();
            let c_enc = CString::new(enc_path.to_string_lossy().as_ref()).unwrap();
            let c_dec = CString::new(dec_path.to_string_lossy().as_ref()).unwrap();

            let enc_job = 1000 + (i as u32) * 2;
            let dec_job = enc_job + 1;

            let rc_enc = galliera_core_vault_encrypt_file(
                enc_job,
                c_plain.as_ptr(),
                c_enc.as_ptr(),
                key.as_ptr(),
                key.len(),
                chunk_size,
            );
            assert_eq!(rc_enc, vault_crypto::VAULT_OK, "enkripsi gagal: {label}");
            assert_eq!(galliera_core_vault_get_progress(enc_job), 1000);
            assert!(!dir.join(format!("{label}.glv.tmp")).exists());

            let rc_dec = galliera_core_vault_decrypt_file(
                dec_job,
                c_enc.as_ptr(),
                c_dec.as_ptr(),
                key.as_ptr(),
                key.len(),
            );
            assert_eq!(rc_dec, vault_crypto::VAULT_OK, "dekripsi gagal: {label}");
            assert_eq!(galliera_core_vault_get_progress(dec_job), 1000);
            assert!(!dir.join(format!("{label}.dec.tmp")).exists());

            let decrypted = fs::read(&dec_path).unwrap();
            assert_eq!(decrypted, original, "mismatch round-trip: {label}");
        }

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn vault_rejects_wrong_key_corrupt_truncated_reordered_and_cleans_up() {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("galliera_vault_sec_{stamp}"));
        fs::create_dir_all(&dir).unwrap();

        let key = [0x11u8; vault_crypto::KEY_LEN];
        let wrong_key = [0x99u8; vault_crypto::KEY_LEN];
        let chunk_size: u32 = 16_384;
        let enc_chunk_len = chunk_size as usize + vault_crypto::TAG_LEN;

        let plain_path = dir.join("orig.bin");
        let enc_path = dir.join("orig.glv");
        let original = make_pattern_bytes(chunk_size as usize * 3 + 500);
        fs::write(&plain_path, &original).unwrap();

        let c_plain = CString::new(plain_path.to_string_lossy().as_ref()).unwrap();
        let c_enc = CString::new(enc_path.to_string_lossy().as_ref()).unwrap();
        assert_eq!(
            galliera_core_vault_encrypt_file(
                2001,
                c_plain.as_ptr(),
                c_enc.as_ptr(),
                key.as_ptr(),
                key.len(),
                chunk_size,
            ),
            vault_crypto::VAULT_OK
        );
        let enc_bytes = fs::read(&enc_path).unwrap();

        // 1. Kunci salah -> VAULT_ERR_AUTH & tidak ada file output / .tmp.
        let bad_key_out = dir.join("bad_key.dec");
        let c_bad_key_out = CString::new(bad_key_out.to_string_lossy().as_ref()).unwrap();
        assert_eq!(
            galliera_core_vault_decrypt_file(
                2002,
                c_enc.as_ptr(),
                c_bad_key_out.as_ptr(),
                wrong_key.as_ptr(),
                wrong_key.len(),
            ),
            vault_crypto::VAULT_ERR_AUTH
        );
        assert!(!bad_key_out.exists());
        assert!(!dir.join("bad_key.dec.tmp").exists());

        // 2. Ciphertext dibalik 1 bit -> VAULT_ERR_AUTH & bersih.
        let corrupt_path = dir.join("corrupt.glv");
        let mut corrupt_bytes = enc_bytes.clone();
        corrupt_bytes[vault_crypto::HEADER_LEN + 42] ^= 0x01;
        fs::write(&corrupt_path, &corrupt_bytes).unwrap();
        let corrupt_out = dir.join("corrupt.dec");
        assert_eq!(
            galliera_core_vault_decrypt_file(
                2003,
                CString::new(corrupt_path.to_string_lossy().as_ref())
                    .unwrap()
                    .as_ptr(),
                CString::new(corrupt_out.to_string_lossy().as_ref())
                    .unwrap()
                    .as_ptr(),
                key.as_ptr(),
                key.len(),
            ),
            vault_crypto::VAULT_ERR_AUTH
        );
        assert!(!corrupt_out.exists());
        assert!(!dir.join("corrupt.dec.tmp").exists());

        // 3. Truncated tepat di batas chunk 0 -> gagal karena is_final=0 di AAD.
        let trunc_path = dir.join("trunc.glv");
        fs::write(
            &trunc_path,
            &enc_bytes[..vault_crypto::HEADER_LEN + enc_chunk_len],
        )
        .unwrap();
        let trunc_out = dir.join("trunc.dec");
        assert_eq!(
            galliera_core_vault_decrypt_file(
                2004,
                CString::new(trunc_path.to_string_lossy().as_ref())
                    .unwrap()
                    .as_ptr(),
                CString::new(trunc_out.to_string_lossy().as_ref())
                    .unwrap()
                    .as_ptr(),
                key.as_ptr(),
                key.len(),
            ),
            vault_crypto::VAULT_ERR_AUTH
        );
        assert!(!trunc_out.exists());
        assert!(!dir.join("trunc.dec.tmp").exists());

        // 4. Reordering: tukar chunk 0 dan chunk 1 (keduanya penuh sama panjang).
        let swap_path = dir.join("swap.glv");
        let mut swapped = enc_bytes.clone();
        let h = vault_crypto::HEADER_LEN;
        let (c0, rest) = swapped[h..].split_at_mut(enc_chunk_len);
        let c1 = &mut rest[..enc_chunk_len];
        c0.swap_with_slice(c1);
        fs::write(&swap_path, &swapped).unwrap();
        let swap_out = dir.join("swap.dec");
        assert_eq!(
            galliera_core_vault_decrypt_file(
                2005,
                CString::new(swap_path.to_string_lossy().as_ref())
                    .unwrap()
                    .as_ptr(),
                CString::new(swap_out.to_string_lossy().as_ref())
                    .unwrap()
                    .as_ptr(),
                key.as_ptr(),
                key.len(),
            ),
            vault_crypto::VAULT_ERR_AUTH
        );
        assert!(!swap_out.exists());
        assert!(!dir.join("swap.dec.tmp").exists());

        // 5. Header flags diubah -> VAULT_ERR_FORMAT.
        let bad_hdr_path = dir.join("bad_hdr.glv");
        let mut bad_hdr = enc_bytes;
        bad_hdr[5] = 0x01;
        fs::write(&bad_hdr_path, &bad_hdr).unwrap();
        let bad_hdr_out = dir.join("bad_hdr.dec");
        assert_eq!(
            galliera_core_vault_decrypt_file(
                2006,
                CString::new(bad_hdr_path.to_string_lossy().as_ref())
                    .unwrap()
                    .as_ptr(),
                CString::new(bad_hdr_out.to_string_lossy().as_ref())
                    .unwrap()
                    .as_ptr(),
                key.as_ptr(),
                key.len(),
            ),
            vault_crypto::VAULT_ERR_FORMAT
        );
        assert!(!bad_hdr_out.exists());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn vault_cancel_cleans_up_and_kdf_random_work() {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("galliera_vault_cancel_{stamp}"));
        fs::create_dir_all(&dir).unwrap();

        let plain_path = dir.join("big.bin");
        let enc_path = dir.join("big.glv");
        fs::write(&plain_path, make_pattern_bytes(256 * 1024 * 3)).unwrap();
        let key = [0x55u8; vault_crypto::KEY_LEN];

        // Batal sebelum mulai.
        let job_id = 3001;
        galliera_core_vault_cancel(job_id);
        let rc = galliera_core_vault_encrypt_file(
            job_id,
            CString::new(plain_path.to_string_lossy().as_ref())
                .unwrap()
                .as_ptr(),
            CString::new(enc_path.to_string_lossy().as_ref())
                .unwrap()
                .as_ptr(),
            key.as_ptr(),
            key.len(),
            0,
        );
        assert_eq!(rc, vault_crypto::VAULT_CANCELLED);
        assert!(!enc_path.exists());
        assert!(!dir.join("big.glv.tmp").exists());

        // Uji KDF PIN (deterministik untuk PIN+salt sama, beda jika PIN/salt beda).
        let salt1 = [1u8, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
        let salt2 = [9u8, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
        let mut out_a = [0u8; 32];
        let mut out_b = [0u8; 32];
        let mut out_c = [0u8; 32];
        assert_eq!(
            galliera_core_vault_derive_pin_key(
                b"123456".as_ptr(),
                6,
                salt1.as_ptr(),
                salt1.len(),
                10_000,
                out_a.as_mut_ptr(),
            ),
            vault_crypto::VAULT_OK
        );
        assert_eq!(
            galliera_core_vault_derive_pin_key(
                b"123456".as_ptr(),
                6,
                salt1.as_ptr(),
                salt1.len(),
                10_000,
                out_b.as_mut_ptr(),
            ),
            vault_crypto::VAULT_OK
        );
        assert_eq!(
            galliera_core_vault_derive_pin_key(
                b"654321".as_ptr(),
                6,
                salt2.as_ptr(),
                salt2.len(),
                10_000,
                out_c.as_mut_ptr(),
            ),
            vault_crypto::VAULT_OK
        );
        assert_eq!(out_a, out_b);
        assert_ne!(out_a, out_c);

        // Uji CSPRNG random bytes.
        let mut rnd = [0u8; 32];
        assert_eq!(
            galliera_core_vault_random_bytes(rnd.as_mut_ptr(), rnd.len()),
            vault_crypto::VAULT_OK
        );
        assert!(rnd.iter().any(|&b| b != 0));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn detect_moments_ffi_returns_sorted_tsv_and_handles_cancel() {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("galliera_moments_{stamp}"));
        fs::create_dir_all(&dir).unwrap();

        let sr = 8000usize;
        let mut pcm_bytes = Vec::with_capacity(sr * 10 * 2);
        for i in 0..(sr * 10) {
            let mut s = ((i as f32 * 0.05).sin() * 250.0) as i16;
            if i >= sr * 4 && i < sr * 4 + 1200 {
                let env = 1.0 - ((i - sr * 4) as f32 / 1200.0);
                s = s.saturating_add(((i as f32 * 0.25).sin() * 24000.0 * env) as i16);
            }
            pcm_bytes.extend_from_slice(&s.to_le_bytes());
        }
        let pcm_path = dir.join("audio.pcm");
        fs::write(&pcm_path, &pcm_bytes).unwrap();

        let w = 64u32;
        let h = 36u32;
        let px = (w * h) as usize;
        let mut luma = Vec::with_capacity(px * 30);
        for f in 0..30 {
            let v = if f < 6 { 20u8 } else { 225u8 };
            luma.extend(std::iter::repeat_n(v, px));
        }
        let luma_path = dir.join("luma.raw");
        fs::write(&luma_path, &luma).unwrap();

        let c_pcm = CString::new(pcm_path.to_string_lossy().as_ref()).unwrap();
        let c_luma = CString::new(luma_path.to_string_lossy().as_ref()).unwrap();

        let ptr = galliera_core_detect_moments(
            501,
            c_pcm.as_ptr(),
            sr as u32,
            c_luma.as_ptr(),
            w,
            h,
            3.0,
            moment_detector::MODE_ALL,
            1500,
            1.0,
        );
        assert!(!ptr.is_null());
        let tsv = unsafe { CStr::from_ptr(ptr) }.to_str().unwrap().to_string();
        galliera_core_free_string(ptr);

        assert_eq!(galliera_core_moment_get_progress(501), 1000);
        assert!(tsv.contains("\tscene\t"), "scene marker hilang: {tsv}");
        assert!(tsv.contains("\tbeat\t"), "beat marker hilang: {tsv}");

        let lines: Vec<&str> = tsv.lines().collect();
        assert!(lines.len() >= 2);
        let mut prev_ts = 0u64;
        for line in lines {
            let ts: u64 = line.split('\t').next().unwrap().parse().unwrap();
            assert!(ts >= prev_ts, "TSV tidak terurut kronologis: {tsv}");
            prev_ts = ts;
        }

        // Uji cancel lewat FFI.
        galliera_core_moment_cancel(502);
        let cancelled = galliera_core_detect_moments(
            502,
            c_pcm.as_ptr(),
            sr as u32,
            c_luma.as_ptr(),
            w,
            h,
            3.0,
            moment_detector::MODE_ALL,
            1500,
            1.0,
        );
        assert!(cancelled.is_null());

        let _ = fs::remove_dir_all(&dir);
    }
}
