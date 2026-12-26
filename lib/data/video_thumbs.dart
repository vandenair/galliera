import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

import 'rust_bridge.dart';

/// Kecerahan rata-rata & sebaran (0..1) sebuah gambar kecil.
typedef _Luma = ({double mean, double std});

/// Thumbnail pintar video (seperti galeri One UI).
///
/// Urutan:
/// 1. Thumbnail sistem (MediaStore), bila tidak gelap. Diukur dari gambar
///    yang sudah dimuat tile (murah, tanpa FFmpeg). Android 10+ sudah
///    memakai sampul tertanam untuk thumbnail sistem bila ada.
/// 2. Bila gelap: sampul tertanam di file (mis. unduhan YouTube).
/// 3. Bila tidak ada sampul (video diawali transisi hitam): cari frame yang
///    terang dan berisi di beberapa titik waktu.
///
/// Setiap video diperiksa sekali, di background (FFmpeg/FFprobe di thread
/// native, satu pekerjaan sekaligus, hanya untuk tile yang masih terlihat;
/// antrean dibatasi [_maxQueue] agar scroll cepat tidak menumpuk kerja). Hasil
/// disimpan di cache aplikasi dengan kunci id + waktu ubah:
/// `<kunci>_s.jpg` (grid, ±400 px), `<kunci>_l.jpg` (preview, ±1080 px),
/// `<kunci>.none` (pakai thumbnail sistem).
class VideoThumbs {
  VideoThumbs._();
  static final instance = VideoThumbs._();

  /// Lebih gelap dari ini = thumbnail sistem dianggap gelap.
  static const _darkMean = 0.10;

  /// Frame kandidat dianggap "berisi" bila cukup terang dan tidak polos.
  static const _goodMean = 0.12;
  static const _goodStd = 0.05;

  static bool _isGood(_Luma luma) =>
      luma.mean >= _goodMean && luma.std >= _goodStd;

  /// Jarak maju setelah frame pertama yang lolos (lewati sisa fade-in).
  static const _settle = 0.5;

  /// Naikkan bila aturan pemilihan frame berubah: hasil lama dibuang dan
  /// video diperiksa ulang.
  static const _cacheVersion = 2;
  static const String cacheFolderName = 'video_thumbs_v$_cacheVersion';

  /// Folder persisten untuk sampul video manual (`F10c-gvf`). Disimpan di
  /// `applicationSupportDirectory` agar kebal terhadap `clearCache()` dan
  /// auto-evict cache sistem.
  static const String customFolderName = 'video_custom_thumbs';

  /// Pekerjaan tertunda maksimum; yang lebih lama (tile sudah lewat saat
  /// scroll) dibuang dan diperiksa lagi saat terlihat kembali.
  static const _maxQueue = 12;

  Directory? _dir;
  Directory? _customDir;
  Directory? _testCacheDir;
  Directory? _testCustomDir;
  Future<void>? _init;

  /// Nama file di cache (dibaca sekali saat mulai, lalu dijaga di memori).
  final Set<String> _files = {};

  /// ID asset yang memiliki sampul manual (`<assetId>_s.jpg`) di [_customDir].
  final Set<String> _customIds = {};

  /// Notifier perubahan sampul manual agar grid, album, dan poster viewer
  /// memperbarui thumbnail secara instan tanpa restart aplikasi.
  final ValueNotifier<({int version, String? assetId})> customCoverChanges =
      ValueNotifier((version: 0, assetId: null));

  final Map<String, Future<Uint8List?>> _pending = {};
  final Queue<_Job> _queue = Queue();
  bool _running = false;

  static String keyOf(AssetEntity asset) =>
      '${asset.id}_${asset.modifiedDateSecond ?? 0}';

  /// Konfigurasi direktori palsu khusus unit test (tanpa `path_provider`).
  @visibleForTesting
  void configureForTest({
    required Directory cacheDir,
    required Directory customDir,
  }) {
    _testCacheDir = cacheDir;
    _testCustomDir = customDir;
    _dir = null;
    _customDir = null;
    _init = null;
    _files.clear();
    _customIds.clear();
    customCoverChanges.value = (version: 0, assetId: null);
  }

  /// Kembalikan state singleton setelah unit test.
  @visibleForTesting
  void resetForTest() {
    _testCacheDir = null;
    _testCustomDir = null;
    _dir = null;
    _customDir = null;
    _init = null;
    _files.clear();
    _customIds.clear();
    customCoverChanges.value = (version: 0, assetId: null);
  }

