import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/statistics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../data/media_saver.dart';
import 'studio_caption_renderer.dart';
import 'studio_project_models.dart';
import 'studio_project_store.dart';

/// Pilihan resolusi ekspor MP4 gabungan dasar (`F13e-1-tsf`).
enum StudioExportResolution {
  p720(720, '720p HD', 4500),
  p1080(1080, '1080p Full HD', 8500);

  const StudioExportResolution(this.shortSide, this.label, this.videoKbps);

  final int shortSide;
  final String label;
  final int videoKbps;
}

/// Estimasi ukuran output MP4 dalam byte (bitrate video + audio 128 kbps).
int estimateExportBytes({
  required int totalDurationMs,
  required StudioExportResolution resolution,
}) {
  if (totalDurationMs <= 0) return 0;
  final totalKbps = resolution.videoKbps + 128;
  return ((totalDurationMs / 1000.0) * (totalKbps * 1000 / 8)).round();
}

int _makeEven(int v) => v.isEven ? v : (v > 2 ? v - 1 : 2);

/// Bersihkan nama proyek agar aman dipakai sebagai nama file MediaStore/FAT
/// (tanpa karakter `/ \ : * ? " < > |` dan spasi berlebih).
String sanitizeStudioFileTitle(String raw) {
  final cleaned = raw
      .replaceAll(RegExp(r'[\\/:*?"<>|]+'), '-')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'^[.\s-]+|[.\s-]+$'), '');
  return cleaned.isEmpty ? 'Studio_Galliera' : cleaned;
}

/// Resolusi kanvas ekspor genap (`% 2 == 0`) untuk kompatibilitas encoder H.264.
({int width, int height}) resolveExportDimensions({
  required StudioAspectRatio aspect,
  required StudioExportResolution resolution,
  Size? firstClipSize,
}) {
  final base = resolution.shortSide;
  double ratio;
  if (aspect.ratio != null) {
    ratio = aspect.ratio!;
  } else if (firstClipSize != null &&
      firstClipSize.width > 0 &&
      firstClipSize.height > 0) {
    ratio = firstClipSize.width / firstClipSize.height;
  } else {
    ratio = 16 / 9;
  }

  int w;
  int h;
  if (ratio >= 1.0) {
    h = base;
    w = (base * ratio).round();
  } else {
    w = base;
    h = (base / ratio).round();
  }
  return (
    width: _makeEven(w.clamp(240, 1920)),
    height: _makeEven(h.clamp(240, 1920)),
  );
}

enum StudioExportStatus { ok, cancelled, failed }

@immutable
class StudioExportOutcome {
  const StudioExportOutcome({
    required this.status,
    this.savedAsset,
    this.engineUsed,
    this.errorMessage,
  });

  final StudioExportStatus status;
  final AssetEntity? savedAsset;
  final String? engineUsed;
  final String? errorMessage;
}

class StudioExportJob {
  StudioExportJob._();

  final ValueNotifier<double?> progress = ValueNotifier<double?>(null);
  final ValueNotifier<String> stageLabel = ValueNotifier<String>(
    'Menyiapkan ekspor…',
  );
  late final Future<StudioExportOutcome> result;

  bool _cancelled = false;
  int? _ffmpegSessionId;
  bool _usingMedia3 = false;

  bool get isCancelled => _cancelled;

  Future<void> cancel() async {
    if (_cancelled) return;
    _cancelled = true;
    final sessionId = _ffmpegSessionId;
    if (sessionId != null) {
      unawaited(FFmpegKit.cancel(sessionId));
    }
    if (_usingMedia3) {
      try {
        await StudioExporter._channel.invokeMethod<void>('cancel');
      } catch (_) {}
    }
  }

  void dispose() {
    progress.dispose();
    stageLabel.dispose();
  }
}

