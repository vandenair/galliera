import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

import 'episode_intro_store.dart';
import 'rust_bridge.dart';

/// Ambang durasi minimum video yang dianalisis (selaras Maraton F8).
const int kIntroAnalysisMinDurationSec = 180; // 3 menit

/// Panjang audio awal per episode yang diekstrak untuk korelasi intro.
const int kIntroAnalysisMaxExtractSec = 360; // 6 menit

/// Sample rate PCM mono `i16` untuk ekstraksi FFmpeg & pencocokan Rust.
const int kIntroAnalysisSampleRate = 8000;

enum IntroDetectionStatus {
  completed,
  cancelled,
  notEnoughVideos,
  noIntroFound,
  engineUnavailable,
  failed,
}

@immutable
class IntroDetectionProgress {
  const IntroDetectionProgress({
    required this.fraction,
    required this.stageLabel,
  });

  final double fraction;
  final String stageLabel;
}

@immutable
class IntroDetectionResult {
  const IntroDetectionResult({
    required this.status,
    this.detectedCount = 0,
    this.totalVideos = 0,
    this.errorMessage,
  });

  final IntroDetectionStatus status;
  final int detectedCount;
  final int totalVideos;
  final String? errorMessage;
}

/// Pegangan pembatalan aktif untuk sesi deteksi intro (membatalkan FFmpeg & Rust).
class IntroDetectionHandle {
  bool _cancelled = false;
  int? _ffmpegSessionId;
  int? _rustJobId;

  bool get isCancelled => _cancelled;

  void _attachFfmpeg(int? id) => _ffmpegSessionId = id;
  void _attachRust(int id) => _rustJobId = id;

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final ffmpegId = _ffmpegSessionId;
    if (ffmpegId != null) {
      unawaited(FFmpegKit.cancel(ffmpegId));
    }
    final rustId = _rustJobId;
    if (rustId != null) {
      RustBridge.instance.cancelIntroDetection(rustId);
    }
  }
}

