import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/statistics.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Titik masuk FFmpeg untuk fitur edit/export nanti (trim, compress, thumbnail).
class MediaTools {
  Future<String?> compressVideo(String inputPath) async {
    final dir = await getTemporaryDirectory();
    final output =
        '${dir.path}/galliera_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final session = await FFmpegKit.execute(
      '-y -i "$inputPath" -vcodec libx264 -crf 28 -preset veryfast "$output"',
    );
    final code = await session.getReturnCode();
    if (ReturnCode.isSuccess(code)) return output;
    return null;
  }
}

// ===========================================================================
// Screenshot frame
// ===========================================================================

/// Ekstrak tepat satu frame dari file video asli (resolusi penuh).
///
/// Dipakai untuk screenshot: posisi dicatat saat diketuk, frame diambil di
/// latar belakang (thread native ffmpeg-kit) sehingga video tidak membeku.
/// `-ss` sebelum `-i` + re-encode = seek akurat ke frame pada posisi itu;
/// rotasi metadata diterapkan otomatis oleh FFmpeg.
abstract final class FrameExtractor {
  static Future<void>? _warmUp;

  /// Muat library native FFmpegKit lebih awal (sekali per aplikasi) agar
  /// screenshot pertama tidak menanggung waktu inisialisasi.
  static Future<void> warmUp() => _warmUp ??= FFmpegKitConfig.init().catchError(
    (Object e) => debugPrint('Warm-up FFmpeg gagal: $e'),
  );

  /// Path JPEG sementara, atau `null` bila gagal.
  static Future<String?> extract({
    required String inputPath,
    required Duration position,
  }) async {
    final stopwatch = Stopwatch()..start();
    final dir = await getTemporaryDirectory();
    final output =
        '${dir.path}/galliera_frame_${DateTime.now().microsecondsSinceEpoch}.jpg';
    final seconds = (position.inMicroseconds / Duration.microsecondsPerSecond)
        .toStringAsFixed(3);

    final completer = Completer<String?>();
    await FFmpegKit.executeWithArgumentsAsync(
      [
        '-y',
        '-ss', seconds,
        '-i', inputPath,
        '-frames:v', '1',
        '-q:v', '2', // JPEG kualitas tinggi (skala 2–31, kecil = bagus)
        output,
      ],
      (session) async {
        final code = await session.getReturnCode();
        if (ReturnCode.isSuccess(code) && await File(output).exists()) {
          if (kDebugMode) {
            debugPrint(
              '[SS] frame $seconds s dalam ${stopwatch.elapsedMilliseconds} ms',
            );
          }
          completer.complete(output);
        } else {
          debugPrint('[SS] ekstrak frame gagal: ${await session.getOutput()}');
          await GifRenderer.deleteTemp(output);
          completer.complete(null);
        }
      },
    );
    return completer.future;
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

/// Satu atau beberapa eksekusi FFmpeg berurutan yang bisa dibatalkan
/// bersama (mis. coba decoder hardware, lalu ulang dengan decoder CPU).
class _FfmpegRun {
  bool cancelled = false;
  int? _sessionId;

  Future<void> cancel() async {
    cancelled = true;
    final id = _sessionId;
    if (id != null) await FFmpegKit.cancel(id);
  }

  /// `null` = sukses; selain itu potongan log error. Dibatalkan → `''`.
  Future<String?> exec(
    List<String> args, {
    void Function(Statistics statistics)? onStatistics,
  }) async {
    if (cancelled) return '';
    final completer = Completer<String?>();
    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (session) async {
        final code = await session.getReturnCode();
        if (ReturnCode.isSuccess(code)) {
          completer.complete(null);
        } else if (cancelled || ReturnCode.isCancel(code)) {
          completer.complete('');
        } else {
          final logs = await session.getOutput() ?? '';
          completer.complete(
            logs.length > 600 ? logs.substring(logs.length - 600) : logs,
          );
        }
      },
      null,
      onStatistics,
    );
    _sessionId = session.getSessionId();
    if (cancelled) await FFmpegKit.cancel(_sessionId);
    return completer.future;
  }
}

/// Decoder hardware Android (MediaCodec) untuk video, bila codec-nya
/// didukung. ffmpeg-kit memakai decoder CPU secara bawaan; video 4K jadi
/// sangat lambat (preview 6 detik ±15 detik di uji HP).
abstract final class HwDecoder {
  static final Map<String, Future<String?>> _cache = {};

