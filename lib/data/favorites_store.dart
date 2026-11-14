import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sqflite/sqflite.dart';

import 'gallery_controller.dart';
import 'local_db.dart';

/// Daftar favorit (kunci `AssetEntity.id`).
///
/// Dimuat sekali dari DB saat bootstrap ke memori; [isFavorite] dibaca
/// sinkron oleh grid/viewer. [toggle] langsung memperbarui UI lalu menulis
/// ke DB di background (berurutan lewat [_writes]).
class FavoritesStore extends ChangeNotifier {
  FavoritesStore(this._db);

  final LocalDb _db;

  /// id → waktu ditambahkan (ms epoch).
  final Map<String, int> _addedAt = {};

  /// id yang di-toggle sebelum [load] selesai; nilai memori dipertahankan.
  final Set<String> _touchedBeforeLoad = {};
  bool _loaded = false;

  /// Antrean tulis DB agar urutan toggle cepat beruntun tetap benar.
  Future<void> _writes = Future.value();

  /// Ringkasan kartu album Favorit (cover = favorit terbaru yang masih ada).
  AlbumSummary summary = const AlbumSummary(cover: null, count: 0);
  int _coverGeneration = 0;
  bool _disposed = false;

  bool isFavorite(String id) => _addedAt.containsKey(id);

  int get count => _addedAt.length;

  /// id favorit, terbaru ditambahkan lebih dulu.
  List<String> get idsNewestFirst {
    final entries = _addedAt.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in entries) e.key];
  }

  Future<void> load() async {
    try {
      final db = await _db.database;
      final rows = await db.query('favorites');
      for (final row in rows) {
        final id = row['asset_id'] as String;
        if (_touchedBeforeLoad.contains(id)) continue;
        _addedAt[id] = row['added_at'] as int;
      }
    } catch (e) {
      debugPrint('Muat favorit gagal: $e');
    }
    _loaded = true;
    _touchedBeforeLoad.clear();
    _changed();
  }

  void toggle(String id) => setFavorite(id, !isFavorite(id));

  void setFavorite(String id, bool favorite) {
    if (favorite == isFavorite(id)) return;
    if (!_loaded) _touchedBeforeLoad.add(id);
    if (favorite) {
      final now = DateTime.now().millisecondsSinceEpoch;
      _addedAt[id] = now;
      _write(
        (db) => db.insert('favorites', {
          'asset_id': id,
          'added_at': now,
        }, conflictAlgorithm: ConflictAlgorithm.replace),
      );
    } else {
      _addedAt.remove(id);
      _write(
        (db) => db.delete('favorites', where: 'asset_id = ?', whereArgs: [id]),
      );
    }
    _changed();
  }

  /// Ambil entitas semua favorit (terbaru dulu). id yang file-nya sudah
  /// dihapus dari HP (`fromId` null) dibuang dari memori dan DB.
  ///
  /// [known] = entitas yang sudah dimiliki pemanggil, agar pemuatan ulang
  /// hanya meminta id baru ke platform.
  Future<List<AssetEntity>> loadAssets({
    Map<String, AssetEntity> known = const {},
  }) async {
    final ids = idsNewestFirst;
    final resolved = await Future.wait(
      ids.map((id) async => known[id] ?? await _fromId(id)),
    );
    final assets = <AssetEntity>[];
    final missing = <String>[];
    for (var i = 0; i < ids.length; i++) {
      final asset = resolved[i];
      if (asset == null) {
        missing.add(ids[i]);
      } else {
        assets.add(asset);
      }
    }
    if (missing.isNotEmpty) _removeMissing(missing);
    return assets;
  }

  /// Muat cover kartu Favorit (saat bootstrap, setelah izin galeri ada).
  Future<void> refreshCover() async {
    final generation = ++_coverGeneration;
    AssetEntity? cover;
    for (final id in idsNewestFirst.take(10)) {
      cover = await _fromId(id);
      if (cover != null) break;
    }
    if (_disposed || generation != _coverGeneration) return;
    summary = AlbumSummary(cover: cover, count: count);
    notifyListeners();
  }

  static Future<AssetEntity?> _fromId(String id) async {
    try {
      return await AssetEntity.fromId(id);
    } catch (_) {
      return null;
    }
  }

  void _removeMissing(List<String> ids) {
    for (final id in ids) {
      _addedAt.remove(id);
    }
    _write((db) async {
      final batch = db.batch();
      for (final id in ids) {
        batch.delete('favorites', where: 'asset_id = ?', whereArgs: [id]);
      }
      await batch.commit(noResult: true);
    });
    _changed();
  }

  /// Muat ulang cover hanya bila favorit terbaru sudah berubah. Dipanggil
  /// saat kartu Favorit benar-benar akan dilihat (tab Album dibuka / kembali
  /// dari isi album), bukan saat toggle: toggle bisa terjadi selagi video
  /// berputar, dan memuat cover (thumbnail video) saat itu ikut membebani
  /// decoder pemutar.
  void refreshCoverIfStale() {
    final newest = idsNewestFirst.firstOrNull;
    if (newest != null && summary.cover?.id != newest) {
      unawaited(refreshCover());
    }
  }

  /// Perbarui UI segera (jumlah, ikon hati). Cover menyusul lewat
  /// [refreshCoverIfStale].
  void _changed() {
    if (_disposed) return;
    final newest = idsNewestFirst.firstOrNull;
    summary = AlbumSummary(
      cover: newest == null ? null : summary.cover,
      count: count,
    );
    notifyListeners();
  }

  void _write(Future<void> Function(Database db) op) {
    _writes = _writes.then((_) async {
      try {
        await op(await _db.database);
      } catch (e) {
        debugPrint('Tulis favorit gagal: $e');
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
