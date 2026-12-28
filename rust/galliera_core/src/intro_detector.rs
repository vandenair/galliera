use std::f32::consts::PI;
use std::fs::File;
use std::io::Read;
use std::sync::atomic::{AtomicI32, AtomicU32, AtomicUsize, Ordering};

use rayon::prelude::*;
use rayon::ThreadPoolBuilder;

pub(crate) const FFT_SIZE: usize = 256;
const NUM_BANDS: usize = 16;
const SUB_WINDOWS_PER_HOP: usize = 6;
const HOP_DURATION_MS: usize = 200; // 5 frame/detik
const SILENCE_RMS_THRESHOLD: f32 = 120.0;
const MIN_NORM_THRESHOLD: f32 = 1e-5;
const MAX_LAG_FRAMES: isize = 1200; // ±240 detik
const SIM_THRESHOLD: f32 = 0.72;
const MEAN_SIM_THRESHOLD: f32 = 0.76;
const MAX_GAP_FRAMES: usize = 10; // 2 detik toleransi jeda singkat
const MIN_INTRO_FRAMES: usize = 125; // 25 detik
const MAX_INTRO_FRAMES: usize = 800; // 160 detik
const SMOOTH_RADIUS: usize = 2; // moving average 5 frame

static INTRO_CANCELLED_JOB_ID: AtomicU32 = AtomicU32::new(0);
static INTRO_PROGRESS_PERMILLE: AtomicI32 = AtomicI32::new(0);

#[inline]
fn is_cancelled(job_id: u32) -> bool {
    job_id != 0 && INTRO_CANCELLED_JOB_ID.load(Ordering::Relaxed) == job_id
}

/// Batalkan job deteksi intro audio paralel yang sedang berjalan.
pub fn cancel_intro_job(job_id: u32) {
    if job_id != 0 {
        INTRO_CANCELLED_JOB_ID.store(job_id, Ordering::SeqCst);
    }
}

/// Progres batch deteksi intro terakhir dalam skala permil `0..=1000`.
pub fn get_intro_progress_permille() -> i32 {
    INTRO_PROGRESS_PERMILLE.load(Ordering::Relaxed)
}

#[derive(Debug, Clone, Copy)]
pub struct DetectedIntro {
    pub start_ms: u64,
    pub end_ms: u64,
    pub confidence: f32,
}

#[derive(Debug, Clone)]
struct EpisodeFingerprint {
    frames: Vec<[f32; NUM_BANDS]>,
    silent: Vec<bool>,
}