/// Pecah faktor kecepatan `[0.25..4.0]` menjadi rantai filter `atempo`
/// FFmpeg yang valid (tiap tahap berada dalam rentang `[0.5..2.0]`).
String buildAtempoChain(double speed) {
  var remaining = speed.clamp(kStudioMinSpeed, kStudioMaxSpeed).toDouble();
  final parts = <String>[];
  while (remaining > 2.0 + 1e-4) {
    parts.add('atempo=2.0000');
    remaining /= 2.0;
  }
  while (remaining < 0.5 - 1e-4) {
    parts.add('atempo=0.5000');
    remaining /= 0.5;
  }
  parts.add('atempo=${remaining.toStringAsFixed(4)}');
  return parts.join(',');
}

/// Susun argumen FFmpegKit untuk menggabungkan [clips] beserta kecepatan
/// konstan, *speed curve*, transisi `xfade`/`acrossfade`, audio senyap
/// (`anullsrc`) untuk klip bisu (`F13e-2-tsf`), serta overlay teks/caption &
/// *mixing* track audio terpisah (`F13e-3-tsf`).
List<String> buildStudioFfmpegArgs({
  required StudioProject project,
  required List<StudioClipItem> clips,
  required String outputPath,
  required ({int width, int height}) dims,
  List<StudioRenderedCaption> renderedCaptions = const [],
  Set<String> missingAudioIds = const {},
}) {
  final args = <String>['-y', '-v', 'error'];
  final filterParts = <String>[];

  for (var i = 0; i < clips.length; i++) {
    final c = clips[i];
    final startSec = (c.trimStartMs / 1000.0).toStringAsFixed(3);
    final srcDurSec = (c.trimmedDurationMs / 1000.0).toStringAsFixed(3);
    final effDurSec = (c.effectiveDurationMs / 1000.0).toStringAsFixed(3);
    final clipVol = c.volume.clamp(0.0, kStudioMaxVolume).toDouble();
    final useClipAudio = c.hasAudio && clipVol > 0.001;
    final clipVolFilter = (clipVol - 1.0).abs() > 1e-3
        ? ',volume=${clipVol.toStringAsFixed(3)}'
        : '';
    args.addAll(['-ss', startSec, '-t', srcDurSec, '-i', c.path]);

    if (c.speedMode == StudioSpeedMode.curve && c.hasCustomSpeed) {
      final segCount = (c.trimmedDurationMs / 400).round().clamp(6, 12);
      final segDurMs = c.trimmedDurationMs / segCount;
      final vLabels = [for (var k = 0; k < segCount; k++) '[v${i}_s$k]'];
      filterParts.add('[$i:v]split=$segCount${vLabels.join()}');
      if (useClipAudio) {
        final aLabels = [for (var k = 0; k < segCount; k++) '[a${i}_s$k]'];
        filterParts.add('[$i:a]asplit=$segCount${aLabels.join()}');
      }

      final concatBuf = StringBuffer();
      for (var k = 0; k < segCount; k++) {
        final s0 = (k * segDurMs / 1000.0).toStringAsFixed(3);
        final s1 = ((k + 1) * segDurMs / 1000.0).toStringAsFixed(3);
        final midLocalMs = (c.trimStartMs + (k + 0.5) * segDurMs).round();
        final vk = c
            .speedAtSourceMs(midLocalMs)
            .clamp(kStudioMinSpeed, kStudioMaxSpeed);
        final vkStr = vk.toStringAsFixed(4);
        filterParts.add(
          '[v${i}_s$k]trim=start=$s0:end=$s1,setpts=(PTS-STARTPTS)/$vkStr[v${i}_p$k]',
        );
        if (useClipAudio) {
          final atempo = buildAtempoChain(vk);
          filterParts.add(
            '[a${i}_s$k]atrim=start=$s0:end=$s1,asetpts=PTS-STARTPTS,$atempo[a${i}_p$k]',
          );
          concatBuf.write('[v${i}_p$k][a${i}_p$k]');
        } else {
          concatBuf.write('[v${i}_p$k]');
        }
      }

      if (useClipAudio) {
        filterParts.add(
          '${concatBuf}concat=n=$segCount:v=1:a=1[v${i}_c][a${i}_c]',
        );
        filterParts.add(
          '[v${i}_c]scale=${dims.width}:${dims.height}:force_original_aspect_ratio=decrease,'
          'pad=${dims.width}:${dims.height}:(ow-iw)/2:(oh-ih)/2:black,'
          'setsar=1,fps=30,format=yuv420p,settb=AVTB[v$i]',
        );
        filterParts.add(
          '[a${i}_c]aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo'
          '$clipVolFilter,apad=whole_dur=$effDurSec,atrim=0:$effDurSec,asetpts=PTS-STARTPTS[a$i]',
        );
      } else {
        filterParts.add('${concatBuf}concat=n=$segCount:v=1:a=0[v${i}_c]');
        filterParts.add(
          '[v${i}_c]scale=${dims.width}:${dims.height}:force_original_aspect_ratio=decrease,'
          'pad=${dims.width}:${dims.height}:(ow-iw)/2:(oh-ih)/2:black,'
          'setsar=1,fps=30,format=yuv420p,settb=AVTB[v$i]',
        );
        filterParts.add('anullsrc=r=44100:cl=stereo:d=$effDurSec[a$i]');
      }
    } else {
      final safeSpeed = c.speed
          .clamp(kStudioMinSpeed, kStudioMaxSpeed)
          .toDouble();
      final speedActive = (safeSpeed - 1.0).abs() > 1e-3;
      final vPtsPrefix = speedActive
          ? 'setpts=(PTS-STARTPTS)/${safeSpeed.toStringAsFixed(4)},'
          : '';
      filterParts.add(
        '[$i:v]${vPtsPrefix}scale=${dims.width}:${dims.height}:force_original_aspect_ratio=decrease,'
        'pad=${dims.width}:${dims.height}:(ow-iw)/2:(oh-ih)/2:black,'
        'setsar=1,fps=30,format=yuv420p,settb=AVTB[v$i]',
      );
      if (useClipAudio) {
        final atempoPart = speedActive ? '${buildAtempoChain(safeSpeed)},' : '';
        filterParts.add(
          '[$i:a]${atempoPart}aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo'
          '$clipVolFilter,apad=whole_dur=$effDurSec,atrim=0:$effDurSec,asetpts=PTS-STARTPTS[a$i]',
        );
      } else {
        filterParts.add('anullsrc=r=44100:cl=stereo:d=$effDurSec[a$i]');
      }
    }
  }

  final validProject = StudioProject(
    id: project.id,
    name: project.name,
    aspectRatio: project.aspectRatio,
    updatedAtMs: project.updatedAtMs,
    clips: List.unmodifiable(clips),
    captions: project.captions,
    audioTracks: project.audioTracks,
  );

  var vCur = 'v0';
  var aCur = 'a0';
  var runningSec = clips.first.effectiveDurationMs / 1000.0;
  for (var i = 1; i < clips.length; i++) {
    final prevClip = clips[i - 1];
    final clipEffSec = clips[i].effectiveDurationMs / 1000.0;
    final transMs = validProject.effectiveTransitionMs(i - 1);
    final xfadeName = prevClip.transition.ffmpegXfadeName;
    final nextV = 'vj$i';
    final nextA = 'aj$i';

    if (transMs > 0 && xfadeName != null) {
      final dSec = transMs / 1000.0;
      final offsetSec = math.max(0.0, runningSec - dSec);
      final dStr = dSec.toStringAsFixed(3);
      final oStr = offsetSec.toStringAsFixed(3);
      filterParts.add(
        '[$vCur][v$i]xfade=transition=$xfadeName:duration=$dStr:offset=$oStr[$nextV]',
      );
      filterParts.add('[$aCur][a$i]acrossfade=d=$dStr:c1=tri:c2=tri[$nextA]');
      runningSec = offsetSec + clipEffSec;
    } else {
      filterParts.add(
        '[$vCur][$aCur][v$i][a$i]concat=n=2:v=1:a=1[$nextV][$nextA]',
      );
      runningSec += clipEffSec;
    }
    vCur = nextV;
    aCur = nextA;
  }

  // Mixing track audio terpisah (F13e-3-tsf).
  var nextInputIdx = clips.length;
  final totalProjectMs = validProject.totalDurationMs;
  final totalSec = (totalProjectMs / 1000.0).toStringAsFixed(3);
  final activeAudioLabels = <String>[];
  for (var k = 0; k < validProject.audioTracks.length; k++) {
    final t = validProject.audioTracks[k];
    if (missingAudioIds.contains(t.id) || isVaultProtectedPath(t.path)) {
      continue;
    }
    if (t.effectiveVolume <= 1e-3) continue;
    final playDurMs = t.playableDurationMs(totalProjectMs);
    if (playDurMs <= 0) continue;

    final audIdx = nextInputIdx++;
    final ssSec = (t.trimStartMs / 1000.0).toStringAsFixed(3);
    final tSec = (playDurMs / 1000.0).toStringAsFixed(3);
    args.addAll(['-ss', ssSec, '-t', tSec, '-i', t.path]);

    final chain = StringBuffer(
      '[$audIdx:a]aresample=44100,aformat=sample_fmts=fltp:channel_layouts=stereo',
    );
    if ((t.effectiveVolume - 1.0).abs() > 1e-3) {
      chain.write(',volume=${t.effectiveVolume.toStringAsFixed(3)}');
    }
    if (t.offsetMs > 0) {
      chain.write(',adelay=${t.offsetMs}|${t.offsetMs}');
    }
    final label = 'atrk$k';
    chain.write(
      ',apad=whole_dur=$totalSec,atrim=0:$totalSec,asetpts=PTS-STARTPTS[$label]',
    );
    filterParts.add(chain.toString());
    activeAudioLabels.add('[$label]');
  }
  if (activeAudioLabels.isNotEmpty) {
    filterParts.add(
      '[$aCur]${activeAudioLabels.join()}amix=inputs=${1 + activeAudioLabels.length}:duration=first:dropout_transition=0:normalize=0[amix_out]',
    );
    aCur = 'amix_out';
  }

  // Overlay PNG teks/caption sesuai rentang waktu proyek (F13e-3-tsf).
  for (var k = 0; k < renderedCaptions.length; k++) {
    final rc = renderedCaptions[k];
    final capIdx = nextInputIdx++;
    args.addAll(['-i', rc.path]);
    final sSec = (rc.startMs / 1000.0).toStringAsFixed(3);
    final eSec = (rc.endMs / 1000.0).toStringAsFixed(3);
    final nextV = 'vcap$k';
    filterParts.add(
      '[$vCur][$capIdx:v]overlay=x=${rc.xPx}:y=${rc.yPx}:enable=\'between(t,$sSec,$eSec)\':eof_action=repeat:shortest=0[$nextV]',
    );
    vCur = nextV;
  }

  args.addAll([
    '-filter_complex',
    filterParts.join(';'),
    '-map',
    '[$vCur]',
    '-map',
    '[$aCur]',
    '-c:v',
    'libx264',
    '-preset',
    'veryfast',
    '-crf',
    '22',
    '-c:a',
    'aac',
    '-b:a',
    '128k',
    '-movflags',
    '+faststart',
    outputPath,
  ]);
  return args;
}

