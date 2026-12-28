import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Jumlah default bucket amplitudo waveform mini pada Editor Klip (`F12b-tsf`).
const int kDefaultWaveformBuckets = 280;

/// Sample rate ekstraksi audio PCM mono ringan (selaras pipeline `I3d-core`).
const int kWaveformSampleRate = 8000;

/// Downsample buffer audio PCM signed 16-bit little-endian (mono) menjadi
/// daftar puncak amplitudo ternormalisasi `0.0..1.0`.
///
/// - Mengembalikan daftar kosong bila [pcmBytes] terlalu pendek (`< 2` byte)
///   atau [bucketCount] `<= 0`.
/// - Bila seluruh sampel bernilai nol (audio hening), mengembalikan daftar
///   berisi `0.0` tanpa `NaN` / pembagian nol.
List<double> downsamplePcm16ToWaveform(
  Uint8List pcmBytes, {
  int bucketCount = kDefaultWaveformBuckets,
}) {
  final sampleCount = pcmBytes.length ~/ 2;
  if (sampleCount <= 0 || bucketCount <= 0) return const [];

  final actualBuckets = math.min(bucketCount, sampleCount);
  final data = ByteData.sublistView(pcmBytes);
  final peaks = List<double>.filled(actualBuckets, 0.0);

  var maxPeak = 0.0;
  for (var b = 0; b < actualBuckets; b++) {
    final start = (b * sampleCount) ~/ actualBuckets;
    final end = math.max(start + 1, ((b + 1) * sampleCount) ~/ actualBuckets);
    final safeEnd = math.min(end, sampleCount);

    var peak = 0;
    for (var i = start; i < safeEnd; i++) {
      final s = data.getInt16(i * 2, Endian.little);
      final abs = s == -32768 ? 32768 : s.abs();
      if (abs > peak) peak = abs;
    }

    final normalized = peak / 32768.0;
    peaks[b] = normalized;
    if (normalized > maxPeak) maxPeak = normalized;
  }

  if (maxPeak <= 0.0) {
    return peaks;
  }

  for (var b = 0; b < actualBuckets; b++) {
    peaks[b] = (peaks[b] / maxPeak).clamp(0.0, 1.0);
  }
  return peaks;
}

/// Ambil irisan bucket [waveform] yang berkorespondensi dengan rentang waktu
/// `[startMs, endMs]` dari video berdurasi [totalMs].
List<double> sliceWaveformForRange(
  List<double> waveform, {
  required int totalMs,
  required int startMs,
  required int endMs,
}) {
  if (waveform.isEmpty || totalMs <= 0) return const [];
  final s = startMs.clamp(0, totalMs);
  final e = endMs.clamp(s, totalMs);
  if (e <= s) return const [];

  final len = waveform.length;
  final startIdx = ((s / totalMs) * len).floor().clamp(0, len - 1);
  final endIdx = ((e / totalMs) * len).ceil().clamp(startIdx + 1, len);
  return waveform.sublist(startIdx, endIdx);
}

/// Fungsi *top-level* untuk `Isolate.run` agar tidak menangkap `this`/`State`.
List<double> _downsamplePcmFileIsolate((String pcmPath, int bucketCount) args) {
  final file = File(args.$1);
  if (!file.existsSync()) return const [];
  final bytes = file.readAsBytesSync();
  return downsamplePcm16ToWaveform(bytes, bucketCount: args.$2);
}

/// Bangun kunci cache deterministik untuk waveform mini video.
String buildWaveformCacheKey({
  required String path,
  required int fileSize,
  required int modifiedMs,
  int bucketCount = kDefaultWaveformBuckets,
}) {
  return 'wf_v1|$path|$fileSize|$modifiedMs|$bucketCount';
}

String _waveformCacheFileName(String key) {
  var hash = 0xcbf29ce484222325;
  for (final unit in utf8.encode(key)) {
    hash ^= unit;
    hash = (hash * 0x100000001b3) & 0xffffffffffffffff;
  }
  final hi = ((hash >>> 32) & 0xffffffff).toRadixString(16).padLeft(8, '0');
  final lo = (hash & 0xffffffff).toRadixString(16).padLeft(8, '0');
  return 'wf_$hi$lo.json';
}

/// Cache 2 lapis ringan (LRU memori + JSON kecil di `<cache>/moments_cache/`)
/// agar waveform mini tidak diekstrak ulang saat zoom atau buka ulang Editor.
class WaveformCache {
  WaveformCache({this.maxMemoryEntries = 16, Directory? cacheDirOverride})
    : _cacheDirOverride = cacheDirOverride;

  static final WaveformCache instance = WaveformCache();

  final int maxMemoryEntries;
  final Directory? _cacheDirOverride;
  final LinkedHashMap<String, List<double>> _memory =
      LinkedHashMap<String, List<double>>();

