use std::f64::consts::PI;
use std::path::Path;
use std::sync::atomic::{AtomicI32, AtomicU32, AtomicUsize, Ordering};
use std::sync::OnceLock;

use fast_image_resize::FilterType;
use rayon::prelude::*;
use rayon::ThreadPoolBuilder;

use crate::image_ops::{compute_fit_dimensions, decode_oriented_rgb, resize_rgb_to};

const ANALYSIS_MAX_SIDE: u32 = 256;
const DCT_SIZE: usize = 32;
const DCT_LOW: usize = 8;

static ANALYSIS_CANCELLED_JOB_ID: AtomicU32 = AtomicU32::new(0);
static ANALYSIS_PROGRESS_PERMILLE: AtomicI32 = AtomicI32::new(0);

#[inline]
fn is_cancelled(job_id: u32) -> bool {
    job_id != 0 && ANALYSIS_CANCELLED_JOB_ID.load(Ordering::Relaxed) == job_id
}

/// Batalkan job analisis foto paralel yang sedang berjalan.
pub fn cancel_analysis_job(job_id: u32) {
    if job_id != 0 {
        ANALYSIS_CANCELLED_JOB_ID.store(job_id, Ordering::SeqCst);
    }
}

/// Progres batch analisis foto terakhir dalam skala permil `0..=1000`.
pub fn get_analysis_progress_permille() -> i32 {
    ANALYSIS_PROGRESS_PERMILLE.load(Ordering::Relaxed)
}

/// Hasil analisis visual satu foto (`dHash`, `pHash`, dan skor ketajaman).
#[derive(Debug, Clone, Copy)]
pub struct PhotoAnalysis {
    pub dhash: u64,
    pub phash: u64,
    pub blur_score: f64,
}

#[inline]
fn rgb_to_luma_u8(r: u8, g: u8, b: u8) -> u8 {
    // BT.709 integer approximation: 0.2126*r + 0.7152*g + 0.0722*b
    ((54 * r as u32 + 183 * g as u32 + 19 * b as u32) >> 8) as u8
}

/// Downsample buffer grayscale `[src_w x src_h]` ke `[dst_w x dst_h]`
/// menggunakan area/box averaging deterministik.
fn downsample_luma_area(
    luma: &[u8],
    src_w: usize,
    src_h: usize,
    dst_w: usize,
    dst_h: usize,
) -> Vec<f64> {
    let mut out = vec![0.0f64; dst_w * dst_h];
    if src_w == 0 || src_h == 0 || dst_w == 0 || dst_h == 0 {
        return out;
    }

    for dy in 0..dst_h {
        let y0 = (dy as f64) * (src_h as f64) / (dst_h as f64);
        let y1 = ((dy + 1) as f64) * (src_h as f64) / (dst_h as f64);
        let sy_start = y0.floor() as usize;
        let sy_end = (y1.ceil() as usize).min(src_h);

        for dx in 0..dst_w {
            let x0 = (dx as f64) * (src_w as f64) / (dst_w as f64);
            let x1 = ((dx + 1) as f64) * (src_w as f64) / (dst_w as f64);
            let sx_start = x0.floor() as usize;
            let sx_end = (x1.ceil() as usize).min(src_w);

            let mut sum = 0.0f64;
            let mut weight_sum = 0.0f64;

            for sy in sy_start..sy_end {
                let wy = (y1.min((sy + 1) as f64) - y0.max(sy as f64)).max(0.0);
                if wy == 0.0 {
                    continue;
                }
                let row_offset = sy * src_w;
                for sx in sx_start..sx_end {
                    let wx = (x1.min((sx + 1) as f64) - x0.max(sx as f64)).max(0.0);
                    let w = wx * wy;
                    if w > 0.0 {
                        sum += luma[row_offset + sx] as f64 * w;
                        weight_sum += w;
                    }
                }
            }

            out[dy * dst_w + dx] = if weight_sum > 0.0 {
                sum / weight_sum
            } else {
                0.0
            };
        }
    }

    out
}