/// Mesin ekspor gabungan multi-klip (`F13e-1-tsf` / `F13e-2-tsf`):
/// 1. **Jalur cepat (Media3 Transformer `EditedMediaItemSequence`)** saat
///    rasio proyek `Asli`, semua klip memiliki status audio seragam, tanpa
///    transisi, dan tanpa perubahan kecepatan.
/// 2. **Fallback universal (FFmpegKit `filter_complex`)** untuk rasio kustom,
///    campuran klip ber-audio & bisu (`anullsrc`), transisi (`xfade`), serta
///    kecepatan konstan / *speed curve*.
abstract final class StudioExporter {
  static const _channel = MethodChannel('galliera/studio_export');

  static StudioExportJob export({
    required StudioProject project,
    required StudioExportResolution resolution,
    required Set<String> missingClipIds,
    Size? firstClipSize,
  }) {
    final job = StudioExportJob._();
    job.result = _run(
      job,
      project: project,
      resolution: resolution,
      missingClipIds: missingClipIds,
      firstClipSize: firstClipSize,
    );
    return job;
  }

  static Future<StudioExportOutcome> _run(
    StudioExportJob job, {
    required StudioProject project,
    required StudioExportResolution resolution,
    required Set<String> missingClipIds,
    Size? firstClipSize,
  }) async {
    final validClips = [
      for (final c in project.clips)
        if (!missingClipIds.contains(c.id) && c.trimmedDurationMs > 0) c,
    ];
    if (validClips.isEmpty) {
      return const StudioExportOutcome(
        status: StudioExportStatus.failed,
        errorMessage: 'Tidak ada klip valid untuk diekspor.',
      );
    }

    Directory? workDir;
    try {
      final tmp = await getTemporaryDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      workDir = Directory(
        '${tmp.path}${Platform.pathSeparator}studio_export_$stamp',
      );
      await workDir.create(recursive: true);
      final outputPath = '${workDir.path}${Platform.pathSeparator}output.mp4';

      final dims = resolveExportDimensions(
        aspect: project.aspectRatio,
        resolution: resolution,
        firstClipSize: firstClipSize,
      );
      final allSameAudio = validClips.every(
        (c) => c.hasAudio == validClips.first.hasAudio,
      );
      final validProject = StudioProject(
        id: project.id,
        name: project.name,
        aspectRatio: project.aspectRatio,
        updatedAtMs: project.updatedAtMs,
        clips: List.unmodifiable(validClips),
        captions: project.captions,
        audioTracks: project.audioTracks,
      );
      final missingAudioIds = findMissingAudioIds(validProject);
      final hasPlayableExternalAudio = validProject.audioTracks.any(
        (t) =>
            !missingAudioIds.contains(t.id) &&
            t.effectiveVolume > 1e-3 &&
            t.playableDurationMs(validProject.totalDurationMs) > 0,
      );
      final canTryMedia3 =
          project.aspectRatio == StudioAspectRatio.original &&
          allSameAudio &&
          !validProject.hasAnyTransition &&
          !validProject.hasAnySpeedEffect &&
          !validProject.hasActiveCaptions &&
          !hasPlayableExternalAudio &&
          !validProject.hasCustomClipVolume;

      String? engineUsed;
      var ok = false;

      if (canTryMedia3 && !job.isCancelled) {
        job.stageLabel.value = 'Menggabungkan dengan Media3…';
        final media3Result = await _tryMedia3(
          job,
          validClips,
          outputPath,
          resolution.shortSide,
        );
        if (job.isCancelled || media3Result == 'cancelled') {
          return const StudioExportOutcome(
            status: StudioExportStatus.cancelled,
          );
        }
        if (media3Result == 'ok' && await _isNonEmptyFile(outputPath)) {
          ok = true;
          engineUsed = 'media3';
        }
      }

      if (!ok && !job.isCancelled) {
        // Hapus sisa output parsial Media3 sebelum fallback FFmpeg.
        final outFile = File(outputPath);
        if (await outFile.exists()) await outFile.delete();
        job.progress.value = 0.0;
        final renderedCaptions = <StudioRenderedCaption>[];
        if (validProject.hasActiveCaptions) {
          job.stageLabel.value = 'Menyiapkan teks & caption…';
          for (var k = 0; k < validProject.captions.length; k++) {
            if (job.isCancelled) {
              return const StudioExportOutcome(
                status: StudioExportStatus.cancelled,
              );
            }
            final cap = validProject.captions[k];
            if (cap.text.trim().isEmpty || cap.durationMs <= 0) continue;
            final pngPath =
                '${workDir.path}${Platform.pathSeparator}caption_$k.png';
            final rendered = await renderStudioCaptionPng(
              caption: cap,
              canvasWidth: dims.width,
              canvasHeight: dims.height,
              projectDurationMs: validProject.totalDurationMs,
              outputPath: pngPath,
            );
            if (rendered != null) renderedCaptions.add(rendered);
          }
        }
        job.stageLabel.value = 'Menyelaraskan klip & mengekspor…';
        ok = await _runFfmpegConcat(
          job,
          validProject,
          validClips,
          outputPath,
          dims,
          renderedCaptions: renderedCaptions,
          missingAudioIds: missingAudioIds,
        );
        if (job.isCancelled) {
          return const StudioExportOutcome(
            status: StudioExportStatus.cancelled,
          );
        }
        if (ok && await _isNonEmptyFile(outputPath)) {
          engineUsed = 'ffmpeg';
        } else {
          ok = false;
        }
      }

      if (!ok) {
        return const StudioExportOutcome(
          status: StudioExportStatus.failed,
          errorMessage: 'Gagal menggabungkan klip video.',
        );
      }

      job.progress.value = 0.99;
      job.stageLabel.value = 'Menyimpan ke galeri…';
      final saved = await MediaSaver.saveClip(
        outputPath,
        sourceTitle: sanitizeStudioFileTitle(project.name),
      );
      job.progress.value = 1.0;
      return StudioExportOutcome(
        status: StudioExportStatus.ok,
        savedAsset: saved,
        engineUsed: engineUsed,
      );
    } catch (e) {
      debugPrint('[StudioExporter] gagal: $e');
      if (job.isCancelled) {
        return const StudioExportOutcome(status: StudioExportStatus.cancelled);
      }
      return const StudioExportOutcome(
        status: StudioExportStatus.failed,
        errorMessage: 'Terjadi kesalahan saat mengekspor proyek.',
      );
    } finally {
      if (workDir != null) {
        try {
          if (await workDir.exists()) {
            await workDir.delete(recursive: true);
          }
        } catch (_) {}
      }
    }
  }

