import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';

/// Mode urutan isi per album (Fase 8).
enum AlbumSortMode {
  date('Tanggal'),
  name('Nama'),
  manual('Manual');

  const AlbumSortMode(this.label);
  final String label;
}

/// Pembanding nama alami (*natural sort*, case-insensitive): `"Ep 2"` < `"Ep 10"`.
/// Segmen angka dibandingkan per nilai tanpa risiko integer overflow.
int compareNatural(String a, String b) {
  final la = a.toLowerCase();
  final lb = b.toLowerCase();
  var ia = 0;
  var ib = 0;

  while (ia < la.length && ib < lb.length) {
    final ca = la.codeUnitAt(ia);
    final cb = lb.codeUnitAt(ib);
    final da = _isDigit(ca);
    final db = _isDigit(cb);

    if (da && db) {
      final startA = ia;
      final startB = ib;
      while (ia < la.length && _isDigit(la.codeUnitAt(ia))) {
        ia++;
      }
      while (ib < lb.length && _isDigit(lb.codeUnitAt(ib))) {
        ib++;
      }
      final numA = _stripLeadingZeros(la.substring(startA, ia));
      final numB = _stripLeadingZeros(lb.substring(startB, ib));
      if (numA.length != numB.length) {
        return numA.length.compareTo(numB.length);
      }
      final cmp = numA.compareTo(numB);
      if (cmp != 0) return cmp;
      // Angka bernilai sama (mis. "02" vs "2"): panjang asli lebih pendek dulu.
      final rawLenCmp = (ia - startA).compareTo(ib - startB);
      if (rawLenCmp != 0) return rawLenCmp;
    } else {
      if (ca != cb) return ca.compareTo(cb);
      ia++;
      ib++;
    }
  }
  return la.length.compareTo(lb.length);
}

bool _isDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

String _stripLeadingZeros(String digits) {
  var i = 0;
  while (i < digits.length - 1 && digits.codeUnitAt(i) == 0x30) {
    i++;
  }
  return i == 0 ? digits : digits.substring(i);
}

/// Preferensi urutan per album (Tanggal / Nama alami / Manual) dan urutan
/// manual item di dalam album (`album_sort_prefs` & `album_item_order`).
class AlbumSortStore extends ChangeNotifier {
  AlbumSortStore(this._db);

  final LocalDb _db;
  final Map<String, AlbumSortMode> _modes = {};
  final Map<String, Map<String, int>> _manualOrders = {};
  final Set<String> _modesTouchedBeforeLoad = {};
  final Set<String> _ordersTouchedBeforeLoad = {};
  Future<void> _writes = Future.value();
  bool _disposed = false;

  AlbumSortMode modeOf(String albumKey) =>
      _modes[albumKey] ?? AlbumSortMode.date;

  Map<String, int> orderMapOf(String albumKey) =>
      Map.unmodifiable(_manualOrders[albumKey] ?? const {});

  Future<void> load() async {
    try {
      final db = await _db.database;
      final prefRows = await db.query('album_sort_prefs');
      for (final row in prefRows) {
        final key = row['album_key'] as String;
        if (_modesTouchedBeforeLoad.contains(key)) continue;
        final modeName = row['mode'] as String;
        _modes[key] = AlbumSortMode.values.firstWhere(
          (m) => m.name == modeName,
          orElse: () => AlbumSortMode.date,
        );
      }

      final orderRows = await db.query('album_item_order');
      for (final row in orderRows) {
        final albumKey = row['album_key'] as String;
        if (_ordersTouchedBeforeLoad.contains(albumKey)) continue;
        final assetId = row['asset_id'] as String;
        final pos = (row['position'] as num).toInt();
        (_manualOrders[albumKey] ??= {})[assetId] = pos;
      }
    } catch (e) {
      debugPrint('Muat preferensi urut album gagal: $e');
    }
    _modesTouchedBeforeLoad.clear();
    _ordersTouchedBeforeLoad.clear();
    _changed();
  }

  void setMode(String albumKey, AlbumSortMode mode) {
    if (modeOf(albumKey) == mode) return;
    _modesTouchedBeforeLoad.add(albumKey);
    _modes[albumKey] = mode;
    _write((db) async {
      await db.insert('album_sort_prefs', {
        'album_key': albumKey,
        'mode': mode.name,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _changed();
  }

  /// Urutkan daftar [assets] untuk [albumKey] sesuai mode tersimpan:
  /// - `date`: mempertahankan urutan input (yang sudah urut tanggal dari sumber).
  /// - `name`: urutan alami berdasarkan judul file.
  /// - `manual`: item yang punya posisi tampil urut `position`, disusul item
  ///   baru yang belum punya posisi (tetap dalam urutan tanggalnya).
  List<AssetEntity> sortAssets(String albumKey, List<AssetEntity> assets) {
    final mode = modeOf(albumKey);
    if (mode == AlbumSortMode.date || assets.length <= 1) return assets;

    if (mode == AlbumSortMode.name) {
      final copy = List.of(assets);
      copy.sort((a, b) {
        final byName = compareNatural(a.title ?? '', b.title ?? '');
        if (byName != 0) return byName;
        return a.id.compareTo(b.id);
      });
      return copy;
    }

    // Manual
    final order = _manualOrders[albumKey];
    if (order == null || order.isEmpty) return assets;
    final placed = <(int, int, AssetEntity)>[];
    final fresh = <AssetEntity>[];
    for (var i = 0; i < assets.length; i++) {
      final asset = assets[i];
      final pos = order[asset.id];
      if (pos == null) {
        fresh.add(asset);
      } else {
        placed.add((pos, i, asset));
      }
    }
    placed.sort((a, b) {
      final byPos = a.$1.compareTo(b.$1);
      return byPos != 0 ? byPos : a.$2.compareTo(b.$2);
    });
    return [for (final p in placed) p.$3, ...fresh];
  }

  /// Simpan ulang urutan manual seluruh [orderedAssetIds] untuk [albumKey]
  /// (`0..n-1`).
  void reorderItems(String albumKey, List<String> orderedAssetIds) {
    _ordersTouchedBeforeLoad.add(albumKey);
    final next = <String, int>{
      for (var i = 0; i < orderedAssetIds.length; i++) orderedAssetIds[i]: i,
    };
    _manualOrders[albumKey] = next;
    _write((db) async {
      await db.transaction((txn) async {
        await txn.delete(
          'album_item_order',
          where: 'album_key = ?',
          whereArgs: [albumKey],
        );
        final batch = txn.batch();
        next.forEach((assetId, pos) {
          batch.insert('album_item_order', {
            'album_key': albumKey,
            'asset_id': assetId,
            'position': pos,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        });
        await batch.commit(noResult: true);
      });
    });
    _changed();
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
        debugPrint('Tulis preferensi urut album gagal: $e');
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Menyediakan [AlbumSortStore] ke seluruh aplikasi.
class AlbumSortScope extends InheritedWidget {
  const AlbumSortScope({
    super.key,
    required this.store,
    required super.child,
  });

  final AlbumSortStore store;

  static AlbumSortStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AlbumSortScope>()?.store;

  static AlbumSortStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'AlbumSortScope tidak ditemukan di tree');
    return store!;
  }

  @override
  bool updateShouldNotify(AlbumSortScope oldWidget) => store != oldWidget.store;
}