  List<double>? getMemory(String key) {
    final hit = _memory.remove(key);
    if (hit == null) return null;
    _memory[key] = hit;
    return List.unmodifiable(hit);
  }

  void putMemory(String key, List<double> peaks) {
    _memory.remove(key);
    _memory[key] = List.unmodifiable(peaks);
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

  Future<List<double>?> read(String key, {bool allowDisk = true}) async {
    final mem = getMemory(key);
    if (mem != null) return mem;
    if (!allowDisk) return null;
    try {
      final dir = await _resolveCacheDir();
      final file = File(
        '${dir.path}${Platform.pathSeparator}${_waveformCacheFileName(key)}',
      );
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<Object?, Object?>) return null;
      if (decoded['key'] != key) return null;
      final raw = decoded['peaks'];
      if (raw is! List) return null;
      final peaks = <double>[
        for (final v in raw)
          if (v is num && v.isFinite) v.toDouble().clamp(0.0, 1.0),
      ];
      putMemory(key, peaks);
      return List.unmodifiable(peaks);
    } catch (_) {
      return null;
    }
  }

  Future<void> write(
    String key,
    List<double> peaks, {
    bool allowDisk = true,
  }) async {
    putMemory(key, peaks);
    if (!allowDisk) return;
    try {
      final dir = await _resolveCacheDir();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final file = File(
        '${dir.path}${Platform.pathSeparator}${_waveformCacheFileName(key)}',
      );
      final encoded = [
        for (final p in peaks) double.parse(p.toStringAsFixed(4)),
      ];
      await file.writeAsString(jsonEncode({'key': key, 'peaks': encoded}));
    } catch (e) {
      debugPrint('[WaveformCache] gagal simpan cache: $e');
    }
  }

  void clearMemory() => _memory.clear();
}

/// Ekstrak waveform amplitudo mini secara offline & non-blokir:
/// 1. Cek [WaveformCache] terlebih dahulu (memori + disk kecuali vault).
/// 2. Ekstrak PCM mono 8 kHz s16le ke `<appCache>/moments_tmp/` via FFmpeg.
/// 3. Downsample di `Isolate.run` lewat fungsi *top-level*.
/// 4. Selalu hapus direktori sementara di `finally`. Fail-safe kembalikan `[]`
///    jika video tidak punya track audio atau proses gagal.
Future<List<double>> extractAudioWaveform({
  required String videoPath,
  int bucketCount = kDefaultWaveformBuckets,
  bool isPrivateVault = false,
  WaveformCache? cache,
}) async {
  if (videoPath.isEmpty || bucketCount <= 0) return const [];
  final file = File(videoPath);
  if (!await file.exists()) return const [];

  final stat = await file.stat();
  final key = buildWaveformCacheKey(
    path: videoPath,
    fileSize: stat.size,
    modifiedMs: stat.modified.millisecondsSinceEpoch,
    bucketCount: bucketCount,
  );
  final activeCache = cache ?? WaveformCache.instance;
  final allowDisk = !isPrivateVault;

  final cached = await activeCache.read(key, allowDisk: allowDisk);
  if (cached != null) return cached;

  Directory? workDir;
  try {
    final cacheBase = await getApplicationCacheDirectory();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final nonce = videoPath.hashCode.toUnsigned(16).toRadixString(16);
    workDir = Directory(
      '${cacheBase.path}${Platform.pathSeparator}moments_tmp${Platform.pathSeparator}wf_${stamp}_$nonce',
    );
    await workDir.create(recursive: true);

    final pcmPath = '${workDir.path}${Platform.pathSeparator}audio.pcm';
    final completer = Completer<bool>();
    await FFmpegKit.executeWithArgumentsAsync(
      [
        '-v',
        'error',
        '-y',
        '-i',
        videoPath,
        '-vn',
        '-ac',
        '1',
        '-ar',
        '$kWaveformSampleRate',
        '-f',
        's16le',
        pcmPath,
      ],
      (session) async {
        final rc = await session.getReturnCode();
        if (!completer.isCompleted) {
          completer.complete(ReturnCode.isSuccess(rc));
        }
      },
    );

    final ok = await completer.future;
    if (!ok) return const [];
    final pcmFile = File(pcmPath);
    if (!await pcmFile.exists() || await pcmFile.length() < 2) {
      return const [];
    }

    final peaks = await Isolate.run(
      () => _downsamplePcmFileIsolate((pcmPath, bucketCount)),
    );
    if (peaks.isEmpty) return const [];
    await activeCache.write(key, peaks, allowDisk: allowDisk);
    return peaks;
  } catch (e) {
    debugPrint('[WaveformService] ekstraksi gagal (fail-safe): $e');
    return const [];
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
