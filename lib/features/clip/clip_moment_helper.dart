import '../../data/rust_bridge.dart';
import 'zoomable_timeline.dart';

/// Filter tampilan jenis penanda momen di Editor Klip (`F12b-tsf`).
enum ClipMarkerFilter { all, beatOnly, sceneOnly }

/// Toleransi magnet *snap-to-marker* bawaan dalam satuan `dp` layar.
///
/// Karena dihitung dalam `dp`, toleransi waktu (ms) otomatis makin presisi
/// ketika pengguna melakukan zoom timeline `1×–16×`.
const double kDefaultSnapToleranceDp = 12.0;

/// Saring daftar penanda sesuai [filter].
///
/// Penanda `manual` selalu dipertahankan pada semua filter agar penanda buatan
/// pengguna tidak pernah hilang secara mengejutkan.
List<MomentMarker> filterClipMarkers(
  List<MomentMarker> markers,
  ClipMarkerFilter filter,
) {
  if (markers.isEmpty || filter == ClipMarkerFilter.all) {
    return List.unmodifiable(markers);
  }
  return List.unmodifiable([
    for (final m in markers)
      if (m.kind == MomentKind.manual ||
          (filter == ClipMarkerFilter.beatOnly && m.kind == MomentKind.beat) ||
          (filter == ClipMarkerFilter.sceneOnly && m.kind == MomentKind.scene))
        m,
  ]);
}

int _kindSortOrder(MomentKind kind) => switch (kind) {
  MomentKind.scene => 0,
  MomentKind.beat => 1,
  MomentKind.manual => 2,
};

int _compareMarkers(MomentMarker a, MomentMarker b) {
  final cmp = a.timestampMs.compareTo(b.timestampMs);
  if (cmp != 0) return cmp;
  return _kindSortOrder(a.kind).compareTo(_kindSortOrder(b.kind));
}

/// Tambah penanda `manual` pada [timestampMs] (di-clamp ke `[0, durationMs]`).
///
/// Menghindari duplikat tepat pada `(timestampMs, MomentKind.manual)`.
/// Mengembalikan daftar terurut kronologis dan indeks penanda tersebut.
({List<MomentMarker> markers, int addedIndex}) addManualMarker(
  List<MomentMarker> markers, {
  required int timestampMs,
  required int durationMs,
}) {
  final safeMax = durationMs < 0 ? 0 : durationMs;
  final clamped = timestampMs.clamp(0, safeMax);
  final next = List<MomentMarker>.from(markers);

  final existingIdx = next.indexWhere(
    (m) => m.timestampMs == clamped && m.kind == MomentKind.manual,
  );
  if (existingIdx >= 0) {
    next.sort(_compareMarkers);
    final idx = next.indexWhere(
      (m) => m.timestampMs == clamped && m.kind == MomentKind.manual,
    );
    return (markers: List.unmodifiable(next), addedIndex: idx);
  }

  final marker = MomentMarker(
    timestampMs: clamped,
    kind: MomentKind.manual,
    strength: 1.0,
  );
  next
    ..add(marker)
    ..sort(_compareMarkers);
  final addedIndex = next.indexWhere(
    (m) => m.timestampMs == clamped && m.kind == MomentKind.manual,
  );
  return (markers: List.unmodifiable(next), addedIndex: addedIndex);
}

