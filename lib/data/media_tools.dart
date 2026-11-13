import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Titik masuk FFmpeg untuk fitur edit/export nanti (trim, compress, thumbnail).
class MediaTools {
  Future<String?> compressVideo(String inputPath) async {
    final dir = await getTemporaryDirectory();
    final output = '${dir.path}/galliera_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final session = await FFmpegKit.execute(
      '-y -i "$inputPath" -vcodec libx264 -crf 28 -preset veryfast "$output"',
    );
    final code = await session.getReturnCode();
    if (ReturnCode.isSuccess(code)) return output;
    return null;
  }
}

// ===========================================================================
// GIF
// ===========================================================================

/// Arah putar GIF.
enum GifPlayMode {
  /// Maju.
  forward,

  /// Mundur.
  reverse,

  /// Maju lalu mundur (ping-pong).
  pingPong,
}

/// Render GIF gagal (bukan dibatalkan).
class GifRenderException implements Exception {
  GifRenderException(this.message);

  final String message;

  @override
  String toString() => 'GifRenderException: $message';
}

/// Satu proses render yang sedang berjalan.
class GifRenderJob {
  GifRenderJob._(this.result, this._cancel);

  /// Path GIF di direktori sementara; `null` bila dibatalkan.
  /// Error → [GifRenderException].
  final Future<String?> result;
  final Future<void> Function() _cancel;

  Future<void> cancel() => _cancel();
}

/// Penyusun & pelaksana perintah FFmpeg untuk GIF.
///
/// FFmpeg berjalan di thread native (ffmpeg-kit), jadi tidak menahan UI.
abstract final class GifRenderer {
  /// Nilai awal uji ukuran file (PRD Fase 1): 15 fps, lebar 720 px.
  static const fps = 15;
  static const width = 720;

  /// Preview: fps sama dengan hasil, resolusi kecil agar cepat.
  static const previewWidth = 360;

  /// Batas panjang rentang sumber.
  static const maxLength = Duration(seconds: 6);

  /// Render bagian `[start, start + length)` dari [inputPath].
  ///
  /// [onProgress] menerima 0..1; tidak dipanggil sampai FFmpeg mulai
  /// menulis frame (palettegen/reverse perlu membaca seluruh klip dulu).
  static GifRenderJob render({
    required String inputPath,
    required Duration start,
    required Duration length,
    required GifPlayMode mode,
    int width = GifRenderer.width,
    int fps = GifRenderer.fps,
    ValueChanged<double>? onProgress,
  }) {
    final completer = Completer<String?>();
    int? sessionId;
    var cancelled = false;
    final stopwatch = Stopwatch()..start();
    final outputMs =
        length.inMilliseconds * (mode == GifPlayMode.pingPong ? 2 : 1);

    Future<void> run() async {
      final dir = await getTemporaryDirectory();
      final output =
          '${dir.path}/galliera_gif_${DateTime.now().microsecondsSinceEpoch}.gif';

      // Argumen sebagai list → aman untuk path berspasi, tanpa quoting.
      final args = <String>[
        '-y',
        '-ss', _seconds(start),
        '-t', _seconds(length),
        '-i', inputPath,
        '-filter_complex', _filterGraph(mode: mode, fps: fps, width: width),
        '-map', '[out]',
        '-loop', '0',
        output,
      ];

      final session = await FFmpegKit.executeWithArgumentsAsync(
        args,
        (session) async {
          final code = await session.getReturnCode();
          if (ReturnCode.isSuccess(code)) {
            if (kDebugMode) {
              final size = await File(output).length();
              debugPrint(
                '[GIF] ${mode.name} ${width}px ${fps}fps '
                '${length.inMilliseconds}ms → '
                '${(size / 1024).toStringAsFixed(0)} KB '
                'dalam ${stopwatch.elapsedMilliseconds} ms',
              );
            }
            if (!completer.isCompleted) completer.complete(output);
            return;
          }
          await _deleteQuietly(output);
          if (completer.isCompleted) return;
          if (cancelled || ReturnCode.isCancel(code)) {
            completer.complete(null);
          } else {
            final logs = await session.getOutput() ?? '';
            final tail = logs.length > 600 ? logs.substring(logs.length - 600) : logs;
            completer.completeError(GifRenderException(tail.trim()));
          }
        },
        null,
        (statistics) {
          if (onProgress == null || outputMs <= 0) return;
          onProgress((statistics.getTime() / outputMs).clamp(0.0, 1.0));
        },
      );
      sessionId = session.getSessionId();
      if (cancelled) await FFmpegKit.cancel(sessionId);
    }

    run().catchError((Object e) {
      if (!completer.isCompleted) {
        completer.completeError(GifRenderException(e.toString()));
      }
    });

    return GifRenderJob._(completer.future, () async {
      cancelled = true;
      final id = sessionId;
      if (id != null) await FFmpegKit.cancel(id);
    });
  }

  /// Graf filter dengan palette per klip (palettegen + paletteuse).
  static String _filterGraph({
    required GifPlayMode mode,
    required int fps,
    required int width,
  }) {
    // Tidak memperbesar video yang lebih kecil dari target.
    final base = "[0:v]fps=$fps,scale=w='min($width,iw)':h=-1:flags=lanczos";
    const palette =
        'split[pa][pb];[pa]palettegen=stats_mode=diff[p];'
        '[pb][p]paletteuse=dither=sierra2_4a:diff_mode=rectangle[out]';

    switch (mode) {
      case GifPlayMode.forward:
        return '$base,$palette';
      case GifPlayMode.reverse:
        return '$base,reverse,$palette';
      case GifPlayMode.pingPong:
        // Frame pertama rangkaian mundur dibuang agar titik balik tidak
        // tampil dua kali.
        return '$base,split[f][r];'
            '[r]reverse,trim=start_frame=1,setpts=PTS-STARTPTS[rv];'
            '[f][rv]concat=n=2:v=1:a=0,$palette';
    }
  }

  static String _seconds(Duration d) =>
      (d.inMicroseconds / Duration.microsecondsPerSecond).toStringAsFixed(3);

  /// Hapus file sementara tanpa melempar error.
  static Future<void> deleteTemp(String? path) => _deleteQuietly(path);

  static Future<void> _deleteQuietly(String? path) async {
    if (path == null) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
