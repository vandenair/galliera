import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Cache thumbnail grid di direktori cache aplikasi (`grid_thumbs_v1`).
///
/// Menyimpan hasil `thumbnailDataWithSize` per `<assetId>_<modified>` agar
/// cold start berikutnya dapat langsung menampilkan thumbnail dari disk tanpa
/// memanggil MediaStore/`photo_manager` lagi. Berada di cache dir sehingga
/// otomatis dikecualikan dari Android Auto Backup.
class ThumbDiskCache {
  ThumbDiskCache._({
    Directory? overrideDir,
    this.maxFiles = defaultMaxFiles,
    int? pruneTo,
  }) : _overrideDir = overrideDir,
       pruneTo =
           pruneTo ??
           (maxFiles > 250
               ? maxFiles - 250
               : (maxFiles ~/ 2).clamp(1, maxFiles));

  static final ThumbDiskCache instance = ThumbDiskCache._();

  @visibleForTesting
  factory ThumbDiskCache.forTest(
    Directory dir, {
    int maxFiles = defaultMaxFiles,
    int? pruneTo,
  }) => ThumbDiskCache._(
    overrideDir: dir,
    maxFiles: maxFiles,
    pruneTo: pruneTo,
  );

  static const String folderName = 'grid_thumbs_v1';
  static const int defaultMaxFiles = 1500;

  final Directory? _overrideDir;
  final int maxFiles;
  final int pruneTo;

  Directory? _dir;
  Future<Directory?>? _dirFuture;
  bool _pruning = false;
  bool _prunePending = false;
  int _writesSincePrune = 0;

  static final RegExp _unsafeChars = RegExp(r'[^A-Za-z0-9_-]');

  /// Ubah kunci aset menjadi nama file yang aman lintas sistem file.
  static String fileNameFor(String key) {
    final safe = key.replaceAll(_unsafeChars, '_');
    return '$safe.jpg';
  }

  /// Resolve & buat direktori cache sekali tanpa melakukan `dir.list()`.
  Future<Directory?> _ensureDir() => _dirFuture ??= () async {
    try {
      final dir =
          _overrideDir ??
          Directory(
            '${(await getApplicationCacheDirectory()).path}'
            '${Platform.pathSeparator}$folderName',
          );
      await dir.create(recursive: true);
      _dir = dir;
      return dir;
    } catch (e) {
      debugPrint('Init ThumbDiskCache gagal: $e');
      return null;
    }
  }();

  /// Ambil bytes thumbnail langsung dari disk, atau `null` bila belum ada / rusak.
  Future<Uint8List?> get(String key) async {
    final dir = await _ensureDir();
    if (dir == null) return null;
    final file = File('${dir.path}${Platform.pathSeparator}${fileNameFor(key)}');
    try {
      final bytes = await file.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  /// Simpan bytes thumbnail ke disk lalu pangkas file terlama di background
  /// secara berkala bila jumlah entri melebihi [maxFiles].
  Future<void> put(String key, Uint8List bytes) async {
    if (bytes.isEmpty) return;
    final dir = await _ensureDir();
    if (dir == null) return;
    final name = fileNameFor(key);
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    try {
      await file.writeAsBytes(bytes, flush: false);
      final checkEvery = maxFiles <= 40 ? maxFiles : 40;
      if (++_writesSincePrune >= checkEvery) {
        _writesSincePrune = 0;
        if (_pruning) {
          _prunePending = true;
        } else {
          unawaited(_pruneOldest(dir));
        }
      }
    } catch (e) {
      debugPrint('Simpan ThumbDiskCache gagal ($name): $e');
    }
  }

  Future<void> _pruneOldest(Directory dir) async {
    if (_pruning) return;
    _pruning = true;
    try {
      final entries = <({File file, DateTime modified})>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        if (!name.endsWith('.jpg')) continue;
        try {
          final stat = await entity.stat();
          entries.add((file: entity, modified: stat.modified));
        } catch (_) {}
      }
      if (entries.length <= maxFiles) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      final removeCount = entries.length - pruneTo;
      for (var i = 0; i < removeCount && i < entries.length; i++) {
        try {
          await entries[i].file.delete();
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('Pruning ThumbDiskCache gagal: $e');
    } finally {
      _pruning = false;
      if (_prunePending) {
        _prunePending = false;
        unawaited(_pruneOldest(dir));
      }
    }
  }

  /// Hapus seluruh isi cache thumbnail di disk.
  Future<void> clear() async {
    final dir = _dir ?? await _ensureDir();
    _writesSincePrune = 0;
    _prunePending = false;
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
      debugPrint('Clear ThumbDiskCache gagal: $e');
    }
  }
}
