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

  /// Pekerjaan tertunda maksimum; yang lebih lama (tile sudah lewat saat
  /// scroll) dibuang dan diperiksa lagi saat terlihat kembali.
  static const _maxQueue = 12;

  Directory? _dir;
  Future<void>? _init;

  /// Nama file di cache (dibaca sekali saat mulai, lalu dijaga di memori).
  final Set<String> _files = {};

  final Map<String, Future<Uint8List?>> _pending = {};
  final Queue<_Job> _queue = Queue();
  bool _running = false;

  static String keyOf(AssetEntity asset) =>
      '${asset.id}_${asset.modifiedDateSecond ?? 0}';

  Future<void> _ensureInit() => _init ??= () async {
    try {
      final base = await getApplicationCacheDirectory();
      // Cache versi lama (aturan pemilihan frame sebelumnya) dihapus.
      for (var v = 1; v < _cacheVersion; v++) {
        final old = Directory(
          '${base.path}/video_thumbs${v == 1 ? '' : '_v$v'}',
        );
        if (await old.exists()) await old.delete(recursive: true);
      }
      final dir = Directory('${base.path}/video_thumbs_v$_cacheVersion');
      await dir.create(recursive: true);
      _dir = dir;
      await for (final entity in dir.list()) {
        _files.add(entity.uri.pathSegments.last);
      }
    } catch (e) {
      debugPrint('Init cache thumbnail video gagal: $e');
    }
  }();

  /// Thumbnail kecil (grid) dari cache, bila video ini sudah diputuskan
  /// memakai thumbnail pintar. null = pakai thumbnail sistem / belum
  /// diperiksa.
  Future<Uint8List?> cachedSmall(AssetEntity asset) =>
      _readCached('${keyOf(asset)}_s.jpg');

  /// Gambar diam besar (preview) dari cache, bila ada.
  Future<Uint8List?> cachedLarge(AssetEntity asset) =>
      _readCached('${keyOf(asset)}_l.jpg');

  /// Hapus seluruh isi cache thumbnail video (`video_thumbs_v2`) dan
  /// kosongkan antrean tunggu tanpa menyentuh folder lain.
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

  /// Belum pernah diperiksa (sinkron; false selama cache belum siap).
  bool needsCheck(AssetEntity asset) {
    if (_dir == null) return false;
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
  /// sistem tetap dipakai.
  Future<Uint8List?> resolve(AssetEntity asset, Uint8List? systemThumb) {
    final key = keyOf(asset);
    return _pending[key] ??= () async {
      try {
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
