import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/statistics.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'rust_bridge.dart';

const int kMomentAudioSampleRate = 8000;
const int kMomentLumaWidth = 64;
const int kMomentLumaHeight = 36;
const int kMomentRgbWidth = 48;
const int kMomentRgbHeight = 27;
const int kMomentLumaFps = 3;
const int kMomentDefaultCooldownMs = 1500;
const int kMomentDefaultMaxMarkers = 60;
const String kMomentAlgoVersion = 'v3';

enum MomentDetectionStatus {
  completed,
  cancelled,
  engineUnavailable,
  fileMissing,
  failed,
}

@immutable
class MomentDetectionProgress {
  const MomentDetectionProgress({
    required this.fraction,
    required this.stageLabel,
  });

  final double fraction;
  final String stageLabel;
}

@immutable
class MomentDetectionResult {
  const MomentDetectionResult({
    required this.status,
    this.markers = const [],
    this.fromCache = false,
    this.errorMessage,
  });

  final MomentDetectionStatus status;
  final List<MomentMarker> markers;
  final bool fromCache;
  final String? errorMessage;
}

/// Pegangan pembatalan aktif untuk deteksi momen (membatalkan FFmpeg & Rust).
class MomentDetectionHandle {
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
      RustBridge.instance.cancelMomentJob(rustId);
    }
  }
}

/// Deduplikasi `(timestampMs, kind)` (pertahankan kekuatan tertinggi), batasi
/// jumlah maksimum ke puncak terkuat, lalu urutkan kronologis (`scene` sebelum
/// `beat` bila timestamp sama).
List<MomentMarker> limitAndSortMarkers(
  List<MomentMarker> markers, {
  int maxMarkers = kMomentDefaultMaxMarkers,
}) {
  if (markers.isEmpty) return const [];

  final deduped = <(int, MomentKind), MomentMarker>{};
  for (final m in markers) {
    if (m.timestampMs < 0) continue;
    final key = (m.timestampMs, m.kind);
    final existing = deduped[key];
    if (existing == null || m.strength > existing.strength) {
      deduped[key] = m;
    }
  }

  var list = deduped.values.toList();
  if (maxMarkers > 0 && list.length > maxMarkers) {
    list.sort((a, b) => b.strength.compareTo(a.strength));
    list = list.sublist(0, maxMarkers);
  }

  list.sort((a, b) {
    final cmp = a.timestampMs.compareTo(b.timestampMs);
    if (cmp != 0) return cmp;
    if (a.kind == b.kind) return 0;
    return _momentKindOrder(a.kind).compareTo(_momentKindOrder(b.kind));
  });
  return list;
}

int _momentKindOrder(MomentKind kind) => switch (kind) {
  MomentKind.scene => 0,
  MomentKind.beat => 1,
  MomentKind.manual => 2,
};

/// Cek **MomentCache (`v3`)** secara instan untuk mode deteksi apa pun yang
/// pernah dijalankan pada [videoPath] (urutan prioritas: `all` → `beatOnly` →
/// `sceneOnly`) agar hasil pindai dari Pemutar (`F12a-gvf`) langsung terbaca
/// di Editor Klip (`F12b-tsf`) tanpa memindai ulang.
Future<
  ({String cacheKey, MomentDetectionMode mode, List<MomentMarker> markers})?
>
readCachedMomentsAnyMode({
  required String videoPath,
  int minCooldownMs = kMomentDefaultCooldownMs,
  double sensitivity = 1.0,
  int maxMarkers = kMomentDefaultMaxMarkers,
  bool allowDisk = true,
  MomentCache? cache,
}) async {
  if (videoPath.isEmpty) return null;
  final file = File(videoPath);
  if (!await file.exists()) return null;
  final stat = await file.stat();
  final activeCache = cache ?? MomentCache.instance;
  const order = [
    MomentDetectionMode.all,
    MomentDetectionMode.beatOnly,
    MomentDetectionMode.sceneOnly,
  ];
  for (final mode in order) {
    final key = buildMomentCacheKey(
      path: videoPath,
      fileSize: stat.size,
      modifiedMs: stat.modified.millisecondsSinceEpoch,
      mode: mode,
      cooldownMs: minCooldownMs,
      sensitivity: sensitivity,
      maxMarkers: maxMarkers,
    );
    final hit = await activeCache.read(key, allowDisk: allowDisk);
    if (hit != null) {
      return (cacheKey: key, mode: mode, markers: hit);
    }
  }
  return null;
}

