use std::fs::File;
use std::io::Read;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::atomic::{AtomicBool, AtomicI32, AtomicU32, Ordering};

use rayon::prelude::*;

pub const MODE_ALL: u32 = 0;
pub const MODE_BEAT_ONLY: u32 = 1;
pub const MODE_SCENE_ONLY: u32 = 2;

const DEFAULT_COOLDOWN_MS: u64 = 1500;
const AUDIO_WINDOW_MS: usize = 80; // 12,5 jendela/detik
const AUDIO_LOCAL_RADIUS: usize = 18; // ~±1,44 detik
const AUDIO_SILENCE_PEAK_RMS: f32 = 0.008;
const AUDIO_MIN_FLUX_FLOOR: f32 = 0.015;
const AUDIO_PEAK_RADIUS: usize = 2;

const HIST_BINS: usize = 32;
const SCENE_LOCAL_RADIUS: usize = 6; // ~±2 detik @ 3 fps
const SCENE_MIN_MAX_SCORE: f32 = 0.08;
const SCENE_MIN_SCORE_FLOOR: f32 = 0.14;
const SCENE_LOCAL_MEAN_FACTOR: f32 = 1.8;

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

/// Deteksi puncak audio / *beat onset* dari sampel PCM mono `i16`.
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
    let hop = ((sr * AUDIO_WINDOW_MS) / 1000).max(32);
    let num_win = samples.len() / hop;
    if num_win < 3 {
        set_progress(job_id, progress_range.1);
        return Some(Vec::new());
    }

    let mut rms = Vec::with_capacity(num_win);
    let mut peak_rms = 0.0f32;
    let mut rms_sum = 0.0f32;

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
        rms_sum += r;
        rms.push(r);

        if i & 63 == 0 {
            let p = progress_range.0
                + ((i as f32 / num_win as f32) * (progress_range.1 - progress_range.0) as f32 * 0.6)
                    as i32;
            set_progress(job_id, p);
        }
    }

    // Audio hening / terlalu pelan -> 0 penanda.
    if peak_rms < AUDIO_SILENCE_PEAK_RMS {
        set_progress(job_id, progress_range.1);
        return Some(Vec::new());
    }

    let rms_mean = rms_sum / (num_win as f32);

    // Hitung onset flux (kenaikan energi mendadak antar jendela).
    let mut flux = vec![0.0f32; num_win];
    let mut max_flux = 0.0f32;
    for i in 1..num_win {
        let diff = (rms[i] - rms[i - 1]).max(0.0);
        flux[i] = diff;
        if diff > max_flux {
            max_flux = diff;
        }
    }

    if max_flux < AUDIO_MIN_FLUX_FLOOR {
        set_progress(job_id, progress_range.1);
        return Some(Vec::new());
    }

    let sens = if sensitivity.is_finite() && sensitivity > 0.0 {
        sensitivity.clamp(0.4, 2.5)
    } else {
        1.0
    };
    let k_std = 2.0 / sens;
    let std_floor = (rms_mean * 0.08).max(0.006);
    let abs_floor = (AUDIO_MIN_FLUX_FLOOR / sens).max(0.008);
    let min_rms_gate = peak_rms * 0.12;

    let mut candidates = Vec::new();
    for i in 1..num_win {
        if i & 63 == 0 && is_cancelled(job_id) {
            return None;
        }
        let f = flux[i];
        if f < abs_floor || rms[i] < min_rms_gate {
            continue;
        }

        let (local_mean, local_std) = local_mean_and_std(&flux, i, AUDIO_LOCAL_RADIUS);
        let threshold = (local_mean + k_std * local_std.max(std_floor)).max(abs_floor);
        if f <= threshold {
            continue;
        }

        // Pastikan merupakan puncak lokal dalam radius kecil.
        let lo = i.saturating_sub(AUDIO_PEAK_RADIUS);
        let hi = (i + AUDIO_PEAK_RADIUS).min(num_win - 1);
        let mut is_peak = true;
        for j in lo..=hi {
            if j == i {
                continue;
            }
            if flux[j] > f || (j < i && flux[j] == f) {
                is_peak = false;
                break;
            }
        }
        if is_peak {
            let ts_ms = (i * AUDIO_WINDOW_MS) as u64;
            candidates.push((ts_ms, f));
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
fn frame_hist32(frame: &[u8]) -> [u32; HIST_BINS] {
    let mut hist = [0u32; HIST_BINS];
    for &px in frame {
        hist[(px as usize) >> 3] += 1;
    }
    hist
}

/// Deteksi perubahan adegan (*scene cut*) dari buffer raw luma (`u8` 1 byte/px).
///
/// Mengembalikan `None` jika dibatalkan.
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
    let frame_pixels = (frame_w as usize).saturating_mul(frame_h as usize);
    if frame_pixels == 0 || !fps.is_finite() || fps <= 0.0 {
        set_progress(job_id, progress_range.1);
        return Some(Vec::new());
    }
    let num_frames = raw_frames.len() / frame_pixels;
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
                    return 0.0f32;
                }
                let prev = &raw_frames[(i - 1) * frame_pixels..i * frame_pixels];
                let curr = &raw_frames[i * frame_pixels..(i + 1) * frame_pixels];

                let mut mad_sum = 0u64;
                for k in 0..frame_pixels {
                    mad_sum += prev[k].abs_diff(curr[k]) as u64;
                }
                let mad = (mad_sum as f32) / (frame_pixels as f32 * 255.0);

                let h_prev = frame_hist32(prev);
                let h_curr = frame_hist32(curr);
                let mut l1 = 0u64;
                for b in 0..HIST_BINS {
                    l1 += h_prev[b].abs_diff(h_curr[b]) as u64;
                }
                let hist_dist = (l1 as f32) / (2.0 * frame_pixels as f32);

                0.55 * mad + 0.45 * hist_dist
            })
            .collect::<Vec<f32>>()
    }));

    let scores = match scores_res {
        Ok(v) if !cancelled.load(Ordering::Relaxed) && !is_cancelled(job_id) => v,
        _ => return None,
    };

    set_progress(
        job_id,
        progress_range.0 + ((progress_range.1 - progress_range.0) as f32 * 0.75) as i32,
    );

    let max_score = scores.iter().copied().fold(0.0f32, f32::max);
    // Gradasi halus / statis -> 0 penanda.
    if max_score < SCENE_MIN_MAX_SCORE {
        set_progress(job_id, progress_range.1);
        return Some(Vec::new());
    }

    let sens = if sensitivity.is_finite() && sensitivity > 0.0 {
        sensitivity.clamp(0.4, 2.5)
    } else {
        1.0
    };
    let k_std = 2.6 / sens;
    let abs_floor = (SCENE_MIN_SCORE_FLOOR / sens).max(0.09);

    let mut candidates = Vec::new();
    for p_idx in 0..pairs {
        let s = scores[p_idx];
        if s < abs_floor {
            continue;
        }
        let (local_mean, local_std) = local_mean_and_std(&scores, p_idx, SCENE_LOCAL_RADIUS);
        let threshold = (local_mean + k_std * local_std.max(0.015)).max(abs_floor);
        if s <= threshold {
            continue;
        }
        // Tolak gradasi/panning konstan: potongan tajam harus melonjak jauh di atas rata-rata lokal.
        if local_mean > 0.01 && s < local_mean * SCENE_LOCAL_MEAN_FACTOR {
            continue;
        }
        let prev_ok = p_idx == 0 || s >= scores[p_idx - 1];
        let next_ok = p_idx + 1 >= pairs || s > scores[p_idx + 1];
        if prev_ok && next_ok {
            let frame_idx = p_idx + 1;
            let ts_ms = ((frame_idx as f64) * 1000.0 / (fps as f64)).round() as u64;
            candidates.push((ts_ms, s));
        }
    }

    let cooldown = if min_cooldown_ms == 0 {
        DEFAULT_COOLDOWN_MS
    } else {
        min_cooldown_ms
    };
    let kept = apply_cooldown(&candidates, cooldown);
    set_progress(job_id, progress_range.1);
    Some(normalize_markers(kept, MomentKind::Scene))
}