  void _bumpCustomCover(String? assetId) {
    customCoverChanges.value = (
      version: customCoverChanges.value.version + 1,
      assetId: assetId,
    );
  }

  Future<void> _ensureInit() => _init ??= () async {
    try {
      final cacheBase = _testCacheDir ?? await getApplicationCacheDirectory();
      // Cache versi lama (aturan pemilihan frame sebelumnya) dihapus.
      if (_testCacheDir == null) {
        for (var v = 1; v < _cacheVersion; v++) {
          final old = Directory(
            '${cacheBase.path}/video_thumbs${v == 1 ? '' : '_v$v'}',
          );
          if (await old.exists()) await old.delete(recursive: true);
        }
      }
      final dir =
          _testCacheDir ??
          Directory('${cacheBase.path}/video_thumbs_v$_cacheVersion');
      await dir.create(recursive: true);
      _dir = dir;
      await for (final entity in dir.list()) {
        _files.add(entity.uri.pathSegments.last);
      }

      final customDir =
          _testCustomDir ??
          Directory(
            '${(await getApplicationSupportDirectory()).path}/$customFolderName',
          );
      await customDir.create(recursive: true);
      _customDir = customDir;
      await for (final entity in customDir.list()) {
        final name = entity.uri.pathSegments.last;
        if (name.endsWith('_s.jpg')) {
          _customIds.add(name.substring(0, name.length - '_s.jpg'.length));
        }
      }
      if (_customIds.isNotEmpty) {
        _bumpCustomCover(null);
      }
    } catch (e) {
      debugPrint('Init cache thumbnail video gagal: $e');
    }
  }();

  /// Apakah video dengan [assetId] memakai sampul manual (sinkron).
  bool hasCustomCover(String assetId) => _customIds.contains(assetId);

  /// File sampul manual kecil (`_s.jpg`) secara sinkron bila tersedia.
  /// Pada cold start (sebelum [_ensureInit] selesai), memicu inisialisasi
  /// latar belakang agar tile yang sudah terlanjur dirender dari
  /// `ThumbDiskCache` segera diperbarui lewat [customCoverChanges].
  File? cachedCustomSmallFileSync(String assetId) {
    if (_init == null) {
      unawaited(_ensureInit());
      return null;
    }
    final dir = _customDir;
    if (dir == null || !_customIds.contains(assetId)) return null;
    return File('${dir.path}/${assetId}_s.jpg');
  }

  /// Baca bytes sampul manual kecil (grid) bila ada.
  Future<Uint8List?> cachedCustomSmall(String assetId) =>
      _readCustom('${assetId}_s.jpg');

  /// Baca bytes sampul manual besar (preview) bila ada.
  Future<Uint8List?> cachedCustomLarge(String assetId) =>
      _readCustom('${assetId}_l.jpg');