  static const _byCodec = {
    'h264': 'h264_mediacodec',
    'hevc': 'hevc_mediacodec',
    'vp8': 'vp8_mediacodec',
    'vp9': 'vp9_mediacodec',
    'mpeg4': 'mpeg4_mediacodec',
    'av1': 'av1_mediacodec',
  };

  /// Nama decoder untuk `-c:v` (sebelum `-i`), atau `null`.
  static Future<String?> forFile(String path) => _cache[path] ??= _probe(path);

  static Future<String?> _probe(String path) async {
    try {
      final session = await FFprobeKit.getMediaInformation(path);
      final streams = session.getMediaInformation()?.getStreams() ?? const [];
      for (final stream in streams) {
        if (stream.getType() == 'video') return _byCodec[stream.getCodec()];
      }
    } catch (e) {
      debugPrint('Probe codec gagal: $e');
    }
    return null;
  }

  /// Argumen decoder untuk disisipkan sebelum `-i`.
  static List<String> args(String? decoder) =>
      decoder == null ? const [] : ['-c:v', decoder];

  /// Jalankan [build] dengan decoder hardware; bila gagal (bukan dibatalkan),
  /// ulang dengan decoder CPU. Mengembalikan hasil [_FfmpegRun.exec].
  static Future<String?> _execWithFallback(
    _FfmpegRun run,
    String inputPath,
    List<String> Function(String? decoder) build, {
    void Function(Statistics statistics)? onStatistics,
    Future<void> Function()? beforeRetry,
  }) async {
    final decoder = await forFile(inputPath);
    final error = await run.exec(build(decoder), onStatistics: onStatistics);
    if (error == null || error.isEmpty || decoder == null || run.cancelled) {
      return error;
    }
    debugPrint('[GIF] decoder $decoder gagal, pakai CPU: $error');
    // Jangan coba hardware lagi untuk file ini.
    _cache[inputPath] = Future.value();
    await beforeRetry?.call();
    return run.exec(build(null), onStatistics: onStatistics);
  }
}

/// Frame-frame kecil satu jendela video (maks 6 detik), diambil sekali saat
/// editor GIF dibuka. Dipakai untuk preview animasi (ganti mode/rentang
/// instan, tanpa render ulang) dan strip frame di trimmer.
class GifFrameJob {
  GifFrameJob._(this.expectedCount, this._run);

  /// Folder sementara berisi `f_0001.jpg`, `f_0002.jpg`, … (diisi sebelum
  /// frame pertama siap).
  String? _directory;

  /// Perkiraan jumlah frame (panjang × fps).
  final int expectedCount;

  /// Jumlah frame yang sudah selesai ditulis ke disk (naik bertahap).
  final ValueNotifier<int> ready = ValueNotifier(0);

  /// Jumlah frame final; `null` bila dibatalkan / gagal total.
  late final Future<int?> done;

  final _FfmpegRun _run;

  /// Path frame ke-[index] (0-based). Hanya valid untuk index < [ready].
  String framePath(int index) =>
      '$_directory/f_${(index + 1).toString().padLeft(4, '0')}.jpg';

  /// Batalkan (bila masih jalan) lalu hapus folder frame.
  Future<void> dispose() async {
    await _run.cancel();
    await done;
    ready.dispose();
    final path = _directory;
    if (path == null) return;
    try {
      final dir = Directory(path);
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }
}

/// Penyusun & pelaksana perintah FFmpeg untuk GIF.
///
/// FFmpeg berjalan di thread native (ffmpeg-kit), jadi tidak menahan UI.
abstract final class GifRenderer {
  static const fps = 15;

