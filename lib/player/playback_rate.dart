/// Preset kecepatan putar video yang didukung pemutar (Tahap 6B, R6-gvf).
const List<double> kPlaybackRates = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

/// Kecepatan putar bawaan.
const double kDefaultPlaybackRate = 1.0;

/// Format label kecepatan putar memakai tanda kali Unicode `×`.
///
/// Preset dibulatkan ke representasi ringkas (`1×`, `2×`, `0.25×`, `0.5×`,
/// `0.75×`, `1.25×`, `1.5×`). Nilai di luar preset tetap diformat bersih hingga maks
/// 2 angka desimal tanpa nol berlebih di belakang.
String formatPlaybackRate(double rate) {
  final normalized = normalizePlaybackRate(rate);
  if (normalized == normalized.roundToDouble()) {
    return '${normalized.round()}×';
  }
  final twoDecimals = normalized.toStringAsFixed(2);
  final trimmed = twoDecimals.endsWith('0')
      ? twoDecimals.substring(0, twoDecimals.length - 1)
      : twoDecimals;
  return '$trimmed×';
}

/// Normalisasi nilai kecepatan putar ke preset terdekat di [kPlaybackRates].
/// Nilai tidak valid (NaN/infinite/≤ 0) dikembalikan ke [kDefaultPlaybackRate].
double normalizePlaybackRate(double rate) {
  if (!rate.isFinite || rate <= 0) return kDefaultPlaybackRate;
  var closest = kPlaybackRates.first;
  var bestDiff = (rate - closest).abs();
  for (final candidate in kPlaybackRates.skip(1)) {
    final diff = (rate - candidate).abs();
    if (diff < bestDiff) {
      bestDiff = diff;
      closest = candidate;
    }
  }
  return closest;
}

/// Menentukan apakah pemutaran dilanjutkan setelah scrub berakhir.
///
/// Pada Mode Kunci Video, pemutaran sengaja tetap dijeda di frame tujuan
/// agar tombol Screenshot dan GIF menangkap frame yang tepat.
bool shouldResumeAfterScrub({
  required bool wasPlaying,
  required bool isLocked,
}) => wasPlaying && !isLocked;