  Future<Uint8List?> _readCustom(String name) async {
    await _ensureInit();
    final dir = _customDir;
    if (dir == null) return null;
    final file = File('${dir.path}/$name');
    if (!await file.exists()) {
      if (name.endsWith('_s.jpg')) {
        _customIds.remove(name.substring(0, name.length - '_s.jpg'.length));
      }
      return null;
    }
    try {
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  /// Ekstrak satu frame pratinjau ringan untuk pemilih sampul video.
  Future<Uint8List?> extractFramePreview(
    String videoPath,
    Duration position,
  ) async {
    await _ensureInit();
    final dir = _dir;
    if (dir == null) return null;
    final tmpPath =
        '${dir.path}/cover_preview_${DateTime.now().microsecondsSinceEpoch}.jpg';
    final seconds = math.max(0.0, position.inMilliseconds / 1000.0);
    try {
      final ok = await _run([
        '-y',
        '-ss',
        seconds.toStringAsFixed(2),
        '-i',
        videoPath,
        '-frames:v',
        '1',
        '-vf',
        'scale=w=720:h=720:force_original_aspect_ratio=decrease',
        '-q:v',
        '5',
        tmpPath,
      ], tmpPath);
      if (!ok) return null;
      return await File(tmpPath).readAsBytes();
    } finally {
      unawaited(_delete(tmpPath));
    }
  }

  /// Simpan sampul manual dari frame video pada [position] (`F10c-gvf`).
  /// Mengembalikan bytes `_s.jpg` bila berhasil, atau null bila gagal.
  Future<Uint8List?> setCustomCover({
    required AssetEntity asset,
    required String videoPath,
    required Duration position,
  }) async {
    await _ensureInit();
    final customDir = _customDir;
    if (customDir == null) return null;
    final small = '${customDir.path}/${asset.id}_s.jpg';
    final large = '${customDir.path}/${asset.id}_l.jpg';
    final seconds = math.max(0.0, position.inMilliseconds / 1000.0);
    final ok = await _extract(videoPath, small, large, at: seconds);
    if (!ok) return null;
    final smallBytes = await File(small).readAsBytes();
    _customIds.add(asset.id);
    _bumpCustomCover(asset.id);
    return smallBytes;
  }

  /// Tulis langsung bytes sampul manual (khusus unit test).
  @visibleForTesting
  Future<void> saveCustomCoverBytes({
    required String assetId,
    required Uint8List smallBytes,
    required Uint8List largeBytes,
  }) async {
    await _ensureInit();
    final customDir = _customDir;
    if (customDir == null) {
      throw StateError('Direktori sampul kustom belum tersedia');
    }
    await File('${customDir.path}/${assetId}_s.jpg').writeAsBytes(smallBytes);
    await File('${customDir.path}/${assetId}_l.jpg').writeAsBytes(largeBytes);
    _customIds.add(assetId);
    _bumpCustomCover(assetId);
  }

  /// Hapus sampul manual dan kembalikan video ke thumbnail otomatis/sistem.
  Future<void> resetCustomCover(String assetId) async {
    await _ensureInit();
    final customDir = _customDir;
    if (customDir != null) {
      await _delete('${customDir.path}/${assetId}_s.jpg');
      await _delete('${customDir.path}/${assetId}_l.jpg');
    }
    _customIds.remove(assetId);
    _bumpCustomCover(assetId);
  }

  /// Thumbnail kecil (grid) dari sampul manual (prioritas utama) atau cache
  /// pintar. null = pakai thumbnail sistem / belum diperiksa.
  Future<Uint8List?> cachedSmall(AssetEntity asset) async {
    final custom = await cachedCustomSmall(asset.id);
    if (custom != null) return custom;
    return _readCached('${keyOf(asset)}_s.jpg');
  }

  /// Gambar diam besar (preview) dari sampul manual (prioritas utama) atau
  /// cache pintar.
  Future<Uint8List?> cachedLarge(AssetEntity asset) async {
    final custom = await cachedCustomLarge(asset.id);
    if (custom != null) return custom;
    return _readCached('${keyOf(asset)}_l.jpg');
  }

  /// Hapus seluruh isi cache thumbnail video (`video_thumbs_v2`) dan
  /// kosongkan antrean tunggu tanpa menyentuh folder lain (sampul manual di
  /// `video_custom_thumbs` tetap aman).
  Future<void> clearCache() async {
    await _ensureInit();
    while (_queue.isNotEmpty) {
      final job = _queue.removeFirst();
      _pending.remove(job.key);
      if (!job.completer.isCompleted) job.completer.complete(null);
    }
    _files.clear();
    final dir = _dir;
    if (dir == null) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      debugPrint('Clear VideoThumbs gagal: $e');
    }
  }

  Future<Uint8List?> _readCached(String name) async {
    await _ensureInit();
    final dir = _dir;
    if (dir == null || !_files.contains(name)) return null;
    try {
      return await File('${dir.path}/$name').readAsBytes();
    } catch (_) {
      _files.remove(name);
      return null;
    }
  }

  /// Belum pernah diperiksa (sinkron; false selama cache belum siap atau bila
  /// video sudah memakai sampul manual).
  bool needsCheck(AssetEntity asset) {
    if (_dir == null || hasCustomCover(asset.id)) return false;
    final key = keyOf(asset);
    return !_files.contains('${key}_s.jpg') && !_files.contains('$key.none');
  }

  /// Sudah diperiksa sebelumnya (hasil apa pun).
  Future<bool> _decided(String key) async {
    await _ensureInit();
    return _files.contains('${key}_s.jpg') || _files.contains('$key.none');
  }

  /// Periksa video yang belum pernah diperiksa. [systemThumb] = thumbnail
  /// sistem yang sudah dimuat tile (untuk mengukur gelap tidaknya).
  /// Selesai dengan thumbnail kecil pengganti, atau null bila thumbnail
  /// sistem tetap dipakai. Sampul manual selalu diutamakan.
  Future<Uint8List?> resolve(AssetEntity asset, Uint8List? systemThumb) {
    final key = keyOf(asset);
    return _pending[key] ??= () async {
      try {
        await _ensureInit();
        if (hasCustomCover(asset.id)) return cachedCustomSmall(asset.id);
        if (await _decided(key)) return cachedSmall(asset);
        final completer = Completer<Uint8List?>();
        _queue.add(_Job(asset, key, systemThumb, completer));
        while (_queue.length > _maxQueue) {
          _queue.removeFirst().completer.complete(null);
        }
        _pump();
        return await completer.future;
      } finally {
        _pending.remove(key);
      }
    }();
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    while (_queue.isNotEmpty) {
      // Terbaru dulu: tile yang baru terlihat (scroll) didahulukan.
      final job = _queue.removeLast();
      Uint8List? result;
      try {
        result = await _process(job);
      } catch (e) {
        debugPrint('Thumbnail pintar gagal (${job.key}): $e');
      }
      job.completer.complete(result);
    }
    _running = false;
  }

  Future<Uint8List?> _process(_Job job) async {
    final stopwatch = Stopwatch()..start();
    final result = await _decide(job);
    if (kDebugMode) {
      debugPrint(
        '[Thumb] ${job.asset.title}: ${result.$2} '
        '(${stopwatch.elapsedMilliseconds} ms)',
      );
    }
    return result.$1;
  }

  /// Hasil + alasan (untuk log debug).
  Future<(Uint8List?, String)> _decide(_Job job) async {
    final dir = _dir;
    if (dir == null) return (null, 'cache tidak tersedia');

    // 1. Thumbnail sistem tidak gelap → tetap dipakai (tanpa FFmpeg).
    final systemLuma = job.systemThumb == null
        ? null
        : await _measure(job.systemThumb!);
    if (systemLuma != null && systemLuma.mean >= _darkMean) {
      await _markNone(job.key);
      return (
        null,
        'thumbnail sistem ok (terang ${systemLuma.mean.toStringAsFixed(2)})',
      );
    }

    final file = await job.asset.file;
    if (file == null) return (null, 'file tidak ada');
    final input = file.path;
    final small = '${dir.path}/${job.key}_s.jpg';
    final large = '${dir.path}/${job.key}_l.jpg';

    // 2. Sampul tertanam.
    final coverIndex = await _attachedPicIndex(input);
    if (coverIndex != null &&
        await _extract(input, small, large, map: '0:$coverIndex')) {
      return (await _commit(job.key, small), 'sampul tertanam');
    }

    // 3. Cari frame yang terang & berisi.
    final duration = job.asset.duration.toDouble();
    final times = <double>{
      for (final t in [
        1.0,
        3.0,
        duration * 0.1,
        duration * 0.25,
        duration * 0.5,
      ])
        if (t > 0 && t < duration - 0.2) double.parse(t.toStringAsFixed(2)),
    }.toList()..sort();
    if (times.isEmpty && duration > 0) times.add(duration / 2);

    final probe = '${dir.path}/${job.key}_probe.jpg';
    double? bestTime;
    var bestScore = -1.0;
    for (final t in times) {
      if (!await _extractSmallAt(input, probe, t)) continue;
      final luma = await _measure(await File(probe).readAsBytes());
      if (luma == null) continue;
      if (_isGood(luma)) {
        bestTime = t;
        // Frame pertama yang lolos sering masih di ujung transisi hitam
        // (fade-in): majukan sedikit bila frame sesudahnya juga bagus.
        final later = t + _settle;
        if (later < duration - 0.2 &&
            await _extractSmallAt(input, probe, later)) {
          final laterLuma = await _measure(await File(probe).readAsBytes());
          if (laterLuma != null && _isGood(laterLuma)) {
            bestTime = double.parse(later.toStringAsFixed(2));
          }
        }
        break;
      }
      final score = luma.mean + luma.std;
      if (score > bestScore) {
        bestScore = score;
        bestTime = t;
      }
    }
    unawaited(_delete(probe));

    if (bestTime == null ||
        !await _extract(input, small, large, at: bestTime)) {
      await _markNone(job.key);
      return (null, 'tidak ada frame yang lebih baik');
    }
    return (
      await _commit(job.key, small),
      'frame detik ${bestTime.toStringAsFixed(1)} '
          '(sistem gelap ${systemLuma?.mean.toStringAsFixed(2)})',
    );
  }

  Future<Uint8List?> _commit(String key, String smallPath) async {
    _files
      ..add('${key}_s.jpg')
      ..add('${key}_l.jpg');
    return File(smallPath).readAsBytes();
  }

  Future<void> _markNone(String key) async {
    final dir = _dir;
    if (dir == null) return;
    try {
      await File('${dir.path}/$key.none').create();
      _files.add('$key.none');
    } catch (_) {}
  }

  /// Indeks stream sampul (disposition attached_pic), bila ada.
  Future<int?> _attachedPicIndex(String input) async {
    try {
      final session = await FFprobeKit.getMediaInformation(input);
      final info = session.getMediaInformation();
      for (final stream in info?.getStreams() ?? const []) {
        final disposition = stream.getAllProperties()?['disposition'];
        if (stream.getType() == 'video' &&
            disposition is Map &&
            disposition['attached_pic'] == 1) {
          return stream.getIndex();
        }
      }
    } catch (e) {
      debugPrint('Probe sampul gagal: $e');
    }
    return null;
  }

  /// Satu frame kecil di detik [at] (untuk diukur).
  Future<bool> _extractSmallAt(String input, String output, double at) {
    return _run([
      '-y',
      '-ss',
      at.toStringAsFixed(2),
      '-i',
      input,
      '-frames:v',
      '1',
      '-vf',
      'scale=160:-2',
      '-q:v',
      '6',
      output,
    ], output);
  }

  /// Hasil akhir: versi kecil (grid) dan besar (preview) dari sampul
  /// ([map]) atau frame di detik [at].
  Future<bool> _extract(
    String input,
    String small,
    String large, {
    String? map,
    double? at,
  }) async {
    final source = [
      '-y',
      if (at != null) ...['-ss', at.toStringAsFixed(2)],
      '-i',
      input,
      if (map != null) ...['-map', map],
      '-frames:v',
      '1',
    ];
    final okLarge = await _run([
      ...source,
      '-vf',
      'scale=w=1080:h=1080:force_original_aspect_ratio=decrease',
      '-q:v',
      '4',
      large,
    ], large);
    if (!okLarge) return false;
    // Versi kecil dari hasil besar (murah, tanpa decode video lagi).
    return _run([
      '-y',
      '-i',
      large,
      '-vf',
      'scale=w=400:h=400:force_original_aspect_ratio=increase',
      '-q:v',
      '5',
      small,
    ], small);
  }

  Future<bool> _run(List<String> args, String output) async {
    try {
      final session = await FFmpegKit.executeWithArguments(args);
      final code = await session.getReturnCode();
      return ReturnCode.isSuccess(code) && await File(output).exists();
    } catch (e) {
      debugPrint('FFmpeg thumbnail gagal: $e');
      return false;
    }
  }

  /// Ukur kecerahan gambar (via Rust bila tersedia, fallback decode 24 px).
  static Future<_Luma?> _measure(Uint8List bytes) async {
    if (RustBridge.instance.isAvailable) {
      final metrics = await RustBridge.instance.analyzeFrameBytes(bytes);
      if (metrics != null) {
        return (mean: metrics.lumaMean, std: metrics.lumaStd);
      }
    }
    try {
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 24);
      final frame = await codec.getNextFrame();
      final data = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      frame.image.dispose();
      codec.dispose();
      if (data == null) return null;
      final n = data.lengthInBytes ~/ 4;
      if (n == 0) return null;
      var sum = 0.0;
      var sumSq = 0.0;
      for (var i = 0; i < n; i++) {
        final r = data.getUint8(i * 4);
        final g = data.getUint8(i * 4 + 1);
        final b = data.getUint8(i * 4 + 2);
        final y = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
        sum += y;
        sumSq += y * y;
      }
      final mean = sum / n;
      final variance = math.max(0.0, sumSq / n - mean * mean);
      return (mean: mean, std: math.sqrt(variance));
    } catch (_) {
      return null;
    }
  }

  static Future<void> _delete(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }
}

class _Job {
  _Job(this.asset, this.key, this.systemThumb, this.completer);

  final AssetEntity asset;
  final String key;
  final Uint8List? systemThumb;
  final Completer<Uint8List?> completer;
}
