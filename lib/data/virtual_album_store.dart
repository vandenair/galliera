import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sqflite/sqflite.dart';

import 'clip_origin_store.dart';
import 'gallery_controller.dart';
import 'local_db.dart';
import 'media_trash.dart';

/// Album buatan pengguna (virtual): hanya daftar `AssetEntity.id`, file
/// tidak dipindah/disalin.
@immutable
class VirtualAlbum {
  const VirtualAlbum({
    required this.id,
    required this.name,
    required this.createdAt,
  });

  final int id;
  final String name;
  final int createdAt;

  VirtualAlbum copyWith({String? name}) =>
      VirtualAlbum(id: id, name: name ?? this.name, createdAt: createdAt);
}

/// Salinan album yang dihapus, untuk "Urungkan".
class DeletedVirtualAlbum {
  const DeletedVirtualAlbum(this.album, this.items);

  final VirtualAlbum album;

  /// asset id → waktu ditambahkan.
  final Map<String, int> items;
}

/// Album virtual, pola sama seperti `FavoritesStore`/`TagStore`.
///
/// Dimuat sekali dari DB ke memori; UI membaca sinkron. Perubahan langsung
/// memperbarui memori + UI, lalu ditulis ke DB di background (berurutan
/// lewat [_writes]). Item yang file-nya sudah dihapus dibersihkan saat isi
/// album dimuat ([loadAssets]).
class VirtualAlbumStore extends ChangeNotifier {
  VirtualAlbumStore(this._db, this._clips) {
    MediaTrash.changes.addListener(_onTrashChanged);
  }

  final LocalDb _db;

  /// Klip diurutkan memakai tanggal video asalnya (lihat
  /// [ClipOriginStore.albumDateOf]).
  final ClipOriginStore _clips;

  static const maxNameLength = 50;

  final Map<int, VirtualAlbum> _albums = {};

  /// album id → (asset id → waktu ditambahkan).
  final Map<int, Map<String, int>> _items = {};

  /// Album yang dihapus / pasangan album:item yang diubah sebelum [load]
  /// selesai; nilai memori dipertahankan.
  final Set<int> _deletedBeforeLoad = {};
  final Set<String> _touchedBeforeLoad = {};
  bool _loaded = false;
  bool _disposed = false;

  Future<void> _writes = Future.value();
  int _lastId = 0;

  /// Cover per album (item dengan tanggal dibuat terbaru). Album di
  /// [_staleCovers] dihitung ulang lewat [refreshCoversIfStale].
  final Map<int, AssetEntity?> _covers = {};
  final Set<int> _staleCovers = {};
  int _coverGeneration = 0;

  // ---------------------------------------------------------------------------
  // Baca
  // ---------------------------------------------------------------------------

  /// Semua album, terbaru dibuat lebih dulu (id selalu naik saat dibuat).
  List<VirtualAlbum> get albums =>
      _albums.values.toList()..sort((a, b) => b.id.compareTo(a.id));

  VirtualAlbum? byId(int id) => _albums[id];

  /// Salinan asset id → addedAt untuk ekspor cadangan.
  Map<String, int> itemsOf(int albumId) =>
      Map.unmodifiable(_items[albumId] ?? const {});

  /// Muat ulang seluruh album virtual dari DB (dipakai setelah pemulihan
  /// cadangan).
  Future<void> reload() async {
    await _writes;
    _albums.clear();
    _items.clear();
    _covers.clear();
    _staleCovers.clear();
    _deletedBeforeLoad.clear();
    _touchedBeforeLoad.clear();
    _loaded = false;
    await load();
    refreshCoversIfStale();
  }

  /// Jumlah item di luar Sampah (item di Sampah tetap tercatat agar
  /// kembali saat dipulihkan).
  int countOf(int albumId) {
    final items = _items[albumId];
    if (items == null) return 0;
    final trashed = MediaTrash.trashedIds;
    if (trashed.isEmpty) return items.length;
    return items.keys.where((id) => !trashed.contains(id)).length;
  }

  bool contains(int albumId, String assetId) =>
      _items[albumId]?.containsKey(assetId) ?? false;

  /// Id album virtual yang berisi [assetId] (klip baru ikut dimasukkan).
  List<int> albumsContaining(String assetId) => [
    for (final entry in _items.entries)
      if (entry.value.containsKey(assetId)) entry.key,
  ];

