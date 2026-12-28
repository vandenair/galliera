import '../data/clip_basket_store.dart';
import '../data/rust_bridge.dart';

/// Ambang mundur agar tombol `‹ Momen` tidak macet pada penanda yang baru
/// saja dilewati atau sedang diputar.
const int kMomentPrevThresholdMs = 1500;

/// Ambang minimum maju agar tombol `Momen ›` selalu melompat ke penanda baru.
const int kMomentNextMinAheadMs = 250;

/// Batas durasi rentang klip 1-ketuk (`+ Klip`) menuju Keranjang Klip `F7`.
const int kMomentClipMinMs = 2000;
const int kMomentClipMaxMs = 30000;

/// Fallback rentang klip 1-ketuk bila berada di penanda terakhir (`10 dtk`).
const int kMomentClipFallbackBeforeMs = 1000;
const int kMomentClipFallbackAfterMs = 9000;

/// Jarak maksimum penanda sebelumnya agar dipakai sebagai awal klip `+ Klip`.
const int kMomentActiveSnapWindowMs = 2000;

/// Label ramah pengguna untuk mode deteksi momen (`F12a-gvf`).
String formatMomentModeLabel(MomentDetectionMode mode) => switch (mode) {
  MomentDetectionMode.all => 'Semua (Beat + Adegan)',
  MomentDetectionMode.beatOnly => 'Puncak Audio (Beat)',
  MomentDetectionMode.sceneOnly => 'Perubahan Adegan',
};

/// Temukan penanda sebelumnya di luar ambang [thresholdMs] agar tombol
/// `‹ Momen` tidak terjebak di penanda yang sedang diputar.
MomentMarker? findPreviousMoment(
  List<MomentMarker> markers,
  int positionMs, {
  int thresholdMs = kMomentPrevThresholdMs,
}) {
  final cutoff = positionMs - thresholdMs;
  MomentMarker? candidate;
  for (final m in markers) {
    if (m.timestampMs < cutoff) {
      if (candidate == null || m.timestampMs >= candidate.timestampMs) {
        candidate = m;
      }
    }
  }
  return candidate;
}

/// Temukan penanda berikutnya yang berada lebih dari [minAheadMs] di depan
/// posisi saat ini.
MomentMarker? findNextMoment(
  List<MomentMarker> markers,
  int positionMs, {
  int minAheadMs = kMomentNextMinAheadMs,
}) {
  final cutoff = positionMs + minAheadMs;
  MomentMarker? candidate;
  for (final m in markers) {
    if (m.timestampMs > cutoff) {
      if (candidate == null || m.timestampMs < candidate.timestampMs) {
        candidate = m;
      }
    }
  }
  return candidate;
}

/// Hitung rentang klip otomatis 1-ketuk (`+ Klip`) untuk **Keranjang Klip `F7`**:
/// - Bila ada penanda berikutnya: dari penanda aktif (atau [positionMs]) sampai
///   penanda berikutnya, di-clamp `[minClipMs, maxClipMs]`.
/// - Bila berada di penanda terakhir / tidak ada penanda berikutnya: fallback
///   `[positionMs - 1 dtk, positionMs + 9 dtk]`.
/// - Selalu di-clamp ke `[0, durationMs]`.
({int startMs, int endMs})? computeQuickMomentClipRange({
  required List<MomentMarker> markers,
  required int positionMs,
  required int durationMs,
  int minClipMs = kMomentClipMinMs,
  int maxClipMs = kMomentClipMaxMs,
}) {
  if (durationMs < ClipBasketStore.minClipMs) return null;

  final pos = positionMs.clamp(0, durationMs);
  final effectiveMin = minClipMs.clamp(ClipBasketStore.minClipMs, durationMs);
  final effectiveMax = maxClipMs.clamp(effectiveMin, durationMs);

  final next = findNextMoment(markers, pos);

  int startMs;
  int endMs;
  if (next != null) {
    // Jika ada penanda tepat di/sebelum posisi (<= 2 dtk), snap start ke sana.
    MomentMarker? activePrev;
    for (final m in markers) {
      if (m.timestampMs <= pos &&
          pos - m.timestampMs <= kMomentActiveSnapWindowMs) {
        if (activePrev == null || m.timestampMs >= activePrev.timestampMs) {
          activePrev = m;
        }
      }
    }
    startMs = activePrev?.timestampMs ?? pos;
    endMs = next.timestampMs;

    final span = endMs - startMs;
    if (span < effectiveMin) {
      endMs = startMs + effectiveMin;
    } else if (span > effectiveMax) {
      endMs = startMs + effectiveMax;
    }
  } else {
    startMs = pos - kMomentClipFallbackBeforeMs;
    endMs = pos + kMomentClipFallbackAfterMs;
  }

  // Clamp akhir ke batas video [0, durationMs] sambil menjaga panjang minimum.
  if (startMs < 0) {
    startMs = 0;
    if (endMs - startMs < effectiveMin) {
      endMs = (startMs + effectiveMin).clamp(startMs, durationMs);
    }
  }
  if (endMs > durationMs) {
    endMs = durationMs;
    if (endMs - startMs < effectiveMin) {
      startMs = (endMs - effectiveMin).clamp(0, endMs);
    }
  }
  if (endMs - startMs < ClipBasketStore.minClipMs) return null;
  return (startMs: startMs, endMs: endMs);
}