/// Geser penanda pada [index] ke [newTimestampMs] (di-clamp ke `[0, durationMs]`),
/// mempertahankan `kind` dan `strength` aslinya, lalu mengurutkan ulang.
({List<MomentMarker> markers, int movedIndex}) moveClipMarker(
  List<MomentMarker> markers, {
  required int index,
  required int newTimestampMs,
  required int durationMs,
}) {
  if (index < 0 || index >= markers.length) {
    return (markers: List.unmodifiable(markers), movedIndex: -1);
  }
  final safeMax = durationMs < 0 ? 0 : durationMs;
  final clamped = newTimestampMs.clamp(0, safeMax);
  final original = markers[index];
  final updated = MomentMarker(
    timestampMs: clamped,
    kind: original.kind,
    strength: original.strength,
  );

  // Sisipkan marker dengan tag identitas sementara lewat object reference.
  final tagged = <({MomentMarker marker, bool target})>[
    for (var i = 0; i < markers.length; i++)
      (marker: i == index ? updated : markers[i], target: i == index),
  ];
  tagged.sort((a, b) => _compareMarkers(a.marker, b.marker));
  final movedIndex = tagged.indexWhere((e) => e.target);
  return (
    markers: List.unmodifiable([for (final e in tagged) e.marker]),
    movedIndex: movedIndex,
  );
}

/// Hapus penanda pada [index] bila berada dalam rentang valid.
List<MomentMarker> removeClipMarker(List<MomentMarker> markers, int index) {
  if (index < 0 || index >= markers.length) {
    return List.unmodifiable(markers);
  }
  final next = List<MomentMarker>.from(markers)..removeAt(index);
  return List.unmodifiable(next);
}

/// Bernilai `true` jika daftar memuat penanda manual atau hasil edit pengguna
/// sehingga aksi "Pindai ulang" perlu meminta konfirmasi terlebih dahulu.
bool hasManualOrEditedMarkers(
  List<MomentMarker> markers, {
  required bool hasUserEdits,
}) {
  return hasUserEdits || markers.any((m) => m.kind == MomentKind.manual);
}

int _snapTiePriority(MomentKind kind) => switch (kind) {
  MomentKind.manual => 0,
  MomentKind.scene => 1,
  MomentKind.beat => 2,
};

/// Hitung magnet *snap-to-marker* berdasarkan toleransi layar [toleranceDp].
///
/// Jika jarak waktu terhadap marker terdekat ≤ ambang toleransi yang
/// dikonversi dari `dp` ke `ms` pada [viewport] aktif, mengembalikan
/// `timestampMs` marker tersebut.
({int timestampMs, MomentMarker? snapped}) snapTimestampToMarkers({
  required int candidateMs,
  required List<MomentMarker> markers,
  required TimelineViewport viewport,
  required bool snapEnabled,
  double toleranceDp = kDefaultSnapToleranceDp,
}) {
  if (!snapEnabled ||
      markers.isEmpty ||
      viewport.totalMs <= 0 ||
      viewport.contentWidth <= 0 ||
      toleranceDp <= 0) {
    return (timestampMs: candidateMs, snapped: null);
  }

  final rawToleranceMs =
      (toleranceDp / viewport.contentWidth) * viewport.totalMs;
  final toleranceMs = rawToleranceMs.round().clamp(1, viewport.totalMs);

  MomentMarker? best;
  var bestDiff = toleranceMs + 1;
  for (final m in markers) {
    final diff = (m.timestampMs - candidateMs).abs();
    if (diff > toleranceMs) continue;
    if (diff < bestDiff ||
        (diff == bestDiff &&
            best != null &&
            _snapTiePriority(m.kind) < _snapTiePriority(best.kind))) {
      best = m;
      bestDiff = diff;
    }
  }

  if (best == null) {
    return (timestampMs: candidateMs, snapped: null);
  }
  return (timestampMs: best.timestampMs, snapped: best);
}

/// Format label ringkas jenis penanda momen (Bahasa Indonesia).
String formatMarkerKindLabel(MomentKind kind) => switch (kind) {
  MomentKind.beat => 'Beat',
  MomentKind.scene => 'Adegan',
  MomentKind.manual => 'Manual',
};

/// Format timestamp marker presisi persepuluh detik (`mm:ss.d` atau `h:mm:ss.d`).
String formatMarkerTimestamp(int ms) {
  final safeMs = ms < 0 ? 0 : ms;
  final tenths = (safeMs ~/ 100) % 10;
  final base = formatRulerTime(safeMs);
  return '$base.$tenths';
}