  /// Sisi terpanjang GIF hasil (acuan galeri One UI: 654×368 / 368×654).
  /// Frame preview diambil di ukuran yang sama, sehingga GIF akhir bisa
  /// dirender langsung dari frame itu tanpa decode ulang video.
  static const longSide = 654;

  /// Batas panjang rentang sumber.
  static const maxLength = Duration(seconds: 6);

  /// Dithering pola teratur: lebih mudah dikompres & ±2× lebih cepat
  /// dirender daripada `sierra2_4a` (uji HP 14 Nov 2026, 6 dtk 654 px:
  /// 14,9 MB / 3,4 dtk vs 16,0 MB / 7,9 dtk), kualitas dinilai bagus.
  static const dither = 'bayer:bayer_scale=3';

  /// Skala ke sisi panjang [longSide] tanpa memperbesar video kecil.
  static const _scale =
      "scale=w='if(gte(iw,ih),min($longSide,iw),-2)'"
      ":h='if(gte(iw,ih),-2,min($longSide,ih))':flags=lanczos";

  /// Ambil frame `[start, start + length)` dari [inputPath] ke folder
  /// sementara (JPEG kualitas tinggi, [fps] per detik, sisi panjang
  /// [longSide]). Frame ke-i berada di waktu `start + i / fps`.
  static GifFrameJob extractFrames({
    required String inputPath,
    required Duration start,
    required Duration length,
  }) {
    final run = _FfmpegRun();
    final expected = (length.inMilliseconds * fps / 1000).ceil();
    final job = GifFrameJob._(expected, run);
    final stopwatch = Stopwatch()..start();

    Future<int?> work() async {
      final tmp = await getTemporaryDirectory();
      final dir = Directory(
        '${tmp.path}/galliera_gifframes_'
        '${DateTime.now().microsecondsSinceEpoch}',
      );
      await dir.create(recursive: true);
      job._directory = dir.path;
      final error = await HwDecoder._execWithFallback(
        run,
        inputPath,
        (decoder) => [
          '-y',
          ...HwDecoder.args(decoder),
          '-ss',
          _seconds(start),
          '-t',
          _seconds(length),
          '-i',
          inputPath,
          '-vf',
          'fps=$fps,$_scale',
          // Kualitas tinggi: frame ini juga sumber GIF akhir.
          '-q:v',
          '2',
          '${dir.path}/f_%04d.jpg',
        ],
        onStatistics: (s) {
          // Frame terakhir yang dilaporkan bisa masih ditulis.
          final n = s.getVideoFrameNumber() - 1;
          if (n > job.ready.value) job.ready.value = n;
        },
        beforeRetry: () async {
          job.ready.value = 0;
          await for (final f in dir.list()) {
            await f.delete();
          }
        },
      );
      if (error != null) {
        if (error.isNotEmpty) debugPrint('[GIF] ambil frame gagal: $error');
        return null;
      }
      final count = await dir
          .list()
          .where((f) => f.path.endsWith('.jpg'))
          .length;
      job.ready.value = count;
      if (kDebugMode) {
        debugPrint(
          '[GIF] $count frame ${length.inMilliseconds}ms '
          'dalam ${stopwatch.elapsedMilliseconds} ms',
        );
      }
      return count;
    }

    job.done = work().catchError((Object e) {
      debugPrint('[GIF] ambil frame error: $e');
      return null;
    });
    return job;
  }

  /// Render GIF dari frame yang sudah diambil ([frames], index
  /// `[firstIndex, firstIndex + count)`), tanpa decode ulang video.
  static GifRenderJob renderFromFrames({
    required GifFrameJob frames,
    required int firstIndex,
    required int count,
    required GifPlayMode mode,
    ValueChanged<double>? onProgress,
  }) {
    final run = _FfmpegRun();
    return _render(
      run: run,
      label: 'frame',
      mode: mode,
      outputMs: count * 1000 ~/ fps,
      onProgress: onProgress,
      exec: (output, filter, onStatistics) => run.exec([
        '-y',
        '-framerate',
        '$fps',
        '-start_number',
        '${firstIndex + 1}',
        '-i',
        '${frames._directory}/f_%04d.jpg',
        '-filter_complex',
        // Batasi frame input (bukan output: Keduanya ±2× frame).
        filter('[0:v]trim=end_frame=$count,setpts=N/($fps*TB)'),
        '-map',
        '[out]',
        '-loop',
        '0',
        output,
      ], onStatistics: onStatistics),
    );
  }

