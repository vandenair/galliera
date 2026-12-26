import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/statistics.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'media_edit.dart';
import 'rust_bridge.dart';
import 'video_export_effects.dart';
import '../player/intro_skip_helper.dart';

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

  /// Skala cepat untuk ekstraksi frame 4K -> 654 px (`fast_bilinear` jauh
  /// lebih ringan di swscale ARM64 dibanding lanczos 36-tap tanpa perbedaan
  /// berarti setelah kuantisasi GIF 255 warna).
  static const _extractScale =
      "scale=w='if(gte(iw,ih),min($longSide,iw),-2)'"
      ":h='if(gte(iw,ih),-2,min($longSide,ih))':flags=fast_bilinear";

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

      // Pantau kesiapan file tiap 75 ms agar frame awal langsung masuk ke
      // pratinjau tanpa menunggu interval callback onStatistics FFmpeg (~500 ms).
      // Frame ke-(n+1) baru dianggap selesai ditulis bila file ke-(n+2) sudah ada.
      final readyPoller = Timer.periodic(const Duration(milliseconds: 75), (_) {
        if (run.cancelled) return;
        var next = job.ready.value;
        while (File(job.framePath(next + 1)).existsSync()) {
          next++;
        }
        if (next > job.ready.value) job.ready.value = next;
      });

      final String? error;
      try {
        error = await HwDecoder._execWithFallback(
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
            '-an',
            '-sn',
            '-dn',
            '-threads',
            '0',
            '-vf',
            'fps=$fps,$_extractScale',
            // Kualitas 4 cukup tajam untuk GIF 255 warna & ~45% lebih cepat/hemat RAM.
            '-q:v',
            '4',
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
      } finally {
        readyPoller.cancel();
      }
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

  /// Bangun urutan indeks frame sesuai mode putar (`pingPong` tidak
  /// menduplikasi frame titik balik).
  static List<int> buildFrameSequence({
    required int firstIndex,
    required int count,
    required GifPlayMode mode,
  }) {
    if (count <= 0) return const [];
    final forward = [for (var i = 0; i < count; i++) firstIndex + i];
    return switch (mode) {
      GifPlayMode.forward => forward,
      GifPlayMode.reverse => forward.reversed.toList(),
      GifPlayMode.pingPong => [...forward, ...forward.reversed.skip(1)],
    };
  }

  /// Render GIF dari frame yang sudah diambil ([frames], index
  /// `[firstIndex, firstIndex + count)`), tanpa decode ulang video.
  ///
  /// Bila engine GIF Rust (`galliera_core` ABI >= 2) tersedia, render memakai
  /// encoder streaming 2-pass Rust dengan kompresi delta inter-frame &
  /// sub-rect crop hemat RAM. Jika tidak tersedia atau gagal tak terduga,
  /// otomatis fallback ke FFmpeg.
  static GifRenderJob renderFromFrames({
    required GifFrameJob frames,
    required int firstIndex,
    required int count,
    required GifPlayMode mode,
    String? videoFilter,
    List<double>? colorMatrix,
    double Function(int frameIndex)? barPctAt,
    ValueChanged<double>? onProgress,
  }) {
    final run = _FfmpegRun();
    final outputMs = count * 1000 ~/ fps;
    final useRust = RustBridge.instance.supportsGifEngine;

    if (!useRust) {
      final source = videoFilter != null && videoFilter.isNotEmpty
          ? '[0:v]trim=end_frame=$count,setpts=N/($fps*TB),$videoFilter'
          : '[0:v]trim=end_frame=$count,setpts=N/($fps*TB)';
      return _render(
        run: run,
        label: 'frame',
        mode: mode,
        outputMs: outputMs,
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
          filter(source),
          '-map',
          '[out]',
          '-loop',
          '0',
          output,
        ], onStatistics: onStatistics),
      );
    }

    final rustJobId = RustBridge.instance.nextGifJobId();
    var cancelled = false;
    final stopwatch = Stopwatch()..start();
    final totalMs = outputMs * (mode == GifPlayMode.pingPong ? 2 : 1);

    Future<String?> work() async {
      final dir = await getTemporaryDirectory();
      final output =
          '${dir.path}/galliera_gif_${DateTime.now().microsecondsSinceEpoch}.gif';

      final seq = buildFrameSequence(
        firstIndex: firstIndex,
        count: count,
        mode: mode,
      );
      final specs = <GifFrameSpec>[
        for (final idx in seq)
          (
            path: frames.framePath(idx),
            barPct: (barPctAt?.call(idx) ?? 0.0).clamp(0.0, 0.45),
          ),
      ];

      final rc = await RustBridge.instance.encodeGifFrames(
        jobId: rustJobId,
        frames: specs,
        outputPath: output,
        fps: fps,
        maxLongSide: longSide,
        colorMatrix: colorMatrix,
        onProgress: onProgress,
      );

      if (rc == 1 && !cancelled && await File(output).exists()) {
        if (kDebugMode) {
          final size = await File(output).length();
          debugPrint(
            '[GIF-Rust] ${mode.name} ${longSide}px ${fps}fps '
            '${outputMs}ms -> ${(size / 1024).toStringAsFixed(0)} KB '
            'dalam ${stopwatch.elapsedMilliseconds} ms',
          );
        }
        return output;
      }

      if (rc == 0 || cancelled) {
        await _deleteQuietly(output);
        return null;
      }

      // Fallback darurat ke FFmpeg jika Rust mengembalikan error tak terduga.
      debugPrint('[GIF-Rust] gagal (rc=$rc), fallback ke FFmpeg');
      await _deleteQuietly(output);
      if (cancelled) return null;

      String? tempCubePath;
      try {
        var effectiveFilter = videoFilter;
        if ((effectiveFilter == null || effectiveFilter.isEmpty) &&
            (colorMatrix != null || barPctAt != null)) {
          if (colorMatrix != null && colorMatrix.length == 20) {
            tempCubePath = await VideoExportEffects.writeTempCubeLut(
              colorMatrix,
            );
          }
          var barPct = 0.0;
          if (barPctAt != null) {
            for (var i = firstIndex; i < firstIndex + count; i++) {
              final b = barPctAt(i);
              if (b > barPct) barPct = b;
            }
          }
          effectiveFilter = VideoExportEffects.buildCombinedVideoFilter(
            cubeLutPath: tempCubePath,
            burnCinematic: barPct > 0.001,
            clipStart: Duration.zero,
            clipEnd: Duration(milliseconds: outputMs),
            manualCinematic: barPct > 0.001,
            manualBarPct: barPct > 0.001 ? barPct : 0.10,
          );
        }
        final source = effectiveFilter != null && effectiveFilter.isNotEmpty
            ? '[0:v]trim=end_frame=$count,setpts=N/($fps*TB),$effectiveFilter'
            : '[0:v]trim=end_frame=$count,setpts=N/($fps*TB)';
        final error = await run.exec(
          [
            '-y',
            '-framerate',
            '$fps',
            '-start_number',
            '${firstIndex + 1}',
            '-i',
            '${frames._directory}/f_%04d.jpg',
            '-filter_complex',
            _filterGraph(source: source, mode: mode),
            '-map',
            '[out]',
            '-loop',
            '0',
            output,
          ],
          onStatistics: (statistics) {
            if (onProgress == null || totalMs <= 0) return;
            onProgress((statistics.getTime() / totalMs).clamp(0.0, 1.0));
          },
        );
        if (error == null) {
          if (kDebugMode) {
            final size = await File(output).length();
            debugPrint(
              '[GIF] fallback frame ${mode.name} ${longSide}px ${fps}fps '
              '${outputMs}ms -> ${(size / 1024).toStringAsFixed(0)} KB '
              'dalam ${stopwatch.elapsedMilliseconds} ms',
            );
          }
          return output;
        }
        await _deleteQuietly(output);
        if (error.isEmpty || cancelled) return null;
        throw GifRenderException(error.trim());
      } finally {
        await _deleteQuietly(tempCubePath);
      }
    }

    final result = work().catchError((Object e) {
      if (e is GifRenderException) throw e;
      throw GifRenderException(e.toString());
    });
    return GifRenderJob._(result, () async {
      cancelled = true;
      RustBridge.instance.cancelGifEncode(rustJobId);
      await run.cancel();
    });
  }

  /// Render bagian `[start, start + length)` langsung dari video (dipakai
  /// bila frame belum/ gagal diambil).
  static GifRenderJob render({
    required String inputPath,
    required Duration start,
    required Duration length,
    required GifPlayMode mode,
    String? videoFilter,
    ValueChanged<double>? onProgress,
  }) {
    final run = _FfmpegRun();
    final source = videoFilter != null && videoFilter.isNotEmpty
        ? '[0:v]fps=$fps,$_scale,$videoFilter'
        : '[0:v]fps=$fps,$_scale';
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
          filter(source),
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

// ===========================================================================
// Info teknis video (Tahap 6C)
// ===========================================================================

/// Ringkasan metadata teknis video dari FFprobe.
@immutable
class VideoTechInfo {
  const VideoTechInfo({
    this.videoCodec,
    this.audioCodec,
    this.fps,
    this.bitrateBps,
    this.hasAudio = false,
    this.chapterCount = 0,
    this.chapterTitles = const [],
    this.introChapterLabel,
  });

  final String? videoCodec;
  final String? audioCodec;
  final double? fps;
  final int? bitrateBps;
  final bool hasAudio;
  final int chapterCount;
  final List<String> chapterTitles;
  final String? introChapterLabel;

  /// Parse string frame rate FFprobe (`"30000/1001"`, `"60/1"`, `"24"`).
  static double? parseFrameRate(String? raw) {
    if (raw == null) return null;
    final text = raw.trim();
    if (text.isEmpty) return null;
    double? value;
    if (text.contains('/')) {
      final parts = text.split('/');
      if (parts.length != 2) return null;
      final num = double.tryParse(parts[0].trim());
      final den = double.tryParse(parts[1].trim());
      if (num == null || den == null || den <= 0) return null;
      value = num / den;
    } else {
      value = double.tryParse(text);
    }
    if (value == null || !value.isFinite || value <= 0) return null;
    return value;
  }

  /// Format nama codec agar mudah dibaca pengguna.
  static String? formatCodec(String? raw) {
    if (raw == null) return null;
    final key = raw.trim().toLowerCase();
    if (key.isEmpty || key == 'unknown') return null;
    return switch (key) {
      'h264' || 'avc' || 'avc1' => 'H.264',
      'hevc' || 'h265' || 'hvc1' || 'hev1' => 'HEVC',
      'vp9' => 'VP9',
      'vp8' => 'VP8',
      'av1' || 'av01' => 'AV1',
      'mpeg4' => 'MPEG-4',
      'aac' => 'AAC',
      'opus' => 'Opus',
      'mp3' => 'MP3',
      'flac' => 'FLAC',
      'vorbis' => 'Vorbis',
      _ => raw.trim().toUpperCase(),
    };
  }

  /// Ringkasan satu baris: `H.264 · 60 fps · 14,2 Mbps · AAC`.
  String formatSummary() {
    final parts = <String>[];
    final vCodec = formatCodec(videoCodec);
    if (vCodec != null) parts.add(vCodec);
    final frameRate = fps;
    if (frameRate != null && frameRate > 0) {
      parts.add(InfoFormat.fps(frameRate));
    }
    final br = bitrateBps;
    if (br != null && br > 0) {
      parts.add(InfoFormat.bitrate(br));
    }
    final aCodec = formatCodec(audioCodec);
    if (aCodec != null) parts.add(aCodec);
    return parts.isEmpty ? '—' : parts.join(' · ');
  }

  /// Ringkasan chapter MKV/MP4 untuk panel Info video (debug `F11b-lib`).
  String chaptersSummary() {
    if (chapterCount <= 0) return 'Tidak ada';
    if (introChapterLabel != null && introChapterLabel!.isNotEmpty) {
      return '$chapterCount chapter ($introChapterLabel)';
    }
    if (chapterTitles.isNotEmpty) {
      final preview = chapterTitles.take(2).join(', ');
      final suffix = chapterTitles.length > 2 ? ', …' : '';
      return '$chapterCount chapter ($preview$suffix)';
    }
    return '$chapterCount chapter';
  }
}

/// Probe metadata teknis video via FFprobe (hasil di-cache per path).
abstract final class VideoTechProbe {
  static final Map<String, Future<VideoTechInfo?>> _cache = {};

  static Future<VideoTechInfo?> probe(String path) {
    if (path.isEmpty) return Future.value();
    return _cache[path] ??= _probe(path);
  }

  static Future<VideoTechInfo?> _probe(String path) async {
    try {
      final session = await FFprobeKit.getMediaInformation(path);
      final info = session.getMediaInformation();
      if (info == null) return null;

      String? videoCodec;
      String? audioCodec;
      double? fps;
      int? bitrateBps;
      var hasAudio = false;

      for (final stream in info.getStreams()) {
        final type = stream.getType()?.toLowerCase();
        if (type == 'video' && videoCodec == null) {
          videoCodec = stream.getCodec();
          fps =
              VideoTechInfo.parseFrameRate(stream.getAverageFrameRate()) ??
              VideoTechInfo.parseFrameRate(stream.getRealFrameRate());
          bitrateBps ??= int.tryParse(stream.getBitrate() ?? '');
        } else if (type == 'audio') {
          hasAudio = true;
          audioCodec ??= stream.getCodec();
        }
      }

      if (bitrateBps == null || bitrateBps <= 0) {
        bitrateBps = int.tryParse(info.getBitrate() ?? '');
      }

      final rawChapters = info.getChapters();
      final chapterTitles = <String>[];
      String? introChapterLabel;
      for (final ch in rawChapters) {
        final tags = ch.getTags();
        final rawTitle = (tags?['title'] ?? tags?['TITLE'])?.toString().trim();
        if (rawTitle != null && rawTitle.isNotEmpty) {
          chapterTitles.add(rawTitle);
          if (introChapterLabel == null && isIntroChapterTitle(rawTitle)) {
            final startSec = double.tryParse(ch.getStartTime() ?? '');
            final endSec = double.tryParse(ch.getEndTime() ?? '');
            if (startSec != null && endSec != null && endSec > startSec) {
              introChapterLabel =
                  '$rawTitle ${formatIntroDuration((startSec * 1000).round())}'
                  '–${formatIntroDuration((endSec * 1000).round())}';
            } else {
              introChapterLabel = rawTitle;
            }
          }
        }
      }

      return VideoTechInfo(
        videoCodec: videoCodec,
        audioCodec: audioCodec,
        fps: fps,
        bitrateBps: (bitrateBps != null && bitrateBps > 0) ? bitrateBps : null,
        hasAudio: hasAudio,
        chapterCount: rawChapters.length,
        chapterTitles: chapterTitles,
        introChapterLabel: introChapterLabel,
      );
    } catch (e) {
      debugPrint('[TechProbe] gagal membaca info video: $e');
      return null;
    }
  }
}

// ===========================================================================
// Ekstraksi audio (.m4a) (Tahap 6C)
// ===========================================================================

/// Ekstraksi audio gagal (bukan dibatalkan).
class AudioExtractException implements Exception {
  AudioExtractException(this.message);

  final String message;

  @override
  String toString() => 'AudioExtractException: $message';
}

/// Satu proses ekstraksi audio yang sedang berjalan.
class AudioExtractJob {
  AudioExtractJob._(this.result, this._cancel);

  /// Path file `.m4a` sementara; `null` bila dibatalkan.
  /// Error → [AudioExtractException].
  final Future<String?> result;
  final Future<void> Function() _cancel;

  Future<void> cancel() => _cancel();
}

/// Ekstrak trek audio dari file video ke format `.m4a` (stream copy bila AAC,
/// fallback encode AAC 192 kbps).
abstract final class AudioExtractor {
  static AudioExtractJob extract({
    required String inputPath,
    required Duration totalDuration,
    ValueChanged<double>? onProgress,
  }) {
    final run = _FfmpegRun();

    Future<String?> work() async {
      final tech = await VideoTechProbe.probe(inputPath);
      if (run.cancelled) return null;
      if (tech != null && !tech.hasAudio) {
        throw AudioExtractException('Video ini tidak memiliki trek audio');
      }

      final dir = await getTemporaryDirectory();
      final output =
          '${dir.path}/galliera_audio_${DateTime.now().microsecondsSinceEpoch}.m4a';
      final totalMs = totalDuration.inMilliseconds;

      void report(Statistics stats) {
        if (totalMs <= 0 || onProgress == null) return;
        final t = stats.getTime();
        if (t >= 0) onProgress((t / totalMs).clamp(0.0, 1.0));
      }

      final isAac = tech?.audioCodec?.trim().toLowerCase() == 'aac';
      String? error;

      if (isAac) {
        error = await run.exec([
          '-y',
          '-i',
          inputPath,
          '-vn',
          '-c:a',
          'copy',
          '-movflags',
          '+faststart',
          output,
        ], onStatistics: report);
        if (error != null && error.isNotEmpty && !run.cancelled) {
          debugPrint('[Audio] stream copy gagal, fallback AAC encode: $error');
          await GifRenderer.deleteTemp(output);
          error = null;
        } else {
          if (error == null && await File(output).exists()) {
            onProgress?.call(1.0);
            return output;
          }
          await GifRenderer.deleteTemp(output);
          if (run.cancelled || error == '') return null;
          throw AudioExtractException('Gagal mengambil audio dari video');
        }
      }

      error = await run.exec([
        '-y',
        '-i',
        inputPath,
        '-vn',
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-movflags',
        '+faststart',
        output,
      ], onStatistics: report);

      if (error == null && await File(output).exists()) {
        onProgress?.call(1.0);
        return output;
      }
      await GifRenderer.deleteTemp(output);
      if (run.cancelled || error == '') return null;
      throw AudioExtractException('Gagal mengambil audio dari video');
    }

    final result = work().catchError((Object e) {
      if (e is AudioExtractException) throw e;
      throw AudioExtractException(e.toString());
    });
    return AudioExtractJob._(result, run.cancel);
  }
}
