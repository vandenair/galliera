import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import '../player/intro_skip_helper.dart';
import 'local_db.dart';

/// Hasil deteksi segmen intro berbasis korelasi audio lintas episode
/// (`episode_intros` di `galliera.db` `v16`).
@immutable
class EpisodeIntro {
  const EpisodeIntro({
    required this.assetId,
    required this.startMs,
    required this.endMs,
    required this.confidence,
    required this.updatedAt,
  });

  final String assetId;
  final int startMs;
  final int endMs;
  final double confidence;
  final int updatedAt;

  /// Konversi ke [MpvChapter] agar dapat dipakai langsung oleh
  /// `evaluateIntroSkip(...)` sebagai **Lapis 1b**.
  MpvChapter toChapter() =>
      MpvChapter(title: 'Intro (Audio)', startMs: startMs, endMs: endMs);
}

/// Menyimpan hasil deteksi intro per `asset_id` ke memori (bacaan sinkron)
/// dan ke tabel `episode_intros` (`galliera.db` `v16`).
class EpisodeIntroStore extends ChangeNotifier {
  EpisodeIntroStore(this._db);

  final LocalDb _db;
  final Map<String, EpisodeIntro> _entries = {};
  final Set<String> _touchedBeforeLoad = {};
  Future<void> _writes = Future.value();
  bool _disposed = false;

  bool get isEmpty => _entries.isEmpty;

  Map<String, EpisodeIntro> get entriesSnapshot => Map.unmodifiable(_entries);

  EpisodeIntro? introOf(String assetId) => _entries[assetId];

  int countForAssets(Iterable<String> assetIds) {
    var count = 0;
    for (final id in assetIds) {
      if (_entries.containsKey(id)) count++;
    }
    return count;
  }

  Future<void> load() async {
    try {
      final db = await _db.database;
      final rows = await db.query('episode_intros');
      for (final row in rows) {
        final assetId = row['asset_id'] as String?;
        if (assetId == null || assetId.isEmpty) continue;
        if (_touchedBeforeLoad.contains(assetId)) continue;
        final startMs = (row['start_ms'] as num?)?.toInt() ?? 0;
        final endMs = (row['end_ms'] as num?)?.toInt() ?? 0;
        if (endMs <= startMs) continue;
        _entries[assetId] = EpisodeIntro(
          assetId: assetId,
          startMs: startMs,
          endMs: endMs,
          confidence: ((row['confidence'] as num?)?.toDouble() ?? 0.0).clamp(
            0.0,
            1.0,
          ),
          updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
        );
      }
    } catch (e) {
      debugPrint('Muat hasil deteksi intro gagal: $e');
    }
    _touchedBeforeLoad.clear();
    _changed();
  }

  /// Muat ulang seluruh entri dari DB (dipakai setelah pemulihan Backup I1).
  Future<void> reload() async {
    await _writes;
    _entries.clear();
    _touchedBeforeLoad.clear();
    await load();
  }

  /// Simpan hasil deteksi banyak episode sekaligus dalam satu transaksi DB.
  void saveBatch(List<EpisodeIntro> entries) {
    if (entries.isEmpty) return;
    final valid = <EpisodeIntro>[];
    for (final e in entries) {
      if (e.assetId.isEmpty || e.endMs <= e.startMs) continue;
      _touchedBeforeLoad.add(e.assetId);
      _entries[e.assetId] = e;
      valid.add(e);
    }
    if (valid.isEmpty) return;
    _write((db) async {
      await db.transaction((txn) async {
        for (final e in valid) {
          await txn.insert('episode_intros', {
            'asset_id': e.assetId,
            'start_ms': e.startMs,
            'end_ms': e.endMs,
            'confidence': e.confidence,
            'updated_at': e.updatedAt,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      });
    });
    _changed();
  }

  /// Hapus hasil deteksi untuk daftar `asset_id` tertentu.
  void clearForAssets(Iterable<String> assetIds) {
    final removed = <String>[];
    for (final id in assetIds) {
      if (_entries.remove(id) != null) {
        _touchedBeforeLoad.add(id);
        removed.add(id);
      }
    }
    if (removed.isEmpty) return;
    _write((db) async {
      await db.transaction((txn) async {
        for (final id in removed) {
          await txn.delete(
            'episode_intros',
            where: 'asset_id = ?',
            whereArgs: [id],
          );
        }
      });
    });
    _changed();
  }

  void _write(Future<void> Function(Database db) op) {
    _writes = _writes.then((_) async {
      try {
        await op(await _db.database);
      } catch (e) {
        debugPrint('Tulis hasil deteksi intro gagal: $e');
      }
    });
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Menyediakan [EpisodeIntroStore] ke seluruh subtree aplikasi.
class EpisodeIntroScope extends InheritedWidget {
  const EpisodeIntroScope({
    super.key,
    required this.store,
    required super.child,
  });

  final EpisodeIntroStore store;

  static EpisodeIntroStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<EpisodeIntroScope>()?.store;

  static EpisodeIntroStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'EpisodeIntroScope tidak ditemukan di tree');
    return store!;
  }

  @override
  bool updateShouldNotify(EpisodeIntroScope oldWidget) =>
      store != oldWidget.store;
}
