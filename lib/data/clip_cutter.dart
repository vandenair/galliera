import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../editor/photo_edit_state.dart';
import 'cinematic_store.dart';
import 'video_export_effects.dart';

/// Mode simpan Potong klip (Fase 5b).
enum ClipMode {
  /// Tepat di frame yang dipilih: Media3 Transformer (encoder hardware,
  /// resolusi & fps sama). Cadangan bila gagal: FFmpeg x264.
  precise,

  /// Tanpa render (salin stream); awal menempel ke keyframe sebelumnya.
  fast,
}

/// Pekerjaan potong klip dibatalkan pengguna.
class ClipCancelled implements Exception {
  const ClipCancelled();
}

class ClipCutException implements Exception {
  const ClipCutException(this.message);

  final String message;

  @override
  String toString() => 'ClipCutException: $message';
}

/// Satu pekerjaan potong. [result] = path MP4 sementara (pemanggil yang
/// menyimpan ke galeri lalu menghapusnya); error [ClipCancelled] /
/// [ClipCutException].
class ClipJob {
  ClipJob._(this._progress);

  final ValueNotifier<double?> _progress;
  late final Future<String> result;
  bool _cancelled = false;
  bool _nativeRunning = false;
  int? _ffmpegSession;

  /// 0..1, atau null bila belum/tidak bisa diukur.
  ValueListenable<double?> get progress => _progress;

  Future<void> cancel() async {
    if (_cancelled) return;
    _cancelled = true;
    if (_nativeRunning) {
      try {
        await ClipCutter._channel.invokeMethod<void>('cancel');
      } on PlatformException catch (_) {}
    }
    final session = _ffmpegSession;
    if (session != null) await FFmpegKit.cancel(session);
  }
}

/// Potong klip video + strip frame trimmer (channel `galliera/clip_cutter`
/// untuk Media3, FFmpeg untuk mode Cepat dan cadangan).
abstract final class ClipCutter {
  static const _channel = MethodChannel('galliera/clip_cutter');

  /// [count] frame JPEG kecil merata sepanjang video (muat dalam kotak
  /// [size] px). Kosong bila gagal.
  static Future<List<Uint8List>> frames(
    String assetId, {
    int count = 12,
    int size = 240,
  }) async {
    try {
      final raw = await _channel.invokeListMethod<Uint8List>('frames', {
        'id': assetId,
        'count': count,
        'size': size,
      });
      return raw ?? const [];
    } on PlatformException catch (e) {
      debugPrint('ClipCutter.frames: $e');
      return const [];
    }
  }

  /// Satu frame JPEG di sekitar [timeMs] (untuk thumbnail kartu keranjang).
  static Future<Uint8List?> frameAt(
    String assetId,
    int timeMs, {
    int size = 200,
  }) async {
    try {
      return await _channel.invokeMethod<Uint8List>('frameAt', {
        'id': assetId,
        'timeMs': timeMs,
        'size': size,
      });
    } on PlatformException catch (e) {
      debugPrint('ClipCutter.frameAt: $e');
      return null;
    }
  }

  /// Bangun filter FFmpeg `drawbox` untuk membakar bar hitam sinematik dari
  /// [segments] yang beririsan dengan `[clipStart, clipEnd]`. Mengembalikan
  /// `null` jika tidak ada segmen yang beririsan.
  static String? buildCinematicVideoFilter(
    List<CinematicSegment> segments,
    Duration clipStart,
    Duration clipEnd,
  ) {
    final startMs = clipStart.inMilliseconds;
    final endMs = clipEnd.inMilliseconds;
    if (segments.isEmpty || endMs <= startMs) return null;

    final filters = <String>[];
    for (final seg in segments) {
      final overlapStart = seg.startMs > startMs ? seg.startMs : startMs;
      final overlapEnd = seg.endMs < endMs ? seg.endMs : endMs;
      if (overlapEnd <= overlapStart) continue;

      final relStart = ((overlapStart - startMs) / 1000.0).toStringAsFixed(3);
      final relEnd = ((overlapEnd - startMs) / 1000.0).toStringAsFixed(3);
      final pct = seg.barPct.clamp(0.04, 0.25).toStringAsFixed(3);

      filters.add(
        "drawbox=x=0:y=0:w=iw:h=ih*$pct:color=black:t=fill:enable='between(t,$relStart,$relEnd)'",
      );
      filters.add(
        "drawbox=x=0:y=ih*(1-$pct):w=iw:h=ih*$pct:color=black:t=fill:enable='between(t,$relStart,$relEnd)'",
      );
    }
    return filters.isEmpty ? null : filters.join(',');
  }

  /// Potong `[start, end]` dari video [assetId] (file di [path]).
  static ClipJob cut({
    required String assetId,
    required String path,
    required Duration start,
    required Duration end,
    required ClipMode mode,
    List<CinematicSegment> cinematicSegments = const [],
    PhotoEdit? colorEdit,
    bool burnCinematic = false,
    bool manualCinematic = false,
    double manualBarPct = kCinematicBarPct,
  }) {
    final effectiveBurnCinematic =
        burnCinematic || (cinematicSegments.isNotEmpty && !manualCinematic);
    final job = ClipJob._(ValueNotifier<double?>(null));
    job.result = _run(
      job,
      assetId,
      path,
      start,
      end,
      mode,
      cinematicSegments,
      colorEdit,
      effectiveBurnCinematic,
      manualCinematic,
      manualBarPct,
    );
    return job;
  }