/// Hitung *Variance of Laplacian* (`[0,1,0; 1,-4,1; 0,1,0]`) pada buffer luma.
/// Semakin tinggi nilainya, semakin tajam tepi gambar; gambar buram/goyang
/// menghasilkan nilai rendah.
pub fn compute_laplacian_variance(luma: &[u8], w: usize, h: usize) -> f64 {
    if w < 3 || h < 3 || luma.len() < w * h {
        return 0.0;
    }
    let mut sum = 0.0f64;
    let mut sum_sq = 0.0f64;
    let mut count = 0usize;

    for y in 1..(h - 1) {
        let row = y * w;
        let row_up = (y - 1) * w;
        let row_dn = (y + 1) * w;
        for x in 1..(w - 1) {
            let center = luma[row + x] as f64;
            let lap = luma[row_up + x] as f64
                + luma[row_dn + x] as f64
                + luma[row + x - 1] as f64
                + luma[row + x + 1] as f64
                - 4.0 * center;
            sum += lap;
            sum_sq += lap * lap;
            count += 1;
        }
    }
    if count == 0 {
        return 0.0;
    }
    let mean = sum / count as f64;
    (sum_sq / count as f64 - mean * mean).max(0.0)
}

/// Hitung `dHash` 64-bit dari perbandingan horizontal grid `9 x 8`.
pub fn compute_dhash_from_luma(luma: &[u8], w: usize, h: usize) -> u64 {
    let grid = downsample_luma_area(luma, w, h, 9, 8);
    let mut hash = 0u64;
    for y in 0..8 {
        let row = y * 9;
        for x in 0..8 {
            if grid[row + x] > grid[row + x + 1] {
                hash |= 1u64 << (y * 8 + x);
            }
        }
    }
    hash
}

fn dct_cos_table() -> &'static [[f64; DCT_SIZE]; DCT_LOW] {
    static TABLE: OnceLock<[[f64; DCT_SIZE]; DCT_LOW]> = OnceLock::new();
    TABLE.get_or_init(|| {
        let mut t = [[0.0f64; DCT_SIZE]; DCT_LOW];
        for (u, row) in t.iter_mut().enumerate() {
            let alpha = if u == 0 {
                (1.0 / DCT_SIZE as f64).sqrt()
            } else {
                (2.0 / DCT_SIZE as f64).sqrt()
            };
            for (x, slot) in row.iter_mut().enumerate() {
                *slot = alpha * ((2 * x + 1) as f64 * u as f64 * PI / (2.0 * DCT_SIZE as f64)).cos();
            }
        }
        t
    })
}

/// Hitung `pHash` 64-bit menggunakan 2D DCT-II separable (`32x32` -> `8x8`
/// frekuensi rendah) dibandingkan median 63 koefisien AC.
pub fn compute_phash_from_luma(luma: &[u8], w: usize, h: usize) -> u64 {
    let grid = downsample_luma_area(luma, w, h, DCT_SIZE, DCT_SIZE);
    let cos_t = dct_cos_table();

    // DCT baris (32 x 32) -> (32 x 8)
    let mut tmp = [0.0f64; DCT_SIZE * DCT_LOW];
    for y in 0..DCT_SIZE {
        let src_row = &grid[y * DCT_SIZE..(y + 1) * DCT_SIZE];
        let dst_row = &mut tmp[y * DCT_LOW..(y + 1) * DCT_LOW];
        for (u, dst) in dst_row.iter_mut().enumerate() {
            let basis = &cos_t[u];
            let mut acc = 0.0f64;
            for x in 0..DCT_SIZE {
                acc += src_row[x] * basis[x];
            }
            *dst = acc;
        }
    }

    // DCT kolom (32 x 8) -> (8 x 8)
    let mut coeffs = [0.0f64; DCT_LOW * DCT_LOW];
    for v in 0..DCT_LOW {
        let basis = &cos_t[v];
        for u in 0..DCT_LOW {
            let mut acc = 0.0f64;
            for y in 0..DCT_SIZE {
                acc += tmp[y * DCT_LOW + u] * basis[y];
            }
            coeffs[v * DCT_LOW + u] = acc;
        }
    }

    // Median 63 koefisien AC (kecualikan DC pada indeks 0).
    let mut ac = [0.0f64; DCT_LOW * DCT_LOW - 1];
    ac.copy_from_slice(&coeffs[1..]);
    ac.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let median = ac[ac.len() / 2];

    let mut hash = 0u64;
    for (i, &c) in coeffs.iter().enumerate().skip(1) {
        if c > median {
            hash |= 1u64 << i;
        }
    }
    hash
}

