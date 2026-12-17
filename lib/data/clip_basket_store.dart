import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';

/// Satu item potongan video di keranjang klip (Fase 7).
@immutable
class ClipBasketItem {
  const ClipBasketItem({
    required this.id,
    required this.sourceAssetId,
    required this.startMs,
    required this.endMs,
    required this.position,
    required this.createdAt,
  });

  final int id;
  final String sourceAssetId;
  final int startMs;
  final int endMs;
  final int position;
  final int createdAt;

  Duration get start => Duration(milliseconds: startMs);
  Duration get end => Duration(milliseconds: endMs);
  Duration get duration => Duration(milliseconds: (endMs - startMs).clamp(0, endMs));

  ClipBasketItem copyWith({
    int? startMs,
    int? endMs,
    int? position,
  }) => ClipBasketItem(
    id: id,
    sourceAssetId: sourceAssetId,
    startMs: startMs ?? this.startMs,
    endMs: endMs ?? this.endMs,
    position: position ?? this.position,
    createdAt: createdAt,
  );
}

/// Penyimpanan keranjang klip lintas video (`clip_basket` di `galliera.db`).
///
/// Mengikuti pola store Galliera: dimuat sekali ke memori untuk baca instan di
/// pemutar & layar Checkout, dan seluruh penulisan DB diantrekan berurutan.
class ClipBasketStore extends ChangeNotifier {
  ClipBasketStore(this._db);

  static const int minClipMs = 500;

  final LocalDb _db;
  final List<ClipBasketItem> _items = [];
  final Set<int> _deletedBeforeLoad = {};
  Future<void> _writes = Future.value();
  int _lastId = 0;
  bool _loaded = false;
  bool _disposed = false;

  /// Semua item terurut sesuai `position` (0..n-1).
  List<ClipBasketItem> get items => List.unmodifiable(_items);

  int get count => _items.length;

  bool get isEmpty => _items.isEmpty;

  /// Potongan di keranjang yang berasal dari video [assetId].
  List<ClipBasketItem> itemsForAsset(String assetId) => [
    for (final item in _items)
      if (item.sourceAssetId == assetId) item,
  ];

  Future<void> load() async {
    try {
      final db = await _db.database;
      final rows = await db.query(
        'clip_basket',
        orderBy: 'position ASC, id ASC',
      );
      final existingIds = {for (final item in _items) item.id};
      for (final row in rows) {
        final id = (row['id'] as num).toInt();
        if (_deletedBeforeLoad.contains(id) || existingIds.contains(id)) {
          continue;
        }
        _items.add(
          ClipBasketItem(
            id: id,
            sourceAssetId: row['source_asset_id'] as String,
            startMs: (row['start_ms'] as num).toInt(),
            endMs: (row['end_ms'] as num).toInt(),
            position: (row['position'] as num).toInt(),
            createdAt: (row['created_at'] as num).toInt(),
          ),
        );
        if (id > _lastId) _lastId = id;
      }
      _sortAndNormalizePositionsInMemory();
    } catch (e) {
      debugPrint('Muat keranjang klip gagal: $e');
    }
    _loaded = true;
    _deletedBeforeLoad.clear();
    _changed();
  }

