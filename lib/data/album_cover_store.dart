import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';
import 'media_trash.dart';

/// Entri sampul album kustom tersimpan di `galliera.db` (`album_covers`).
@immutable
class AlbumCoverEntry {
  const AlbumCoverEntry({
    required this.albumKey,
    required this.assetId,
    required this.updatedAt,
  });

  final String albumKey;
  final String assetId;
  final int updatedAt;
}

/// Menyimpan pilihan sampul kustom per album (`album_key` → `asset_id`).
///
/// Mendukung Album Virtual (`valbum:<id>`), folder perangkat
/// (`folder:<bucketId>`), maupun album otomatis (`__favorites__`, `__recent__`,
/// `__video__`). Bacaan sinkron dari memori agar kartu album langsung tampil;
/// penulisan ke `galliera.db` berjalan berurutan di background.
class AlbumCoverStore extends ChangeNotifier {
  AlbumCoverStore(this._db) {
    MediaTrash.changes.addListener(_onTrashChanged);
  }

  final LocalDb _db;
  final Map<String, AlbumCoverEntry> _entries = {};
  final Map<String, AssetEntity?> _resolvedAssets = {};
  final Set<String> _touchedBeforeLoad = {};
  Future<void> _writes = Future.value();
  int _resolveGeneration = 0;
  bool _disposed = false;

  bool get isEmpty => _entries.isEmpty;

  Map<String, AlbumCoverEntry> get entriesSnapshot =>
      Map.unmodifiable(_entries);

  String? customAssetIdOf(String albumKey) => _entries[albumKey]?.assetId;

  /// Entitas sampul kustom yang sudah di-resolve dan tidak berada di Sampah.
  AssetEntity? customCoverOf(String albumKey) {
    final entry = _entries[albumKey];
    if (entry == null) return null;
    if (MediaTrash.trashedIds.contains(entry.assetId)) return null;
    return _resolvedAssets[albumKey];
  }

  Future<void> load() async {
    try {
      final db = await _db.database;
      final rows = await db.query('album_covers');
      for (final row in rows) {
        final albumKey = row['album_key'] as String?;
        final assetId = row['asset_id'] as String?;
        if (albumKey == null ||
            albumKey.isEmpty ||
            assetId == null ||
            assetId.isEmpty) {
          continue;
        }
        if (_touchedBeforeLoad.contains(albumKey)) continue;
        _entries[albumKey] = AlbumCoverEntry(
          albumKey: albumKey,
          assetId: assetId,
          updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
        );
      }
    } catch (e) {
      debugPrint('Muat sampul album kustom gagal: $e');
    }
    _touchedBeforeLoad.clear();
    _changed();
  }

  /// Muat ulang seluruh entri dari DB (dipakai setelah pemulihan Backup I1).
  Future<void> reload() async {
    await _writes;
    _entries.clear();
    _resolvedAssets.clear();
    _touchedBeforeLoad.clear();
    await load();
    await resolveAll();
  }

  /// Resolve `AssetEntity` untuk semua sampul kustom yang belum di-resolve.
  /// Dipanggil setelah izin galeri tersedia agar kartu album segera
  /// menampilkan sampul pilihan pengguna.
  Future<void> resolveAll() async {
    final pending = <String, String>{
      for (final e in _entries.entries)
        if (_resolvedAssets[e.key]?.id != e.value.assetId)
          e.key: e.value.assetId,
    };
    if (pending.isEmpty) return;

    final gen = ++_resolveGeneration;
    final keys = pending.keys.toList();
    final resolved = await Future.wait(keys.map((k) => _fromId(pending[k]!)));
    if (_disposed || gen != _resolveGeneration) return;

    var changed = false;
    for (var i = 0; i < keys.length; i++) {
      final albumKey = keys[i];
      final current = _entries[albumKey];
      if (current == null || current.assetId != pending[albumKey]) continue;
      final entity = resolved[i];
      if (_resolvedAssets[albumKey]?.id != entity?.id) {
        changed = true;
      }
      _resolvedAssets[albumKey] = entity;
    }
    if (changed) _changed();
  }

  /// Tetapkan [asset] (foto atau video) sebagai sampul untuk [albumKey].
  void setCover(String albumKey, AssetEntity asset) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final entry = AlbumCoverEntry(
      albumKey: albumKey,
      assetId: asset.id,
      updatedAt: now,
    );
    _touchedBeforeLoad.add(albumKey);
    _entries[albumKey] = entry;
    _resolvedAssets[albumKey] = asset;
    _write((db) async {
      await db.insert('album_covers', {
        'album_key': albumKey,
        'asset_id': asset.id,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _changed();
  }

  /// Kembalikan sampul [albumKey] ke bawaan (item terbaru/pertama).
  void clearCover(String albumKey) {
    if (!_entries.containsKey(albumKey) &&
        !_resolvedAssets.containsKey(albumKey)) {
      return;
    }
    _touchedBeforeLoad.add(albumKey);
    _entries.remove(albumKey);
    _resolvedAssets.remove(albumKey);
    _write((db) async {
      await db.delete(
        'album_covers',
        where: 'album_key = ?',
        whereArgs: [albumKey],
      );
    });
    _changed();
  }

  /// Lepas sampul kustom saat album virtual dihapus (untuk dipulihkan bila Undo).
  AlbumCoverEntry? takeCover(String albumKey) {
    final entry = _entries[albumKey];
    if (entry == null) return null;
    clearCover(albumKey);
    return entry;
  }

  /// Pulihkan sampul kustom setelah Undo hapus album virtual.
  void restoreCover(AlbumCoverEntry entry) {
    _touchedBeforeLoad.add(entry.albumKey);
    _entries[entry.albumKey] = entry;
    _resolvedAssets.remove(entry.albumKey);
    _write((db) async {
      await db.insert('album_covers', {
        'album_key': entry.albumKey,
        'asset_id': entry.assetId,
        'updated_at': entry.updatedAt,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _changed();
    unawaited(resolveAll());
  }

  static Future<AssetEntity?> _fromId(String id) async {
    try {
      return await AssetEntity.fromId(id);
    } catch (_) {
      return null;
    }
  }

  void _onTrashChanged() {
    if (_entries.isEmpty) return;
    _changed();
  }

  void _write(Future<void> Function(Database db) op) {
    _writes = _writes.then((_) async {
      try {
        await op(await _db.database);
      } catch (e) {
        debugPrint('Tulis sampul album kustom gagal: $e');
      }
    });
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    MediaTrash.changes.removeListener(_onTrashChanged);
    super.dispose();
  }
}

/// Menyediakan [AlbumCoverStore] ke seluruh aplikasi.
class AlbumCoverScope extends InheritedWidget {
  const AlbumCoverScope({super.key, required this.store, required super.child});

  final AlbumCoverStore store;

  static AlbumCoverStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AlbumCoverScope>()?.store;

  static AlbumCoverStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'AlbumCoverScope tidak ditemukan di tree');
    return store!;
  }

  @override
  bool updateShouldNotify(AlbumCoverScope oldWidget) =>
      store != oldWidget.store;
}