/// Orkestrasi deteksi momen (`beat` dan/atau `scene`) dari file PCM & raw luma.
/// Mengembalikan TSV `<timestamp_ms>\t<kind>\t<strength>\n`, atau `None` bila dibatalkan.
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
    if job_id != 0 {
        MOMENT_ACTIVE_JOB_ID.store(job_id, Ordering::SeqCst);
        MOMENT_PROGRESS_PERMILLE.store(0, Ordering::SeqCst);
    }
    if is_cancelled(job_id) {
        return None;
    }

    let run_beat = (mode == MODE_ALL || mode == MODE_BEAT_ONLY) && !pcm_path.is_empty();
    let run_scene = (mode == MODE_ALL || mode == MODE_SCENE_ONLY)
        && !luma_path.is_empty()
        && frame_w > 0
        && frame_h > 0
        && luma_fps > 0.0;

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
        let raw_frames = read_raw_bytes(luma_path).unwrap_or_default();
        if is_cancelled(job_id) {
            return None;
        }
        let scenes = detect_scene_cuts_from_luma(
            &raw_frames,
            frame_w,
            frame_h,
            luma_fps,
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

#[cfg(test)]
mod tests {
    use super::*;

    fn synth_pcm_with_beats(sample_rate: u32, duration_sec: usize, beat_secs: &[usize]) -> Vec<i16> {
        let total = sample_rate as usize * duration_sec;
        let mut samples = vec![0i16; total];
        for i in 0..total {
            // Latar tenang konsisten (~300 amplitudo).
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
        // Dua puncak berjarak 1 detik (di bawah cooldown 1500 ms).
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
        let total_frames = 36usize; // 12 detik

        // 1. Gradasi halus naik perlahan dari 20 -> 200 -> tidak boleh ada scene cut.
        let mut smooth = Vec::with_capacity(total_frames * px);
        for i in 0..total_frames {
            let val = (20 + (i * 180) / total_frames) as u8;
            smooth.extend(std::iter::repeat_n(val, px));
        }
        let smooth_res =
            detect_scene_cuts_from_luma(&smooth, w, h, fps, 1500, 1.0, 0, (0, 1000)).unwrap();
        assert!(smooth_res.is_empty(), "gradasi halus salah terdeteksi: {smooth_res:?}");

        // 2. Perpindahan tajam di frame 10 (~3333 ms) dan frame 24 (~8000 ms).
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