  /// Render bagian `[start, start + length)` langsung dari video (dipakai
  /// bila frame belum/ gagal diambil).
  static GifRenderJob render({
    required String inputPath,
    required Duration start,
    required Duration length,
    required GifPlayMode mode,
    ValueChanged<double>? onProgress,
  }) {
    final run = _FfmpegRun();
    return _render(
      run: run,
      label: 'video',
      mode: mode,
      outputMs: length.inMilliseconds,
      onProgress: onProgress,
      // Argumen sebagai list → aman untuk path berspasi, tanpa quoting.
      exec: (output, filter, onStatistics) => HwDecoder._execWithFallback(
        run,
        inputPath,
        (decoder) => [
          '-y',
          ...HwDecoder.args(decoder),
          '-ss',
          _seconds(start),
          '-t',
          _seconds(length),
          '-i',
          inputPath,
          '-filter_complex',
          filter('[0:v]fps=$fps,$_scale'),
          '-map',
          '[out]',
          '-loop',
          '0',
          output,
        ],
        onStatistics: onStatistics,
      ),
    );
  }

  /// Kerangka render: file output, progres, log ukuran, error/batal.
  /// [exec] menerima path output, pembuat graf filter (dari graf sumber),
  /// dan callback statistik; hasilnya sama dengan [_FfmpegRun.exec].
  static GifRenderJob _render({
    required _FfmpegRun run,
    required String label,
    required GifPlayMode mode,
    required int outputMs,
    required ValueChanged<double>? onProgress,
    required Future<String?> Function(
      String output,
      String Function(String source) filter,
      void Function(Statistics statistics) onStatistics,
    )
    exec,
  }) {
    final stopwatch = Stopwatch()..start();
    final totalMs = outputMs * (mode == GifPlayMode.pingPong ? 2 : 1);

    Future<String?> work() async {
      final dir = await getTemporaryDirectory();
      final output =
          '${dir.path}/galliera_gif_${DateTime.now().microsecondsSinceEpoch}.gif';
      final error = await exec(
        output,
        (source) => _filterGraph(source: source, mode: mode),
        (statistics) {
          if (onProgress == null || totalMs <= 0) return;
          onProgress((statistics.getTime() / totalMs).clamp(0.0, 1.0));
        },
      );
      if (error == null) {
        if (kDebugMode) {
          final size = await File(output).length();
          debugPrint(
            '[GIF] $label ${mode.name} ${longSide}px ${fps}fps '
            '${outputMs}ms → '
            '${(size / 1024).toStringAsFixed(0)} KB '
            'dalam ${stopwatch.elapsedMilliseconds} ms',
          );
        }
        return output;
      }
      await _deleteQuietly(output);
      if (error.isEmpty) return null; // dibatalkan
      throw GifRenderException(error.trim());
    }

    final result = work().catchError((Object e) {
      if (e is GifRenderException) throw e;
      throw GifRenderException(e.toString());
    });
    return GifRenderJob._(result, run.cancel);
  }

  /// Graf filter dengan palette per klip (palettegen + paletteuse).
  /// [source] = graf sumber yang sudah berukuran & ber-fps akhir.
  static String _filterGraph({
    required String source,
    required GifPlayMode mode,
  }) {
    final palette =
        'split[pa][pb];[pa]palettegen=stats_mode=diff[p];'
        '[pb][p]paletteuse=dither=$dither:diff_mode=rectangle[out]';

    switch (mode) {
      case GifPlayMode.forward:
        return '$source,$palette';
      case GifPlayMode.reverse:
        return '$source,reverse,$palette';
      case GifPlayMode.pingPong:
        // Frame pertama rangkaian mundur dibuang agar titik balik tidak
        // tampil dua kali.
        return '$source,split[f][r];'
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
