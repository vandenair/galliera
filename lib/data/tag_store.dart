import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';
import 'media_trash.dart';

/// Tag item (kunci `AssetEntity.id`), pola sama seperti `FavoritesStore`.
///
/// Dimuat sekali dari DB ke memori; [tagsOf] / [countOf] dibaca sinkron oleh
/// UI. Perubahan langsung memperbarui memori + UI, lalu ditulis ke DB di
/// background (berurutan lewat [_writes]). Di memori tag dikenali lewat
/// namanya (unik); `tags.id` hanya dipakai di DB.
class TagStore extends ChangeNotifier {
  TagStore(this._db);

  final LocalDb _db;

  static const maxLength = 25;

  /// asset id → nama tag.
  final Map<String, Set<String>> _byAsset = {};

  /// nama tag → asset id.
  final Map<String, Set<String>> _byTag = {};

  /// id yang diubah sebelum [load] selesai; nilai memori dipertahankan.
  final Set<String> _touchedBeforeLoad = {};
  bool _loaded = false;
  bool _disposed = false;

  Future<void> _writes = Future.value();

  /// Urutan "paling sering dipakai" (cache, dibuang tiap perubahan).
  List<String>? _byUsage;

  /// Naik setiap ada perubahan; dipakai halaman untuk membuang daftar item
  /// tag yang sudah usang.
  int revision = 0;

