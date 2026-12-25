use std::fs::{self, File};
use std::io::BufWriter;
use std::path::Path;

use fast_image_resize::images::Image as FirImage;
use fast_image_resize::{FilterType, PixelType, ResizeAlg, ResizeOptions, Resizer};
use image::codecs::jpeg::JpegEncoder;
use image::codecs::png::PngEncoder;
use image::imageops::{self, FilterType as ImageFilterType};
use image::metadata::Orientation;
use image::{
    DynamicImage, ExtendedColorType, ImageDecoder, ImageEncoder, ImageReader, RgbImage,
};
use rayon::prelude::*;

/// Decode gambar dari disk dengan orientasi EXIF langsung diterapkan.
pub fn decode_oriented_rgb(path: &Path) -> Option<RgbImage> {
    let reader = ImageReader::open(path).ok()?.with_guessed_format().ok()?;
    let mut decoder = reader.into_decoder().ok()?;
    let orientation = decoder
        .orientation()
        .unwrap_or(Orientation::NoTransforms);
    let mut img = DynamicImage::from_decoder(decoder).ok()?;
    img.apply_orientation(orientation);
    Some(img.to_rgb8())
}

/// Hitung dimensi proporsional agar sisi terpanjang <= `max_long_side`
/// tanpa memperbesar gambar yang sudah lebih kecil.
pub fn compute_fit_dimensions(w: u32, h: u32, max_long_side: u32) -> (u32, u32) {
    if w == 0 || h == 0 {
        return (0, 0);
    }
    let long = w.max(h);
    if max_long_side == 0 || long <= max_long_side {
        return (w, h);
    }
    let scale = max_long_side as f64 / long as f64;
    let dst_w = ((w as f64 * scale).round() as u32).max(1);
    let dst_h = ((h as f64 * scale).round() as u32).max(1);
    (dst_w, dst_h)
}

/// Resize buffer RGB ke `(dst_w, dst_h)` memakai `fast_image_resize` SIMD
/// dengan fallback aman ke `image::imageops::resize`.
pub fn resize_rgb_to(img: RgbImage, dst_w: u32, dst_h: u32, filter: FilterType) -> Vec<u8> {
    let (src_w, src_h) = img.dimensions();
    if src_w == dst_w && src_h == dst_h {
        return img.into_raw();
    }
    let raw = img.into_raw();
    if let Ok(src) = FirImage::from_vec_u8(src_w, src_h, raw.clone(), PixelType::U8x3) {
        let mut dst = FirImage::new(dst_w, dst_h, PixelType::U8x3);
        let mut resizer = Resizer::new();
        let options = ResizeOptions::new().resize_alg(ResizeAlg::Convolution(filter));
        if resizer.resize(&src, &mut dst, &options).is_ok() {
            return dst.into_vec();
        }
    }
    let fallback = RgbImage::from_raw(src_w, src_h, raw).expect("ukuran buffer RGB tidak valid");
    imageops::resize(&fallback, dst_w, dst_h, ImageFilterType::Lanczos3).into_raw()
}

/// True bila matriks warna 4x5 merupakan matriks identitas.
#[inline]
pub fn is_identity_color_matrix(m: &[f32; 20]) -> bool {
    for (i, &v) in m.iter().enumerate() {
        let expected = if i == 0 || i == 6 || i == 12 || i == 18 {
            1.0
        } else {
            0.0
        };
        if (v - expected).abs() > 1e-4 {
            return false;
        }
    }
    true
}

#[inline]
fn clamp_u8(v: f32) -> u8 {
    if v <= 0.0 {
        0
    } else if v >= 255.0 {
        255
    } else {
        (v + 0.5) as u8
    }
}

