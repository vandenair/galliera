use std::fs::File;
use std::io::Read;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU32, Ordering};

use rayon::prelude::*;

use crate::intro_detector::{fft_256, hann_window, FFT_SIZE};

pub const MODE_ALL: u32 = 0;
pub const MODE_BEAT_ONLY: u32 = 1;
pub const MODE_SCENE_ONLY: u32 = 2;

const DEFAULT_COOLDOWN_MS: u64 = 1500;
const AUDIO_WINDOW_MS: usize = 80; // 12,5 jendela/detik
const AUDIO_LOCAL_RADIUS: usize = 18; // ~±1,44 detik
const AUDIO_SILENCE_PEAK_RMS: f32 = 0.008;
const AUDIO_MIN_ODF_FLOOR: f32 = 0.08;
const AUDIO_PEAK_RADIUS: usize = 2;
const AUDIO_MIN_SPECFLUX_ACTIVITY: f32 = 0.002;
const AUDIO_MIN_RMS_FLUX_ACTIVITY: f32 = 0.012;

const HIST_BINS: usize = 32;
const SCENE_LOCAL_RADIUS: usize = 6; // ~±2 detik @ 3 fps
const SCENE_MIN_MAX_SCORE: f32 = 0.03;
const SCENE_HARD_FLOOR: f32 = 0.11;
const SCENE_HARD_RATIO: f32 = 2.4;
const SCENE_SOFT_FLOOR: f32 = 0.045;
const SCENE_SOFT_RATIO: f32 = 1.45;
const SCENE_FLASH_SIMILARITY_RATIO: f32 = 0.45;
const LOCAL_GRID_COLS: usize = 4;
const LOCAL_GRID_ROWS: usize = 3;
const LOCAL_MIN_MAX_SCORE: f32 = 0.035;
const DARK_FRAME_LUMA_MEAN_MAX: f32 = 0.05;
const DARK_FRAME_PIXEL_MAX: u8 = 16;
const DARK_FRAME_RATIO_MIN: f32 = 0.96;

static MOMENT_CANCELLED_JOB_ID: AtomicU32 = AtomicU32::new(0);
static MOMENT_ACTIVE_JOB_ID: AtomicU32 = AtomicU32::new(0);
static MOMENT_PROGRESS_PERMILLE: AtomicI32 = AtomicI32::new(0);

#[inline]
fn is_cancelled(job_id: u32) -> bool {
    job_id != 0 && MOMENT_CANCELLED_JOB_ID.load(Ordering::Relaxed) == job_id
}

#[inline]
fn set_progress(job_id: u32, permille: i32) {
    if job_id != 0 && MOMENT_ACTIVE_JOB_ID.load(Ordering::Relaxed) == job_id {
        MOMENT_PROGRESS_PERMILLE.store(permille.clamp(0, 1000), Ordering::Relaxed);
    }
}

/// Batalkan job deteksi momen (`beat` / `scene`) yang sedang berjalan.
pub fn cancel_moment_job(job_id: u32) {
    if job_id != 0 {
        MOMENT_CANCELLED_JOB_ID.store(job_id, Ordering::SeqCst);
    }
}