/// Analisis satu file foto (fault-tolerant: file korup / tak terbaca / format
/// belum didukung mengembalikan `None`).
pub fn analyze_photo_file(path: &Path) -> Option<PhotoAnalysis> {
    let img = decode_oriented_rgb(path)?;
    let (w, h) = img.dimensions();
    let (sw, sh) = compute_fit_dimensions(w, h, ANALYSIS_MAX_SIDE);
    if sw < 3 || sh < 3 {
        return None;
    }

    let rgb = resize_rgb_to(img, sw, sh, FilterType::Bilinear);
    let mut luma = Vec::with_capacity(sw as usize * sh as usize);
    for px in rgb.chunks_exact(3) {
        luma.push(rgb_to_luma_u8(px[0], px[1], px[2]));
    }

    let sw_u = sw as usize;
    let sh_u = sh as usize;
    Some(PhotoAnalysis {
        dhash: compute_dhash_from_luma(&luma, sw_u, sh_u),
        phash: compute_phash_from_luma(&luma, sw_u, sh_u),
        blur_score: compute_laplacian_variance(&luma, sw_u, sh_u),
    })
}

/// Jalankan analisis visual batch paralel (`rayon`) untuk daftar path dipisah `\n`.
///
/// - Fault-tolerant: file yang gagal/korup/tak didukung dilewati tanpa
///   menggagalkan batch, dan progres atomik tetap bertambah.
/// - Mengembalikan `Some(tsv)` berisi baris `<idx>\t<dhash_hex>\t<phash_hex>\t<blur_score>\n`
///   atau `None` bila dibatalkan.
pub fn analyze_photos_batch_inner(
    job_id: u32,
    paths_text: &str,
    max_threads: usize,
) -> Option<String> {
    let entries: Vec<(usize, &str)> = paths_text
        .lines()
        .enumerate()
        .map(|(idx, line)| (idx, line.trim_end_matches('\r')))
        .collect();

    ANALYSIS_PROGRESS_PERMILLE.store(0, Ordering::Relaxed);
    if is_cancelled(job_id) {
        return None;
    }
    if entries.is_empty() {
        ANALYSIS_PROGRESS_PERMILLE.store(1000, Ordering::Relaxed);
        return Some(String::new());
    }

    let total = entries.len();
    let done = AtomicUsize::new(0);
    let threads = max_threads.clamp(1, 4);

    let process_one = |(idx, path): &(usize, &str)| -> Option<(usize, PhotoAnalysis)> {
        if is_cancelled(job_id) {
            return None;
        }
        let analysis = if path.is_empty() {
            None
        } else {
            std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                analyze_photo_file(Path::new(path))
            }))
            .ok()
            .flatten()
        };
        let finished = done.fetch_add(1, Ordering::Relaxed) + 1;
        let pct = ((finished * 1000) / total).min(1000) as i32;
        ANALYSIS_PROGRESS_PERMILLE.store(pct, Ordering::Relaxed);
        analysis.map(|a| (*idx, a))
    };

    let results: Vec<Option<(usize, PhotoAnalysis)>> =
        if let Ok(pool) = ThreadPoolBuilder::new().num_threads(threads).build() {
            pool.install(|| entries.par_iter().map(process_one).collect())
        } else {
            entries.iter().map(process_one).collect()
        };

    if is_cancelled(job_id) {
        return None;
    }

    let mut out = String::with_capacity(results.len() * 48);
    for item in results.into_iter().flatten() {
        let (idx, a) = item;
        out.push_str(&format!(
            "{idx}\t{:016x}\t{:016x}\t{:.2}\n",
            a.dhash, a.phash, a.blur_score
        ));
    }
    ANALYSIS_PROGRESS_PERMILLE.store(1000, Ordering::Relaxed);
    Some(out)
}
