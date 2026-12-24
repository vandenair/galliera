import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';

/// Cache metadata indeks galeri (`media_cache` di `galliera.db`).
///
/// Menyimpan maks [maxCachedItems] item terbaru dari album Terbaru
/// (`RequestType.common`) agar cold start langsung menampilkan grid tanpa
/// menunggu kueri awal MediaStore selesai.
class MediaIndexCache {
  MediaIndexCache(this._db);

  static const int maxCachedItems = 240;
  static const String tableName = 'media_cache';

  final LocalDb _db;

  /// Ubah [AssetEntity] menjadi baris SQLite `media_cache`.
  @visibleForTesting
  static Map<String, Object?> rowFromAsset(AssetEntity asset, int position) {
    return {
      'asset_id': asset.id,
      'type_int': asset.typeInt,
      'title': asset.title,
      'width': asset.width,
      'height': asset.height,
      'duration': asset.duration,
      'orientation': asset.orientation,
      'create_dt': asset.createDateSecond ?? 0,
      'modified_dt': asset.modifiedDateSecond ?? 0,
      'mime_type': asset.mimeType,
      'position': position,
    };
  }

  /// Rekonstruksi [AssetEntity] dari satu baris SQLite `media_cache`.
  @visibleForTesting
  static AssetEntity assetFromRow(Map<String, Object?> row) {
    final createDt = (row['create_dt'] as int?) ?? 0;
    final modifiedDt = (row['modified_dt'] as int?) ?? 0;
    return AssetEntity(
      id: row['asset_id'] as String,
      typeInt: (row['type_int'] as int?) ?? 1,
      width: (row['width'] as int?) ?? 0,
      height: (row['height'] as int?) ?? 0,
      duration: (row['duration'] as int?) ?? 0,
      orientation: (row['orientation'] as int?) ?? 0,
      title: row['title'] as String?,
      createDateSecond: createDt > 0 ? createDt : null,
      modifiedDateSecond: modifiedDt > 0 ? modifiedDt : null,
      mimeType: row['mime_type'] as String?,
    );
  }

  /// Muat daftar aset terbaru yang tersimpan di cache DB (berurutan by position).
  Future<List<AssetEntity>> loadRecents() async {
    try {
      final db = await _db.database;
      return await loadRecentsFromDatabase(db);
    } catch (e) {
      debugPrint('Muat MediaIndexCache gagal: $e');
      return const [];
    }
  }

  @visibleForTesting
  static Future<List<AssetEntity>> loadRecentsFromDatabase(Database db) async {
    final rows = await db.query(
      tableName,
      orderBy: 'position ASC',
      limit: maxCachedItems,
    );
    return [for (final row in rows) assetFromRow(row)];
  }

  /// Simpan cuplikan [items] terbaru (maks [maxCachedItems]) ke `media_cache`.
  Future<void> saveRecents(List<AssetEntity> items) async {
    try {
      final db = await _db.database;
      await saveRecentsToDatabase(db, items);
    } catch (e) {
      debugPrint('Simpan MediaIndexCache gagal: $e');
    }
  }

  @visibleForTesting
  static Future<void> saveRecentsToDatabase(
    Database db,
    List<AssetEntity> items,
  ) async {
    final limit = items.length > maxCachedItems ? maxCachedItems : items.length;
    await db.transaction((txn) async {
      await txn.delete(tableName);
      if (limit == 0) return;
      final batch = txn.batch();
      for (var i = 0; i < limit; i++) {
        batch.insert(
          tableName,
          rowFromAsset(items[i], i),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// Kosongkan seluruh isi `media_cache`.
  Future<void> clear() async {
    try {
      final db = await _db.database;
      await db.delete(tableName);
    } catch (e) {
      debugPrint('Clear MediaIndexCache gagal: $e');
    }
  }
}
