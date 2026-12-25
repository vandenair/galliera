use std::borrow::Cow;
use std::collections::HashSet;
use std::fs::{self, File};
use std::io::{BufWriter, Write};
use std::path::Path;
use std::sync::atomic::{AtomicI32, AtomicU32, Ordering};

use color_quant::NeuQuant;
use fast_image_resize::FilterType;
use gif::{DisposalMethod, Encoder, Frame, Repeat};
use rayon::prelude::*;

use crate::image_ops::{
    apply_cinematic_bars_rgb_inplace, apply_color_matrix_rgb_inplace, compute_fit_dimensions,
    decode_oriented_rgb, resize_rgb_to,
};

const MAX_PALETTE_COLORS: usize = 255;
const TRANSPARENT_IDX: u8 = 255;
const MAX_SAMPLE_FRAMES: usize = 24;
const TARGET_SAMPLES_PER_FRAME: usize = 16_384;
const DELTA_PERCEPTUAL_SQ_THRESHOLD: u32 = 180;

/// Matriks ordered dither Bayer 4x4 deterministik (skala lembut -4..+3)
/// untuk menjaga gradasi halus tanpa menimbulkan flicker antar-frame.
const BAYER_4X4: [[i32; 4]; 4] = [
    [-4, 0, -3, 1],
    [2, -2, 3, -1],
    [-3, 1, -4, 0],
    [3, -1, 2, -2],
];

static ACTIVE_JOB_ID: AtomicU32 = AtomicU32::new(0);
static CANCELLED_JOB_ID: AtomicU32 = AtomicU32::new(0);
static GIF_PROGRESS_PERMILLE: AtomicI32 = AtomicI32::new(0);

#[inline]
fn is_cancelled(job_id: u32) -> bool {
    job_id != 0 && CANCELLED_JOB_ID.load(Ordering::Relaxed) == job_id
}

/// Batalkan job encode GIF yang sedang berjalan.
pub fn cancel_job(job_id: u32) {
    if job_id != 0 {
        CANCELLED_JOB_ID.store(job_id, Ordering::SeqCst);
    }
}

/// Progres encode GIF terakhir dalam skala permil `0..=1000`.
pub fn get_progress_permille() -> i32 {
    GIF_PROGRESS_PERMILLE.load(Ordering::Relaxed)
}

#[derive(Debug, Clone)]
struct FrameEntry {
    path: String,
    bar_pct: f32,
}

fn parse_frames_spec(spec: &str) -> Vec<FrameEntry> {
    spec.lines()
        .filter_map(|raw| {
            let line = raw.trim_end_matches('\r').trim();
            if line.is_empty() {
                return None;
            }
            if let Some((path, bar_str)) = line.split_once('\t') {
                let p = path.trim();
                if p.is_empty() {
                    return None;
                }
                let bar_pct = bar_str.trim().parse::<f32>().unwrap_or(0.0).clamp(0.0, 0.45);
                Some(FrameEntry {
                    path: p.to_string(),
                    bar_pct,
                })
            } else {
                Some(FrameEntry {
                    path: line.to_string(),
                    bar_pct: 0.0,
                })
            }
        })
        .collect()
}

#[inline]
fn color_dist_sq(r0: u8, g0: u8, b0: u8, r1: u8, g1: u8, b1: u8) -> u32 {
    let dr = r0 as i32 - r1 as i32;
    let dg = g0 as i32 - g1 as i32;
    let db = b0 as i32 - b1 as i32;
    (3 * dr * dr + 4 * dg * dg + 2 * db * db) as u32
}

/// Pilih maks `MAX_SAMPLE_FRAMES` frame unik merata (agar mode ping-pong
/// tidak menyampel frame kembar dua kali).
fn select_sample_indices(entries: &[FrameEntry]) -> Vec<usize> {
    let mut seen = HashSet::with_capacity(entries.len());
    let mut unique = Vec::with_capacity(entries.len());
    for (idx, e) in entries.iter().enumerate() {
        let key = (e.path.as_str(), (e.bar_pct * 1000.0).round() as i32);
        if seen.insert(key) {
            unique.push(idx);
        }
    }
    if unique.len() <= MAX_SAMPLE_FRAMES {
        return unique;
    }
    let total = unique.len();
    (0..MAX_SAMPLE_FRAMES)
        .map(|k| unique[(k * (total - 1)) / (MAX_SAMPLE_FRAMES - 1)])
        .collect()
}

