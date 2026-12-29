import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Durasi minimum setiap klip atau hasil *split* di Studio Multi-Klip (`F13e-1-tsf`).
const int kStudioMinClipDurationMs = 300;

/// Batas durasi transisi antar klip (`F13e-2-tsf`).
const int kStudioMinTransitionMs = 300;
const int kStudioMaxTransitionMs = 1000;
const int kStudioDefaultTransitionMs = 500;

/// Batas faktor kecepatan klip (`0.25×` – `4.0×`).
const double kStudioMinSpeed = 0.25;
const double kStudioMaxSpeed = 4.0;

/// Gaya transisi keluar menuju klip berikutnya (`F13e-2-tsf`).
enum StudioTransitionType {
  none('Potong langsung', null),
  crossfade('Silang halus', 'fade'),
  fadeBlack('Pudar hitam', 'fadeblack'),
  fadeWhite('Pudar putih', 'fadewhite'),
  slideLeft('Geser', 'slideleft');

  const StudioTransitionType(this.label, this.ffmpegXfadeName);

  final String label;

  /// Nama transisi pada filter `xfade` FFmpeg; `null` untuk potong langsung.
  final String? ffmpegXfadeName;

  static StudioTransitionType fromName(String? raw) => values.firstWhere(
    (e) => e.name == raw,
    orElse: () => StudioTransitionType.none,
  );
}

/// Mode pengaturan kecepatan klip (`F13e-2-tsf`).
enum StudioSpeedMode {
  constant('Normal'),
  curve('Kurva');

  const StudioSpeedMode(this.label);

  final String label;

  static StudioSpeedMode fromName(String? raw) => values.firstWhere(
    (e) => e.name == raw,
    orElse: () => StudioSpeedMode.constant,
  );
}

/// Satu titik kontrol *Speed Curve* (`tNorm` di `[0..1]`, `speed` di `[0.25..4.0]`).
@immutable
class StudioSpeedPoint {
  const StudioSpeedPoint(this.tNorm, this.speed);

  final double tNorm;
  final double speed;

  StudioSpeedPoint clamped() => StudioSpeedPoint(
    tNorm.clamp(0.0, 1.0).toDouble(),
    speed.clamp(kStudioMinSpeed, kStudioMaxSpeed).toDouble(),
  );

  Map<String, Object?> toJson() => {'t': tNorm, 's': speed};