/// Bangun kunci cache deterministik dari metadata file & parameter deteksi.
String buildMomentCacheKey({
  required String path,
  required int fileSize,
  required int modifiedMs,
  required MomentDetectionMode mode,
  required int cooldownMs,
  required double sensitivity,
  required int maxMarkers,
}) {
  final sens = sensitivity.toStringAsFixed(2);
  return '$kMomentAlgoVersion|$path|$fileSize|$modifiedMs|${mode.name}|$cooldownMs|$sens|$maxMarkers';
}

/// Hash FNV-1a 64-bit hex untuk nama file cache disk yang aman lintas OS.
String _cacheFileName(String key) {
  var hash = 0xcbf29ce484222325;
  for (final unit in utf8.encode(key)) {
    hash ^= unit;
    hash = (hash * 0x100000001b3) & 0xffffffffffffffff;
  }
  final hi = ((hash >>> 32) & 0xffffffff).toRadixString(16).padLeft(8, '0');
  final lo = (hash & 0xffffffff).toRadixString(16).padLeft(8, '0');
  return '$hi$lo.json';
}

/// Cache ringan 2 lapis (LRU memori + JSON kecil di `<cache>/moments_cache/`)
/// agar hasil deteksi di Pemutar (`F12a-gvf`) langsung siap dipakai instan di
/// Editor Klip (`F12b-tsf`).
class MomentCache {
  MomentCache({this.maxMemoryEntries = 32, Directory? cacheDirOverride})
    : _cacheDirOverride = cacheDirOverride;

  static final MomentCache instance = MomentCache();

  final int maxMemoryEntries;
  final Directory? _cacheDirOverride;
  final LinkedHashMap<String, List<MomentMarker>> _memory =
      LinkedHashMap<String, List<MomentMarker>>();

  List<MomentMarker>? getMemory(String key) {
    final hit = _memory.remove(key);
    if (hit == null) return null;
    _memory[key] = hit;
    return List.unmodifiable(hit);
  }

  void putMemory(String key, List<MomentMarker> markers) {
    _memory.remove(key);
    _memory[key] = List.unmodifiable(markers);
    while (_memory.length > maxMemoryEntries) {
      _memory.remove(_memory.keys.first);
    }
  }

  Future<Directory> _resolveCacheDir() async {
    final override = _cacheDirOverride;
    if (override != null) return override;
    final base = await getApplicationCacheDirectory();
    return Directory('${base.path}${Platform.pathSeparator}moments_cache');
  }