fn load_processed_frame(
    entry: &FrameEntry,
    target_w: u32,
    target_h: u32,
    color_matrix: Option<&[f32; 20]>,
) -> Option<Vec<u8>> {
    let img = decode_oriented_rgb(Path::new(&entry.path))?;
    let mut rgb = resize_rgb_to(img, target_w, target_h, FilterType::Lanczos3);
    if let Some(m) = color_matrix {
        apply_color_matrix_rgb_inplace(&mut rgb, m);
    }
    if entry.bar_pct > 0.001 {
        apply_cinematic_bars_rgb_inplace(&mut rgb, target_w, target_h, entry.bar_pct);
    }
    Some(rgb)
}

/// Bangun palet global 256 slot (indeks 0..255 untuk warna, 255 cadangan
/// transparan) dari sampel frame unik.
fn build_global_palette(sample_rgba: &[u8], has_cinematic_bars: bool) -> [u8; 768] {
    let mut palette = [0u8; 768];
    let nq = NeuQuant::new(10, MAX_PALETTE_COLORS, sample_rgba);
    let color_map = nq.color_map_rgb();
    let copy_len = color_map.len().min(MAX_PALETTE_COLORS * 3);
    palette[..copy_len].copy_from_slice(&color_map[..copy_len]);

    if has_cinematic_bars {
        // Pastikan #000000 tersedia eksak agar bar sinematik tetap hitam murni.
        let mut best_idx = 0usize;
        let mut best_dist = u32::MAX;
        for i in 0..MAX_PALETTE_COLORS {
            let base = i * 3;
            let d = color_dist_sq(palette[base], palette[base + 1], palette[base + 2], 0, 0, 0);
            if d < best_dist {
                best_dist = d;
                best_idx = i;
            }
        }
        if best_dist > 16 {
            let base = best_idx * 3;
            palette[base] = 0;
            palette[base + 1] = 0;
            palette[base + 2] = 0;
        }
    }
    palette
}

/// Pra-hitung LUT 3D RGB666 (64x64x64 = 256 KB) untuk pemetaan warna O(1).
fn build_rgb666_lut(palette: &[u8; 768]) -> Vec<u8> {
    let mut lut = vec![0u8; 64 * 64 * 64];
    lut.par_chunks_mut(64 * 64)
        .enumerate()
        .for_each(|(r6, plane)| {
            let r = ((r6 << 2) | (r6 >> 4)) as u8;
            for g6 in 0..64usize {
                let g = ((g6 << 2) | (g6 >> 4)) as u8;
                let row = &mut plane[g6 * 64..(g6 + 1) * 64];
                for (b6, slot) in row.iter_mut().enumerate() {
                    let b = ((b6 << 2) | (b6 >> 4)) as u8;
                    let mut best_idx = 0u8;
                    let mut best_dist = u32::MAX;
                    for i in 0..MAX_PALETTE_COLORS {
                        let base = i * 3;
                        let d = color_dist_sq(
                            r,
                            g,
                            b,
                            palette[base],
                            palette[base + 1],
                            palette[base + 2],
                        );
                        if d < best_dist {
                            best_dist = d;
                            best_idx = i as u8;
                            if d == 0 {
                                break;
                            }
                        }
                    }
                    *slot = best_idx;
                }
            }
        });
    lut
}

#[inline]
fn quantize_pixel(r: u8, g: u8, b: u8, x: usize, y: usize, lut: &[u8]) -> u8 {
    // Matikan dither untuk hitam/putih murni agar bar sinematik & area solid
    // tetap bersih tanpa bintik.
    let dither = if (r == 0 && g == 0 && b == 0) || (r == 255 && g == 255 && b == 255) {
        0
    } else {
        BAYER_4X4[y & 3][x & 3]
    };
    let r6 = ((r as i32 + dither).clamp(0, 255) as usize) >> 2;
    let g6 = ((g as i32 + dither).clamp(0, 255) as usize) >> 2;
    let b6 = ((b as i32 + dither).clamp(0, 255) as usize) >> 2;
    lut[(r6 << 12) | (g6 << 6) | b6]
}

