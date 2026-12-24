import 'dart:async';
import 'dart:io';

import 'package:photo_manager/photo_manager.dart';

import 'rust_bridge.dart';
import 'thumb_disk_cache.dart';

/// Pre-warmer thumbnail latar belakang memakai engine paralel Rust.
///
/// Berjalan setelah jeda idle ([debounceDelay]) dalam batch kecil ([batchSize])
/// dan otomatis berhenti saat aplikasi masuk latar belakang (`pause()`).
class ThumbPrewarmer {
  ThumbPrewarmer({
    Future<int> Function(List<ThumbBatchPair> pairs)? batchRunner,
    bool Function()? isEngineAvailable,
    Future<String?> Function(String key)? outputPathFor,
    Future<String?> Function(AssetEntity asset)? inputPathFor,
    void Function(String key)? onCached,
    this.debounceDelay = const Duration(milliseconds: 800),
    this.batchSize = 24,
    this.maxPerRun = 360,
  }) : _batchRunner = batchRunner ?? RustBridge.instance.generateThumbsBatch,
       _isEngineAvailable =
           isEngineAvailable ?? (() => RustBridge.instance.isAvailable),
       _outputPathFor = outputPathFor ?? ThumbDiskCache.instance.pathFor,
       _inputPathFor = inputPathFor ?? _defaultInputPath,
       _onCached = onCached ?? ThumbDiskCache.instance.markCached;

  final Future<int> Function(List<ThumbBatchPair> pairs) _batchRunner;
  final bool Function() _isEngineAvailable;
  final Future<String?> Function(String key) _outputPathFor;
  final Future<String?> Function(AssetEntity asset) _inputPathFor;
  final void Function(String key) _onCached;

  final Duration debounceDelay;
  final int batchSize;
  final int maxPerRun;

  static const int _resolveParallelism = 6;

  final Set<String> _seenKeys = {};
  Timer? _debounce;
  List<AssetEntity> _latestAssets = const [];
  int _generation = 0;
  bool _paused = false;
  bool _disposed = false;

  static Future<String?> _defaultInputPath(AssetEntity asset) async {
    final file = await asset.file;
    return file?.path;
  }

  static String _keyOf(AssetEntity asset) =>
      '${asset.id}_${asset.modifiedDateSecond ?? 0}';

  /// Jadwalkan pre-warming untuk daftar aset terbaru setelah jeda idle.
  void schedule(List<AssetEntity> assets) {
    if (_disposed || _paused || assets.isEmpty) return;
    _latestAssets = assets;
    _debounce?.cancel();
    final gen = ++_generation;
    _debounce = Timer(debounceDelay, () => unawaited(_run(gen)));
  }

  /// Hentikan sementara proses batch (mis. saat aplikasi ke latar belakang).
  void pause() {
    _paused = true;
    _debounce?.cancel();
    _generation++;
  }

  /// Lanjutkan izin penjadwalan saat aplikasi kembali aktif.
  void resume() {
    _paused = false;
  }

  /// Bersihkan timer dan tandai pre-warmer tidak aktif.
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _generation++;
  }

  Future<void> _run(int gen) async {
    if (_disposed || _paused || gen != _generation) return;
    if (!_isEngineAvailable()) return;

    final snapshot = _latestAssets;
    final candidates = <({AssetEntity asset, String key, String outPath})>[];

    for (final asset in snapshot) {
      if (_disposed || _paused || gen != _generation) return;
      if (asset.type != AssetType.image) continue;
      final key = _keyOf(asset);
      if (_seenKeys.contains(key)) continue;

      final outPath = await _outputPathFor(key);
      if (outPath == null || outPath.isEmpty) continue;
      if (File(outPath).existsSync()) {
        _seenKeys.add(key);
        _onCached(key);
        continue;
      }
      candidates.add((asset: asset, key: key, outPath: outPath));
      if (candidates.length >= maxPerRun) break;
    }

    if (candidates.isEmpty) return;

    final batch = <ThumbBatchPair>[];
    final batchKeys = <String>[];

    for (var i = 0; i < candidates.length; i += _resolveParallelism) {
      if (_disposed || _paused || gen != _generation) return;
      final end = (i + _resolveParallelism).clamp(0, candidates.length);
      final chunk = candidates.sublist(i, end);

      final resolved = await Future.wait(
        chunk.map((item) async {
          try {
            return (item: item, inPath: await _inputPathFor(item.asset));
          } catch (_) {
            return (item: item, inPath: null);
          }
        }),
      );

      for (final entry in resolved) {
        final inPath = entry.inPath;
        if (inPath == null || inPath.isEmpty) {
          _seenKeys.add(entry.item.key);
          continue;
        }
        batch.add((inputPath: inPath, outputPath: entry.item.outPath));
        batchKeys.add(entry.item.key);

        if (batch.length >= batchSize) {
          await _flushBatch(batch, batchKeys, gen);
          batch.clear();
          batchKeys.clear();
          if (_disposed || _paused || gen != _generation) return;
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
      }
    }

    if (batch.isNotEmpty && !_disposed && !_paused && gen == _generation) {
      await _flushBatch(batch, batchKeys, gen);
    }
  }

  Future<void> _flushBatch(
    List<ThumbBatchPair> pairs,
    List<String> keys,
    int gen,
  ) async {
    if (_disposed || _paused || gen != _generation) return;
    final copy = List<ThumbBatchPair>.from(pairs);
    try {
      await _batchRunner(copy);
    } catch (_) {
      // Abaikan error background agar tidak mengganggu UI.
    }
    for (var i = 0; i < keys.length; i++) {
      final key = keys[i];
      _seenKeys.add(key);
      if (File(copy[i].outputPath).existsSync()) {
        _onCached(key);
      }
    }
  }
}