  factory StudioSpeedPoint.fromJson(Map<Object?, Object?> json) =>
      StudioSpeedPoint(
        ((json['t'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0),
        ((json['s'] as num?)?.toDouble() ?? 1.0).clamp(
          kStudioMinSpeed,
          kStudioMaxSpeed,
        ),
      );

  @override
  bool operator ==(Object other) =>
      other is StudioSpeedPoint &&
      (other.tNorm - tNorm).abs() < 1e-4 &&
      (other.speed - speed).abs() < 1e-4;

  @override
  int get hashCode =>
      Object.hash(tNorm.toStringAsFixed(3), speed.toStringAsFixed(3));
}

/// Preset *Speed Curve* siap pakai (`F13e-2-tsf`).
@immutable
class StudioSpeedPreset {
  const StudioSpeedPreset({
    required this.id,
    required this.label,
    required this.points,
  });

  final String id;
  final String label;
  final List<StudioSpeedPoint> points;

  static const StudioSpeedPreset normal = StudioSpeedPreset(
    id: 'normal',
    label: 'Normal',
    points: [
      StudioSpeedPoint(0.0, 1.0),
      StudioSpeedPoint(0.25, 1.0),
      StudioSpeedPoint(0.5, 1.0),
      StudioSpeedPoint(0.75, 1.0),
      StudioSpeedPoint(1.0, 1.0),
    ],
  );

  static const StudioSpeedPreset montage = StudioSpeedPreset(
    id: 'montage',
    label: 'Montase',
    points: [
      StudioSpeedPoint(0.0, 1.2),
      StudioSpeedPoint(0.25, 2.2),
      StudioSpeedPoint(0.5, 0.6),
      StudioSpeedPoint(0.75, 2.0),
      StudioSpeedPoint(1.0, 1.0),
    ],
  );

  static const StudioSpeedPreset hero = StudioSpeedPreset(
    id: 'hero',
    label: 'Hero',
    points: [
      StudioSpeedPoint(0.0, 2.4),
      StudioSpeedPoint(0.25, 0.5),
      StudioSpeedPoint(0.5, 0.4),
      StudioSpeedPoint(0.75, 0.6),
      StudioSpeedPoint(1.0, 2.4),
    ],
  );

  static const StudioSpeedPreset bullet = StudioSpeedPreset(
    id: 'bullet',
    label: 'Bullet',
    points: [
      StudioSpeedPoint(0.0, 3.0),
      StudioSpeedPoint(0.25, 0.6),
      StudioSpeedPoint(0.5, 0.5),
      StudioSpeedPoint(0.75, 1.5),
      StudioSpeedPoint(1.0, 3.0),
    ],
  );

  static const StudioSpeedPreset flashIn = StudioSpeedPreset(
    id: 'flashIn',
    label: 'Flash In',
    points: [
      StudioSpeedPoint(0.0, 3.2),
      StudioSpeedPoint(0.25, 1.8),
      StudioSpeedPoint(0.5, 1.0),
      StudioSpeedPoint(0.75, 1.0),
      StudioSpeedPoint(1.0, 1.0),
    ],
  );

  static const StudioSpeedPreset flashOut = StudioSpeedPreset(
    id: 'flashOut',
    label: 'Flash Out',
    points: [
      StudioSpeedPoint(0.0, 1.0),
      StudioSpeedPoint(0.25, 1.0),
      StudioSpeedPoint(0.5, 1.0),
      StudioSpeedPoint(0.75, 1.8),
      StudioSpeedPoint(1.0, 3.2),
    ],
  );

  static const List<StudioSpeedPreset> all = [
    normal,
    montage,
    hero,
    bullet,
    flashIn,
    flashOut,
  ];
}

/// Rasio kanvas proyek Studio Multi-Klip.
enum StudioAspectRatio {
  original('Asli', null),
  r9x16('9:16', 9 / 16),
  r16x9('16:9', 16 / 9),
  square('1:1', 1.0),
  r4x5('4:5', 4 / 5);

  const StudioAspectRatio(this.label, this.ratio);

  final String label;
  final double? ratio;

  static StudioAspectRatio fromName(String? raw) => values.firstWhere(
    (e) => e.name == raw,
    orElse: () => StudioAspectRatio.original,
  );
}

List<StudioSpeedPoint> normalizeSpeedCurve(List<StudioSpeedPoint> raw) {
  if (raw.isEmpty) return StudioSpeedPreset.normal.points;
  final sorted = [for (final p in raw) p.clamped()]
    ..sort((a, b) => a.tNorm.compareTo(b.tNorm));
  // Hilangkan duplikat tNorm berdekatan sambil menjaga titik terakhir.
  final dedup = <StudioSpeedPoint>[];
  for (final p in sorted) {
    if (dedup.isNotEmpty && (p.tNorm - dedup.last.tNorm).abs() < 1e-4) {
      dedup[dedup.length - 1] = p;
    } else {
      dedup.add(p);
    }
  }
  if (dedup.first.tNorm > 1e-4) {
    dedup.insert(0, StudioSpeedPoint(0.0, dedup.first.speed));
  } else {
    dedup[0] = StudioSpeedPoint(0.0, dedup.first.speed);
  }
  if (dedup.last.tNorm < 1.0 - 1e-4) {
    dedup.add(StudioSpeedPoint(1.0, dedup.last.speed));
  } else {
    dedup[dedup.length - 1] = StudioSpeedPoint(1.0, dedup.last.speed);
  }
  return List.unmodifiable(dedup);
}

double _interpolateCurveSpeed(List<StudioSpeedPoint> curve, double tNorm) {
  final t = tNorm.clamp(0.0, 1.0);
  if (curve.isEmpty) return 1.0;
  if (t <= curve.first.tNorm) return curve.first.speed;
  if (t >= curve.last.tNorm) return curve.last.speed;
  for (var i = 0; i < curve.length - 1; i++) {
    final a = curve[i];
    final b = curve[i + 1];
    if (t <= b.tNorm) {
      final dt = b.tNorm - a.tNorm;
      if (dt < 1e-6) return b.speed;
      final u = ((t - a.tNorm) / dt).clamp(0.0, 1.0);
      return a.speed + u * (b.speed - a.speed);
    }
  }
  return curve.last.speed;
}

double _segmentOutputMs(
  double sourceMs,
  double dt,
  double vA,
  double vB, {
  double uEnd = 1.0,
}) {
  if (sourceMs <= 0 || dt <= 0 || uEnd <= 0) return 0.0;
  final dv = vB - vA;
  if (dv.abs() < 1e-4) {
    return (sourceMs * dt * uEnd) / vA;
  }
  final vEnd = vA + uEnd * dv;
  return sourceMs * dt * math.log(vEnd / vA) / dv;
}

double _segmentInverseU(
  double sourceMs,
  double dt,
  double vA,
  double vB,
  double deltaOutMs,
  double segTotalOutMs,
) {
  if (segTotalOutMs <= 1e-6 || deltaOutMs <= 0) return 0.0;
  if (deltaOutMs >= segTotalOutMs) return 1.0;
  final dv = vB - vA;
  if (dv.abs() < 1e-4) {
    return (deltaOutMs / segTotalOutMs).clamp(0.0, 1.0);
  }
  final vTarget = vA * math.exp(deltaOutMs * dv / (sourceMs * dt));
  return ((vTarget - vA) / dv).clamp(0.0, 1.0);
}

/// Satu segmen klip pada timeline Studio Multi-Klip.
///
/// Mendukung transisi keluar & *speed curve* (`F13e-2-tsf`) serta menjaga
/// kompatibilitas penuh dengan draf JSON `F13e-1-tsf`.
@immutable
class StudioClipItem {
  const StudioClipItem({
    required this.id,
    required this.assetId,
    required this.path,
    required this.sourceDurationMs,
    required this.trimStartMs,
    required this.trimEndMs,
    this.hasAudio = true,
    this.title,
    this.speed = 1.0,
    this.speedMode = StudioSpeedMode.constant,
    this.speedCurve = const [],
    this.transitionType = 'none',
    this.transitionDurationMs = 0,
    this.volume = 1.0,
  });

  final String id;
  final String assetId;
  final String path;
  final int sourceDurationMs;
  final int trimStartMs;
  final int trimEndMs;
  final bool hasAudio;
  final String? title;

  // Kecepatan & transisi (F13e-2-tsf).
  final double speed;
  final StudioSpeedMode speedMode;
  final List<StudioSpeedPoint> speedCurve;
  final String transitionType;
  final int transitionDurationMs;

  // Slot ekstensi netral untuk F13e-3-tsf.
  final double volume;

  int get trimmedDurationMs {
    final safeMax = sourceDurationMs < 0 ? 0 : sourceDurationMs;
    final start = trimStartMs.clamp(0, safeMax);
    final end = trimEndMs.clamp(start, safeMax);
    return end - start;
  }

  StudioTransitionType get transition =>
      StudioTransitionType.fromName(transitionType);

  List<StudioSpeedPoint> get normalizedCurve => normalizeSpeedCurve(speedCurve);

  bool get hasCustomSpeed {
    if (speedMode == StudioSpeedMode.curve) {
      return normalizedCurve.any((p) => (p.speed - 1.0).abs() > 1e-3);
    }
    return (speed.clamp(kStudioMinSpeed, kStudioMaxSpeed) - 1.0).abs() > 1e-3;
  }

  /// Durasi hasil pemutaran setelah menerapkan kecepatan / *speed curve*.
  int get effectiveDurationMs {
    final src = trimmedDurationMs;
    if (src <= 0) return 0;
    if (speedMode == StudioSpeedMode.constant) {
      final safeSpeed = speed.clamp(kStudioMinSpeed, kStudioMaxSpeed);
      return math.max(1, (src / safeSpeed).round());
    }
    final curve = normalizedCurve;
    var total = 0.0;
    for (var i = 0; i < curve.length - 1; i++) {
      final a = curve[i];
      final b = curve[i + 1];
      total += _segmentOutputMs(
        src.toDouble(),
        b.tNorm - a.tNorm,
        a.speed,
        b.speed,
      );
    }
    return math.max(1, total.round());
  }

  /// Konversi offset waktu sumber `[0..trimmedDurationMs]` ke offset efektif
  /// `[0..effectiveDurationMs]`.
  int sourceOffsetToEffectiveMs(int sourceOffsetMs) {
    final src = trimmedDurationMs;
    if (src <= 0) return 0;
    final clamped = sourceOffsetMs.clamp(0, src);
    if (clamped == 0) return 0;
    final eff = effectiveDurationMs;
    if (clamped == src) return eff;
    if (speedMode == StudioSpeedMode.constant) {
      final safeSpeed = speed.clamp(kStudioMinSpeed, kStudioMaxSpeed);
      return (clamped / safeSpeed).round().clamp(0, eff);
    }
    final tTarget = clamped / src;
    final curve = normalizedCurve;
    var acc = 0.0;
    for (var i = 0; i < curve.length - 1; i++) {
      final a = curve[i];
      final b = curve[i + 1];
      final dt = b.tNorm - a.tNorm;
      if (dt < 1e-6) continue;
      if (tTarget >= b.tNorm) {
        acc += _segmentOutputMs(src.toDouble(), dt, a.speed, b.speed);
      } else {
        final u = ((tTarget - a.tNorm) / dt).clamp(0.0, 1.0);
        acc += _segmentOutputMs(src.toDouble(), dt, a.speed, b.speed, uEnd: u);
        break;
      }
    }
    return acc.round().clamp(0, eff);
  }

  /// Konversi offset efektif `[0..effectiveDurationMs]` ke offset sumber
  /// `[0..trimmedDurationMs]`.
  int effectiveOffsetToSourceMs(int effectiveOffsetMs) {
    final src = trimmedDurationMs;
    final eff = effectiveDurationMs;
    if (src <= 0 || eff <= 0) return 0;
    final clamped = effectiveOffsetMs.clamp(0, eff);
    if (clamped == 0) return 0;
    if (clamped == eff) return src;
    if (speedMode == StudioSpeedMode.constant) {
      final safeSpeed = speed.clamp(kStudioMinSpeed, kStudioMaxSpeed);
      return (clamped * safeSpeed).round().clamp(0, src);
    }
    final curve = normalizedCurve;
    var remaining = clamped.toDouble();
    for (var i = 0; i < curve.length - 1; i++) {
      final a = curve[i];
      final b = curve[i + 1];
      final dt = b.tNorm - a.tNorm;
      if (dt < 1e-6) continue;
      final segOut = _segmentOutputMs(src.toDouble(), dt, a.speed, b.speed);
      if (remaining <= segOut || i == curve.length - 2) {
        final u = _segmentInverseU(
          src.toDouble(),
          dt,
          a.speed,
          b.speed,
          remaining,
          segOut,
        );
        final tNorm = (a.tNorm + u * dt).clamp(0.0, 1.0);
        return (tNorm * src).round().clamp(0, src);
      }
      remaining -= segOut;
    }
    return src;
  }

  /// Kecepatan instan pada posisi waktu sumber `[trimStartMs..trimEndMs]`.
  double speedAtSourceMs(int sourceLocalMs) {
    final safeSpeed = speed.clamp(kStudioMinSpeed, kStudioMaxSpeed).toDouble();
    if (speedMode == StudioSpeedMode.constant) return safeSpeed;
    final src = trimmedDurationMs;
    if (src <= 0) return safeSpeed;
    final tNorm = ((sourceLocalMs - trimStartMs) / src).clamp(0.0, 1.0);
    return _interpolateCurveSpeed(
      normalizedCurve,
      tNorm,
    ).clamp(kStudioMinSpeed, kStudioMaxSpeed).toDouble();
  }

  /// Belah *speed curve* di proporsi `uSplit ∈ (0, 1)` lalu normalisasi ulang
  /// sumbu `tNorm` kedua sisi ke `[0.0..1.0]`.
  ({List<StudioSpeedPoint> left, List<StudioSpeedPoint> right}) splitCurveAt(
    double uSplit,
  ) {
    final curve = normalizedCurve;
    final u = uSplit.clamp(0.01, 0.99);
    final vSplit = _interpolateCurveSpeed(curve, u);
    final leftRaw = <StudioSpeedPoint>[
      for (final p in curve)
        if (p.tNorm < u - 1e-4) StudioSpeedPoint(p.tNorm / u, p.speed),
      StudioSpeedPoint(1.0, vSplit),
    ];
    final rightLen = 1.0 - u;
    final rightRaw = <StudioSpeedPoint>[
      StudioSpeedPoint(0.0, vSplit),
      for (final p in curve)
        if (p.tNorm > u + 1e-4)
          StudioSpeedPoint((p.tNorm - u) / rightLen, p.speed),
    ];
    return (
      left: normalizeSpeedCurve(leftRaw),
      right: normalizeSpeedCurve(rightRaw),
    );
  }

  StudioClipItem copyWith({
    String? id,
    String? assetId,
    String? path,
    int? sourceDurationMs,
    int? trimStartMs,
    int? trimEndMs,
    bool? hasAudio,
    String? title,
    double? speed,
    StudioSpeedMode? speedMode,
    List<StudioSpeedPoint>? speedCurve,
    String? transitionType,
    int? transitionDurationMs,
    double? volume,
  }) => StudioClipItem(
    id: id ?? this.id,
    assetId: assetId ?? this.assetId,
    path: path ?? this.path,
    sourceDurationMs: sourceDurationMs ?? this.sourceDurationMs,
    trimStartMs: trimStartMs ?? this.trimStartMs,
    trimEndMs: trimEndMs ?? this.trimEndMs,
    hasAudio: hasAudio ?? this.hasAudio,
    title: title ?? this.title,
    speed: speed ?? this.speed,
    speedMode: speedMode ?? this.speedMode,
    speedCurve: speedCurve ?? this.speedCurve,
    transitionType: transitionType ?? this.transitionType,
    transitionDurationMs: transitionDurationMs ?? this.transitionDurationMs,
    volume: volume ?? this.volume,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'assetId': assetId,
    'path': path,
    'sourceDurationMs': sourceDurationMs,
    'trimStartMs': trimStartMs,
    'trimEndMs': trimEndMs,
    'hasAudio': hasAudio,
    if (title != null) 'title': title,
    'speed': speed,
    'speedMode': speedMode.name,
    if (speedCurve.isNotEmpty)
      'speedCurve': [for (final p in speedCurve) p.toJson()],
    'transitionType': transitionType,
    'transitionDurationMs': transitionDurationMs,
    'volume': volume,
  };

  factory StudioClipItem.fromJson(Map<String, Object?> json) {
    final srcDur = ((json['sourceDurationMs'] as num?)?.toInt() ?? 0).clamp(
      0,
      1 << 30,
    );
    final start = ((json['trimStartMs'] as num?)?.toInt() ?? 0).clamp(
      0,
      srcDur,
    );
    final end = ((json['trimEndMs'] as num?)?.toInt() ?? srcDur).clamp(
      start,
      srcDur,
    );
    final rawCurve = json['speedCurve'];
    final curve = <StudioSpeedPoint>[
      if (rawCurve is List)
        for (final item in rawCurve)
          if (item is Map<Object?, Object?>) StudioSpeedPoint.fromJson(item),
    ];
    return StudioClipItem(
      id: (json['id'] as String?) ?? '',
      assetId: (json['assetId'] as String?) ?? '',
      path: (json['path'] as String?) ?? '',
      sourceDurationMs: srcDur,
      trimStartMs: start,
      trimEndMs: end,
      hasAudio: (json['hasAudio'] as bool?) ?? true,
      title: json['title'] as String?,
      speed: ((json['speed'] as num?)?.toDouble() ?? 1.0).clamp(
        kStudioMinSpeed,
        kStudioMaxSpeed,
      ),
      speedMode: StudioSpeedMode.fromName(json['speedMode'] as String?),
      speedCurve: List.unmodifiable(curve),
      transitionType: (json['transitionType'] as String?) ?? 'none',
      transitionDurationMs:
          ((json['transitionDurationMs'] as num?)?.toInt() ?? 0).clamp(0, 5000),
      volume: ((json['volume'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 2.0),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StudioClipItem &&
      other.id == id &&
      other.assetId == assetId &&
      other.path == path &&
      other.sourceDurationMs == sourceDurationMs &&
      other.trimStartMs == trimStartMs &&
      other.trimEndMs == trimEndMs &&
      other.hasAudio == hasAudio &&
      other.title == title &&
      (other.speed - speed).abs() < 1e-4 &&
      other.speedMode == speedMode &&
      listEquals(other.speedCurve, speedCurve) &&
      other.transitionType == transitionType &&
      other.transitionDurationMs == transitionDurationMs &&
      (other.volume - volume).abs() < 1e-4;

  @override
  int get hashCode => Object.hash(
    id,
    assetId,
    path,
    sourceDurationMs,
    trimStartMs,
    trimEndMs,
    hasAudio,
    title,
    speed.toStringAsFixed(3),
    speedMode,
    Object.hashAll(speedCurve),
    transitionType,
    transitionDurationMs,
    volume.toStringAsFixed(3),
  );
}

/// Model draf proyek **Studio Multi-Klip** (`F13e-1-tsf`, JSON lokal v1).
@immutable
class StudioProject {
  const StudioProject({
    required this.id,
    required this.name,
    this.aspectRatio = StudioAspectRatio.original,
    required this.updatedAtMs,
    this.clips = const [],
  });

  static const int schemaVersion = 1;

  final String id;
  final String name;
  final StudioAspectRatio aspectRatio;
  final int updatedAtMs;
  final List<StudioClipItem> clips;

  /// Batas maksimal durasi transisi antara klip [index] dan `[index + 1]`.
  int maxTransitionMs(int index) {
    if (index < 0 || index >= clips.length - 1) return 0;
    final shortest = math.min(
      clips[index].effectiveDurationMs,
      clips[index + 1].effectiveDurationMs,
    );
    final allowed = (shortest * 0.4).floor();
    return math.min(kStudioMaxTransitionMs, allowed);
  }

  /// Durasi transisi efektif (setelah *guard clamp* `≤ 40%` durasi efektif
  /// terpendek dari pasangan klip bertetangga).
  int effectiveTransitionMs(int index) {
    if (index < 0 || index >= clips.length - 1) return 0;
    if (clips[index].transition == StudioTransitionType.none) return 0;
    final maxAllowed = maxTransitionMs(index);
    if (maxAllowed < 100) return 0;
    final requested = clips[index].transitionDurationMs > 0
        ? clips[index].transitionDurationMs
        : kStudioDefaultTransitionMs;
    return requested.clamp(100, maxAllowed);
  }

  bool get hasAnyTransition {
    for (var i = 0; i < clips.length - 1; i++) {
      if (effectiveTransitionMs(i) > 0) return true;
    }
    return false;
  }

  bool get hasAnySpeedEffect => clips.any((c) => c.hasCustomSpeed);

  /// Awal posisi global (ms) dari klip di indeks [clipIndex] dengan
  /// memperhitungkan durasi efektif & *overlap* transisi.
  int clipStartGlobalMs(int clipIndex) {
    if (clips.isEmpty) return 0;
    final safeIdx = clipIndex.clamp(0, clips.length - 1);
    var cursor = 0;
    for (var i = 0; i < safeIdx; i++) {
      cursor += clips[i].effectiveDurationMs - effectiveTransitionMs(i);
    }
    return cursor;
  }

  /// Durasi total proyek (ms) setelah kecepatan & *overlap* transisi.
  int get totalDurationMs {
    if (clips.isEmpty) return 0;
    return clipStartGlobalMs(clips.length - 1) + clips.last.effectiveDurationMs;
  }

  /// Pemetaan posisi global proyek (ms) ke `(clipIndex, localMs)` pada media
  /// sumber klip terkait. Mengembalikan `null` jika proyek kosong.
  ({int clipIndex, int localMs})? mapGlobalToClip(int globalMs) {
    if (clips.isEmpty) return null;
    final clamped = globalMs.clamp(0, totalDurationMs);
    for (var i = 0; i < clips.length; i++) {
      final start = clipStartGlobalMs(i);
      final isLast = i == clips.length - 1;
      final nextStart = isLast ? totalDurationMs : clipStartGlobalMs(i + 1);
      if (clamped < nextStart || isLast) {
        final effOffset = (clamped - start).clamp(
          0,
          clips[i].effectiveDurationMs,
        );
        final srcOffset = clips[i].effectiveOffsetToSourceMs(effOffset);
        return (clipIndex: i, localMs: clips[i].trimStartMs + srcOffset);
      }
    }
    final last = clips.last;
    return (clipIndex: clips.length - 1, localMs: last.trimEndMs);
  }

  /// Pemetaan `(clipIndex, localMs)` sumber ke posisi global proyek (ms).
  int mapClipToGlobal(int clipIndex, int localMs) {
    if (clips.isEmpty) return 0;
    final safeIdx = clipIndex.clamp(0, clips.length - 1);
    final target = clips[safeIdx];
    final clampedLocal = localMs.clamp(target.trimStartMs, target.trimEndMs);
    final effOffset = target.sourceOffsetToEffectiveMs(
      clampedLocal - target.trimStartMs,
    );
    return (clipStartGlobalMs(safeIdx) + effOffset).clamp(0, totalDurationMs);
  }

  StudioProject _touch({
    String? name,
    StudioAspectRatio? aspectRatio,
    List<StudioClipItem>? clips,
    int? updatedAtMs,
  }) => StudioProject(
    id: id,
    name: name ?? this.name,
    aspectRatio: aspectRatio ?? this.aspectRatio,
    updatedAtMs: updatedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    clips: clips ?? this.clips,
  );

  StudioProject withName(String nextName) =>
      _touch(name: nextName.trim().isEmpty ? name : nextName.trim());

  StudioProject withAspectRatio(StudioAspectRatio next) =>
      next == aspectRatio ? this : _touch(aspectRatio: next);

  StudioProject withClipsAdded(List<StudioClipItem> added) {
    if (added.isEmpty) return this;
    return _touch(clips: List.unmodifiable([...clips, ...added]));
  }

  /// Ubah gaya & durasi transisi keluar pada klip [index].
  StudioProject withClipTransition(
    int index, {
    required StudioTransitionType type,
    required int durationMs,
  }) {
    if (index < 0 || index >= clips.length - 1) return this;
    final nextDur = type == StudioTransitionType.none
        ? 0
        : durationMs.clamp(kStudioMinTransitionMs, kStudioMaxTransitionMs);
    final prev = clips[index];
    if (prev.transitionType == type.name &&
        prev.transitionDurationMs == nextDur) {
      return this;
    }
    final nextClips = List<StudioClipItem>.from(clips);
    nextClips[index] = prev.copyWith(
      transitionType: type.name,
      transitionDurationMs: nextDur,
    );
    return _touch(clips: List.unmodifiable(nextClips));
  }

  /// Terapkan gaya & durasi transisi yang sama ke semua sambungan antar klip.
  StudioProject withAllTransitions({
    required StudioTransitionType type,
    required int durationMs,
  }) {
    if (clips.length < 2) return this;
    final nextDur = type == StudioTransitionType.none
        ? 0
        : durationMs.clamp(kStudioMinTransitionMs, kStudioMaxTransitionMs);
    final nextClips = List<StudioClipItem>.from(clips);
    var changed = false;
    for (var i = 0; i < nextClips.length - 1; i++) {
      final c = nextClips[i];
      if (c.transitionType != type.name || c.transitionDurationMs != nextDur) {
        nextClips[i] = c.copyWith(
          transitionType: type.name,
          transitionDurationMs: nextDur,
        );
        changed = true;
      }
    }
    return changed ? _touch(clips: List.unmodifiable(nextClips)) : this;
  }

  /// Ubah kecepatan konstan atau *speed curve* pada klip [index].
  StudioProject withClipSpeed(
    int index, {
    required StudioSpeedMode mode,
    double? speed,
    List<StudioSpeedPoint>? curve,
  }) {
    if (index < 0 || index >= clips.length) return this;
    final prev = clips[index];
    final nextSpeed = (speed ?? prev.speed).clamp(
      kStudioMinSpeed,
      kStudioMaxSpeed,
    );
    final nextCurve = mode == StudioSpeedMode.curve
        ? normalizeSpeedCurve(curve ?? prev.speedCurve)
        : prev.speedCurve;
    final updated = prev.copyWith(
      speedMode: mode,
      speed: nextSpeed.toDouble(),
      speedCurve: List.unmodifiable(nextCurve),
    );
    if (updated == prev) return this;
    final nextClips = List<StudioClipItem>.from(clips);
    nextClips[index] = updated;
    return _touch(clips: List.unmodifiable(nextClips));
  }

  /// Ubah batas *trim* klip pada [index], menjamin `[0, sourceDurationMs]` dan
  /// sisa panjang minimal [minClipDurationMs].
  StudioProject withClipTrimmed(
    int index, {
    int? startMs,
    int? endMs,
    int minClipDurationMs = kStudioMinClipDurationMs,
  }) {
    if (index < 0 || index >= clips.length) return this;
    final clip = clips[index];
    final maxDur = clip.sourceDurationMs;
    final minLen = maxDur < minClipDurationMs ? maxDur : minClipDurationMs;

    var nextStart = (startMs ?? clip.trimStartMs).clamp(0, maxDur);
    var nextEnd = (endMs ?? clip.trimEndMs).clamp(0, maxDur);

    if (startMs != null && endMs == null) {
      final maxStart = (nextEnd - minLen).clamp(0, maxDur);
      nextStart = nextStart.clamp(0, maxStart);
    } else if (endMs != null && startMs == null) {
      final minEnd = (nextStart + minLen).clamp(0, maxDur);
      nextEnd = nextEnd.clamp(minEnd, maxDur);
    } else if (nextEnd - nextStart < minLen) {
      nextEnd = (nextStart + minLen).clamp(0, maxDur);
      if (nextEnd - nextStart < minLen) {
        nextStart = (nextEnd - minLen).clamp(0, maxDur);
      }
    }

    if (nextStart == clip.trimStartMs && nextEnd == clip.trimEndMs) return this;
    final nextClips = List<StudioClipItem>.from(clips);
    nextClips[index] = clip.copyWith(
      trimStartMs: nextStart,
      trimEndMs: nextEnd,
    );
    return _touch(clips: List.unmodifiable(nextClips));
  }

  /// Belah klip di posisi global [globalMs]. Mengembalikan `null` jika titik
  /// potong berada terlalu dekat dengan tepi (`< minClipDurationMs`).
  ///
  /// Kecepatan & sub-*speed curve* diwariskan ke kedua segmen hasil belahan;
  /// transisi keluar asli dipertahankan pada segmen kanan.
  StudioProject? splitAtGlobalMs(
    int globalMs, {
    required String newClipId,
    int minClipDurationMs = kStudioMinClipDurationMs,
  }) {
    final mapped = mapGlobalToClip(globalMs);
    if (mapped == null) return null;
    final clip = clips[mapped.clipIndex];
    final local = mapped.localMs;
    final leftLen = local - clip.trimStartMs;
    final rightLen = clip.trimEndMs - local;
    if (leftLen < minClipDurationMs || rightLen < minClipDurationMs) {
      return null;
    }

    List<StudioSpeedPoint> leftCurve = clip.speedCurve;
    List<StudioSpeedPoint> rightCurve = clip.speedCurve;
    if (clip.speedMode == StudioSpeedMode.curve) {
      final uSplit = leftLen / clip.trimmedDurationMs;
      final split = clip.splitCurveAt(uSplit);
      leftCurve = split.left;
      rightCurve = split.right;
    }

    final firstHalf = clip.copyWith(
      trimEndMs: local,
      speedCurve: List.unmodifiable(leftCurve),
      transitionType: StudioTransitionType.none.name,
      transitionDurationMs: 0,
    );
    final secondHalf = clip.copyWith(
      id: newClipId,
      trimStartMs: local,
      speedCurve: List.unmodifiable(rightCurve),
    );
    final nextClips = List<StudioClipItem>.from(clips)
      ..replaceRange(mapped.clipIndex, mapped.clipIndex + 1, [
        firstHalf,
        secondHalf,
      ]);
    return _touch(clips: List.unmodifiable(nextClips));
  }

  /// Hapus klip pada [index] dan otomatis *ripple* menutup celah.
  StudioProject withClipDeleted(int index) {
    if (index < 0 || index >= clips.length) return this;
    final nextClips = List<StudioClipItem>.from(clips)..removeAt(index);
    return _touch(clips: List.unmodifiable(nextClips));
  }

  /// Gandakan klip pada [index] tepat setelah posisinya.
  StudioProject withClipDuplicated(int index, {required String newClipId}) {
    if (index < 0 || index >= clips.length) return this;
    final copy = clips[index].copyWith(id: newClipId);
    final nextClips = List<StudioClipItem>.from(clips)..insert(index + 1, copy);
    return _touch(clips: List.unmodifiable(nextClips));
  }

  /// Ubah urutan klip mengikuti kontrak `ReorderableListView` Flutter.
  StudioProject withClipReordered(int oldIndex, int newIndex) {
    if (oldIndex < 0 ||
        oldIndex >= clips.length ||
        newIndex < 0 ||
        newIndex > clips.length) {
      return this;
    }
    var target = newIndex;
    if (oldIndex < target) target -= 1;
    if (target == oldIndex) return this;
    final nextClips = List<StudioClipItem>.from(clips);
    final item = nextClips.removeAt(oldIndex);
    nextClips.insert(target, item);
    return _touch(clips: List.unmodifiable(nextClips));
  }

  Map<String, Object?> toJson() => {
    'version': schemaVersion,
    'id': id,
    'name': name,
    'aspectRatio': aspectRatio.name,
    'updatedAtMs': updatedAtMs,
    'clips': [for (final c in clips) c.toJson()],
  };

  factory StudioProject.fromJson(Map<String, Object?> json) {
    final rawClips = json['clips'];
    final clips = <StudioClipItem>[
      if (rawClips is List)
        for (final item in rawClips)
          if (item is Map<Object?, Object?>)
            StudioClipItem.fromJson({
              for (final e in item.entries)
                if (e.key is String) e.key as String: e.value,
            }),
    ];
    return StudioProject(
      id: (json['id'] as String?) ?? '',
      name: ((json['name'] as String?) ?? '').trim().isEmpty
          ? 'Proyek tanpa judul'
          : (json['name'] as String).trim(),
      aspectRatio: StudioAspectRatio.fromName(json['aspectRatio'] as String?),
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      clips: List.unmodifiable(clips),
    );
  }

  String encodeJson() => jsonEncode(toJson());

  static StudioProject? decodeJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<Object?, Object?>) return null;
      final normalized = <String, Object?>{
        for (final e in decoded.entries)
          if (e.key is String) e.key as String: e.value,
      };
      final project = StudioProject.fromJson(normalized);
      return project.id.isEmpty ? null : project;
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is StudioProject &&
      other.id == id &&
      other.name == name &&
      other.aspectRatio == aspectRatio &&
      listEquals(other.clips, clips);

  @override
  int get hashCode => Object.hash(id, name, aspectRatio, Object.hashAll(clips));
}

/// Riwayat *undo/redo* proyek Studio Multi-Klip (batas **50 langkah**).
class StudioProjectHistory extends ChangeNotifier {
  StudioProjectHistory(StudioProject initial) : _states = [initial];

  static const int maxHistory = 50;

  final List<StudioProject> _states;
  int _index = 0;
  StudioProject? _live;

  StudioProject get current => _live ?? _states[_index];
  bool get canUndo => _index > 0;
  bool get canRedo => _index < _states.length - 1;

  void preview(StudioProject next) {
    _live = next;
    notifyListeners();
  }

  /// Batalkan pratinjau sementara (mis. saat gestur drag *trim* dibatalkan).
  void cancelPreview() {
    if (_live == null) return;
    _live = null;
    notifyListeners();
  }

  void commit(StudioProject next) {
    _live = null;
    if (next == _states[_index]) {
      notifyListeners();
      return;
    }
    _states
      ..removeRange(_index + 1, _states.length)
      ..add(next);
    if (_states.length > maxHistory) {
      _states.removeRange(0, _states.length - maxHistory);
    }
    _index = _states.length - 1;
    notifyListeners();
  }

  void undo() {
    if (!canUndo) return;
    _live = null;
    _index--;
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    _live = null;
    _index++;
    notifyListeners();
  }
}