/// Encode rangkaian frame ke GIF 2-pass streaming hemat RAM:
/// - Pass 1: sampling palet global 255 warna + LUT RGB666 (256 KB).
/// - Pass 2: streaming LZW + delta transparency bebas drift + sub-rect crop.
///
/// Mengembalikan: `1` = sukses, `0` = dibatalkan, `-1` = gagal.
pub fn encode_gif_frames_inner(
    job_id: u32,
    frames_spec: &str,
    output_path: &str,
    fps: u32,
    max_long_side: u32,
    color_matrix: Option<&[f32; 20]>,
) -> i32 {
    let entries = parse_frames_spec(frames_spec);
    if entries.is_empty() || output_path.is_empty() {
        return -1;
    }

    ACTIVE_JOB_ID.store(job_id, Ordering::SeqCst);
    GIF_PROGRESS_PERMILLE.store(0, Ordering::Relaxed);

    if is_cancelled(job_id) {
        return 0;
    }

    // Baca dimensi dari frame pertama.
    let first_img = match decode_oriented_rgb(Path::new(&entries[0].path)) {
        Some(img) => img,
        None => return -1,
    };
    let (src_w, src_h) = first_img.dimensions();
    let (target_w, target_h) = compute_fit_dimensions(src_w, src_h, max_long_side);
    if target_w == 0 || target_h == 0 || target_w > u16::MAX as u32 || target_h > u16::MAX as u32
    {
        return -1;
    }
    drop(first_img);

    let has_cinematic_bars = entries.iter().any(|e| e.bar_pct > 0.001);
    let sample_indices = select_sample_indices(&entries);
    let npix = target_w as usize * target_h as usize;
    let stride = (npix / TARGET_SAMPLES_PER_FRAME).max(1);
    let mut sample_rgba = Vec::with_capacity(
        sample_indices.len() * (npix / stride + 1) * 4 + if has_cinematic_bars { 64 } else { 0 },
    );

    // Pass 1: sampling piksel satu frame pada satu waktu.
    for (s_i, &entry_idx) in sample_indices.iter().enumerate() {
        if is_cancelled(job_id) {
            return 0;
        }
        let rgb = match load_processed_frame(&entries[entry_idx], target_w, target_h, color_matrix)
        {
            Some(buf) => buf,
            None => return -1,
        };
        let mut p = 0usize;
        while p < npix {
            let base = p * 3;
            sample_rgba.push(rgb[base]);
            sample_rgba.push(rgb[base + 1]);
            sample_rgba.push(rgb[base + 2]);
            sample_rgba.push(255);
            p += stride;
        }
        let pct = ((s_i + 1) * 160) / sample_indices.len();
        GIF_PROGRESS_PERMILLE.store(pct as i32, Ordering::Relaxed);
    }
    if has_cinematic_bars {
        for _ in 0..16 {
            sample_rgba.extend_from_slice(&[0, 0, 0, 255]);
        }
    }
    if sample_rgba.is_empty() {
        return -1;
    }
    if is_cancelled(job_id) {
        return 0;
    }

    let palette = build_global_palette(&sample_rgba, has_cinematic_bars);
    drop(sample_rgba);
    let lut = build_rgb666_lut(&palette);
    GIF_PROGRESS_PERMILLE.store(200, Ordering::Relaxed);

    if is_cancelled(job_id) {
        return 0;
    }

    // Siapkan direktori dan file output sementara atomik.
    let out = Path::new(output_path);
    if let Some(parent) = out.parent() {
        if !parent.as_os_str().is_empty() && fs::create_dir_all(parent).is_err() {
            return -1;
        }
    }
    let tmp_path = format!("{output_path}.tmp");
    let cleanup_tmp = || {
        let _ = fs::remove_file(&tmp_path);
    };

    let result = (|| -> i32 {
        let file = match File::create(&tmp_path) {
            Ok(f) => f,
            Err(_) => return -1,
        };
        let mut writer = BufWriter::with_capacity(128 * 1024, file);
        {
            let mut encoder =
                match Encoder::new(&mut writer, target_w as u16, target_h as u16, &palette) {
                    Ok(enc) => enc,
                    Err(_) => return -1,
                };
            if encoder.set_repeat(Repeat::Infinite).is_err() {
                return -1;
            }

            let w = target_w as usize;
            let h = target_h as usize;
            let fps_u64 = fps.clamp(1, 60) as u64;
            let total_frames = entries.len();

            let mut canvas_rgb = vec![0u8; npix * 3];
            let mut canvas_idx = vec![0u8; npix];
            let mut frame_idx_buf = vec![0u8; npix];
            let mut crop_buf = vec![0u8; npix];

            for (k, entry) in entries.iter().enumerate() {
                if is_cancelled(job_id) {
                    return 0;
                }
                let rgb = match load_processed_frame(entry, target_w, target_h, color_matrix) {
                    Some(buf) => buf,
                    None => return -1,
                };

                // Delay bebas drift akumulatif dalam satuan 1/100 detik.
                let t0 = (k as u64 * 100 + fps_u64 / 2) / fps_u64;
                let t1 = ((k as u64 + 1) * 100 + fps_u64 / 2) / fps_u64;
                let delay = (t1.saturating_sub(t0)).max(2) as u16;

                if k == 0 {
                    for y in 0..h {
                        let row_start = y * w;
                        for x in 0..w {
                            let p = row_start + x;
                            let base = p * 3;
                            let q = quantize_pixel(
                                rgb[base],
                                rgb[base + 1],
                                rgb[base + 2],
                                x,
                                y,
                                &lut,
                            );
                            let pbase = q as usize * 3;
                            frame_idx_buf[p] = q;
                            canvas_idx[p] = q;
                            canvas_rgb[base] = palette[pbase];
                            canvas_rgb[base + 1] = palette[pbase + 1];
                            canvas_rgb[base + 2] = palette[pbase + 2];
                        }
                    }

                    let frame = Frame {
                        delay,
                        dispose: DisposalMethod::Keep,
                        transparent: None,
                        needs_user_input: false,
                        top: 0,
                        left: 0,
                        width: target_w as u16,
                        height: target_h as u16,
                        interlaced: false,
                        palette: None,
                        buffer: Cow::Borrowed(&frame_idx_buf),
                    };
                    if encoder.write_frame(&frame).is_err() {
                        return -1;
                    }
                } else {
                    let mut min_x = w;
                    let mut min_y = h;
                    let mut max_x = 0usize;
                    let mut max_y = 0usize;
                    let mut changed = false;

                    for y in 0..h {
                        let row_start = y * w;
                        for x in 0..w {
                            let p = row_start + x;
                            let base = p * 3;
                            let r = rgb[base];
                            let g = rgb[base + 1];
                            let b = rgb[base + 2];
                            let q = quantize_pixel(r, g, b, x, y, &lut);
                            let perceptual_sq = color_dist_sq(
                                r,
                                g,
                                b,
                                canvas_rgb[base],
                                canvas_rgb[base + 1],
                                canvas_rgb[base + 2],
                            );
                            if q == canvas_idx[p] || perceptual_sq <= DELTA_PERCEPTUAL_SQ_THRESHOLD
                            {
                                // Pertahankan warna kanvas aktif untuk mencegah drift
                                // pada fade lambat / noise kompresi JPEG.
                                frame_idx_buf[p] = TRANSPARENT_IDX;
                            } else {
                                let pbase = q as usize * 3;
                                frame_idx_buf[p] = q;
                                canvas_idx[p] = q;
                                canvas_rgb[base] = palette[pbase];
                                canvas_rgb[base + 1] = palette[pbase + 1];
                                canvas_rgb[base + 2] = palette[pbase + 2];
                                changed = true;
                                if x < min_x {
                                    min_x = x;
                                }
                                if x > max_x {
                                    max_x = x;
                                }
                                if y < min_y {
                                    min_y = y;
                                }
                                if y > max_y {
                                    max_y = y;
                                }
                            }
                        }
                    }

                    if !changed {
                        let pixel = [TRANSPARENT_IDX];
                        let frame = Frame {
                            delay,
                            dispose: DisposalMethod::Keep,
                            transparent: Some(TRANSPARENT_IDX),
                            needs_user_input: false,
                            top: 0,
                            left: 0,
                            width: 1,
                            height: 1,
                            interlaced: false,
                            palette: None,
                            buffer: Cow::Borrowed(&pixel),
                        };
                        if encoder.write_frame(&frame).is_err() {
                            return -1;
                        }
                    } else {
                        let crop_w = max_x - min_x + 1;
                        let crop_h = max_y - min_y + 1;
                        for row in 0..crop_h {
                            let src_start = (min_y + row) * w + min_x;
                            let dst_start = row * crop_w;
                            crop_buf[dst_start..dst_start + crop_w]
                                .copy_from_slice(&frame_idx_buf[src_start..src_start + crop_w]);
                        }
                        let frame = Frame {
                            delay,
                            dispose: DisposalMethod::Keep,
                            transparent: Some(TRANSPARENT_IDX),
                            needs_user_input: false,
                            top: min_y as u16,
                            left: min_x as u16,
                            width: crop_w as u16,
                            height: crop_h as u16,
                            interlaced: false,
                            palette: None,
                            buffer: Cow::Borrowed(&crop_buf[..crop_w * crop_h]),
                        };
                        if encoder.write_frame(&frame).is_err() {
                            return -1;
                        }
                    }
                }

                let progress = 200 + (((k + 1) * 800) / total_frames);
                GIF_PROGRESS_PERMILLE.store(progress.min(1000) as i32, Ordering::Relaxed);
            }
        }

        if writer.flush().is_err() {
            return -1;
        }
        1
    })();

    if result != 1 || is_cancelled(job_id) {
        cleanup_tmp();
        return if is_cancelled(job_id) { 0 } else { result };
    }

    if fs::rename(&tmp_path, out).is_err() {
        cleanup_tmp();
        return -1;
    }
    GIF_PROGRESS_PERMILLE.store(1000, Ordering::Relaxed);
    1
}
