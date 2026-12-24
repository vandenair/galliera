use std::ffi::{c_char, CStr};
use std::fs;
use std::panic::catch_unwind;
use std::path::Path;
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
    1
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

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn abi_version_is_one() {
        assert_eq!(galliera_core_abi_version(), 1);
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
}
