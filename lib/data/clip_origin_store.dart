import 'package:flutter/widgets.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';

/// Asal sebuah klip (Fase 5b): video sumber paling awal + tanggalnya saat
/// klip dibuat.
class ClipOrigin {
  const ClipOrigin({required this.sourceId, required this.sourceDate});

  final String sourceId;
  final DateTime sourceDate;
}

/// Klip buatan Galliera (tabel `clip_origins`). Dipakai untuk ikon gunting
/// di tile dan untuk mengurutkan klip di album virtual memakai tanggal video
/// asalnya (klip berada di samping videonya).
///
/// Klip dari klip mencatat video asal yang paling awal, jadi satu rantai
/// potongan tetap berkumpul di dekat video aslinya.
class ClipOriginStore extends ChangeNotifier {
  ClipOriginStore(this._db);

  final LocalDb _db;
  final Map<String, ClipOrigin> _origins = {};
  bool _disposed = false;

  bool isClip(String assetId) => _origins.containsKey(assetId);

  /// Daftar baca-saja id klip buatan Galliera (`F13a-lib`).
  Set<String> get clipIds => Set.unmodifiable(_origins.keys);

  ClipOrigin? originOf(String assetId) => _origins[assetId];

  Future<void> load() async {
    try {
      final db = await _db.database;
      final rows = await db.query('clip_origins');
      for (final row in rows) {
        _origins.putIfAbsent(
          row['clip_id'] as String,
          () => ClipOrigin(
            sourceId: row['source_id'] as String,
            sourceDate: DateTime.fromMillisecondsSinceEpoch(
              row['source_date'] as int,
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint('Muat asal klip gagal: $e');
    }
    if (!_disposed) notifyListeners();
  }

  /// Catat [clipId] yang dipotong dari [source].
  void record(String clipId, AssetEntity source) {
    final parent = _origins[source.id];
    final origin = ClipOrigin(
      sourceId: parent?.sourceId ?? source.id,
      sourceDate: parent?.sourceDate ?? source.createDateTime,
    );
    _origins[clipId] = origin;
    notifyListeners();
    _db.database
        .then(
          (db) => db.insert('clip_origins', {
            'clip_id': clipId,
            'source_id': origin.sourceId,
            'source_date': origin.sourceDate.millisecondsSinceEpoch,
            'created_at': DateTime.now().millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.replace),
        )
        .catchError((Object e) {
          debugPrint('Tulis asal klip gagal: $e');
          return 0;
        });
  }

  /// Tanggal urut [asset] di album virtual: klip memakai tanggal video
  /// asalnya — tanggal terkini bila video asal ada di [loaded] (ikut berubah
  /// saat tanggalnya diganti), selain itu tanggal yang tercatat.
  DateTime albumDateOf(AssetEntity asset, Map<String, AssetEntity> loaded) {
    final origin = _origins[asset.id];
    if (origin == null) return asset.createDateTime;
    return loaded[origin.sourceId]?.createDateTime ?? origin.sourceDate;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Menyediakan [ClipOriginStore] ke seluruh aplikasi.
class ClipOriginScope extends InheritedWidget {
  const ClipOriginScope({super.key, required this.store, required super.child});

  final ClipOriginStore store;

  /// Tanpa dependensi: pemakai mendengarkan store sendiri bila perlu.
  static ClipOriginStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ClipOriginScope>()?.store;

  static ClipOriginStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'ClipOriginScope tidak ditemukan');
    return store!;
  }

  @override
  bool updateShouldNotify(ClipOriginScope oldWidget) =>
      store != oldWidget.store;
}