/// Terapkan matriks warna 4x5 Flutter (`ColorFilter.matrix`, offset 0..255)
/// langsung pada buffer RGB in-place.
///
/// Untuk gambar besar (>= 512x512 piksel), pemrosesan diparalelkan lewat `rayon`.
pub fn apply_color_matrix_rgb_inplace(rgb: &mut [u8], m: &[f32; 20]) {
    if is_identity_color_matrix(m) || rgb.is_empty() {
        return;
    }
    let off_r = m[3] * 255.0 + m[4];
    let off_g = m[8] * 255.0 + m[9];
    let off_b = m[13] * 255.0 + m[14];

    let apply_chunk = |chunk: &mut [u8]| {
        for px in chunk.chunks_exact_mut(3) {
            let r = px[0] as f32;
            let g = px[1] as f32;
            let b = px[2] as f32;
            px[0] = clamp_u8(m[0] * r + m[1] * g + m[2] * b + off_r);
            px[1] = clamp_u8(m[5] * r + m[6] * g + m[7] * b + off_g);
            px[2] = clamp_u8(m[10] * r + m[11] * g + m[12] * b + off_b);
        }
    };

    if rgb.len() >= 3 * 512 * 512 {
        rgb.par_chunks_mut(3 * 4096).for_each(apply_chunk);
    } else {
        apply_chunk(rgb);
    }
}

/// Bakar bar sinematik `#000000` murni pada tepi atas dan bawah buffer RGB.
///
/// Wajib dipanggil **setelah** `apply_color_matrix_rgb_inplace` agar bar tetap
/// hitam pekat meski filter warna aktif.
pub fn apply_cinematic_bars_rgb_inplace(
    rgb: &mut [u8],
    width: u32,
    height: u32,
    bar_pct: f32,
) {
    if bar_pct <= 0.001 || width == 0 || height == 0 {
        return;
    }
    let pct = bar_pct.clamp(0.0, 0.45);
    let h = height as usize;
    let row_bytes = width as usize * 3;
    if rgb.len() < h * row_bytes {
        return;
    }
    let bar_rows = ((h as f32 * pct).round() as usize).min(h / 2);
    if bar_rows == 0 {
        return;
    }
    let top_end = bar_rows * row_bytes;
    let bottom_start = (h - bar_rows) * row_bytes;
    let total = h * row_bytes;
    rgb[..top_end].fill(0);
    rgb[bottom_start..total].fill(0);
}

/// Olah satu file gambar (orientasi EXIF -> resize proporsional SIMD ->
/// matriks warna opsional -> encode atomik ke `.tmp` lalu rename).
pub fn process_image_file_inner(
    input_path: &str,
    output_path: &str,
    max_long_side: u32,
    quality: u8,
    color_matrix: Option<&[f32; 20]>,
) -> bool {
    let img = match decode_oriented_rgb(Path::new(input_path)) {
        Some(img) => img,
        None => return false,
    };
    let (w, h) = img.dimensions();
    let (dst_w, dst_h) = compute_fit_dimensions(w, h, max_long_side);
    if dst_w == 0 || dst_h == 0 {
        return false;
    }

    let mut rgb = resize_rgb_to(img, dst_w, dst_h, FilterType::Lanczos3);
    if let Some(m) = color_matrix {
        apply_color_matrix_rgb_inplace(&mut rgb, m);
    }

    let out = Path::new(output_path);
    if let Some(parent) = out.parent() {
        if !parent.as_os_str().is_empty() && fs::create_dir_all(parent).is_err() {
            return false;
        }
    }

    let tmp_path = format!("{output_path}.tmp");
    let is_png = out
        .extension()
        .and_then(|e| e.to_str())
        .is_some_and(|ext| ext.eq_ignore_ascii_case("png"));

    let encode_ok = (|| -> bool {
        let file = match File::create(&tmp_path) {
            Ok(f) => f,
            Err(_) => return false,
        };
        let mut writer = BufWriter::with_capacity(64 * 1024, file);
        if is_png {
            PngEncoder::new(&mut writer)
                .write_image(&rgb, dst_w, dst_h, ExtendedColorType::Rgb8)
                .is_ok()
        } else {
            JpegEncoder::new_with_quality(&mut writer, quality.clamp(40, 100))
                .encode(&rgb, dst_w, dst_h, ExtendedColorType::Rgb8)
                .is_ok()
        }
    })();

    if !encode_ok {
        let _ = fs::remove_file(&tmp_path);
        return false;
    }
    if fs::rename(&tmp_path, out).is_err() {
        let _ = fs::remove_file(&tmp_path);
        return false;
    }
    true
}