  Future<List<MomentMarker>?> read(String key, {bool allowDisk = true}) async {
    final mem = getMemory(key);
    if (mem != null) return mem;
    if (!allowDisk) return null;
    try {
      final dir = await _resolveCacheDir();
      final file = File(
        '${dir.path}${Platform.pathSeparator}${_cacheFileName(key)}',
      );
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<Object?, Object?>) return null;
      if (decoded['key'] != key) return null;
      final rawList = decoded['markers'];
      if (rawList is! List) return null;
      final markers = <MomentMarker>[];
      for (final item in rawList) {
        if (item is Map<Object?, Object?>) {
          final parsed = MomentMarker.fromJson(item);
          if (parsed != null) markers.add(parsed);
        }
      }
      putMemory(key, markers);
      return List.unmodifiable(markers);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(
    String key,
    List<MomentMarker> markers, {
    bool allowDisk = true,
  }) async {
    putMemory(key, markers);
    if (!allowDisk) return;
    try {
      final dir = await _resolveCacheDir();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final file = File(
        '${dir.path}${Platform.pathSeparator}${_cacheFileName(key)}',
      );
      final payload = jsonEncode({
        'key': key,
        'markers': [for (final m in markers) m.toJson()],
      });
      await file.writeAsString(payload);
    } catch (e) {
      debugPrint('[MomentCache] gagal simpan cache: $e');
    }
  }

  void clearMemory() => _memory.clear();

  Future<void> clearAll() async {
    _memory.clear();
    try {
      final dir = await _resolveCacheDir();
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (e) {
      debugPrint('[MomentCache] gagal bersihkan cache: $e');
    }
  }
}

/// Memetakan progres lokal suatu tahap `[0..1]` ke rentang global
/// `[rangeStart..rangeEnd]` secara monoton terhadap [lastFraction].
double mapMomentStageProgress({
  required double stageFraction,
  required double rangeStart,
  required double rangeEnd,
  required double lastFraction,
}) {
  final raw =
      rangeStart + stageFraction.clamp(0.0, 1.0) * (rangeEnd - rangeStart);
  final clamped = raw.clamp(0.0, 1.0);
  return clamped < lastFraction ? lastFraction : clamped;
}

Future<bool> _runFfmpegWithProgress({
  required List<String> args,
  required String outputPath,
  required int totalDurationMs,
  MomentDetectionHandle? handle,
  void Function(double stageFraction)? onStageProgress,
}) async {
  if (handle?.isCancelled ?? false) return false;
  final completer = Completer<bool>();
  var lastStage = 0.0;
  final session = await FFmpegKit.executeWithArgumentsAsync(
    args,
    (finishedSession) async {
      final rc = await finishedSession.getReturnCode();
      if (!completer.isCompleted) {
        completer.complete(
          !(handle?.isCancelled ?? false) && ReturnCode.isSuccess(rc),
        );
      }
    },
    null,
    (Statistics stats) {
      if (onStageProgress == null || totalDurationMs <= 0) return;
      final t = stats.getTime();
      if (t <= 0) return;
      final frac = (t / totalDurationMs).clamp(0.0, 0.99);
      if (frac > lastStage) {
        lastStage = frac;
        onStageProgress(frac);
      }
    },
  );
  handle?._attachFfmpeg(session.getSessionId());
  if (handle?.isCancelled ?? false) {
    await FFmpegKit.cancel(session.getSessionId());
  }
  final ok = await completer.future;
  handle?._attachFfmpeg(null);
  if (!ok || (handle?.isCancelled ?? false)) return false;
  final outFile = File(outputPath);
  return await outFile.exists() && await outFile.length() > 0;
}

/// Orkestrasi deteksi **Auto-Beat & Scene Marker** secara offline (`I3d-core`):
/// 1. Ekstrak audio PCM mono 8 kHz &/atau frame raw luma `64×36 @ 3 fps` ke
///    `<appCache>/moments_tmp/` via FFmpeg (`min-gpl`) dengan progres live.
/// 2. Analisis DSP/histogram paralel di Rust `galliera_core` ABI `v6`.
/// 3. Batasi & urutkan penanda, simpan ke [MomentCache], dan selalu bersihkan
///    direktori sementara di blok `finally`.
///
/// **Guard Private Vault (`F10a-lib`):** file sementara hanya ditulis di cache
/// privat aplikasi dan dihapus segera; cache disk dilewati bila `isPrivateVault == true`.
Future<MomentDetectionResult> detectVideoMoments({
  required String videoPath,
  MomentDetectionMode mode = MomentDetectionMode.all,
  int totalDurationMs = 0,
  int minCooldownMs = kMomentDefaultCooldownMs,
  double sensitivity = 1.0,
  int maxMarkers = kMomentDefaultMaxMarkers,
  bool isPrivateVault = false,
  bool forceRefresh = false,
  MomentCache? cache,
  MomentDetectionHandle? handle,
  ValueChanged<MomentDetectionProgress>? onProgress,
}) async {
  final file = File(videoPath);
  if (videoPath.isEmpty || !await file.exists()) {
    return const MomentDetectionResult(
      status: MomentDetectionStatus.fileMissing,
      errorMessage: 'File video tidak ditemukan.',
    );
  }

  final stat = await file.stat();
  final cacheKey = buildMomentCacheKey(
    path: videoPath,
    fileSize: stat.size,
    modifiedMs: stat.modified.millisecondsSinceEpoch,
    mode: mode,
    cooldownMs: minCooldownMs,
    sensitivity: sensitivity,
    maxMarkers: maxMarkers,
  );
  final activeCache = cache ?? MomentCache.instance;
  final allowDiskCache = !isPrivateVault;

  if (!forceRefresh && allowDiskCache) {
    final cached = await activeCache.read(cacheKey, allowDisk: true);
    if (cached != null) {
      onProgress?.call(
        const MomentDetectionProgress(fraction: 1.0, stageLabel: 'Selesai'),
      );
      return MomentDetectionResult(
        status: MomentDetectionStatus.completed,
        markers: cached,
        fromCache: true,
      );
    }
  }

  if (!RustBridge.instance.supportsMomentDetection) {
    return const MomentDetectionResult(
      status: MomentDetectionStatus.engineUnavailable,
      errorMessage: 'Mesin deteksi momen Rust ABI v6 belum tersedia.',
    );
  }

  Directory? workDir;
  try {
    final cacheBase = await getApplicationCacheDirectory();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    workDir = Directory(
      '${cacheBase.path}${Platform.pathSeparator}moments_tmp${Platform.pathSeparator}$stamp',
    );
    await workDir.create(recursive: true);

    final wantAudio =
        mode == MomentDetectionMode.all || mode == MomentDetectionMode.beatOnly;
    final wantScene =
        mode == MomentDetectionMode.all ||
        mode == MomentDetectionMode.sceneOnly;

    final audioRange = switch (mode) {
      MomentDetectionMode.all => (0.0, 0.40),
      MomentDetectionMode.beatOnly => (0.0, 0.95),
      MomentDetectionMode.sceneOnly => (0.0, 0.0),
    };
    final sceneRange = switch (mode) {
      MomentDetectionMode.all => (0.40, 0.96),
      MomentDetectionMode.sceneOnly => (0.0, 0.96),
      MomentDetectionMode.beatOnly => (0.0, 0.0),
    };
    final rustStart = wantScene ? 0.96 : 0.95;

    final useRgbV2 = RustBridge.instance.supportsMomentDetectionV2;
    final frameW = useRgbV2 ? kMomentRgbWidth : kMomentLumaWidth;
    final frameH = useRgbV2 ? kMomentRgbHeight : kMomentLumaHeight;
    final frameChannels = useRgbV2 ? 3 : 1;
    final pixFmt = useRgbV2 ? 'rgb24' : 'gray';

    var lastFraction = 0.0;
    void emit(double stageFraction, (double, double) range, String label) {
      if (handle?.isCancelled ?? false) return;
      if (totalDurationMs <= 0 && range.$2 <= rustStart) {
        onProgress?.call(
          MomentDetectionProgress(fraction: 0.0, stageLabel: label),
        );
        return;
      }
      lastFraction = mapMomentStageProgress(
        stageFraction: stageFraction,
        rangeStart: range.$1,
        rangeEnd: range.$2,
        lastFraction: lastFraction,
      );
      onProgress?.call(
        MomentDetectionProgress(fraction: lastFraction, stageLabel: label),
      );
    }

    var pcmPath = '';
    var lumaPath = '';

    if (wantAudio) {
      if (handle?.isCancelled ?? false) {
        return const MomentDetectionResult(
          status: MomentDetectionStatus.cancelled,
        );
      }
      emit(0.0, audioRange, 'Mengekstrak audio…');
      final candidatePcm = '${workDir.path}${Platform.pathSeparator}audio.pcm';
      final ok = await _runFfmpegWithProgress(
        args: [
          '-y',
          '-i',
          videoPath,
          '-vn',
          '-ac',
          '1',
          '-ar',
          '$kMomentAudioSampleRate',
          '-f',
          's16le',
          candidatePcm,
        ],
        outputPath: candidatePcm,
        totalDurationMs: totalDurationMs,
        handle: handle,
        onStageProgress: (f) => emit(f, audioRange, 'Mengekstrak audio…'),
      );
      if (handle?.isCancelled ?? false) {
        return const MomentDetectionResult(
          status: MomentDetectionStatus.cancelled,
        );
      }
      if (ok) {
        pcmPath = candidatePcm;
      }
      emit(1.0, audioRange, 'Mengekstrak audio…');
    }

    if (wantScene) {
      if (handle?.isCancelled ?? false) {
        return const MomentDetectionResult(
          status: MomentDetectionStatus.cancelled,
        );
      }
      emit(0.0, sceneRange, 'Mengekstrak frame adegan…');
      final candidateLuma =
          '${workDir.path}${Platform.pathSeparator}frames.raw';
      final ok = await _runFfmpegWithProgress(
        args: [
          '-y',
          '-i',
          videoPath,
          '-an',
          '-vf',
          'fps=$kMomentLumaFps,scale=$frameW:$frameH',
          '-pix_fmt',
          pixFmt,
          '-f',
          'rawvideo',
          candidateLuma,
        ],
        outputPath: candidateLuma,
        totalDurationMs: totalDurationMs,
        handle: handle,
        onStageProgress: (f) =>
            emit(f, sceneRange, 'Mengekstrak frame adegan…'),
      );
      if (handle?.isCancelled ?? false) {
        return const MomentDetectionResult(
          status: MomentDetectionStatus.cancelled,
        );
      }
      if (ok) {
        lumaPath = candidateLuma;
      }
      emit(1.0, sceneRange, 'Mengekstrak frame adegan…');
    }

    if (pcmPath.isEmpty && lumaPath.isEmpty) {
      return const MomentDetectionResult(
        status: MomentDetectionStatus.failed,
        errorMessage: 'Tidak ada data audio maupun frame yang bisa dianalisis.',
      );
    }

    final effectiveMode = (pcmPath.isNotEmpty && lumaPath.isNotEmpty)
        ? mode
        : (pcmPath.isNotEmpty
              ? MomentDetectionMode.beatOnly
              : MomentDetectionMode.sceneOnly);

    final rustJobId = RustBridge.instance.nextMomentJobId();
    handle?._attachRust(rustJobId);
    final rustRange = (rustStart, 1.0);
    emit(0.0, rustRange, 'Menganalisis beat & adegan…');

    final rawMarkers = await RustBridge.instance.detectMoments(
      jobId: rustJobId,
      pcmPath: pcmPath,
      sampleRate: kMomentAudioSampleRate,
      lumaPath: lumaPath,
      frameW: frameW,
      frameH: frameH,
      frameChannels: frameChannels,
      lumaFps: kMomentLumaFps.toDouble(),
      mode: effectiveMode,
      minCooldownMs: minCooldownMs,
      sensitivity: sensitivity,
      onProgress: (p) => emit(p, rustRange, 'Menganalisis beat & adegan…'),
    );

    if ((handle?.isCancelled ?? false) || rawMarkers == null) {
      final cancelled = handle?.isCancelled ?? false;
      return MomentDetectionResult(
        status: cancelled
            ? MomentDetectionStatus.cancelled
            : MomentDetectionStatus.failed,
        errorMessage: cancelled ? null : 'Analisis momen gagal dijalankan.',
      );
    }

    final finalMarkers = limitAndSortMarkers(
      rawMarkers,
      maxMarkers: maxMarkers,
    );
    if (allowDiskCache) {
      await activeCache.write(cacheKey, finalMarkers, allowDisk: true);
    }

    onProgress?.call(
      const MomentDetectionProgress(fraction: 1.0, stageLabel: 'Selesai'),
    );
    return MomentDetectionResult(
      status: MomentDetectionStatus.completed,
      markers: finalMarkers,
    );
  } catch (e) {
    debugPrint('[MomentDetector] gagal: $e');
    return MomentDetectionResult(
      status: MomentDetectionStatus.failed,
      errorMessage: e.toString(),
    );
  } finally {
    if (workDir != null) {
      try {
        if (await workDir.exists()) {
          await workDir.delete(recursive: true);
        }
      } catch (e) {
        debugPrint('[MomentDetector] gagal hapus cache sementara: $e');
      }
    }
  }
}
