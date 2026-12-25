import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../editor/photo_edit_state.dart';
import 'cinematic_store.dart';
import 'clip_cutter.dart';

/// Snapshot efek tampilan dari pemutar video (`F9b-gvf` + Mode Sinematik `6A`)
/// untuk dibawa ke Editor Video (`ClipEditorPage`) dan Pembuat GIF
/// (`GifEditorPage`), serta helper pembangun filter FFmpeg (`F9c-tsf`).
@immutable
class VideoExportEffects {
  const VideoExportEffects({
    this.colorEdit,
    this.manualCinematic = false,
    this.manualBarPct = kCinematicBarPct,
    this.cinematicSegments = const [],
  });

  static const empty = VideoExportEffects();

  final PhotoEdit? colorEdit;
  final bool manualCinematic;
  final double manualBarPct;
  final List<CinematicSegment> cinematicSegments;

  bool get hasColor => colorEdit != null && colorEdit!.hasColor;
  bool get hasCinematic => manualCinematic || cinematicSegments.isNotEmpty;
  bool get hasAny => hasColor || hasCinematic;

  /// Segmen sinematik yang beririsan dengan rentang `[start, end]`.
  List<CinematicSegment> overlappingSegments(Duration start, Duration end) {
    final sMs = start.inMilliseconds;
    final eMs = end.inMilliseconds;
    if (eMs <= sMs || cinematicSegments.isEmpty) return const [];
    return [
      for (final seg in cinematicSegments)
        if (seg.endMs > sMs && seg.startMs < eMs) seg,
    ];
  }

  /// Terapkan aturan `F9c-tsf`: bila salah satu efek dibakar saat mode
  /// berada di [ClipMode.fast], otomatis beralih ke [ClipMode.precise].
  static ({ClipMode mode, bool autoSwitched}) resolveClipMode({
    required ClipMode currentMode,
    required bool burnColor,
    required bool burnCinematic,
  }) {
    if ((burnColor || burnCinematic) && currentMode == ClipMode.fast) {
      return (mode: ClipMode.precise, autoSwitched: true);
    }
    return (mode: currentMode, autoSwitched: false);
  }

  /// Bangun isi file 3D LUT `.cube` (ukuran [size]×[size]×[size]) dari matriks
  /// warna 4×5 Flutter (`ColorMatrixMath`, offset skala 0–255).
  static String buildCubeLutContent(List<double> matrix, {int size = 17}) {
    assert(matrix.length == 20);
    final buf = StringBuffer()
      ..writeln('TITLE "GallieraColor"')
      ..writeln('LUT_3D_SIZE $size')
      ..writeln('DOMAIN_MIN 0.0 0.0 0.0')
      ..writeln('DOMAIN_MAX 1.0 1.0 1.0');

    final denom = (size - 1).toDouble();
    final oR = matrix[4] / 255.0;
    final oG = matrix[9] / 255.0;
    final oB = matrix[14] / 255.0;

    for (var b = 0; b < size; b++) {
      final bIn = b / denom;
      for (var g = 0; g < size; g++) {
        final gIn = g / denom;
        for (var r = 0; r < size; r++) {
          final rIn = r / denom;
          final rOut =
              (matrix[0] * rIn + matrix[1] * gIn + matrix[2] * bIn + oR)
                  .clamp(0.0, 1.0);
          final gOut =
              (matrix[5] * rIn + matrix[6] * gIn + matrix[7] * bIn + oG)
                  .clamp(0.0, 1.0);
          final bOut =
              (matrix[10] * rIn + matrix[11] * gIn + matrix[12] * bIn + oB)
                  .clamp(0.0, 1.0);
          buf
            ..write(rOut.toStringAsFixed(6))
            ..write(' ')
            ..write(gOut.toStringAsFixed(6))
            ..write(' ')
            ..writeln(bOut.toStringAsFixed(6));
        }
      }
    }
    return buf.toString();
  }

  /// Tulis file `.cube` sementara dari [matrix] dan kembalikan path-nya.
  static Future<String> writeTempCubeLut(List<double> matrix) async {
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/luts');
    await dir.create(recursive: true);
    final file = File(
      '${dir.path}/lut_${DateTime.now().microsecondsSinceEpoch}.cube',
    );
    await file.writeAsString(buildCubeLutContent(matrix), flush: true);
    return file.path;
  }

  /// Escape path file untuk opsi filter FFmpeg (`lut3d=file='...'`).
  static String escapeFilterPath(String path) => path
      .replaceAll('\\', r'\\')
      .replaceAll(':', r'\:')
      .replaceAll("'", r"\'");

  /// Bangun filter `drawbox` konstan (untuk Mode Sinematik manual tanpa segmen).
  static String buildStaticCinematicFilter([double barPct = kCinematicBarPct]) {
    final pct = barPct.clamp(0.04, 0.25).toStringAsFixed(3);
    return 'drawbox=x=0:y=0:w=iw:h=ih*$pct:color=black:t=fill,'
        'drawbox=x=0:y=ih*(1-$pct):w=iw:h=ih*$pct:color=black:t=fill';
  }

  /// Bangun gabungan filter video FFmpeg (filter warna `lut3d` terlebih dulu,
  /// lalu `drawbox` sinematik agar bar hitam tetap `#000000` murni).
  static String? buildCombinedVideoFilter({
    String? cubeLutPath,
    required bool burnCinematic,
    List<CinematicSegment> segments = const [],
    required Duration clipStart,
    required Duration clipEnd,
    bool manualCinematic = false,
    double manualBarPct = kCinematicBarPct,
  }) {
    final parts = <String>[];

    if (cubeLutPath != null && cubeLutPath.isNotEmpty) {
      parts.add("lut3d=file='${escapeFilterPath(cubeLutPath)}'");
    }

    if (burnCinematic) {
      final segFilter = ClipCutter.buildCinematicVideoFilter(
        segments,
        clipStart,
        clipEnd,
      );
      if (segFilter != null) {
        parts.add(segFilter);
      } else if (manualCinematic) {
        parts.add(buildStaticCinematicFilter(manualBarPct));
      }
    }

    return parts.isEmpty ? null : parts.join(',');
  }
}