  static Future<bool> _isNonEmptyFile(String path) async {
    final f = File(path);
    return await f.exists() && await f.length() > 0;
  }

  static Future<String> _tryMedia3(
    StudioExportJob job,
    List<StudioClipItem> clips,
    String outputPath,
    int targetHeight,
  ) async {
    job._usingMedia3 = true;
    final poll = Timer.periodic(const Duration(milliseconds: 220), (_) async {
      try {
        final p = await _channel.invokeMethod<int>('progress');
        if (p != null && p >= 0 && !job.isCancelled) {
          job.progress.value = (p / 100.0).clamp(0.0, 0.98);
        }
      } catch (_) {}
    });
    try {
      final status = await _channel.invokeMethod<String>('export', {
        'clips': [
          for (final c in clips)
            {'path': c.path, 'startMs': c.trimStartMs, 'endMs': c.trimEndMs},
        ],
        'output': outputPath,
        'targetHeight': targetHeight,
      });
      return status ?? 'error';
    } catch (e) {
      debugPrint('[StudioExporter] Media3 tidak tersedia/gagal: $e');
      return 'error';
    } finally {
      poll.cancel();
      job._usingMedia3 = false;
    }
  }

  static Future<bool> _runFfmpegConcat(
    StudioExportJob job,
    StudioProject project,
    List<StudioClipItem> clips,
    String outputPath,
    ({int width, int height}) dims, {
    List<StudioRenderedCaption> renderedCaptions = const [],
    Set<String> missingAudioIds = const {},
  }) async {
    final totalMs = project.totalDurationMs;
    final args = buildStudioFfmpegArgs(
      project: project,
      clips: clips,
      outputPath: outputPath,
      dims: dims,
      renderedCaptions: renderedCaptions,
      missingAudioIds: missingAudioIds,
    );

    final completer = Completer<bool>();
    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (finished) async {
        final rc = await finished.getReturnCode();
        if (!completer.isCompleted) {
          completer.complete(!job.isCancelled && ReturnCode.isSuccess(rc));
        }
      },
      null,
      (Statistics stats) {
        if (job.isCancelled || totalMs <= 0) return;
        final t = stats.getTime();
        if (t > 0) {
          final frac = (t / totalMs).clamp(0.0, 0.97);
          final prev = job.progress.value ?? 0.0;
          if (frac > prev) job.progress.value = frac;
        }
      },
    );
    job._ffmpegSessionId = session.getSessionId();
    if (job.isCancelled) {
      await FFmpegKit.cancel(session.getSessionId());
    }
    final ok = await completer.future;
    job._ffmpegSessionId = null;
    return ok;
  }
}