  static Future<String> _run(
    ClipJob job,
    String assetId,
    String path,
    Duration start,
    Duration end,
    ClipMode mode,
    List<CinematicSegment> cinematicSegments,
    PhotoEdit? colorEdit,
    bool burnCinematic,
    bool manualCinematic,
    double manualBarPct,
  ) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/clips');
    await dir.create(recursive: true);
    final output = '${dir.path}/clip_${DateTime.now().millisecondsSinceEpoch}.mp4';
    String? tempCubePath;
    try {
      if (colorEdit != null && colorEdit.hasColor) {
        tempCubePath = await VideoExportEffects.writeTempCubeLut(
          colorEdit.matrix,
        );
      }
      final videoFilter = VideoExportEffects.buildCombinedVideoFilter(
        cubeLutPath: tempCubePath,
        burnCinematic: burnCinematic,
        segments: cinematicSegments,
        clipStart: start,
        clipEnd: end,
        manualCinematic: manualCinematic,
        manualBarPct: manualBarPct,
      );
      if (videoFilter != null) {
        // Burn-in efek (filter warna / bar sinematik) selalu lewat filter
        // FFmpeg agar matriks warna 4×5 (`lut3d`) dan segmen `between(t,...)`
        // akurat, tanpa menambah dependensi `media3-effect`.
        await _ffmpeg(
          job,
          _preciseArgs(path, start, end, output, videoFilter: videoFilter),
          end - start,
        );
      } else if (mode == ClipMode.precise) {
        final ok = await _media3(job, assetId, start, end, output);
        if (!ok) {
          // Media3 gagal (codec/format tidak didukung) → re-encode CPU.
          debugPrint('ClipCutter: Media3 gagal, pakai FFmpeg x264');
          job._progress.value = null;
          await _ffmpeg(job, _preciseArgs(path, start, end, output), end - start);
        }
      } else {
        await _ffmpeg(job, _fastArgs(path, start, end, output), end - start);
      }
      if (job._cancelled) throw const ClipCancelled();
      return output;
    } catch (_) {
      unawaited(deleteTemp(output));
      rethrow;
    } finally {
      if (tempCubePath != null) unawaited(deleteTemp(tempCubePath));
    }
    // _progress sengaja tidak di-dispose: halaman masih mendengarkannya
    // sampai membangun ulang setelah hasil diterima.
  }

  /// true = selesai; false = gagal (boleh coba cadangan).
  static Future<bool> _media3(
    ClipJob job,
    String assetId,
    Duration start,
    Duration end,
    String output,
  ) async {
    if (job._cancelled) throw const ClipCancelled();
    job._nativeRunning = true;
    final poll = Timer.periodic(const Duration(milliseconds: 250), (_) async {
      try {
        final p = await _channel.invokeMethod<int>('progress');
        if (p != null && p >= 0 && job._nativeRunning) {
          job._progress.value = p / 100;
        }
      } on PlatformException catch (_) {}
    });
    try {
      final status = await _channel.invokeMethod<String>('cut', {
        'id': assetId,
        'startMs': start.inMilliseconds,
        'endMs': end.inMilliseconds,
        'output': output,
      });
      if (status == 'cancelled' || job._cancelled) throw const ClipCancelled();
      return status == 'ok';
    } on PlatformException catch (e) {
      debugPrint('ClipCutter.cut: $e');
      return false;
    } finally {
      poll.cancel();
      job._nativeRunning = false;
    }
  }

  static Future<void> _ffmpeg(
    ClipJob job,
    List<String> args,
    Duration length,
  ) async {
    if (job._cancelled) throw const ClipCancelled();
    final completer = Completer<void>();
    final lengthMs = length.inMilliseconds;
    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (session) async {
        final code = await session.getReturnCode();
        if (ReturnCode.isSuccess(code)) {
          completer.complete();
        } else if (job._cancelled || ReturnCode.isCancel(code)) {
          completer.completeError(const ClipCancelled());
        } else {
          final logs = await session.getOutput() ?? '';
          completer.completeError(
            ClipCutException(
              logs.length > 600 ? logs.substring(logs.length - 600) : logs,
            ),
          );
        }
      },
      null,
      (statistics) {
        if (lengthMs <= 0) return;
        job._progress.value = (statistics.getTime() / lengthMs).clamp(0.0, 1.0);
      },
    );
    job._ffmpegSession = session.getSessionId();
    if (job._cancelled) await FFmpegKit.cancel(job._ffmpegSession);
    await completer.future;
  }

  static String _seconds(Duration d) =>
      (d.inMicroseconds / Duration.microsecondsPerSecond).toStringAsFixed(3);

  /// Cadangan Presisi: seek input akurat + encode ulang (x264 kualitas
  /// tinggi, audio AAC). Rotasi diterapkan langsung ke frame.
  static List<String> _preciseArgs(
    String path,
    Duration start,
    Duration end,
    String output, {
    String? videoFilter,
  }) => [
    '-y',
    '-ss', _seconds(start),
    '-i', path,
    '-t', _seconds(end - start),
    '-map', '0:v:0',
    '-map', '0:a:0?',
    if (videoFilter != null) ...['-vf', videoFilter],
    '-c:v', 'libx264',
    '-preset', 'veryfast',
    '-crf', '18',
    '-pix_fmt', 'yuv420p',
    '-c:a', 'aac',
    '-b:a', '192k',
    '-movflags', '+faststart',
    output,
  ];

  /// Cepat: salin stream tanpa render; awal mundur ke keyframe terdekat.
  static List<String> _fastArgs(
    String path,
    Duration start,
    Duration end,
    String output,
  ) => [
    '-y',
    '-ss', _seconds(start),
    '-i', path,
    '-t', _seconds(end - start),
    '-map', '0:v:0',
    '-map', '0:a:0?',
    '-c', 'copy',
    '-avoid_negative_ts', 'make_zero',
    '-movflags', '+faststart',
    output,
  ];

  static Future<void> deleteTemp(String? path) async {
    if (path == null) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