/// Progres job deteksi momen aktif (`0..=1000`).
pub fn get_moment_progress_permille(job_id: u32) -> i32 {
    if job_id == 0 || MOMENT_ACTIVE_JOB_ID.load(Ordering::Relaxed) == job_id {
        MOMENT_PROGRESS_PERMILLE.load(Ordering::Relaxed)
    } else {
        0
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MomentKind {
    Beat,
    Scene,
}

impl MomentKind {
    pub fn as_str(self) -> &'static str {
        match self {
            MomentKind::Beat => "beat",
            MomentKind::Scene => "scene",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct MomentMarker {
    pub timestamp_ms: u64,
    pub kind: MomentKind,
    pub strength: f32,
}

fn read_pcm_s16le(path: &str) -> Option<Vec<i16>> {
    let mut file = File::open(path).ok()?;
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes).ok()?;
    if bytes.len() < 2 {
        return Some(Vec::new());
    }
    let mut samples = Vec::with_capacity(bytes.len() / 2);
    for chunk in bytes.chunks_exact(2) {
        samples.push(i16::from_le_bytes([chunk[0], chunk[1]]));
    }
    Some(samples)
}

fn read_raw_bytes(path: &str) -> Option<Vec<u8>> {
    let mut file = File::open(path).ok()?;
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes).ok()?;
    Some(bytes)
}

fn local_mean_and_std(values: &[f32], index: usize, radius: usize) -> (f32, f32) {
    let lo = index.saturating_sub(radius);
    let hi = (index + radius).min(values.len().saturating_sub(1));
    let count = (hi - lo + 1) as f32;
    let mut sum = 0.0f32;
    let mut sum_sq = 0.0f32;
    for &v in &values[lo..=hi] {
        sum += v;
        sum_sq += v * v;
    }
    let mean = sum / count;
    let var = (sum_sq / count - mean * mean).max(0.0);
    (mean, var.sqrt())
}

/// Terapkan jarak jeda minimum (*cooldown*): bila dua kandidat terlalu rapat,
/// pertahankan kandidat dengan skor mentah lebih kuat.
fn apply_cooldown(candidates: &[(u64, f32)], min_cooldown_ms: u64) -> Vec<(u64, f32)> {
    if candidates.is_empty() {
        return Vec::new();
    }
    let mut kept: Vec<(u64, f32)> = Vec::with_capacity(candidates.len());
    for &(ts, raw) in candidates {
        if let Some(last) = kept.last_mut() {
            if ts.saturating_sub(last.0) < min_cooldown_ms {
                if raw > last.1 {
                    *last = (ts, raw);
                }
                continue;
            }
        }
        kept.push((ts, raw));
    }
    kept
}

fn normalize_markers(kept: Vec<(u64, f32)>, kind: MomentKind) -> Vec<MomentMarker> {
    if kept.is_empty() {
        return Vec::new();
    }
    let max_raw = kept
        .iter()
        .map(|&(_, s)| s)
        .fold(0.0f32, f32::max)
        .max(1e-6);
    kept.into_iter()
        .map(|(timestamp_ms, raw)| MomentMarker {
            timestamp_ms,
            kind,
            strength: (raw / max_raw).clamp(0.05, 1.0),
        })
        .collect()
}

/// Perhalus timestamp beat ke sub-jendela ~20 ms dengan lonjakan energi tertinggi
/// di dalam hop `AUDIO_WINDOW_MS` (ide *transient snapping* `emjjkk`).
fn refine_transient_ms(samples: &[i16], hop_start: usize, hop: usize, sample_rate: usize) -> u64 {
    let base_ms = (hop_start as f64 * 1000.0 / sample_rate as f64).round() as u64;
    let slice_len = (hop / 4).max(32);
    if hop < slice_len * 2 || hop_start + hop > samples.len() {
        return base_ms;
    }
    let mut best_idx = 0usize;
    let mut best_energy = -1.0f64;
    for s_idx in 0..4 {
        let start = hop_start + s_idx * slice_len;
        let end = (start + slice_len).min(hop_start + hop);
        if end <= start {
            continue;
        }
        let mut energy = 0.0f64;
        for &v in &samples[start..end] {
            let x = v as f64;
            energy += x * x;
        }
        if energy > best_energy {
            best_energy = energy;
            best_idx = s_idx;
        }
    }
    let offset_ms = ((best_idx * slice_len) as f64 * 1000.0 / sample_rate as f64).round() as u64;
    base_ms + offset_ms
}

/// Deteksi puncak audio / *beat onset* memakai gabungan **Spectral Flux (`specflux`)
/// + High-Frequency Content (`HFC`) + RMS flux** (ide `aubio`, memakai ulang
/// `fft_256` dari `intro_detector.rs` tanpa crate baru) + *transient snapping*.
///
/// Mengembalikan `None` jika dibatalkan.
pub fn detect_audio_beats_from_pcm(
    samples: &[i16],
    sample_rate: u32,
    min_cooldown_ms: u64,
    sensitivity: f32,
    job_id: u32,
    progress_range: (i32, i32),
) -> Option<Vec<MomentMarker>> {
    let sr = sample_rate.max(1000) as usize;
    let hop = ((sr * AUDIO_WINDOW_MS) / 1000).max(FFT_SIZE);
    let num_win = samples.len() / hop;
    if num_win < 3 {
        set_progress(job_id, progress_range.1);
        return Some(Vec::new());
    }

    let window = hann_window();
    let max_sub_start = hop.saturating_sub(FFT_SIZE);
    let sub_windows = if max_sub_start >= FFT_SIZE / 2 { 2 } else { 1 };
    let inv_sub = 1.0f32 / sub_windows as f32;
    let half_fft = FFT_SIZE / 2;

    let mut rms = Vec::with_capacity(num_win);
    let mut rms_flux = vec![0.0f32; num_win];
    let mut specflux = vec![0.0f32; num_win];
    let mut hfc_flux = vec![0.0f32; num_win];

    let mut peak_rms = 0.0f32;
    let mut max_rms_flux = 0.0f32;
    let mut max_specflux = 0.0f32;
    let mut max_hfc_flux = 0.0f32;

    let mut prev_log_mag = [0.0f32; FFT_SIZE / 2];
    let mut prev_hfc = 0.0f32;
    let mut re = [0.0f32; FFT_SIZE];
    let mut im = [0.0f32; FFT_SIZE];
    let mut mag_acc = [0.0f32; FFT_SIZE / 2];

    for i in 0..num_win {
        if i & 31 == 0 && is_cancelled(job_id) {
            return None;
        }
        let chunk = &samples[i * hop..(i + 1) * hop];
        let mut energy = 0.0f64;
        for &s in chunk {
            let v = (s as f64) / 32768.0;
            energy += v * v;
        }
        let r = (energy / (chunk.len() as f64)).sqrt() as f32;
        if r > peak_rms {
            peak_rms = r;
        }
        rms.push(r);

        if i > 0 {
            let df = (r - rms[i - 1]).max(0.0);
            rms_flux[i] = df;
            if df > max_rms_flux {
                max_rms_flux = df;
            }
        }

        // Spektrum daya rata-rata per hop memakai FFT-256.
        mag_acc.fill(0.0);
        for sw in 0..sub_windows {
            let offset = if sub_windows > 1 {
                (max_sub_start * sw) / (sub_windows - 1)
            } else {
                0
            };
            for k in 0..FFT_SIZE {
                re[k] = ((chunk[offset + k] as f32) / 32768.0) * window[k];
                im[k] = 0.0;
            }
            fft_256(&mut re, &mut im);
            for bin in 1..half_fft {
                mag_acc[bin] += (re[bin] * re[bin] + im[bin] * im[bin]).sqrt();
            }
        }

        let mut sf_sum = 0.0f32;
        let mut hfc_sum = 0.0f32;
        for bin in 1..half_fft {
            let mag = mag_acc[bin] * inv_sub;
            let log_mag = (1.0 + mag * 8.0).ln();
            if i > 0 {
                let d = log_mag - prev_log_mag[bin];
                if d > 0.0 {
                    sf_sum += d;
                }
            }
            prev_log_mag[bin] = log_mag;
            hfc_sum += (bin as f32 / half_fft as f32) * mag * mag;
        }

        if i > 0 {
            let sf = sf_sum / (half_fft as f32);
            specflux[i] = sf;
            if sf > max_specflux {
                max_specflux = sf;
            }
            let hf = (hfc_sum - prev_hfc).max(0.0);
            hfc_flux[i] = hf;
            if hf > max_hfc_flux {
                max_hfc_flux = hf;
            }
        }
        prev_hfc = hfc_sum;

        if i & 31 == 0 {
            let p = progress_range.0
                + ((i as f32 / num_win as f32) * (progress_range.1 - progress_range.0) as f32 * 0.7)
                    as i32;
            set_progress(job_id, p);
        }
    }

    // Audio hening / datar konstan -> 0 penanda.
    if peak_rms < AUDIO_SILENCE_PEAK_RMS
        || (max_specflux < AUDIO_MIN_SPECFLUX_ACTIVITY
            && max_rms_flux < AUDIO_MIN_RMS_FLUX_ACTIVITY)
    {
        set_progress(job_id, progress_range.1);
        return Some(Vec::new());
    }

    // Gabungkan ODF ternormalisasi: 50% specflux + 30% HFC + 20% RMS flux.
    let inv_sf = if max_specflux > 1e-6 {
        1.0 / max_specflux
    } else {
        0.0
    };
    let inv_hf = if max_hfc_flux > 1e-6 {
        1.0 / max_hfc_flux
    } else {
        0.0
    };
    let inv_rm = if max_rms_flux > 1e-6 {
        1.0 / max_rms_flux
    } else {
        0.0
    };

    let mut odf = vec![0.0f32; num_win];
    for i in 1..num_win {
        odf[i] = 0.50 * (specflux[i] * inv_sf)
            + 0.30 * (hfc_flux[i] * inv_hf)
            + 0.20 * (rms_flux[i] * inv_rm);
    }

    let sens = if sensitivity.is_finite() && sensitivity > 0.0 {
        sensitivity.clamp(0.4, 2.5)
    } else {
        1.0
    };
    let k_std = 1.9 / sens;
    let abs_floor = (AUDIO_MIN_ODF_FLOOR / sens).max(0.05);
    let min_rms_gate = peak_rms * 0.10;

    let mut candidates = Vec::new();
    for i in 1..num_win {
        if i & 63 == 0 && is_cancelled(job_id) {
            return None;
        }
        let val = odf[i];
        if val < abs_floor || rms[i] < min_rms_gate {
            continue;
        }

        let (local_mean, local_std) = local_mean_and_std(&odf, i, AUDIO_LOCAL_RADIUS);
        let threshold = (local_mean + k_std * local_std.max(0.025)).max(abs_floor);
        if val <= threshold {
            continue;
        }

        let lo = i.saturating_sub(AUDIO_PEAK_RADIUS);
        let hi = (i + AUDIO_PEAK_RADIUS).min(num_win - 1);
        let mut is_peak = true;
        for j in lo..=hi {
            if j == i {
                continue;
            }
            if odf[j] > val || (j < i && odf[j] == val) {
                is_peak = false;
                break;
            }
        }
        if is_peak {
            let ts_ms = refine_transient_ms(samples, i * hop, hop, sr);
            candidates.push((ts_ms, val));
        }
    }

    let cooldown = if min_cooldown_ms == 0 {
        DEFAULT_COOLDOWN_MS
    } else {
        min_cooldown_ms
    };
    let kept = apply_cooldown(&candidates, cooldown);
    set_progress(job_id, progress_range.1);
    Some(normalize_markers(kept, MomentKind::Beat))
}

#[inline]
fn rgb_to_luma(r: u8, g: u8, b: u8) -> u8 {
    let y = (77u32 * r as u32 + 150u32 * g as u32 + 29u32 * b as u32) >> 8;
    y as u8
}

/// Skor selisih warna HSV ringkas (Hue-weighted + Saturation) dalam rentang `0.0..=1.0`.
#[inline]
fn rgb_chroma_diff(r1: u8, g1: u8, b1: u8, r2: u8, g2: u8, b2: u8) -> f32 {
    let max1 = r1.max(g1).max(b1);
    let min1 = r1.min(g1).min(b1);
    let sat1 = if max1 == 0 {
        0.0f32
    } else {
        (max1 - min1) as f32 / max1 as f32
    };

    let max2 = r2.max(g2).max(b2);
    let min2 = r2.min(g2).min(b2);
    let sat2 = if max2 == 0 {
        0.0f32
    } else {
        (max2 - min2) as f32 / max2 as f32
    };

    let sat_diff = (sat1 - sat2).abs();
    let dr = (r1 as f32 - r2 as f32).abs();
    let dg = (g1 as f32 - g2 as f32).abs();
    let db = (b1 as f32 - b2 as f32).abs();
    let mean_diff = (dr + dg + db) / 3.0;
    // Perbedaan kromatik = selisih RGB setelah menghilangkan pergeseran kecerahan global.
    let rg_diff = ((r1 as i16 - g1 as i16) - (r2 as i16 - g2 as i16)).unsigned_abs() as f32 / 510.0;
    let yb_diff = (((r1 as i16 + g1 as i16) / 2 - b1 as i16)
        - ((r2 as i16 + g2 as i16) / 2 - b2 as i16))
        .unsigned_abs() as f32
        / 510.0;
    let hue_proxy = (rg_diff + yb_diff) * 0.5;
    (0.55 * hue_proxy + 0.30 * sat_diff + 0.15 * (mean_diff / 255.0)).clamp(0.0, 1.0)
}

/// Hitung skor perubahan visual antara dua frame (`channels`: `1` = gray, `3` = rgb24).
fn pair_visual_score(prev: &[u8], curr: &[u8], pixels: usize, channels: usize) -> f32 {
    if channels == 3 {
        let mut luma_mad_sum = 0u64;
        let mut chroma_sum = 0.0f32;
        let mut h_prev = [0u32; HIST_BINS];
        let mut h_curr = [0u32; HIST_BINS];

        for k in 0..pixels {
            let idx = k * 3;
            let (r1, g1, b1) = (prev[idx], prev[idx + 1], prev[idx + 2]);
            let (r2, g2, b2) = (curr[idx], curr[idx + 1], curr[idx + 2]);
            let y1 = rgb_to_luma(r1, g1, b1);
            let y2 = rgb_to_luma(r2, g2, b2);
            luma_mad_sum += y1.abs_diff(y2) as u64;
            h_prev[(y1 as usize) >> 3] += 1;
            h_curr[(y2 as usize) >> 3] += 1;
            chroma_sum += rgb_chroma_diff(r1, g1, b1, r2, g2, b2);
        }

        let luma_mad = (luma_mad_sum as f32) / (pixels as f32 * 255.0);
        let chroma_mad = chroma_sum / (pixels as f32);
        let mut l1 = 0u64;
        for b in 0..HIST_BINS {
            l1 += h_prev[b].abs_diff(h_curr[b]) as u64;
        }
        let hist_dist = (l1 as f32) / (2.0 * pixels as f32);
        return 0.40 * luma_mad + 0.30 * chroma_mad + 0.30 * hist_dist;
    }

    let mut mad_sum = 0u64;
    let mut h_prev = [0u32; HIST_BINS];
    let mut h_curr = [0u32; HIST_BINS];
    for k in 0..pixels {
        let p = prev[k];
        let c = curr[k];
        mad_sum += p.abs_diff(c) as u64;
        h_prev[(p as usize) >> 3] += 1;
        h_curr[(c as usize) >> 3] += 1;
    }
    let mad = (mad_sum as f32) / (pixels as f32 * 255.0);
    let mut l1 = 0u64;
    for b in 0..HIST_BINS {
        l1 += h_prev[b].abs_diff(h_curr[b]) as u64;
    }
    let hist_dist = (l1 as f32) / (2.0 * pixels as f32);
    0.55 * mad + 0.45 * hist_dist
}

/// Deteksi layar hitam pekat/blank (mis. *fade/cut* ke *outro* hitam polos)
/// agar akhir video kosong tidak pernah dianggap momen adegan.
fn is_solid_dark_frame(frame: &[u8], pixels: usize, channels: usize) -> bool {
    if pixels == 0 {
        return true;
    }
    let mut sum = 0u64;
    let mut dark_count = 0usize;
    if channels == 3 {
        for k in 0..pixels {
            let idx = k * 3;
            let y = rgb_to_luma(frame[idx], frame[idx + 1], frame[idx + 2]);
            sum += y as u64;
            if y < DARK_FRAME_PIXEL_MAX {
                dark_count += 1;
            }
        }
    } else {
        for &y in &frame[..pixels] {
            sum += y as u64;
            if y < DARK_FRAME_PIXEL_MAX {
                dark_count += 1;
            }
        }
    }
    let mean_luma = (sum as f32) / (pixels as f32 * 255.0);
    let dark_ratio = (dark_count as f32) / (pixels as f32);
    mean_luma < DARK_FRAME_LUMA_MEAN_MAX && dark_ratio >= DARK_FRAME_RATIO_MIN
}

/// Skor gerakan lokal berbasis *grid* `4×3` (12 sel): mengembalikan rata-rata
/// 2 sel paling aktif agar latar diam pada video **kamera statis** tidak
/// mengencerkan gerakan objek/pembicara.
fn pair_local_motion_score(
    prev: &[u8],
    curr: &[u8],
    frame_w: usize,
    frame_h: usize,
    channels: usize,
) -> f32 {
    if frame_w == 0 || frame_h == 0 {
        return 0.0;
    }
    let mut top1 = 0.0f32;
    let mut top2 = 0.0f32;
    let mut active_tiles = 0usize;

    for gy in 0..LOCAL_GRID_ROWS {
        let y0 = (gy * frame_h) / LOCAL_GRID_ROWS;
        let y1 = ((gy + 1) * frame_h) / LOCAL_GRID_ROWS;
        if y1 <= y0 {
            continue;
        }
        for gx in 0..LOCAL_GRID_COLS {
            let x0 = (gx * frame_w) / LOCAL_GRID_COLS;
            let x1 = ((gx + 1) * frame_w) / LOCAL_GRID_COLS;
            if x1 <= x0 {
                continue;
            }
            let mut sum_abs = 0u64;
            let mut count = 0u64;
            for y in y0..y1 {
                let row_base = y * frame_w;
                for x in x0..x1 {
                    let p_idx = row_base + x;
                    let (y_prev, y_curr) = if channels == 3 {
                        let o = p_idx * 3;
                        (
                            rgb_to_luma(prev[o], prev[o + 1], prev[o + 2]),
                            rgb_to_luma(curr[o], curr[o + 1], curr[o + 2]),
                        )
                    } else {
                        (prev[p_idx], curr[p_idx])
                    };
                    sum_abs += y_prev.abs_diff(y_curr) as u64;
                    count += 1;
                }
            }
            if count == 0 {
                continue;
            }
            let mad = (sum_abs as f32) / (count as f32 * 255.0);
            active_tiles += 1;
            if mad >= top1 {
                top2 = top1;
                top1 = mad;
            } else if mad > top2 {
                top2 = mad;
            }
        }
    }

    if active_tiles == 0 {
        0.0
    } else if active_tiles == 1 {
        top1
    } else {
        (top1 + top2) * 0.5
    }
}

/// Deteksi perubahan adegan (*scene cut*) + penolakan *blank* hitam + fallback
/// gerakan lokal *grid* `4×3` untuk video **1 sudut kamera / podcast / drama statis**.
///
/// Mendukung `frame_channels == 1` (`gray`) maupun `frame_channels == 3` (`rgb24`
/// dengan skor **HSV/Chroma + Luma + Histogram** dan **flash rejection** 1 frame).
pub fn detect_scene_cuts_from_frames(
    raw_frames: &[u8],
    frame_w: u32,
    frame_h: u32,
    frame_channels: u32,
    fps: f32,
    min_cooldown_ms: u64,
    sensitivity: f32,
    job_id: u32,
    progress_range: (i32, i32),
) -> Option<Vec<MomentMarker>> {
    let channels = if frame_channels == 3 { 3usize } else { 1usize };
    let w_usize = frame_w as usize;
    let h_usize = frame_h as usize;
    let pixels = w_usize.saturating_mul(h_usize);
    let frame_bytes = pixels.saturating_mul(channels);
    if frame_bytes == 0 || !fps.is_finite() || fps <= 0.0 {
        set_progress(job_id, progress_range.1);
        return Some(Vec::new());
    }
    let num_frames = raw_frames.len() / frame_bytes;
    if num_frames < 2 {
        set_progress(job_id, progress_range.1);
        return Some(Vec::new());
    }

    let cancelled = AtomicBool::new(false);
    let pairs = num_frames - 1;
    let scores_res = catch_unwind(AssertUnwindSafe(|| {
        (1..num_frames)
            .into_par_iter()
            .map(|i| {
                if cancelled.load(Ordering::Relaxed) || ((i & 15) == 0 && is_cancelled(job_id)) {
                    cancelled.store(true, Ordering::Relaxed);
                    return (0.0f32, 0.0f32);
                }
                let prev = &raw_frames[(i - 1) * frame_bytes..i * frame_bytes];
                let curr = &raw_frames[i * frame_bytes..(i + 1) * frame_bytes];
                let global = pair_visual_score(prev, curr, pixels, channels);
                let local = pair_local_motion_score(prev, curr, w_usize, h_usize, channels);
                (global, local)
            })
            .collect::<Vec<(f32, f32)>>()
    }));

    let score_pairs = match scores_res {
        Ok(v) if !cancelled.load(Ordering::Relaxed) && !is_cancelled(job_id) => v,
        _ => return None,
    };

    let mut scores = Vec::with_capacity(pairs);
    let mut local_scores = Vec::with_capacity(pairs);
    let mut max_score = 0.0f32;
    let mut max_local = 0.0f32;
    for (g, l) in score_pairs {
        if g > max_score {
            max_score = g;
        }
        if l > max_local {
            max_local = l;
        }
        scores.push(g);
        local_scores.push(l);
    }

    set_progress(
        job_id,
        progress_range.0 + ((progress_range.1 - progress_range.0) as f32 * 0.78) as i32,
    );

    // Video benar-benar statis / beku -> 0 penanda.
    if max_score < SCENE_MIN_MAX_SCORE && max_local < LOCAL_MIN_MAX_SCORE {
        set_progress(job_id, progress_range.1);
        return Some(Vec::new());
    }

    let sens = if sensitivity.is_finite() && sensitivity > 0.0 {
        sensitivity.clamp(0.4, 2.5)
    } else {
        1.0
    };
    let k_hard = 2.5 / sens;
    let hard_floor = (SCENE_HARD_FLOOR / sens).max(0.08);
    let cooldown = if min_cooldown_ms == 0 {
        DEFAULT_COOLDOWN_MS
    } else {
        min_cooldown_ms
    };

    // Tier 1: Hard scene cuts (AdaptiveDetector + flash rejection + blank-black outro rejection).
    let mut hard_candidates = Vec::new();
    for p_idx in 0..pairs {
        let s = scores[p_idx];
        if s < hard_floor {
            continue;
        }
        let (local_mean, local_std) = local_mean_and_std(&scores, p_idx, SCENE_LOCAL_RADIUS);
        let threshold = (local_mean + k_hard * local_std.max(0.015)).max(hard_floor);
        if s <= threshold {
            continue;
        }
        if local_mean > 0.01 && s < local_mean * SCENE_HARD_RATIO {
            continue;
        }
        let prev_ok = p_idx == 0 || s >= scores[p_idx - 1];
        let next_ok = p_idx + 1 >= pairs || s > scores[p_idx + 1];
        if !prev_ok || !next_ok {
            continue;
        }

        let frame_idx = p_idx + 1;
        let curr = &raw_frames[frame_idx * frame_bytes..(frame_idx + 1) * frame_bytes];
        // Tolak transisi ke layar hitam polos (*outro/blank*).
        if is_solid_dark_frame(curr, pixels, channels) {
            continue;
        }

        // Flash rejection (`PySceneDetect`): jika frame sebelum & sesudah lonjakan
        // sebenarnya sangat mirip, berarti hanya kilat putih 1 frame.
        if frame_idx >= 1 && frame_idx + 1 < num_frames {
            let before = &raw_frames[(frame_idx - 1) * frame_bytes..frame_idx * frame_bytes];
            let after = &raw_frames[(frame_idx + 1) * frame_bytes..(frame_idx + 2) * frame_bytes];
            let skip_score = pair_visual_score(before, after, pixels, channels);
            if skip_score < s * SCENE_FLASH_SIMILARITY_RATIO {
                continue;
            }
        }

        let ts_ms = ((frame_idx as f64) * 1000.0 / (fps as f64)).round() as u64;
        hard_candidates.push((ts_ms, s));
    }

    let mut kept = apply_cooldown(&hard_candidates, cooldown);

    // Tier 2 (Localized 4×3 Grid Motion Peak): aktif bila Tier 1 terlalu sedikit
    // untuk durasi video (mis. kamera statis dengan hanya objek/subjek bergerak),
    // agar latar belakang diam tidak mengencerkan skor gerakan.
    let duration_sec = (num_frames as f64) / (fps as f64);
    let desired_min = (duration_sec / 40.0).floor().clamp(2.0, 6.0) as usize;
    if duration_sec >= 20.0 && kept.len() < desired_min {
        let k_soft = 1.8 / sens;
        let soft_floor = (SCENE_SOFT_FLOOR / sens).max(0.03);
        let soft_cooldown = cooldown.max(3000);
        let mut soft_candidates = Vec::new();

        for p_idx in 0..pairs {
            let s = local_scores[p_idx];
            if s < soft_floor {
                continue;
            }
            let (local_mean, local_std) =
                local_mean_and_std(&local_scores, p_idx, SCENE_LOCAL_RADIUS);
            let threshold = (local_mean + k_soft * local_std.max(0.012)).max(soft_floor);
            if s <= threshold {
                continue;
            }
            if local_mean > 0.006 && s < local_mean * SCENE_SOFT_RATIO {
                continue;
            }
            let prev_ok = p_idx == 0 || s >= local_scores[p_idx - 1];
            let next_ok = p_idx + 1 >= pairs || s > local_scores[p_idx + 1];
            if !prev_ok || !next_ok {
                continue;
            }
            let frame_idx = p_idx + 1;
            let curr = &raw_frames[frame_idx * frame_bytes..(frame_idx + 1) * frame_bytes];
            if is_solid_dark_frame(curr, pixels, channels) {
                continue;
            }
            let ts_ms = ((frame_idx as f64) * 1000.0 / (fps as f64)).round() as u64;
            let too_close_to_hard = kept
                .iter()
                .any(|&(h_ts, _)| h_ts.abs_diff(ts_ms) < cooldown);
            if !too_close_to_hard {
                soft_candidates.push((ts_ms, s));
            }
        }

        let soft_kept = apply_cooldown(&soft_candidates, soft_cooldown);
        if !soft_kept.is_empty() {
            kept.extend(soft_kept);
            kept.sort_by_key(|&(ts, _)| ts);
        }
    }

    set_progress(job_id, progress_range.1);
    Some(normalize_markers(kept, MomentKind::Scene))
}

/// Wrapper kompatibel mundur untuk pengujian dan caller grayscale (`channels = 1`).
#[cfg(test)]
#[allow(clippy::too_many_arguments)]
pub fn detect_scene_cuts_from_luma(
    raw_frames: &[u8],
    frame_w: u32,
    frame_h: u32,
    fps: f32,
    min_cooldown_ms: u64,
    sensitivity: f32,
    job_id: u32,
    progress_range: (i32, i32),
) -> Option<Vec<MomentMarker>> {
    detect_scene_cuts_from_frames(
        raw_frames,
        frame_w,
        frame_h,
        1,
        fps,
        min_cooldown_ms,
        sensitivity,
        job_id,
        progress_range,
    )
}

/// Orkestrasi deteksi momen (`beat` dan/atau `scene`) dari file PCM & raw frame.
/// Mengembalikan TSV `<timestamp_ms>\t<kind>\t<strength>\n`, atau `None` bila dibatalkan.
#[allow(clippy::too_many_arguments)]
pub fn detect_moments_v2_inner(
    job_id: u32,
    pcm_path: &str,
    sample_rate: u32,
    frame_path: &str,
    frame_w: u32,
    frame_h: u32,
    frame_channels: u32,
    frame_fps: f32,
    mode: u32,
    min_cooldown_ms: u64,
    sensitivity: f32,
) -> Option<String> {
    if job_id != 0 {
        MOMENT_ACTIVE_JOB_ID.store(job_id, Ordering::SeqCst);
        MOMENT_PROGRESS_PERMILLE.store(0, Ordering::SeqCst);
    }
    if is_cancelled(job_id) {
        return None;
    }

    let run_beat = (mode == MODE_ALL || mode == MODE_BEAT_ONLY) && !pcm_path.is_empty();
    let run_scene = (mode == MODE_ALL || mode == MODE_SCENE_ONLY)
        && !frame_path.is_empty()
        && frame_w > 0
        && frame_h > 0
        && frame_fps > 0.0;

    let beat_range = if run_beat && run_scene {
        (0, 500)
    } else {
        (0, 1000)
    };
    let scene_range = if run_beat && run_scene {
        (500, 1000)
    } else {
        (0, 1000)
    };

    let mut all_markers = Vec::new();

    if run_beat {
        let samples = read_pcm_s16le(pcm_path).unwrap_or_default();
        if is_cancelled(job_id) {
            return None;
        }
        let beats = detect_audio_beats_from_pcm(
            &samples,
            sample_rate,
            min_cooldown_ms,
            sensitivity,
            job_id,
            beat_range,
        )?;
        all_markers.extend(beats);
    }

    if run_scene {
        let raw_frames = read_raw_bytes(frame_path).unwrap_or_default();
        if is_cancelled(job_id) {
            return None;
        }
        let scenes = detect_scene_cuts_from_frames(
            &raw_frames,
            frame_w,
            frame_h,
            frame_channels,
            frame_fps,
            min_cooldown_ms,
            sensitivity,
            job_id,
            scene_range,
        )?;
        all_markers.extend(scenes);
    }

    // Urutkan kronologis; bila timestamp sama, `scene` mendahului `beat`.
    all_markers.sort_by(|a, b| {
        a.timestamp_ms.cmp(&b.timestamp_ms).then_with(|| match (a.kind, b.kind) {
            (MomentKind::Scene, MomentKind::Beat) => std::cmp::Ordering::Less,
            (MomentKind::Beat, MomentKind::Scene) => std::cmp::Ordering::Greater,
            _ => std::cmp::Ordering::Equal,
        })
    });

    set_progress(job_id, 1000);

    let mut out = String::with_capacity(all_markers.len() * 24);
    for m in all_markers {
        out.push_str(&format!(
            "{}\t{}\t{:.4}\n",
            m.timestamp_ms,
            m.kind.as_str(),
            m.strength
        ));
    }
    Some(out)
}

#[allow(clippy::too_many_arguments)]
pub fn detect_moments_inner(
    job_id: u32,
    pcm_path: &str,
    sample_rate: u32,
    luma_path: &str,
    frame_w: u32,
    frame_h: u32,
    luma_fps: f32,
    mode: u32,
    min_cooldown_ms: u64,
    sensitivity: f32,
) -> Option<String> {
    detect_moments_v2_inner(
        job_id,
        pcm_path,
        sample_rate,
        luma_path,
        frame_w,
        frame_h,
        1,
        luma_fps,
        mode,
        min_cooldown_ms,
        sensitivity,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn synth_pcm_with_beats(sample_rate: u32, duration_sec: usize, beat_secs: &[usize]) -> Vec<i16> {
        let total = sample_rate as usize * duration_sec;
        let mut samples = vec![0i16; total];
        for i in 0..total {
            let bg = ((i as f32 * 0.05).sin() * 300.0) as i16;
            samples[i] = bg;
        }
        for &sec in beat_secs {
            let start = sec * sample_rate as usize;
            let len = (sample_rate as usize / 6).min(total.saturating_sub(start));
            for j in 0..len {
                let env = 1.0 - (j as f32 / len as f32);
                let tone = ((j as f32 * 0.25).sin() * 24000.0 * env) as i16;
                samples[start + j] = samples[start + j].saturating_add(tone);
            }
        }
        samples
    }

    #[test]
    fn beats_detected_at_clear_peaks_and_silent_returns_empty() {
        let sr = 8000u32;
        let silent = vec![0i16; sr as usize * 10];
        let none = detect_audio_beats_from_pcm(&silent, sr, 1500, 1.0, 0, (0, 1000)).unwrap();
        assert!(none.is_empty());

        let flat = vec![500i16; sr as usize * 10];
        let none_flat = detect_audio_beats_from_pcm(&flat, sr, 1500, 1.0, 0, (0, 1000)).unwrap();
        assert!(none_flat.is_empty());

        let beats_in = synth_pcm_with_beats(sr, 12, &[2, 6, 10]);
        let found = detect_audio_beats_from_pcm(&beats_in, sr, 1500, 1.0, 0, (0, 1000)).unwrap();
        assert_eq!(found.len(), 3, "seharusnya 3 beat, dapat: {found:?}");
        for (&expected_sec, m) in [2usize, 6, 10].iter().zip(found.iter()) {
            let expected_ms = expected_sec as u64 * 1000;
            assert!(
                (m.timestamp_ms as i64 - expected_ms as i64).abs() <= 240,
                "timestamp {} jauh dari {expected_ms}",
                m.timestamp_ms
            );
            assert_eq!(m.kind, MomentKind::Beat);
            assert!(m.strength > 0.0 && m.strength <= 1.0);
        }
    }

    #[test]
    fn beats_respect_minimum_cooldown() {
        let sr = 8000u32;
        let pcm = synth_pcm_with_beats(sr, 10, &[3, 4, 8]);
        let found = detect_audio_beats_from_pcm(&pcm, sr, 1500, 1.0, 0, (0, 1000)).unwrap();
        for pair in found.windows(2) {
            assert!(
                pair[1].timestamp_ms - pair[0].timestamp_ms >= 1500,
                "cooldown dilanggar: {pair:?}"
            );
        }
        assert!(found.len() <= 2, "seharusnya maks 2 beat, dapat: {found:?}");
    }

    #[test]
    fn scene_cuts_detect_sharp_cuts_and_ignore_smooth_gradient() {
        let w = 64u32;
        let h = 36u32;
        let px = (w * h) as usize;
        let fps = 3.0f32;
        let total_frames = 36usize;

        let mut smooth = Vec::with_capacity(total_frames * px);
        for i in 0..total_frames {
            let val = (20 + (i * 180) / total_frames) as u8;
            smooth.extend(std::iter::repeat_n(val, px));
        }
        let smooth_res =
            detect_scene_cuts_from_luma(&smooth, w, h, fps, 1500, 1.0, 0, (0, 1000)).unwrap();
        assert!(smooth_res.is_empty(), "gradasi halus salah terdeteksi: {smooth_res:?}");

        let mut cuts = Vec::with_capacity(total_frames * px);
        for i in 0..total_frames {
            let val = if i < 10 {
                25u8
            } else if i < 24 {
                220u8
            } else {
                35u8
            };
            cuts.extend(std::iter::repeat_n(val, px));
        }
        let cut_res =
            detect_scene_cuts_from_luma(&cuts, w, h, fps, 1500, 1.0, 0, (0, 1000)).unwrap();
        assert_eq!(cut_res.len(), 2, "seharusnya 2 scene cut, dapat: {cut_res:?}");
        assert!((cut_res[0].timestamp_ms as i64 - 3333).abs() <= 400);
        assert!((cut_res[1].timestamp_ms as i64 - 8000).abs() <= 400);
        assert_eq!(cut_res[0].kind, MomentKind::Scene);
    }

    #[test]
    fn rgb_scene_detector_catches_chroma_cut_and_rejects_single_frame_flash() {
        let w = 48u32;
        let h = 27u32;
        let px = (w * h) as usize;
        let fps = 3.0f32;
        let total_frames = 30usize; // 10 detik

        // Warna merah dan biru dengan kecerahan BT.709 mirip -> luma-only lemah, RGB/HSV kuat.
        let mut raw = Vec::with_capacity(total_frames * px * 3);
        for i in 0..total_frames {
            let color: [u8; 3] = if i == 5 {
                // Kilat putih 1 frame di antara frame biru identik -> harus ditolak!
                [255, 255, 255]
            } else if i < 18 {
                [20, 70, 210]
            } else {
                [220, 40, 20]
            };
            for _ in 0..px {
                raw.extend_from_slice(&color);
            }
        }

        let cuts = detect_scene_cuts_from_frames(&raw, w, h, 3, fps, 1500, 1.0, 0, (0, 1000))
            .unwrap();
        assert_eq!(cuts.len(), 1, "seharusnya hanya 1 cut (flash ditolak), dapat: {cuts:?}");
        assert!((cuts[0].timestamp_ms as i64 - 6000).abs() <= 400);
    }

    #[test]
    fn single_angle_video_picks_up_subtle_visual_shifts_via_tier2_fallback() {
        let w = 48u32;
        let h = 27u32;
        let px = (w * h) as usize;
        let fps = 3.0f32;
        let total_frames = 120usize; // 40 detik

        let mut raw = Vec::with_capacity(total_frames * px * 3);
        for i in 0..total_frames {
            // Kamera statis dengan 2 perubahan framing/pencahayaan halus (~10 dtk & ~25 dtk)
            // dan 1 end-card tajam di akhir (~37 dtk).
            let color: [u8; 3] = if i == 30 || i == 31 {
                [112, 118, 128]
            } else if i == 75 || i == 76 {
                [122, 108, 104]
            } else if i >= 111 {
                [20, 20, 25]
            } else {
                [88, 90, 94]
            };
            for _ in 0..px {
                raw.extend_from_slice(&color);
            }
        }

        let cuts = detect_scene_cuts_from_frames(&raw, w, h, 3, fps, 1500, 1.0, 0, (0, 1000))
            .unwrap();
        assert!(
            cuts.len() >= 2,
            "video 1 sudut seharusnya tidak hanya menyisakan 1 bar di belakang, dapat: {cuts:?}"
        );
    }

    #[test]
    fn blank_black_outro_is_rejected_as_scene_cut() {
        let w = 48u32;
        let h = 27u32;
        let px = (w * h) as usize;
        let fps = 3.0f32;
        let total_frames = 36usize; // 12 detik

        // 10 detik adegan normal diikuti 2 detik layar hitam polos di akhir.
        let mut raw = Vec::with_capacity(total_frames * px * 3);
        for i in 0..total_frames {
            let color: [u8; 3] = if i >= 30 {
                [0, 0, 0]
            } else {
                [120, 125, 130]
            };
            for _ in 0..px {
                raw.extend_from_slice(&color);
            }
        }

        let cuts = detect_scene_cuts_from_frames(&raw, w, h, 3, fps, 1500, 1.0, 0, (0, 1000))
            .unwrap();
        assert!(
            cuts.is_empty(),
            "transisi blank hitam di akhir tidak boleh jadi scene cut: {cuts:?}"
        );
    }

    #[test]
    fn fixed_camera_localized_subject_motion_detected_via_grid_tier2() {
        let w = 48u32;
        let h = 27u32;
        let fps = 3.0f32;
        let total_frames = 90usize; // 30 detik

        // Latar belakang diam 100%, hanya ~15% area (1-2 sel grid 4x3) yang bergerak
        // pada t=8 dtk (frame 24..25) dan t=20 dtk (frame 60..61), lalu blank hitam di akhir.
        let mut raw = Vec::with_capacity(total_frames * (w as usize) * (h as usize) * 3);
        for i in 0..total_frames {
            let is_black = i >= 84;
            let move_a = i == 24 || i == 25;
            let move_b = i == 60 || i == 61;
            for y in 0..h {
                for x in 0..w {
                    let color: [u8; 3] = if is_black {
                        [0, 0, 0]
                    } else if move_a && x < 24 && y >= 9 && y < 18 {
                        [180, 180, 185]
                    } else if move_b && x >= 12 && x < 36 && y < 9 {
                        [175, 170, 165]
                    } else {
                        [90, 92, 95]
                    };
                    raw.extend_from_slice(&color);
                }
            }
        }

        let cuts = detect_scene_cuts_from_frames(&raw, w, h, 3, fps, 1500, 1.0, 0, (0, 1000))
            .unwrap();
        assert_eq!(
            cuts.len(),
            2,
            "seharusnya menangkap 2 gerakan objek lokal tanpa blank hitam di akhir, dapat: {cuts:?}"
        );
        assert!((cuts[0].timestamp_ms as i64 - 8000).abs() <= 500);
        assert!((cuts[1].timestamp_ms as i64 - 20000).abs() <= 500);
    }

    #[test]
    fn moment_detection_honors_cancellation() {
        let sr = 8000u32;
        let pcm = synth_pcm_with_beats(sr, 10, &[2, 5, 8]);
        cancel_moment_job(777);
        let res = detect_audio_beats_from_pcm(&pcm, sr, 1500, 1.0, 777, (0, 1000));
        assert!(res.is_none());

        let w = 64u32;
        let h = 36u32;
        let raw = vec![100u8; (w * h) as usize * 10];
        let res_scene = detect_scene_cuts_from_luma(&raw, w, h, 3.0, 1500, 1.0, 777, (0, 1000));
        assert!(res_scene.is_none());
    }
}