  /// Tambahkan potongan baru ke akhir keranjang. Mengembalikan `null` jika
  /// durasi rentang kurang dari [minClipMs].
  ClipBasketItem? add({
    required String sourceAssetId,
    required int startMs,
    required int endMs,
  }) {
    final s = startMs < endMs ? startMs : endMs;
    final e = startMs < endMs ? endMs : startMs;
    final clampedStart = s < 0 ? 0 : s;
    if (e - clampedStart < minClipMs) return null;

    final now = DateTime.now().millisecondsSinceEpoch;
    final id = now > _lastId ? now : _lastId + 1;
    _lastId = id;
    final item = ClipBasketItem(
      id: id,
      sourceAssetId: sourceAssetId,
      startMs: clampedStart,
      endMs: e,
      position: _items.length,
      createdAt: now,
    );
    _items.add(item);
    _write((db) async {
      await db.insert('clip_basket', {
        'id': item.id,
        'source_asset_id': item.sourceAssetId,
        'start_ms': item.startMs,
        'end_ms': item.endMs,
        'position': item.position,
        'created_at': item.createdAt,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _changed();
    return item;
  }

  /// Perbarui rentang waktu potongan [id]. Mengembalikan `false` jika id tidak
  /// ditemukan atau durasi baru < [minClipMs].
  bool updateRange(int id, {required int startMs, required int endMs}) {
    final s = startMs < endMs ? startMs : endMs;
    final e = startMs < endMs ? endMs : startMs;
    final clampedStart = s < 0 ? 0 : s;
    if (e - clampedStart < minClipMs) return false;

    final index = _items.indexWhere((it) => it.id == id);
    if (index < 0) return false;
    final current = _items[index];
    if (current.startMs == clampedStart && current.endMs == e) return true;

    _items[index] = current.copyWith(startMs: clampedStart, endMs: e);
    _write((db) async {
      await db.update(
        'clip_basket',
        {'start_ms': clampedStart, 'end_ms': e},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
    _changed();
    return true;
  }

  /// Ubah urutan dari [oldIndex] ke [newIndex] (mengikuti konvensi
  /// `ReorderableListView`: bila [newIndex] > [oldIndex], disesuaikan -1).
  void reorder(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _items.length) return;
    if (newIndex < 0 || newIndex > _items.length) return;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    if (target == oldIndex || target < 0 || target >= _items.length) return;

    final moved = _items.removeAt(oldIndex);
    _items.insert(target, moved);
    _reindexPositionsInMemory();
    final snapshot = List.of(_items);
    _write((db) async {
      final batch = db.batch();
      for (final item in snapshot) {
        batch.update(
          'clip_basket',
          {'position': item.position},
          where: 'id = ?',
          whereArgs: [item.id],
        );
      }
      await batch.commit(noResult: true);
    });
    _changed();
  }

  /// Hapus item [id] dari keranjang. Mengembalikan salinannya untuk "Urungkan".
  ClipBasketItem? remove(int id) {
    final index = _items.indexWhere((it) => it.id == id);
    if (index < 0) return null;
    final removed = _items.removeAt(index);
    if (!_loaded) _deletedBeforeLoad.add(id);
    _reindexPositionsInMemory();
    final snapshot = List.of(_items);
    _write((db) async {
      final batch = db.batch()
        ..delete('clip_basket', where: 'id = ?', whereArgs: [id]);
      for (final item in snapshot) {
        batch.update(
          'clip_basket',
          {'position': item.position},
          where: 'id = ?',
          whereArgs: [item.id],
        );
      }
      await batch.commit(noResult: true);
    });
    _changed();
    return removed;
  }

  /// Pulihkan [item] yang baru dihapus (untuk "Urungkan").
  void restoreItem(ClipBasketItem item) {
    if (_items.any((it) => it.id == item.id)) return;
    final insertAt = item.position.clamp(0, _items.length);
    _items.insert(insertAt, item);
    _reindexPositionsInMemory();
    final snapshot = List.of(_items);
    _write((db) async {
      final batch = db.batch()
        ..insert('clip_basket', {
          'id': item.id,
          'source_asset_id': item.sourceAssetId,
          'start_ms': item.startMs,
          'end_ms': item.endMs,
          'position': insertAt,
          'created_at': item.createdAt,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      for (final it in snapshot) {
        batch.update(
          'clip_basket',
          {'position': it.position},
          where: 'id = ?',
          whereArgs: [it.id],
        );
      }
      await batch.commit(noResult: true);
    });
    _changed();
  }

  /// Kosongkan seluruh isi keranjang.
  void clear() {
    if (_items.isEmpty) return;
    if (!_loaded) {
      for (final item in _items) {
        _deletedBeforeLoad.add(item.id);
      }
    }
    _items.clear();
    _write((db) async {
      await db.delete('clip_basket');
    });
    _changed();
  }

  void _sortAndNormalizePositionsInMemory() {
    _items.sort((a, b) {
      final byPos = a.position.compareTo(b.position);
      return byPos != 0 ? byPos : a.id.compareTo(b.id);
    });
    _reindexPositionsInMemory();
  }

  void _reindexPositionsInMemory() {
    for (var i = 0; i < _items.length; i++) {
      if (_items[i].position != i) {
        _items[i] = _items[i].copyWith(position: i);
      }
    }
  }

  void _changed() {
    if (_disposed) return;
    notifyListeners();
  }

  void _write(Future<void> Function(Database db) op) {
    _writes = _writes.then((_) async {
      try {
        await op(await _db.database);
      } catch (e) {
        debugPrint('Tulis keranjang klip gagal: $e');
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Menyediakan [ClipBasketStore] ke seluruh subtree aplikasi.
class ClipBasketScope extends InheritedWidget {
  const ClipBasketScope({super.key, required this.store, required super.child});

  final ClipBasketStore store;

  static ClipBasketStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ClipBasketScope>()?.store;

  static ClipBasketStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'ClipBasketScope tidak ditemukan di tree');
    return store!;
  }

  @override
  bool updateShouldNotify(ClipBasketScope oldWidget) => store != oldWidget.store;
}
