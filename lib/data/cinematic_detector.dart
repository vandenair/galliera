import 'package:flutter/foundation.dart';

import 'cinematic_store.dart';
import 'clip_cutter.dart';
import 'rust_bridge.dart';

/// Satu hasil sampel analisis frame untuk deteksi otomatis segmen sinematik.
@immutable
class CinematicSample {
  const CinematicSample({required this.timeMs, required this.metrics});

  final int timeMs;
  final FrameMetrics metrics;
}

/// Detektor otomatis segmen Mode Sinematik berbasis `FrameMetrics` Rust.
abstract final class CinematicDetector {
  static const int minStepMs = 2000;
  static const int maxSamples = 24;
  static const int minSegmentMs = 1500;

  /// Kelompokkan sampel berurutan yang mengandung letterbox simetris menjadi
  /// daftar [CinematicSegment]. Mengizinkan 1 sampel non-letterbox di tengah
  /// agar segmen tidak terpotong oleh satu frame gelap/transisi.
  @visibleForTesting
  static List<CinematicSegment> buildSegmentsFromSamples({
    required String assetId,
    required int durationMs,
    required List<CinematicSample> samples,
    int stepMs = minStepMs,
  }) {
    if (durationMs <= 0 || samples.isEmpty) return const [];
    final ordered = List<CinematicSample>.from(samples)
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    final segments = <CinematicSegment>[];
    int? startMs;
    int? lastHitMs;
    double barSum = 0;
    int hitCount = 0;
    var gapCount = 0;

    void flush() {
      final s = startMs;
      final last = lastHitMs;
      if (s != null && last != null && hitCount > 0) {
        final endMs = (last + stepMs).clamp(0, durationMs);
        if (endMs - s >= minSegmentMs) {
          final avgBar = (barSum / hitCount).clamp(0.06, 0.18);
          segments.add(
            CinematicSegment(
              assetId: assetId,
              startMs: s,
              endMs: endMs,
              barPct: double.parse(avgBar.toStringAsFixed(3)),
              transitionMs: kCinematicTransitionMs,
            ),
          );
        }
      }
      startMs = null;
      lastHitMs = null;
      barSum = 0;
      hitCount = 0;
      gapCount = 0;
    }

    for (final sample in ordered) {
      final t = sample.timeMs.clamp(0, durationMs);
      if (sample.metrics.hasLetterbox) {
        if (lastHitMs != null && t - lastHitMs! > stepMs * 2) {
          flush();
        }
        startMs ??= t;
        lastHitMs = t;
        barSum += sample.metrics.symmetricBarPct;
        hitCount++;
        gapCount = 0;
      } else if (startMs != null) {
        gapCount++;
        if (gapCount > 1) {
          flush();
        }
      }
    }
    flush();
    return segments;
  }

  /// Pindai hingga [maxSamples] frame merata di video [assetId] memakai Rust
  /// `analyzeFrameBytes` dan kembalikan usulan segmen letterbox otomatis.
  static Future<List<CinematicSegment>> detect({
    required String assetId,
    required Duration duration,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final totalMs = duration.inMilliseconds;
    if (totalMs < minSegmentMs || !RustBridge.instance.isAvailable) {
      return const [];
    }

    final stepMs = (totalMs / maxSamples).ceil().clamp(minStepMs, totalMs);
    final times = <int>[];
    for (var t = 0; t < totalMs; t += stepMs) {
      times.add(t);
      if (times.length >= maxSamples) break;
    }
    if (times.isEmpty) return const [];

    final samples = <CinematicSample>[];
    for (var i = 0; i < times.length; i++) {
      if (isCancelled?.call() == true) return const [];
      final timeMs = times[i];
      final bytes = await ClipCutter.frameAt(assetId, timeMs, size: 200);
      if (isCancelled?.call() == true) return const [];
      if (bytes != null && bytes.isNotEmpty) {
        final metrics = await RustBridge.instance.analyzeFrameBytes(bytes);
        if (metrics != null) {
          samples.add(CinematicSample(timeMs: timeMs, metrics: metrics));
        }
      }
      onProgress?.call((i + 1) / times.length);
    }

    return buildSegmentsFromSamples(
      assetId: assetId,
      durationMs: totalMs,
      samples: samples,
      stepMs: stepMs,
    );
  }
}