  /// Urutkan isi album terbaru dulu memakai tanggal album (klip = tanggal
  /// video asalnya). Tanggal sama: klip di depan (kiri) video asalnya,
  /// klip yang lebih baru dibuat lebih dulu; urutan selalu pasti.
  void sortForAlbum(List<AssetEntity> assets) {
    final loaded = {for (final a in assets) a.id: a};
    final dates = {for (final a in assets) a.id: _clips.albumDateOf(a, loaded)};
    assets.sort((a, b) {
      final byDate = dates[b.id]!.compareTo(dates[a.id]!);
      if (byDate != 0) return byDate;
      final aClip = _clips.isClip(a.id);
      final bClip = _clips.isClip(b.id);
      if (aClip != bClip) return aClip ? -1 : 1;
      final byCreated = b.createDateTime.compareTo(a.createDateTime);
      return byCreated != 0 ? byCreated : a.id.compareTo(b.id);
    });
  }

  /// Tanggal [asset] di album virtual (pengelompokan Hari/Bulan/Tahun).
  DateTime Function(AssetEntity asset) albumDateOf(List<AssetEntity> assets) {
    final loaded = {for (final a in assets) a.id: a};
    return (asset) => _clips.albumDateOf(asset, loaded);
  }

  /// Item ada di album virtual mana pun (ikon viewer terisi).
  bool inAnyAlbum(String assetId) =>
      _items.values.any((items) => items.containsKey(assetId));

  AlbumSummary summaryOf(int albumId) {
    final count = countOf(albumId);
    return AlbumSummary(
      cover: count == 0 ? null : _covers[albumId],
      count: count,
    );
  }

  /// Pesan error untuk nama album, null bila valid. [exceptId] = album yang
  /// sedang diganti namanya (boleh memakai namanya sendiri).
  String? validateName(String input, {int? exceptId}) {
    final name = input.trim();
    if (name.isEmpty) return 'Nama album tidak boleh kosong';
    if (name.length > maxNameLength) {
      return 'Maks $maxNameLength karakter';
    }
    final lower = name.toLowerCase();
    final taken = _albums.values.any(
      (a) => a.id != exceptId && a.name.toLowerCase() == lower,
    );
    return taken ? 'Nama album sudah dipakai' : null;
  }

  // ---------------------------------------------------------------------------
  // Muat
  // ---------------------------------------------------------------------------

  Future<void> load() async {
    try {
      final db = await _db.database;
      final albums = await db.query('valbums');
      final items = await db.query('valbum_items');
      for (final row in albums) {
        final id = row['id'] as int;
        if (_deletedBeforeLoad.contains(id) || _albums.containsKey(id)) {
          continue;
        }
        _albums[id] = VirtualAlbum(
          id: id,
          name: row['name'] as String,
          createdAt: row['created_at'] as int,
        );
        _items[id] ??= {};
        _staleCovers.add(id);
        if (id > _lastId) _lastId = id;
      }
      for (final row in items) {
        final albumId = row['album_id'] as int;
        final assetId = row['asset_id'] as String;
        final album = _items[albumId];
        if (album == null || _touchedBeforeLoad.contains('$albumId:$assetId')) {
          continue;
        }
        album[assetId] = row['added_at'] as int;
      }
    } catch (e) {
      debugPrint('Muat album virtual gagal: $e');
    }
    _loaded = true;
    _deletedBeforeLoad.clear();
    _touchedBeforeLoad.clear();
    _changed();
  }

  // ---------------------------------------------------------------------------
  // Album
  // ---------------------------------------------------------------------------

