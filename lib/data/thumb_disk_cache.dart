import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Cache thumbnail grid di direktori cache aplikasi (`grid_thumbs_v1`).
///
/// Menyimpan hasil `thumbnailDataWithSize` atau engine Rust per
/// `<assetId>_<modified>` agar cold start & scroll ulang dapat langsung
/// memakai `Image.file` secara sinkron tanpa memanggil MediaStore lagi.
/// Berada di cache dir sehingga otomatis dikecualikan dari Android Auto Backup.
class ThumbDiskCache {
  ThumbDiskCache._({
    Directory? overrideDir,
    this.maxFiles = defaultMaxFiles,
    int? pruneTo,
  }) : _overrideDir = overrideDir,
       pruneTo =
           pruneTo ??
           (maxFiles > 500
               ? maxFiles - 500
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
  static const int defaultMaxFiles = 5000;

  final Directory? _overrideDir;
  final int maxFiles;
  final int pruneTo;

  Directory? _dir;
  String? _dirPath;
  Future<Directory?>? _dirFuture;
  final Set<String> _knownPresent = {};
  bool _pruning = false;
  bool _prunePending = false;
  bool _warmed = false;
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
      _dirPath = dir.path;
      return dir;
    } catch (e) {
      debugPrint('Init ThumbDiskCache gagal: $e');
      return null;
    }
  }();

  /// Path lengkap file cache untuk [key], atau `null` bila direktori gagal dibuat.
  Future<String?> pathFor(String key) async {
    final dir = await _ensureDir();
    if (dir == null) return null;
    return '${dir.path}${Platform.pathSeparator}${fileNameFor(key)}';
  }

  /// Ambil [File] cache secara sinkron bila path sudah diketahui ada di indeks
  /// memori (`_knownPresent`). Mengembalikan `null` jika belum diindeks/belum ada.
  File? cachedFileSync(String key) {
    final dirPath = _dirPath;
    if (dirPath == null) return null;
    final name = fileNameFor(key);
    if (!_knownPresent.contains(name)) return null;
    return File('$dirPath${Platform.pathSeparator}$name');
  }

  /// Tandai bahwa thumbnail untuk [key] sudah tersimpan di disk.
  void markCached(String key) {
    _knownPresent.add(fileNameFor(key));
  }

  /// Isi indeks `_knownPresent` di latar belakang tanpa memblokir cold start.
  Future<void> warmIndexInBackground() async {
    if (_warmed) return;
    _warmed = true;
    final dir = await _ensureDir();
    if (dir == null) return;
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        if (name.endsWith('.jpg')) {
          _knownPresent.add(name);
        }
      }
    } catch (e) {
      debugPrint('Warm index ThumbDiskCache gagal: $e');
    }
  }

  /// Ambil [File] cache dari disk (sinkron bila terindeks, cek filesystem bila belum).
  Future<File?> getFile(String key) async {
    final syncHit = cachedFileSync(key);
    if (syncHit != null) return syncHit;
    final dir = await _ensureDir();
    if (dir == null) return null;
    final name = fileNameFor(key);
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    try {
      final stat = await file.stat();
      if (stat.type == FileSystemEntityType.file && stat.size > 0) {
        _knownPresent.add(name);
        return file;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Ambil bytes thumbnail langsung dari disk, atau `null` bila belum ada / rusak.
  Future<Uint8List?> get(String key) async {
    final file = await getFile(key);
    if (file == null) return null;
    try {
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        _knownPresent.remove(fileNameFor(key));
        return null;
      }
      return bytes;
    } catch (_) {
      _knownPresent.remove(fileNameFor(key));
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
      _knownPresent.add(name);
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
      final entries = <({File file, String name, DateTime modified})>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        if (!name.endsWith('.jpg')) continue;
        try {
          final stat = await entity.stat();
          entries.add((file: entity, name: name, modified: stat.modified));
        } catch (_) {}
      }
      if (entries.length <= maxFiles) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      final removeCount = entries.length - pruneTo;
      for (var i = 0; i < removeCount && i < entries.length; i++) {
        final item = entries[i];
        try {
          await item.file.delete();
        } catch (_) {}
        _knownPresent.remove(item.name);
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
    _knownPresent.clear();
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