  /// Normalisasi nama tag: huruf kecil, spasi → `_`, hanya huruf/angka/`_`,
  /// maks [maxLength] karakter. "Liburan Bali" → `liburan_bali`.
  /// Mengembalikan '' bila tidak ada karakter yang valid.
  static String normalize(String input) {
    var s = input.trim().toLowerCase();
    if (s.startsWith('#')) s = s.substring(1);
    s = s
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'[^a-z0-9_]'), '')
        .replaceAll(RegExp(r'_+'), '_');
    if (s.length > maxLength) s = s.substring(0, maxLength);
    // `_` di ujung tidak bermakna ("liburan_" → "liburan").
    s = s.replaceAll(RegExp(r'^_+|_+$'), '');
    return s;
  }

  Set<String> tagsOf(String assetId) => _byAsset[assetId] ?? const {};

  bool hasTags(String assetId) => _byAsset[assetId]?.isNotEmpty ?? false;

  int countOf(String tag) => _byTag[tag]?.length ?? 0;

  /// Salinan tag → himpunan asset id untuk ekspor cadangan.
  Map<String, Set<String>> get byTagSnapshot => {
    for (final e in _byTag.entries) e.key: Set.unmodifiable(e.value),
  };

  /// Muat ulang seluruh tag dari DB (dipakai setelah pemulihan cadangan).
  Future<void> reload() async {
    await _writes;
    _byAsset.clear();
    _byTag.clear();
    _touchedBeforeLoad.clear();
    _loaded = false;
    await load();
  }

  bool exists(String tag) => countOf(tag) > 0;

  /// Semua tag yang dipakai, paling sering dulu (lalu abjad).
  List<String> get byUsage => _byUsage ??= (_byTag.keys.toList()
    ..sort((a, b) {
      final c = countOf(b).compareTo(countOf(a));
      return c != 0 ? c : a.compareTo(b);
    }));

  /// Saran untuk [prefix] (cocok awalan, paling sering dulu).
  List<String> suggest(
    String prefix, {
    Set<String> exclude = const {},
    int limit = 8,
  }) {
    final p = normalize(prefix);
    return byUsage
        .where((t) => t.startsWith(p) && !exclude.contains(t))
        .take(limit)
        .toList();
  }

  Future<void> load() async {
    try {
      final db = await _db.database;
      final rows = await db.rawQuery(
        'SELECT at.asset_id, t.name FROM asset_tags at '
        'JOIN tags t ON t.id = at.tag_id',
      );
      for (final row in rows) {
        final id = row['asset_id'] as String;
        if (_touchedBeforeLoad.contains(id)) continue;
        final name = row['name'] as String;
        (_byAsset[id] ??= {}).add(name);
        (_byTag[name] ??= {}).add(id);
      }
    } catch (e) {
      debugPrint('Muat tag gagal: $e');
    }
    _loaded = true;
    _touchedBeforeLoad.clear();
    _changed();
  }

  /// Keadaan tag [ids] saat ini (untuk [restore] / "Urungkan").
  Map<String, Set<String>> snapshot(Iterable<String> ids) => {
    for (final id in ids) id: Set.of(tagsOf(id)),
  };

  void add(String assetId, String tag) => setMany([assetId], tag, true);

  void remove(String assetId, String tag) => setMany([assetId], tag, false);

  /// Pasang / lepas [tag] pada banyak item sekaligus (satu batch DB, satu
  /// notify). Mengembalikan keadaan sebelumnya (hanya item yang berubah).
  Map<String, Set<String>> setMany(List<String> ids, String tag, bool on) {
    final name = normalize(tag);
    if (name.isEmpty) return const {};
    final previous = <String, Set<String>>{};
    final next = <String, Set<String>>{};
    for (final id in ids) {
      final current = tagsOf(id);
      if (current.contains(name) == on || next.containsKey(id)) continue;
      previous[id] = Set.of(current);
      next[id] = on ? {...current, name} : (Set.of(current)..remove(name));
    }
    _apply(next);
    return previous;
  }

  /// Ganti nama [oldTag] menjadi hasil normalisasi [newRawName]. Bila nama
  /// baru sudah ada, item dari kedua tag otomatis digabung. Mengembalikan
  /// keadaan sebelumnya untuk fitur "Urungkan".
  Map<String, Set<String>> renameTag(String oldTag, String newRawName) {
    final oldNorm = normalize(oldTag);
    final newNorm = normalize(newRawName);
    if (oldNorm.isEmpty || newNorm.isEmpty || oldNorm == newNorm) {
      return const {};
    }
    final ids = _byTag[oldNorm]?.toList();
    if (ids == null || ids.isEmpty) return const {};
    final previous = snapshot(ids);
    final next = <String, Set<String>>{
      for (final id in ids) id: ({...tagsOf(id)}..remove(oldNorm)..add(newNorm)),
    };
    _apply(next);
    return previous;
  }

  /// Hapus [tag] dari seluruh item yang memakainya. Mengembalikan keadaan
  /// sebelumnya untuk fitur "Urungkan".
  Map<String, Set<String>> deleteTag(String tag) {
    final norm = normalize(tag);
    if (norm.isEmpty) return const {};
    final ids = _byTag[norm]?.toList();
    if (ids == null || ids.isEmpty) return const {};
    return setMany(ids, norm, false);
  }

  /// Kembalikan keadaan dari [snapshot] / [setMany].
  void restore(Map<String, Set<String>> previous) => _apply(previous);

  /// Terapkan himpunan tag baru per item ke memori, lalu tulis selisihnya ke
  /// DB di background.
  void _apply(Map<String, Set<String>> next) {
    final added = <(String, String)>[];
    final removed = <(String, String)>[];
    next.forEach((id, tags) {
      final current = tagsOf(id);
      for (final t in tags) {
        if (!current.contains(t)) added.add((id, t));
      }
      for (final t in current) {
        if (!tags.contains(t)) removed.add((id, t));
      }
    });
    if (added.isEmpty && removed.isEmpty) return;

    for (final (id, t) in added) {
      if (!_loaded) _touchedBeforeLoad.add(id);
      (_byAsset[id] ??= {}).add(t);
      (_byTag[t] ??= {}).add(id);
    }
    for (final (id, t) in removed) {
      if (!_loaded) _touchedBeforeLoad.add(id);
      _unlink(id, t);
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    _write((db) async {
      final batch = db.batch();
      for (final (id, t) in added) {
        batch.rawInsert(
          'INSERT OR IGNORE INTO tags(name, created_at) VALUES(?, ?)',
          [t, now],
        );
        batch.rawInsert(
          'INSERT OR IGNORE INTO asset_tags(asset_id, tag_id) '
          'SELECT ?, id FROM tags WHERE name = ?',
          [id, t],
        );
      }
      for (final (id, t) in removed) {
        batch.rawDelete(
          'DELETE FROM asset_tags WHERE asset_id = ? AND '
          'tag_id = (SELECT id FROM tags WHERE name = ?)',
          [id, t],
        );
      }
      if (removed.isNotEmpty) _deleteOrphans(batch);
      await batch.commit(noResult: true);
    });
    _changed();
  }

  void _unlink(String id, String tag) {
    final tags = _byAsset[id];
    if (tags != null && tags.remove(tag) && tags.isEmpty) _byAsset.remove(id);
    final assets = _byTag[tag];
    if (assets != null && assets.remove(id) && assets.isEmpty) {
      _byTag.remove(tag);
    }
  }

  /// Tag yang tidak dipakai item mana pun ikut dihapus.
  static void _deleteOrphans(Batch batch) => batch.rawDelete(
    'DELETE FROM tags WHERE id NOT IN (SELECT tag_id FROM asset_tags)',
  );

  /// Entitas item ber-[tag], urut tanggal dibuat (terbaru dulu). Item yang
  /// file-nya sudah dihapus (`fromId` null) dibuang dari memori dan DB.
  ///
  /// Wajib dipanggil setelah izin galeri ada: tanpa izin `fromId` gagal dan
  /// semua item akan dianggap sudah dihapus.
  Future<List<AssetEntity>> loadAssets(
    String tag, {
    Map<String, AssetEntity> known = const {},
  }) async {
    final ids = (_byTag[tag] ?? const <String>{}).toList();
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
    // dipulihkan).
    final gone = await MediaTrash.withoutTrashed(missing);
    if (gone.isNotEmpty) _removeMissing(gone);
    assets.sort((a, b) => b.createDateTime.compareTo(a.createDateTime));
    return assets;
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
      for (final t in List.of(tagsOf(id))) {
        _unlink(id, t);
      }
    }
    _write((db) async {
      final batch = db.batch();
      for (final id in ids) {
        batch.delete('asset_tags', where: 'asset_id = ?', whereArgs: [id]);
      }
      _deleteOrphans(batch);
      await batch.commit(noResult: true);
    });
    _changed();
  }

  void _changed() {
    if (_disposed) return;
    _byUsage = null;
    revision++;
    notifyListeners();
  }

  void _write(Future<void> Function(Database db) op) {
    _writes = _writes.then((_) async {
      try {
        await op(await _db.database);
      } catch (e) {
        debugPrint('Tulis tag gagal: $e');
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