  /// Buat album baru (nama sudah divalidasi pemanggil lewat [validateName]).
  VirtualAlbum create(String name) {
    final now = DateTime.now().millisecondsSinceEpoch;
    // id = ms epoch, dijamin naik walau dibuat beruntun dalam 1 ms.
    final id = now > _lastId ? now : _lastId + 1;
    _lastId = id;
    final album = VirtualAlbum(id: id, name: name.trim(), createdAt: now);
    _albums[id] = album;
    _items[id] = {};
    _write((db) async {
      await db.insert('valbums', {
        'id': id,
        'name': album.name,
        'created_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _changed();
    return album;
  }

  void rename(int id, String name) {
    final album = _albums[id];
    final next = name.trim();
    if (album == null || next.isEmpty || next == album.name) return;
    _albums[id] = album.copyWith(name: next);
    _write((db) async {
      await db.update(
        'valbums',
        {'name': next},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
    _changed();
  }

  /// Hapus album (file tidak disentuh). Mengembalikan salinannya untuk
  /// [restoreAlbum] / "Urungkan".
  DeletedVirtualAlbum? delete(int id) {
    final album = _albums.remove(id);
    if (album == null) return null;
    final items = _items.remove(id) ?? {};
    _covers.remove(id);
    _staleCovers.remove(id);
    if (!_loaded) _deletedBeforeLoad.add(id);
    _write((db) async {
      final batch = db.batch()
        ..delete('valbum_items', where: 'album_id = ?', whereArgs: [id])
        ..delete('valbums', where: 'id = ?', whereArgs: [id]);
      await batch.commit(noResult: true);
    });
    _changed();
    return DeletedVirtualAlbum(album, Map.of(items));
  }

  void restoreAlbum(DeletedVirtualAlbum deleted) {
    final album = deleted.album;
    if (_albums.containsKey(album.id)) return;
    _albums[album.id] = album;
    _items[album.id] = Map.of(deleted.items);
    _staleCovers.add(album.id);
    _write((db) async {
      final batch = db.batch()
        ..insert('valbums', {
          'id': album.id,
          'name': album.name,
          'created_at': album.createdAt,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      deleted.items.forEach((assetId, addedAt) {
        batch.insert('valbum_items', {
          'album_id': album.id,
          'asset_id': assetId,
          'added_at': addedAt,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
      await batch.commit(noResult: true);
    });
    _changed();
  }

  // ---------------------------------------------------------------------------
  // Isi album
  // ---------------------------------------------------------------------------

  /// Tambah [ids] ke album. Mengembalikan keadaan sebelumnya (hanya item yang
  /// baru ditambahkan, nilainya null) untuk [restoreItems] / "Urungkan".
  Map<String, int?> addMany(int albumId, List<String> ids) {
    final items = _items[albumId];
    if (items == null) return const {};
    final now = DateTime.now().millisecondsSinceEpoch;
    final changes = <String, int?>{};
    for (var i = 0; i < ids.length; i++) {
      final id = ids[i];
      if (items.containsKey(id) || changes.containsKey(id)) continue;
      changes[id] = now - i;
    }
    _apply(albumId, changes);
    return {for (final id in changes.keys) id: null};
  }

  /// Keluarkan [ids] dari album (file tidak disentuh). Mengembalikan waktu
  /// ditambahkan sebelumnya untuk [restoreItems].
  Map<String, int?> removeMany(int albumId, List<String> ids) {
    final items = _items[albumId];
    if (items == null) return const {};
    final previous = <String, int?>{
      for (final id in ids)
        if (items.containsKey(id)) id: items[id],
    };
    _apply(albumId, {for (final id in previous.keys) id: null});
    return previous;
  }

  /// Kembalikan keadaan dari [addMany] / [removeMany] (null = tidak ada di
  /// album). Diabaikan bila album sudah dihapus.
  void restoreItems(int albumId, Map<String, int?> previous) =>
      _apply(albumId, previous);

  void _apply(int albumId, Map<String, int?> changes) {
    final items = _items[albumId];
    if (items == null || changes.isEmpty) return;
    changes.forEach((id, addedAt) {
      if (!_loaded) _touchedBeforeLoad.add('$albumId:$id');
      if (addedAt == null) {
        items.remove(id);
      } else {
        items[id] = addedAt;
      }
    });
    _staleCovers.add(albumId);
    final snapshot = Map.of(changes);
    _write((db) async {
      final batch = db.batch();
      snapshot.forEach((id, addedAt) {
        if (addedAt == null) {
          batch.delete(
            'valbum_items',
            where: 'album_id = ? AND asset_id = ?',
            whereArgs: [albumId, id],
          );
        } else {
          batch.insert('valbum_items', {
            'album_id': albumId,
            'asset_id': id,
            'added_at': addedAt,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      });
      await batch.commit(noResult: true);
    });
    _changed();
  }

  /// Entitas isi album, urut tanggal dibuat (terbaru dulu). Item yang
  /// file-nya sudah dihapus (`fromId` null) dibuang dari memori dan DB.
  ///
  /// Wajib dipanggil setelah izin galeri ada: tanpa izin `fromId` gagal dan
  /// semua item akan dianggap sudah dihapus.
  Future<List<AssetEntity>> loadAssets(
    int albumId, {
    Map<String, AssetEntity> known = const {},
  }) async {
    final ids = (_items[albumId]?.keys ?? const <String>[]).toList();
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
    sortForAlbum(assets);
    // Item di Sampah tidak dibersihkan (kembali saat dipulihkan). Jalankan di
    // background agar first paint album tidak terblokir query Sampah.
    if (missing.isNotEmpty) {
      unawaited(
        MediaTrash.withoutTrashed(missing).then((gone) {
          if (_disposed || gone.isEmpty || !_albums.containsKey(albumId)) {
            return;
          }
          _apply(albumId, {for (final id in gone) id: null});
          _staleCovers.remove(albumId);
        }),
      );
    }
    if (_albums.containsKey(albumId)) {
      // Cover ikut diperbarui tanpa query tambahan. Kartu album wajib diberi
      // tahu bila cover berganti (sebelumnya kartu baru ikut berubah saat
      // ada perubahan lain, mis. membuat album berikutnya). Isi album yang
      // mendengarkan store memuat ulang sekali lagi; cover sama → berhenti.
      final cover = assets.firstOrNull;
      final coverChanged = _covers[albumId]?.id != cover?.id;
      _covers[albumId] = cover;
      _staleCovers.remove(albumId);
      if (coverChanged) {
        _changed();
      }
    }
    return assets;
  }

  // ---------------------------------------------------------------------------
  // Cover
  // ---------------------------------------------------------------------------

  /// Hitung ulang cover album yang berubah. Dipanggil setelah izin galeri ada
  /// (bootstrap) dan saat kartu album akan dilihat (tab Album dibuka /
  /// kembali dari isi album), bukan saat item ditambahkan — sama seperti
  /// cover Favorit, agar tidak membebani decoder video yang sedang berputar.
  ///
  /// Tidak membersihkan item yang hilang (bisa saja izin belum ada); itu
  /// tugas [loadAssets].
  void refreshCoversIfStale() {
    if (_staleCovers.isEmpty) return;
    unawaited(_refreshCovers(Set.of(_staleCovers)));
  }

  Future<void> _refreshCovers(Set<int> albumIds) async {
    final generation = ++_coverGeneration;
    final covers = <int, AssetEntity?>{};
    for (final albumId in albumIds) {
      final ids = [
        for (final id in _items[albumId]?.keys ?? const <String>[])
          if (!MediaTrash.trashedIds.contains(id)) id,
      ];
      final resolved = await Future.wait(ids.map(_fromId));
      final assets = [for (final asset in resolved) ?asset];
      sortForAlbum(assets);
      covers[albumId] = assets.firstOrNull;
    }
    if (_disposed || generation != _coverGeneration) return;
    covers.forEach((albumId, cover) {
      if (!_albums.containsKey(albumId)) return;
      _covers[albumId] = cover;
      _staleCovers.remove(albumId);
    });
    notifyListeners();
  }

  static Future<AssetEntity?> _fromId(String id) async {
    try {
      return await AssetEntity.fromId(id);
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------

  int _revision = 0;

  /// Naik setiap kali isi/daftar album virtual berubah.
  int get revision => _revision;

  void _changed() {
    if (_disposed) return;
    _revision++;
    notifyListeners();
  }

  void _write(Future<void> Function(Database db) op) {
    _writes = _writes.then((_) async {
      try {
        await op(await _db.database);
      } catch (e) {
        debugPrint('Tulis album virtual gagal: $e');
      }
    });
  }

  /// Item dibuang / dipulihkan: jumlah item berubah dan sampul bisa jadi
  /// item yang kini di Sampah → hitung ulang sampul saat kartu dilihat.
  void _onTrashChanged() {
    _staleCovers.addAll(_albums.keys);
    _changed();
  }

  @override
  void dispose() {
    _disposed = true;
    MediaTrash.changes.removeListener(_onTrashChanged);
    super.dispose();
  }
}
