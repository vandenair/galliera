import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';
import 'media_edit.dart';

/// Cadangan file asli sebelum "Timpa asli" (Fase 5a bagian 3), di
/// penyimpanan internal aplikasi (`files/originals/`), tabel
/// `original_backups`. Disimpan [keep] lalu dibersihkan saat aplikasi
/// dibuka. Selama ada, menu ⋮ preview berisi "Kembalikan ke asli".
///
/// Satu cadangan per foto: yang disimpan selalu file **paling asli** (timpa
/// kedua kalinya tidak mengganti cadangan), jadi "Kembalikan ke asli" dan
/// "Urungkan" kembali ke foto sebelum diedit pertama kali.
class OriginalBackupStore extends ChangeNotifier {
  OriginalBackupStore(this._db);

  static const keep = Duration(days: 30);

  final LocalDb _db;

  /// asset id → path cadangan.
  final Map<String, String> _paths = {};
  bool _disposed = false;

  bool has(String assetId) => _paths.containsKey(assetId);

  /// Daftar baca-saja id foto yang memiliki cadangan asli (`F13a-lib`).
  Set<String> get assetIds => Set.unmodifiable(_paths.keys);

  Future<void> load() async {
    try {
      final db = await _db.database;
      final cutoff = DateTime.now().subtract(keep).millisecondsSinceEpoch;
      final rows = await db.query('original_backups');
      final expired = <String>[];
      for (final row in rows) {
        final id = row['asset_id'] as String;
        final path = row['path'] as String;
        if ((row['created_at'] as int) < cutoff || !File(path).existsSync()) {
          expired.add(id);
          unawaited(_deleteFile(path));
        } else {
          _paths[id] = path;
        }
      }
      for (final id in expired) {
        await db.delete(
          'original_backups',
          where: 'asset_id = ?',
          whereArgs: [id],
        );
      }
      if (expired.isNotEmpty) {
        debugPrint('[Cadangan] ${expired.length} cadangan kedaluwarsa dihapus');
      }
    } catch (e) {
      debugPrint('Muat cadangan asli gagal: $e');
    }
    if (!_disposed) notifyListeners();
  }

  /// Pastikan ada cadangan untuk [asset] (cadangan lama dipakai bila sudah
  /// ada). false = gagal mencadangkan (jangan timpa).
  Future<bool> ensureBackup(AssetEntity asset) async {
    if (has(asset.id)) return true;
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}/originals',
    );
    await dir.create(recursive: true);
    final name = asset.title ?? 'foto';
    final dot = name.lastIndexOf('.');
    final ext = dot > 0 ? name.substring(dot) : '';
    final path =
        '${dir.path}/${asset.id}_${DateTime.now().millisecondsSinceEpoch}$ext';
    final result = await MediaEdit.backup(asset, path);
    if (result != MediaEditResult.ok) {
      unawaited(_deleteFile(path));
      return false;
    }
    _paths[asset.id] = path;
    notifyListeners();
    await _write(
      (db) => db.insert('original_backups', {
        'asset_id': asset.id,
        'path': path,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace),
    );
    return true;
  }

  /// Tulis kembali file asli [asset] dari cadangan, lalu hapus cadangannya.
  Future<MediaEditResult> restore(AssetEntity asset) async {
    final path = _paths[asset.id];
    if (path == null) return MediaEditResult.notFound;
    final result = await MediaEdit.writeFrom(asset, path);
    if (result == MediaEditResult.ok) await discard(asset.id);
    return result;
  }

  /// Hapus cadangan [assetId] (mis. timpa gagal setelah dicadangkan).
  Future<void> discard(String assetId) async {
    final path = _paths.remove(assetId);
    if (path == null) return;
    notifyListeners();
    unawaited(_deleteFile(path));
    await _write(
      (db) => db.delete(
        'original_backups',
        where: 'asset_id = ?',
        whereArgs: [assetId],
      ),
    );
  }

  Future<void> _write(Future<Object?> Function(Database db) op) async {
    try {
      await op(await _db.database);
    } catch (e) {
      debugPrint('Tulis cadangan asli gagal: $e');
    }
  }

  static Future<void> _deleteFile(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Menyediakan [OriginalBackupStore] ke seluruh aplikasi.
class OriginalBackupScope extends InheritedWidget {
  const OriginalBackupScope({
    super.key,
    required this.store,
    required super.child,
  });

  final OriginalBackupStore store;

  /// Tanpa dependensi: pemakai mendengarkan store sendiri bila perlu.
  static OriginalBackupStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<OriginalBackupScope>()?.store;

  /// Tanpa dependensi: pemakai mendengarkan store sendiri bila perlu.
  static OriginalBackupStore of(BuildContext context) {
    final scope = maybeOf(context);
    assert(scope != null, 'OriginalBackupScope tidak ditemukan');
    return scope!;
  }

  @override
  bool updateShouldNotify(OriginalBackupScope oldWidget) =>
      store != oldWidget.store;
}
