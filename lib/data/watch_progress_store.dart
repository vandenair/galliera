import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';

/// Progres tonton satu video panjang (Fase 8 — Lanjut Tonton).
@immutable
class WatchProgress {
  const WatchProgress({
    required this.assetId,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAt,
  });

  /// Hanya video >= 3 menit (180.000 ms) yang disimpan untuk Lanjut Tonton.
  static const int minDurationMs = 180000;

  /// Lanjut otomatis hanya bila posisi > 30 detik dan sisa > 30 detik.
  static const int minResumePositionMs = 30000;
  static const int minRemainingMs = 30000;

  final String assetId;
  final int positionMs;
  final int durationMs;
  final int updatedAt;

  static bool qualifies(int positionMs, int durationMs) =>
      durationMs >= minDurationMs &&
      positionMs > minResumePositionMs &&
      (durationMs - positionMs) > minRemainingMs;

  bool get shouldResume => qualifies(positionMs, durationMs);

  double get fraction =>
      durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;

  Duration get position => Duration(milliseconds: positionMs);
  Duration get duration => Duration(milliseconds: durationMs);
  Duration get remaining =>
      Duration(milliseconds: (durationMs - positionMs).clamp(0, durationMs));
}

/// Penyimpanan lokal posisi tonton video (`watch_progress` di `galliera.db`).
class WatchProgressStore extends ChangeNotifier {
  WatchProgressStore(this._db);

  final LocalDb _db;
  final Map<String, WatchProgress> _entries = {};
  final Set<String> _touchedBeforeLoad = {};
  Future<void> _writes = Future.value();
  bool _disposed = false;

  WatchProgress? progressOf(String assetId) => _entries[assetId];

  /// Daftar video untuk seksi "Lanjut Tonton", terbaru ditonton dulu.
  List<WatchProgress> get recentEntries {
    final list = [
      for (final e in _entries.values)
        if (e.shouldResume) e,
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  Future<void> load() async {
    try {
      final db = await _db.database;
      final rows = await db.query(
        'watch_progress',
        orderBy: 'updated_at DESC',
      );
      for (final row in rows) {
        final id = row['asset_id'] as String;
        if (_touchedBeforeLoad.contains(id)) continue;
        final item = WatchProgress(
          assetId: id,
          positionMs: (row['position_ms'] as num).toInt(),
          durationMs: (row['duration_ms'] as num).toInt(),
          updatedAt: (row['updated_at'] as num).toInt(),
        );
        if (item.shouldResume) {
          _entries[id] = item;
        }
      }
    } catch (e) {
      debugPrint('Muat progres tonton gagal: $e');
    }
    _touchedBeforeLoad.clear();
    _changed();
  }

  /// Catat posisi tonton terkini. Jika video < 3 menit, <= 30 dtk, atau sisa
  /// <= 30 dtk (mendekati selesai), entri dihapus dari daftar Lanjut Tonton.
  void record(String assetId, int positionMs, int durationMs) {
    if (durationMs < WatchProgress.minDurationMs) return;
    if (!WatchProgress.qualifies(positionMs, durationMs)) {
      clear(assetId);
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final current = _entries[assetId];
    if (current != null &&
        current.positionMs == positionMs &&
        current.durationMs == durationMs) {
      return;
    }
    _touchedBeforeLoad.add(assetId);
    final entry = WatchProgress(
      assetId: assetId,
      positionMs: positionMs,
      durationMs: durationMs,
      updatedAt: now,
    );
    _entries[assetId] = entry;
    _write((db) async {
      await db.insert('watch_progress', {
        'asset_id': assetId,
        'position_ms': positionMs,
        'duration_ms': durationMs,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _changed();
  }

  /// Hapus progres tonton [assetId] (mis. selesai ditonton atau mulai ulang).
  void clear(String assetId) {
    final removed = _entries.remove(assetId);
    _touchedBeforeLoad.add(assetId);
    if (removed == null) return;
    _write((db) async {
      await db.delete(
        'watch_progress',
        where: 'asset_id = ?',
        whereArgs: [assetId],
      );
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
        debugPrint('Tulis progres tonton gagal: $e');
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Menyediakan [WatchProgressStore] ke seluruh aplikasi.
class WatchProgressScope extends InheritedWidget {
  const WatchProgressScope({
    super.key,
    required this.store,
    required super.child,
  });

  final WatchProgressStore store;

  static WatchProgressStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WatchProgressScope>()?.store;

  static WatchProgressStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'WatchProgressScope tidak ditemukan di tree');
    return store!;
  }

  @override
  bool updateShouldNotify(WatchProgressScope oldWidget) =>
      store != oldWidget.store;
}
