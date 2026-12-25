import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sqflite/sqflite.dart';

import 'gallery_controller.dart';
import 'local_db.dart';
import 'media_trash.dart';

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

  /// Salinan id → addedAt untuk ekspor cadangan.
  Map<String, int> get entriesSnapshot => Map.unmodifiable(_addedAt);

  /// Muat ulang seluruh favorit dari DB (dipakai setelah pemulihan cadangan).
  Future<void> reload() async {
    await _writes;
    _addedAt.clear();
    _touchedBeforeLoad.clear();
    _loaded = false;
    await load();
    unawaited(refreshCover());
  }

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

  void setFavorite(String id, bool favorite) => setMany([id], favorite);

  /// Set favorit banyak item sekaligus (satu batch DB, satu notify).
  /// [ids] berurutan seperti di grid: item pertama dianggap paling baru
  /// ditambahkan, jadi album Favorit menampilkannya dengan urutan yang sama.
  ///
  /// Mengembalikan keadaan sebelumnya (hanya item yang berubah) untuk
  /// [restore] / "Urungkan".
  Map<String, int?> setMany(List<String> ids, bool favorite) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final previous = <String, int?>{};
    final changes = <String, int?>{};
    for (var i = 0; i < ids.length; i++) {
      final id = ids[i];
      if (favorite == isFavorite(id) || changes.containsKey(id)) continue;
      previous[id] = _addedAt[id];
      changes[id] = favorite ? now - i : null;
    }
    _apply(changes);
    return previous;
  }

  /// Kembalikan keadaan dari [setMany] (null = bukan favorit).
  void restore(Map<String, int?> previous) => _apply(previous);

  /// Terapkan perubahan (id → waktu ditambahkan, null = hapus) ke memori,
  /// lalu tulis ke DB di background.
  void _apply(Map<String, int?> changes) {
    if (changes.isEmpty) return;
    changes.forEach((id, addedAt) {
      if (!_loaded) _touchedBeforeLoad.add(id);
      if (addedAt == null) {
        _addedAt.remove(id);
      } else {
        _addedAt[id] = addedAt;
      }
    });
    final snapshot = Map.of(changes);
    _write((db) async {
      final batch = db.batch();
      snapshot.forEach((id, addedAt) {
        if (addedAt == null) {
          batch.delete('favorites', where: 'asset_id = ?', whereArgs: [id]);
        } else {
          batch.insert('favorites', {
            'asset_id': id,
            'added_at': addedAt,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      });
      await batch.commit(noResult: true);
    });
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
      ids.map(
        (id) async =>
            // Item di Sampah tidak ditampilkan. Jangan dicari lewat
            // fromId: file yang masih di Sampah tetap bisa ditemukan (mis.
            // file milik Galliera seperti klip) dan akan tampil lagi.
            MediaTrash.trashedIds.contains(id)
            ? null
            : known[id] ?? await _fromId(id),
      ),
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
    // Item di Sampah tidak dibersihkan (favorit/tag kembali saat
    // dipulihkan). Jalankan di background agar first paint tidak terblokir.
    if (missing.isNotEmpty) {
      unawaited(
        MediaTrash.withoutTrashed(missing).then((gone) {
          if (_disposed || gone.isEmpty) return;
          _removeMissing(gone);
        }),
      );
    }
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

  int _revision = 0;

  /// Naik setiap kali daftar favorit berubah di memori.
  int get revision => _revision;

  /// Perbarui UI segera (jumlah, ikon hati). Cover menyusul lewat
  /// [refreshCoverIfStale].
  void _changed() {
    if (_disposed) return;
    _revision++;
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