/// Iterative radix-2 Cooley-Tukey FFT in-place untuk `FFT_SIZE = 256`.
pub(crate) fn fft_256(re: &mut [f32; FFT_SIZE], im: &mut [f32; FFT_SIZE]) {
    // Bit-reversal permutation.
    let mut j = 0usize;
    for i in 1..FFT_SIZE {
        let mut bit = FFT_SIZE >> 1;
        while j & bit != 0 {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if i < j {
            re.swap(i, j);
            im.swap(i, j);
        }
    }

    // Butterfly stages.
    let mut len = 2usize;
    while len <= FFT_SIZE {
        let half = len >> 1;
        let angle_step = -2.0 * PI / (len as f32);
        let wlen_re = angle_step.cos();
        let wlen_im = angle_step.sin();

        let mut start = 0usize;
        while start < FFT_SIZE {
            let mut wr = 1.0f32;
            let mut wi = 0.0f32;
            for k in 0..half {
                let even = start + k;
                let odd = even + half;
                let tr = wr * re[odd] - wi * im[odd];
                let ti = wr * im[odd] + wi * re[odd];
                re[odd] = re[even] - tr;
                im[odd] = im[even] - ti;
                re[even] += tr;
                im[even] += ti;

                let next_wr = wr * wlen_re - wi * wlen_im;
                wi = wr * wlen_im + wi * wlen_re;
                wr = next_wr;
            }
            start += len;
        }
        len <<= 1;
    }
}

/// Buat batas bin frekuensi untuk 16 band logaritmik (150 Hz..3600 Hz).
fn build_log_band_edges(sample_rate: u32) -> [(usize, usize); NUM_BANDS] {
    let sr = sample_rate.max(2000) as f32;
    let nyquist = sr * 0.5;
    let f_min = 150.0f32.min(nyquist * 0.25);
    let f_max = 3600.0f32.min(nyquist * 0.95);
    let max_bin = (FFT_SIZE / 2) - 1; // 127
    let bin_hz = sr / (FFT_SIZE as f32);

    let log_min = f_min.ln();
    let log_max = f_max.ln();
    let mut edges = [(1usize, 1usize); NUM_BANDS];
    for b in 0..NUM_BANDS {
        let t0 = (b as f32) / (NUM_BANDS as f32);
        let t1 = ((b + 1) as f32) / (NUM_BANDS as f32);
        let lo_hz = (log_min + (log_max - log_min) * t0).exp();
        let hi_hz = (log_min + (log_max - log_min) * t1).exp();
        let lo_bin = (lo_hz / bin_hz).floor().clamp(1.0, max_bin as f32) as usize;
        let hi_bin = (hi_hz / bin_hz).ceil().clamp(lo_bin as f32, max_bin as f32) as usize;
        edges[b] = (lo_bin, hi_bin);
    }
    edges
}

pub(crate) fn hann_window() -> [f32; FFT_SIZE] {
    let mut win = [0.0f32; FFT_SIZE];
    let denom = (FFT_SIZE - 1) as f32;
    for i in 0..FFT_SIZE {
        win[i] = 0.5 * (1.0 - (2.0 * PI * (i as f32) / denom).cos());
    }
    win
}

/// Ekstrak sidik jari audio (`[f32; 16]` per 200 ms) dari buffer PCM mono `i16`.
fn extract_fingerprint_from_pcm(
    samples: &[i16],
    sample_rate: u32,
    job_id: u32,
) -> Option<EpisodeFingerprint> {
    let hop_samples = ((sample_rate as usize) * HOP_DURATION_MS / 1000).max(FFT_SIZE);
    let num_hops = samples.len() / hop_samples;
    if num_hops == 0 {
        return Some(EpisodeFingerprint {
            frames: Vec::new(),
            silent: Vec::new(),
        });
    }

    let band_edges = build_log_band_edges(sample_rate);
    let window = hann_window();
    let max_sub_start = hop_samples.saturating_sub(FFT_SIZE);

    let mut frames = Vec::with_capacity(num_hops);
    let mut silent = Vec::with_capacity(num_hops);

    let mut re = [0.0f32; FFT_SIZE];
    let mut im = [0.0f32; FFT_SIZE];

    for h in 0..num_hops {
        if h & 31 == 0 && is_cancelled(job_id) {
            return None;
        }
        let hop = &samples[h * hop_samples..(h + 1) * hop_samples];

        // Hitung RMS untuk menandai frame hening.
        let mut energy_sum = 0.0f64;
        for &s in hop {
            let v = s as f64;
            energy_sum += v * v;
        }
        let rms = (energy_sum / (hop.len() as f64)).sqrt() as f32;
        if rms < SILENCE_RMS_THRESHOLD {
            frames.push([0.0f32; NUM_BANDS]);
            silent.push(true);
            continue;
        }

        // Rata-rata spektrum daya dari 6 sub-window 256-sample dalam 1 hop.
        let mut mag_acc = [0.0f32; FFT_SIZE / 2];
        for sw in 0..SUB_WINDOWS_PER_HOP {
            let offset = if SUB_WINDOWS_PER_HOP > 1 {
                (max_sub_start * sw) / (SUB_WINDOWS_PER_HOP - 1)
            } else {
                0
            };
            for k in 0..FFT_SIZE {
                re[k] = (hop[offset + k] as f32) * window[k];
                im[k] = 0.0;
            }
            fft_256(&mut re, &mut im);
            for bin in 1..(FFT_SIZE / 2) {
                mag_acc[bin] += re[bin] * re[bin] + im[bin] * im[bin];
            }
        }

        let inv_sw = 1.0f32 / (SUB_WINDOWS_PER_HOP as f32);
        let mut bands = [0.0f32; NUM_BANDS];
        let mut mean = 0.0f32;
        for (b, &(lo, hi)) in band_edges.iter().enumerate() {
            let mut sum = 0.0f32;
            let count = (hi - lo + 1) as f32;
            for bin in lo..=hi {
                sum += mag_acc[bin] * inv_sw;
            }
            let val = (1.0 + sum / count).ln();
            bands[b] = val;
            mean += val;
        }
        mean /= NUM_BANDS as f32;

        // Zero-mean + L2 normalization.
        let mut norm_sq = 0.0f32;
        for v in &mut bands {
            *v -= mean;
            norm_sq += *v * *v;
        }
        let norm = norm_sq.sqrt();
        if norm < MIN_NORM_THRESHOLD {
            frames.push([0.0f32; NUM_BANDS]);
            silent.push(true);
        } else {
            let inv = 1.0 / norm;
            for v in &mut bands {
                *v *= inv;
            }
            frames.push(bands);
            silent.push(false);
        }
    }

    Some(EpisodeFingerprint { frames, silent })
}

fn read_pcm_s16le(path: &str) -> Option<Vec<i16>> {
    let mut file = File::open(path).ok()?;
    let mut bytes = Vec::new();
    file.read_to_end(&mut bytes).ok()?;
    let sample_count = bytes.len() / 2;
    let mut samples = Vec::with_capacity(sample_count);
    for chunk in bytes.chunks_exact(2) {
        samples.push(i16::from_le_bytes([chunk[0], chunk[1]]));
    }
    Some(samples)
}

#[inline]
fn dot16(a: &[f32; NUM_BANDS], b: &[f32; NUM_BANDS]) -> f32 {
    let mut acc = 0.0f32;
    for k in 0..NUM_BANDS {
        acc += a[k] * b[k];
    }
    acc
}

/// Temukan segmen intro bersama terbaik pada episode `a` relatif terhadap `b`.
/// Mengembalikan `(score, DetectedIntro)` untuk episode `a`.
fn best_match_for_pair(
    a: &EpisodeFingerprint,
    b: &EpisodeFingerprint,
    job_id: u32,
) -> Option<(f32, DetectedIntro)> {
    let na = a.frames.len();
    let nb = b.frames.len();
    if na < MIN_INTRO_FRAMES || nb < MIN_INTRO_FRAMES {
        return None;
    }

    let min_lag = -(na as isize - MIN_INTRO_FRAMES as isize).min(MAX_LAG_FRAMES);
    let max_lag = (nb as isize - MIN_INTRO_FRAMES as isize).min(MAX_LAG_FRAMES);
    if min_lag > max_lag {
        return None;
    }

    let mut raw_sim = Vec::with_capacity(na.min(nb));
    let mut smooth_sim = Vec::with_capacity(na.min(nb));
    let mut best: Option<(f32, DetectedIntro)> = None;

    for lag in min_lag..=max_lag {
        if (lag & 63) == 0 && is_cancelled(job_id) {
            return None;
        }
        // Index i pada A dipasangkan dengan j = i + lag pada B.
        let a_start = if lag < 0 { (-lag) as usize } else { 0 };
        let b_start = if lag > 0 { lag as usize } else { 0 };
        let overlap = (na - a_start).min(nb - b_start);
        if overlap < MIN_INTRO_FRAMES {
            continue;
        }

        raw_sim.clear();
        let mut active_hits = 0usize;
        for k in 0..overlap {
            let ia = a_start + k;
            let ib = b_start + k;
            if a.silent[ia] || b.silent[ib] {
                raw_sim.push(0.0);
            } else {
                let s = dot16(&a.frames[ia], &b.frames[ib]);
                if s >= SIM_THRESHOLD {
                    active_hits += 1;
                }
                raw_sim.push(s);
            }
        }
        // Short-circuit cepat bila jumlah frame mirip terlalu sedikit.
        if active_hits < MIN_INTRO_FRAMES / 2 {
            continue;
        }

        // Moving average 5 frame.
        smooth_sim.clear();
        for k in 0..overlap {
            let lo = k.saturating_sub(SMOOTH_RADIUS);
            let hi = (k + SMOOTH_RADIUS).min(overlap - 1);
            let mut sum = 0.0f32;
            for &v in &raw_sim[lo..=hi] {
                sum += v;
            }
            smooth_sim.push(sum / ((hi - lo + 1) as f32));
        }

        // Cari segmen kontinu terpanjang dengan kemiripan >= SIM_THRESHOLD
        // (izinkan celah singkat maks MAX_GAP_FRAMES).
        let mut idx = 0usize;
        while idx < overlap {
            if smooth_sim[idx] < SIM_THRESHOLD {
                idx += 1;
                continue;
            }
            let seg_start = idx;
            let mut last_good = idx;
            let mut gap = 0usize;
            let mut raw_sum = 0.0f32;
            let mut raw_count = 0usize;
            let mut cur = idx;

            while cur < overlap {
                if smooth_sim[cur] >= SIM_THRESHOLD {
                    last_good = cur;
                    gap = 0;
                    if raw_sim[cur] > 0.0 {
                        raw_sum += raw_sim[cur];
                        raw_count += 1;
                    }
                } else {
                    gap += 1;
                    if gap > MAX_GAP_FRAMES {
                        break;
                    }
                }
                cur += 1;
            }

            let seg_len = last_good - seg_start + 1;
            if seg_len >= MIN_INTRO_FRAMES && seg_len <= MAX_INTRO_FRAMES && raw_count > 0 {
                let mean_sim = raw_sum / (raw_count as f32);
                if mean_sim >= MEAN_SIM_THRESHOLD {
                    let score = (seg_len as f32) * mean_sim;
                    let start_ms = ((a_start + seg_start) * HOP_DURATION_MS) as u64;
                    let end_ms = ((a_start + last_good + 1) * HOP_DURATION_MS) as u64;
                    let candidate = DetectedIntro {
                        start_ms,
                        end_ms,
                        confidence: mean_sim.clamp(0.0, 1.0),
                    };
                    if best.map_or(true, |(best_score, _)| score > best_score) {
                        best = Some((score, candidate));
                    }
                }
            }
            idx = last_good + 1;
        }
    }

    best
}

fn neighbor_indices(index: usize, count: usize) -> Vec<usize> {
    let mut out = Vec::with_capacity(3);
    if index >= 1 {
        out.push(index - 1);
    }
    if index + 1 < count {
        out.push(index + 1);
    }
    if index + 2 < count {
        out.push(index + 2);
    } else if index >= 2 {
        out.push(index - 2);
    }
    out
}

/// Jalankan deteksi intro lintas episode untuk daftar path PCM (dipisah `\n`).
/// Mengembalikan TSV `<index>\t<start_ms>\t<end_ms>\t<confidence>\n`, atau
/// `None` bila dibatalkan.
pub fn detect_intros_batch_inner(
    job_id: u32,
    pcm_paths_text: &str,
    sample_rate: u32,
    max_threads: usize,
) -> Option<String> {
    INTRO_PROGRESS_PERMILLE.store(0, Ordering::Relaxed);
    if is_cancelled(job_id) {
        return None;
    }

    let paths: Vec<&str> = pcm_paths_text
        .lines()
        .map(|l| l.trim_end_matches('\r'))
        .collect();
    let count = paths.len();
    if count < 2 {
        INTRO_PROGRESS_PERMILLE.store(1000, Ordering::Relaxed);
        return Some(String::new());
    }

    let sr = sample_rate.clamp(4000, 48000);
    let threads = max_threads.clamp(1, 4);

    let done_fp = AtomicUsize::new(0);
    let done_match = AtomicUsize::new(0);

    let run = || -> Option<(Vec<Option<EpisodeFingerprint>>, Vec<Option<DetectedIntro>>)> {
        // Tahap 1 (0..450 permil): ekstrak fingerprint tiap episode secara paralel.
        let fingerprints: Vec<Option<EpisodeFingerprint>> = paths
            .par_iter()
            .map(|path| {
                if is_cancelled(job_id) {
                    return None;
                }
                let fp = if path.is_empty() {
                    None
                } else {
                    read_pcm_s16le(path)
                        .and_then(|pcm| extract_fingerprint_from_pcm(&pcm, sr, job_id))
                };
                let d = done_fp.fetch_add(1, Ordering::Relaxed) + 1;
                let permille = ((d * 450) / count).min(450) as i32;
                INTRO_PROGRESS_PERMILLE.store(permille, Ordering::Relaxed);
                fp
            })
            .collect();

        if is_cancelled(job_id) {
            return None;
        }

        // Tahap 2 (450..1000 permil): cocokkan tiap episode terhadap maks 3 tetangga.
        let detected: Vec<Option<DetectedIntro>> = (0..count)
            .into_par_iter()
            .map(|i| {
                if is_cancelled(job_id) {
                    return None;
                }
                let fp_a = fingerprints[i].as_ref()?;
                let mut best: Option<(f32, DetectedIntro)> = None;
                for j in neighbor_indices(i, count) {
                    if is_cancelled(job_id) {
                        return None;
                    }
                    let Some(fp_b) = fingerprints[j].as_ref() else {
                        continue;
                    };
                    if let Some((score, cand)) = best_match_for_pair(fp_a, fp_b, job_id) {
                        if best.map_or(true, |(bs, _)| score > bs) {
                            best = Some((score, cand));
                        }
                    }
                }
                let d = done_match.fetch_add(1, Ordering::Relaxed) + 1;
                let permille = 450 + ((d * 550) / count).min(550) as i32;
                INTRO_PROGRESS_PERMILLE.store(permille, Ordering::Relaxed);
                best.map(|(_, intro)| intro)
            })
            .collect();

        if is_cancelled(job_id) {
            return None;
        }
        Some((fingerprints, detected))
    };

    let (_, detected) = if let Ok(pool) = ThreadPoolBuilder::new().num_threads(threads).build() {
        pool.install(run)?
    } else {
        run()?
    };

    INTRO_PROGRESS_PERMILLE.store(1000, Ordering::Relaxed);

    let mut out = String::new();
    for (idx, item) in detected.into_iter().enumerate() {
        if let Some(intro) = item {
            out.push_str(&format!(
                "{idx}\t{}\t{}\t{:.3}\n",
                intro.start_ms, intro.end_ms, intro.confidence
            ));
        }
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use std::time::{SystemTime, UNIX_EPOCH};

    /// PRNG xorshift32 deterministik untuk test sinyal sintetis.
    fn next_rand(state: &mut u32) -> f32 {
        let mut x = *state;
        x ^= x << 13;
        x ^= x >> 17;
        x ^= x << 5;
        *state = x;
        ((x as f32) / (u32::MAX as f32)) * 2.0 - 1.0
    }

    fn write_pcm_file(path: &std::path::Path, samples: &[i16]) {
        let mut bytes = Vec::with_capacity(samples.len() * 2);
        for &s in samples {
            bytes.extend_from_slice(&s.to_le_bytes());
        }
        fs::write(path, bytes).unwrap();
    }

    fn generate_melody(duration_sec: usize, sample_rate: usize) -> Vec<i16> {
        // Melodi multi-nada berubah-ubah tiap 0.5 detik (spektrum kaya & unik).
        let freqs = [
            261.6, 329.6, 392.0, 523.3, 440.0, 349.2, 493.9, 587.3, 659.3, 293.7, 784.0, 987.8,
            1174.7, 1318.5, 1760.0, 2093.0,
        ];
        let total = duration_sec * sample_rate;
        let seg = sample_rate / 2;
        let mut out = Vec::with_capacity(total);
        for i in 0..total {
            let note_idx = (i / seg) % freqs.len();
            let chord_idx = (note_idx * 3 + 5) % freqs.len();
            let t = (i as f32) / (sample_rate as f32);
            let s = (2.0 * PI * freqs[note_idx] * t).sin() * 0.55
                + (2.0 * PI * freqs[chord_idx] * t).sin() * 0.35
                + (2.0 * PI * (freqs[note_idx] * 2.0) * t).sin() * 0.15;
            out.push((s * 12000.0).clamp(-32000.0, 32000.0) as i16);
        }
        out
    }

    fn make_episode(
        total_sec: usize,
        sample_rate: usize,
        intro_start_sec: usize,
        melody: &[i16],
        seed: u32,
    ) -> Vec<i16> {
        let mut rng = seed;
        let mut samples: Vec<i16> = (0..(total_sec * sample_rate))
            .map(|_| (next_rand(&mut rng) * 3500.0) as i16)
            .collect();
        let start = intro_start_sec * sample_rate;
        for (k, &m) in melody.iter().enumerate() {
            if start + k < samples.len() {
                samples[start + k] = m;
            }
        }
        samples
    }

    fn temp_dir(label: &str) -> std::path::PathBuf {
        let stamp = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("galliera_intro_{label}_{stamp}"));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn detects_shared_intro_at_different_offsets() {
        let sr = 8000usize;
        let melody = generate_melody(45, sr);
        let ep1 = make_episode(110, sr, 10, &melody, 0x1111_2222);
        let ep2 = make_episode(110, sr, 40, &melody, 0x3333_4444);

        let dir = temp_dir("offset");
        let p1 = dir.join("ep1.pcm");
        let p2 = dir.join("ep2.pcm");
        write_pcm_file(&p1, &ep1);
        write_pcm_file(&p2, &ep2);

        let payload = format!("{}\n{}", p1.to_string_lossy(), p2.to_string_lossy());
        let tsv = detect_intros_batch_inner(9001, &payload, sr as u32, 2).unwrap();
        let _ = fs::remove_dir_all(&dir);

        let rows: Vec<(usize, i64, i64, f32)> = tsv
            .lines()
            .map(|l| {
                let parts: Vec<&str> = l.split('\t').collect();
                (
                    parts[0].parse().unwrap(),
                    parts[1].parse().unwrap(),
                    parts[2].parse().unwrap(),
                    parts[3].parse().unwrap(),
                )
            })
            .collect();

        assert_eq!(rows.len(), 2, "Expected 2 episodes detected, got: {tsv:?}");

        let (idx0, s0, e0, c0) = rows[0];
        assert_eq!(idx0, 0);
        assert!((s0 - 10_000).abs() <= 1000, "ep1 start={s0}");
        assert!((e0 - 55_000).abs() <= 1000, "ep1 end={e0}");
        assert!(c0 >= MEAN_SIM_THRESHOLD, "ep1 conf={c0}");

        let (idx1, s1, e1, c1) = rows[1];
        assert_eq!(idx1, 1);
        assert!((s1 - 40_000).abs() <= 1000, "ep2 start={s1}");
        assert!((e1 - 85_000).abs() <= 1000, "ep2 end={e1}");
        assert!(c1 >= MEAN_SIM_THRESHOLD, "ep2 conf={c1}");
    }

    #[test]
    fn silence_and_uncorrelated_noise_produce_no_false_positives() {
        let sr = 8000usize;
        let len = 90 * sr;
        let silence = vec![0i16; len];
        let mut r1 = 0xAAAA_BBBBu32;
        let mut r2 = 0xCCCC_DDDDu32;
        let noise1: Vec<i16> = (0..len).map(|_| (next_rand(&mut r1) * 5000.0) as i16).collect();
        let noise2: Vec<i16> = (0..len).map(|_| (next_rand(&mut r2) * 5000.0) as i16).collect();

        let dir = temp_dir("negative");
        let s1 = dir.join("s1.pcm");
        let s2 = dir.join("s2.pcm");
        let n1 = dir.join("n1.pcm");
        let n2 = dir.join("n2.pcm");
        write_pcm_file(&s1, &silence);
        write_pcm_file(&s2, &silence);
        write_pcm_file(&n1, &noise1);
        write_pcm_file(&n2, &noise2);

        let sil_tsv = detect_intros_batch_inner(
            9002,
            &format!("{}\n{}", s1.to_string_lossy(), s2.to_string_lossy()),
            sr as u32,
            2,
        )
        .unwrap();
        let noise_tsv = detect_intros_batch_inner(
            9003,
            &format!("{}\n{}", n1.to_string_lossy(), n2.to_string_lossy()),
            sr as u32,
            2,
        )
        .unwrap();
        let _ = fs::remove_dir_all(&dir);

        assert!(sil_tsv.trim().is_empty(), "Silence false positive: {sil_tsv:?}");
        assert!(noise_tsv.trim().is_empty(), "Noise false positive: {noise_tsv:?}");
    }

    #[test]
    fn cancel_returns_none_without_panic() {
        let job_id = 9004u32;
        cancel_intro_job(job_id);
        let res = detect_intros_batch_inner(job_id, "a.pcm\nb.pcm", 8000, 1);
        assert!(res.is_none());
    }
}