/// Deteksi intro otomatis lintas episode secara offline:
/// 1. Ekstrak 6 menit pertama tiap video menjadi PCM mono 8 kHz (`s16le`) via
///    FFmpeg (`min-gpl`, mendukung AAC/Opus/AC3/FLAC/MP3 di MKV/MP4).
/// 2. Cocokkan sidik jari audio paralel via Rust `galliera_core` ABI `v5`.
/// 3. Simpan hasilnya ke [EpisodeIntroStore] (`episode_intros` DB `v16`).
///
/// Seluruh file PCM sementara selalu dihapus di blok `finally`.
Future<IntroDetectionResult> detectAlbumIntros({
  required List<AssetEntity> videos,
  required EpisodeIntroStore store,
  IntroDetectionHandle? handle,
  ValueChanged<IntroDetectionProgress>? onProgress,
}) async {
  final eligible = [
    for (final v in videos)
      if (v.type == AssetType.video &&
          v.duration >= kIntroAnalysisMinDurationSec)
        v,
  ];
  if (eligible.length < 2) {
    return IntroDetectionResult(
      status: IntroDetectionStatus.notEnoughVideos,
      totalVideos: eligible.length,
    );
  }

  if (!RustBridge.instance.supportsIntroDetection) {
    return IntroDetectionResult(
      status: IntroDetectionStatus.engineUnavailable,
      totalVideos: eligible.length,
      errorMessage: 'Mesin audio Rust ABI v5 belum tersedia.',
    );
  }

  Directory? workDir;
  try {
    final cacheBase = await getApplicationCacheDirectory();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    workDir = Directory(
      '${cacheBase.path}${Platform.pathSeparator}intro_pcm${Platform.pathSeparator}$stamp',
    );
    await workDir.create(recursive: true);

    final extractedAssets = <AssetEntity>[];
    final pcmPaths = <String>[];
    final total = eligible.length;

    // Tahap 1 (0.00..0.75): Ekstraksi PCM mono 8 kHz via FFmpeg.
    for (var i = 0; i < total; i++) {
      if (handle?.isCancelled ?? false) {
        return IntroDetectionResult(
          status: IntroDetectionStatus.cancelled,
          totalVideos: total,
        );
      }

      final asset = eligible[i];
      onProgress?.call(
        IntroDetectionProgress(
          fraction: (i / total) * 0.75,
          stageLabel: 'Mengekstrak audio ${i + 1}/$total…',
        ),
      );

      File? videoFile;
      try {
        videoFile = await asset.file;
      } catch (_) {}
      if (handle?.isCancelled ?? false) {
        return IntroDetectionResult(
          status: IntroDetectionStatus.cancelled,
          totalVideos: total,
        );
      }
      if (videoFile == null || !await videoFile.exists()) continue;

      final pcmPath = '${workDir.path}${Platform.pathSeparator}ep_$i.pcm';
      final session = await FFmpegKit.executeWithArguments([
        '-y',
        '-i',
        videoFile.path,
        '-t',
        '$kIntroAnalysisMaxExtractSec',
        '-vn',
        '-ac',
        '1',
        '-ar',
        '$kIntroAnalysisSampleRate',
        '-f',
        's16le',
        pcmPath,
      ]);
      handle?._attachFfmpeg(session.getSessionId());
      if (handle?.isCancelled ?? false) {
        return IntroDetectionResult(
          status: IntroDetectionStatus.cancelled,
          totalVideos: total,
        );
      }
      handle?._attachFfmpeg(null);

      final rc = await session.getReturnCode();
      final outFile = File(pcmPath);
      if (ReturnCode.isSuccess(rc) &&
          await outFile.exists() &&
          await outFile.length() > 0) {
        extractedAssets.add(asset);
        pcmPaths.add(pcmPath);
      }
    }

    if (pcmPaths.length < 2) {
      return IntroDetectionResult(
        status: IntroDetectionStatus.notEnoughVideos,
        totalVideos: total,
      );
    }

    // Tahap 2 (0.75..1.00): Korelasi audio lintas episode paralel di Rust.
    final rustJobId = RustBridge.instance.nextIntroJobId();
    handle?._attachRust(rustJobId);
    onProgress?.call(
      const IntroDetectionProgress(
        fraction: 0.75,
        stageLabel: 'Mencocokkan audio lintas episode…',
      ),
    );

    final matches = await RustBridge.instance.detectIntrosBatch(
      jobId: rustJobId,
      pcmPaths: pcmPaths,
      sampleRate: kIntroAnalysisSampleRate,
      maxThreads: 2,
      onProgress: (p) {
        if (handle?.isCancelled ?? false) return;
        onProgress?.call(
          IntroDetectionProgress(
            fraction: 0.75 + p.clamp(0.0, 1.0) * 0.25,
            stageLabel: 'Mencocokkan audio lintas episode…',
          ),
        );
      },
    );

    if ((handle?.isCancelled ?? false) || matches == null) {
      return IntroDetectionResult(
        status: (handle?.isCancelled ?? false)
            ? IntroDetectionStatus.cancelled
            : IntroDetectionStatus.failed,
        totalVideos: total,
        errorMessage: (handle?.isCancelled ?? false)
            ? null
            : 'Analisis audio gagal dijalankan.',
      );
    }

    if (matches.isEmpty) {
      return IntroDetectionResult(
        status: IntroDetectionStatus.noIntroFound,
        totalVideos: total,
      );
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final toSave = <EpisodeIntro>[];
    for (final m in matches) {
      if (m.index < 0 || m.index >= extractedAssets.length) continue;
      toSave.add(
        EpisodeIntro(
          assetId: extractedAssets[m.index].id,
          startMs: m.startMs,
          endMs: m.endMs,
          confidence: m.confidence,
          updatedAt: now,
        ),
      );
    }
    store.saveBatch(toSave);

    onProgress?.call(
      const IntroDetectionProgress(fraction: 1.0, stageLabel: 'Selesai'),
    );
    return IntroDetectionResult(
      status: IntroDetectionStatus.completed,
      detectedCount: toSave.length,
      totalVideos: total,
    );
  } catch (e) {
    debugPrint('[IntroDetection] gagal: $e');
    return IntroDetectionResult(
      status: IntroDetectionStatus.failed,
      totalVideos: eligible.length,
      errorMessage: e.toString(),
    );
  } finally {
    if (workDir != null) {
      try {
        if (await workDir.exists()) {
          await workDir.delete(recursive: true);
        }
      } catch (e) {
        debugPrint('[IntroDetection] gagal hapus cache PCM: $e');
      }
    }
  }
}
