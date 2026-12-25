import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';

/// Pilihan pengurutan otomatis daftar "Album saya" (`R7b-lib`).
enum AlbumAutoSort { nameAsc, nameDesc, countDesc, resetDefault }

/// Urutkan daftar album secara deterministik berdasarkan [mode].
List<String> computeAutoSortedAlbumKeys(
  List<({String key, String name, int count})> items,
  AlbumAutoSort mode,
) {
  final copy = List<({String key, String name, int count})>.of(items);
  switch (mode) {
    case AlbumAutoSort.nameAsc:
      copy.sort((a, b) {
        final cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return cmp != 0 ? cmp : a.key.compareTo(b.key);
      });
    case AlbumAutoSort.nameDesc:
      copy.sort((a, b) {
        final cmp = b.name.toLowerCase().compareTo(a.name.toLowerCase());
        return cmp != 0 ? cmp : a.key.compareTo(b.key);
      });
    case AlbumAutoSort.countDesc:
      copy.sort((a, b) {
        final cmp = b.count.compareTo(a.count);
        if (cmp != 0) return cmp;
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.key.compareTo(b.key);
      });
    case AlbumAutoSort.resetDefault:
      break;
  }
  return [for (final item in copy) item.key];
}

/// Jenis isi satu grup album (R2): grup hanya boleh berisi kumpulan album
/// asli (folder perangkat) saja ATAU album virtual saja, tidak boleh campur.
enum AlbumGroupKind { folder, virtual }

/// Grup album di "Album saya": wadah berisi folder perangkat saja atau album
/// virtual saja. Hanya pengelompokan tampilan — tidak ada file/album yang
/// dipindah atau dihapus.
@immutable
class AlbumGroup {
  const AlbumGroup({
    required this.id,
    required this.name,
    required this.createdAt,
  });

  final int id;
  final String name;
  final int createdAt;

  AlbumGroup copyWith({String? name}) =>
      AlbumGroup(id: id, name: name ?? this.name, createdAt: createdAt);
}

/// Keanggotaan satu album di grup.
@immutable
class GroupMembership {
  const GroupMembership(this.groupId, this.addedAt);

  final int groupId;
  final int addedAt;
}

/// Salinan grup yang dihapus, untuk "Urungkan".
class DeletedAlbumGroup {
  const DeletedAlbumGroup(
    this.group,
    this.members, [
    this.positions = const {},
  ]);

  final AlbumGroup group;

  /// member key → waktu ditambahkan.
  final Map<String, int> members;

  /// Posisi kartu grup + posisi anggota di dalam grup (urutan manual).
  final Map<String, int> positions;
}

/// Grup album, pola sama seperti `VirtualAlbumStore`: dimuat sekali ke
/// memori, UI membaca sinkron, tulis DB di background berurutan.
///
/// Anggota dikunci dengan [folderKey] (bucket id folder perangkat) atau
/// [virtualAlbumKey]. Folder yang hilang / jadi album penting tetap
/// tercatat (tidak ditampilkan), agar grup utuh bila folder muncul lagi.
class AlbumGroupStore extends ChangeNotifier {
  AlbumGroupStore(this._db);

  final LocalDb _db;

  static const maxNameLength = 50;

  static String folderKey(String bucketId) => 'folder:$bucketId';
  static String virtualAlbumKey(int albumId) => 'valbum:$albumId';

  static bool isFolderKey(String key) => key.startsWith('folder:');
  static bool isVirtualAlbumKey(String key) => key.startsWith('valbum:');

  /// Jenis album dari member key; null bila bukan kunci album.
  static AlbumGroupKind? kindOfKey(String key) {
    if (isFolderKey(key)) return AlbumGroupKind.folder;
    if (isVirtualAlbumKey(key)) return AlbumGroupKind.virtual;
    return null;
  }

  /// Jenis grup berdasarkan anggotanya saat ini; null bila kosong.
  AlbumGroupKind? kindOfGroup(int groupId) {
    for (final e in _members.entries) {
      if (e.value.groupId == groupId) {
        final kind = kindOfKey(e.key);
        if (kind != null) return kind;
      }
    }
    return null;
  }

  /// Kunci urutan kartu grup di "Album saya".
  static String groupKey(int groupId) => 'group:$groupId';

  final Map<int, AlbumGroup> _groups = {};

  /// member key → keanggotaan.
  final Map<String, GroupMembership> _members = {};

  /// Urutan manual (3d): item key → posisi di daftarnya ("Album saya" atau
  /// isi satu grup). Item tanpa posisi tampil paling depan.
  final Map<String, int> _positions = {};

  /// Grup yang dihapus / anggota / posisi yang diubah sebelum [load]
  /// selesai; nilai memori dipertahankan.
  final Set<int> _deletedBeforeLoad = {};
  final Set<String> _touchedBeforeLoad = {};
  final Set<String> _orderTouchedBeforeLoad = {};
  bool _loaded = false;
  bool _disposed = false;

  Future<void> _writes = Future.value();
  int _lastId = 0;

  // ---------------------------------------------------------------------------
  // Baca
  // ---------------------------------------------------------------------------

  /// Semua grup, terbaru dibuat lebih dulu.
  List<AlbumGroup> get groups =>
      _groups.values.toList()..sort((a, b) => b.id.compareTo(a.id));

  AlbumGroup? byId(int id) => _groups[id];

  /// Grup tempat album [key] berada, null bila tidak di grup (atau grupnya
  /// sudah tidak ada).
  int? groupOf(String key) {
    final groupId = _members[key]?.groupId;
    return groupId != null && _groups.containsKey(groupId) ? groupId : null;
  }

  /// Semua member key grup [groupId] (termasuk yang tidak tampil).
  Set<String> keysOf(int groupId) => {
    for (final e in _members.entries)
      if (e.value.groupId == groupId) e.key,
  };

  String? validateName(String input, {int? exceptId}) {
    final name = input.trim();
    if (name.isEmpty) return 'Nama grup tidak boleh kosong';
    if (name.length > maxNameLength) return 'Maks $maxNameLength karakter';
    final lower = name.toLowerCase();
    final taken = _groups.values.any(
      (g) => g.id != exceptId && g.name.toLowerCase() == lower,
    );
    return taken ? 'Nama grup sudah dipakai' : null;
  }

  int? positionOf(String key) => _positions[key];

  int get orderCount => _positions.length;

  /// Salinan keanggotaan & urutan manual untuk ekspor cadangan.
  Map<String, GroupMembership> get membersSnapshot =>
      Map.unmodifiable(_members);
  Map<String, int> get positionsSnapshot => Map.unmodifiable(_positions);

  /// Muat ulang grup & urutan album dari DB (dipakai setelah pemulihan
  /// cadangan).
  Future<void> reload() async {
    await _writes;
    _groups.clear();
    _members.clear();
    _positions.clear();
    _deletedBeforeLoad.clear();
    _touchedBeforeLoad.clear();
    _orderTouchedBeforeLoad.clear();
    _loaded = false;
    await load();
  }

  /// Urutkan [items] menurut urutan manual. Item tanpa posisi (baru dibuat /
  /// baru pindah daftar / belum pernah di-drag) di depan dengan urutan
  /// bawaannya; sisanya menurut posisi. Stabil.
  List<T> sortByPosition<T>(List<T> items, String? Function(T item) keyOf) {
    final fresh = <T>[];
    final placed = <(int, int, T)>[];
    for (var i = 0; i < items.length; i++) {
      final key = keyOf(items[i]);
      final position = key == null ? null : _positions[key];
      if (position == null) {
        fresh.add(items[i]);
      } else {
        placed.add((position, i, items[i]));
      }
    }
    placed.sort((a, b) {
      final byPosition = a.$1.compareTo(b.$1);
      return byPosition != 0 ? byPosition : a.$2.compareTo(b.$2);
    });
    return [...fresh, for (final p in placed) p.$3];
  }

  // ---------------------------------------------------------------------------
  // Muat
  // ---------------------------------------------------------------------------

  Future<void> load() async {
    try {
      final db = await _db.database;
      final groups = await db.query('album_groups');
      final members = await db.query('album_group_members');
      final order = await db.query('album_order');
      for (final row in groups) {
        final id = row['id'] as int;
        if (_deletedBeforeLoad.contains(id) || _groups.containsKey(id)) {
          continue;
        }
        _groups[id] = AlbumGroup(
          id: id,
          name: row['name'] as String,
          createdAt: row['created_at'] as int,
        );
        if (id > _lastId) _lastId = id;
      }
      for (final row in members) {
        final key = row['member_key'] as String;
        if (_touchedBeforeLoad.contains(key) || _members.containsKey(key)) {
          continue;
        }
        _members[key] = GroupMembership(
          row['group_id'] as int,
          row['added_at'] as int,
        );
      }
      for (final row in order) {
        final key = row['item_key'] as String;
        if (_orderTouchedBeforeLoad.contains(key) ||
            _positions.containsKey(key)) {
          continue;
        }
        _positions[key] = row['position'] as int;
      }
    } catch (e) {
      debugPrint('Muat grup album gagal: $e');
    }
    _loaded = true;
    _deletedBeforeLoad.clear();
    _touchedBeforeLoad.clear();
    _orderTouchedBeforeLoad.clear();
    _changed();
  }

  // ---------------------------------------------------------------------------
  // Grup
  // ---------------------------------------------------------------------------

  /// Buat grup (nama sudah divalidasi lewat [validateName]).
  AlbumGroup create(String name) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = now > _lastId ? now : _lastId + 1;
    _lastId = id;
    final group = AlbumGroup(id: id, name: name.trim(), createdAt: now);
    _groups[id] = group;
    _write((db) async {
      await db.insert('album_groups', {
        'id': id,
        'name': group.name,
        'created_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _changed();
    return group;
  }

  void rename(int id, String name) {
    final group = _groups[id];
    final next = name.trim();
    if (group == null || next.isEmpty || next == group.name) return;
    _groups[id] = group.copyWith(name: next);
    _write((db) async {
      await db.update(
        'album_groups',
        {'name': next},
        where: 'id = ?',
        whereArgs: [id],
      );
    });
    _changed();
  }

  /// Hapus grup; album di dalamnya kembali ke "Album saya". Mengembalikan
  /// salinannya untuk [restoreGroup] / "Urungkan".
  DeletedAlbumGroup? delete(int id) {
    final group = _groups.remove(id);
    if (group == null) return null;
    final members = <String, int>{};
    _members.removeWhere((key, m) {
      if (m.groupId != id) return false;
      members[key] = m.addedAt;
      if (!_loaded) _touchedBeforeLoad.add(key);
      return true;
    });
    if (!_loaded) _deletedBeforeLoad.add(id);
    // Posisi kartu grup + urutan anggota di dalam grup disimpan untuk
    // "Urungkan"; anggota kembali ke "Album saya" tanpa posisi (di depan).
    final positions = <String, int>{
      for (final key in [groupKey(id), ...members.keys])
        if (_positions[key] != null) key: _positions[key]!,
    };
    _setPositions({for (final key in positions.keys) key: null});
    _write((db) async {
      final batch = db.batch()
        ..delete('album_group_members', where: 'group_id = ?', whereArgs: [id])
        ..delete('album_groups', where: 'id = ?', whereArgs: [id]);
      await batch.commit(noResult: true);
    });
    _changed();
    return DeletedAlbumGroup(group, members, positions);
  }

  /// Kembalikan grup yang dihapus. Album yang sementara itu sudah masuk grup
  /// lain tetap di grup barunya.
  void restoreGroup(DeletedAlbumGroup deleted) {
    final group = deleted.group;
    if (_groups.containsKey(group.id)) return;
    _groups[group.id] = group;
    final restored = <String, int>{
      for (final e in deleted.members.entries)
        if (groupOf(e.key) == null) e.key: e.value,
    };
    restored.forEach((key, addedAt) {
      _members[key] = GroupMembership(group.id, addedAt);
    });
    _setPositions({
      groupKey(group.id): ?deleted.positions[groupKey(group.id)],
      for (final key in restored.keys) key: ?deleted.positions[key],
    });
    _write((db) async {
      final batch = db.batch()
        ..insert('album_groups', {
          'id': group.id,
          'name': group.name,
          'created_at': group.createdAt,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      restored.forEach((key, addedAt) {
        batch.insert('album_group_members', {
          'member_key': key,
          'group_id': group.id,
          'added_at': addedAt,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
      await batch.commit(noResult: true);
    });
    _changed();
  }

  // ---------------------------------------------------------------------------
  // Anggota
  // ---------------------------------------------------------------------------

  /// Atur isi grup dari pemilih album: [visibleKeys] = album yang tampil di
  /// pemilih, [selected] = yang dicentang. Album tampil yang tidak dicentang
  /// dikeluarkan; anggota yang tidak tampil (folder hilang) dibiarkan.
  ///
  /// Menjaga aturan R2: semua anggota terpilih harus satu jenis (asli saja
  /// atau virtual saja); jenis yang berbeda diabaikan.
  void setMembers(
    int groupId, {
    required Set<String> visibleKeys,
    required Set<String> selected,
  }) {
    if (!_groups.containsKey(groupId)) return;
    AlbumGroupKind? allowedKind;
    for (final key in selected) {
      allowedKind = kindOfKey(key);
      if (allowedKind != null) break;
    }
    final filtered = allowedKind == null
        ? const <String>{}
        : {for (final k in selected) if (kindOfKey(k) == allowedKind) k};
    final now = DateTime.now().millisecondsSinceEpoch;
    final changes = <String, GroupMembership?>{};
    var i = 0;
    for (final key in filtered) {
      if (_members[key]?.groupId == groupId) continue;
      changes[key] = GroupMembership(groupId, now - i++);
    }
    for (final key in visibleKeys) {
      if (filtered.contains(key)) continue;
      if (_members[key]?.groupId == groupId) changes[key] = null;
    }
    // Album yang pindah daftar tampil paling depan di daftar barunya.
    _setPositions({for (final key in changes.keys) key: null});
    _apply(changes);
  }

  // ---------------------------------------------------------------------------
  // Urutan manual (3d)
  // ---------------------------------------------------------------------------

  /// Simpan urutan satu daftar setelah drag: [keys] = semua item yang tampil
  /// di daftar itu, urutan baru. Posisi ditulis ulang 0…n-1.
  void reorder(List<String> keys) {
    _setPositions({for (var i = 0; i < keys.length; i++) keys[i]: i});
    _changed();
  }

  /// Ubah posisi di memori + tulis DB (null = hapus posisi). Tidak memberi
  /// tahu listener; pemanggil yang melakukannya.
  void _setPositions(Map<String, int?> changes) {
    final effective = <String, int?>{};
    changes.forEach((key, position) {
      if (_positions[key] == position) return;
      if (!_loaded) _orderTouchedBeforeLoad.add(key);
      if (position == null) {
        _positions.remove(key);
      } else {
        _positions[key] = position;
      }
      effective[key] = position;
    });
    if (effective.isEmpty) return;
    _write((db) async {
      final batch = db.batch();
      effective.forEach((key, position) {
        if (position == null) {
          batch.delete('album_order', where: 'item_key = ?', whereArgs: [key]);
        } else {
          batch.insert('album_order', {
            'item_key': key,
            'position': position,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      });
      await batch.commit(noResult: true);
    });
  }

  /// Hapus posisi urutan manual untuk [keys] agar kembali ke urutan bawaan.
  void clearOrder(Iterable<String> keys) {
    final changes = <String, int?>{
      for (final key in keys)
        if (_positions.containsKey(key)) key: null,
    };
    if (changes.isEmpty) return;
    _setPositions(changes);
    _changed();
  }

  /// Keluarkan album [key] dari grupnya (mis. album virtual dihapus).
  /// Mengembalikan keanggotaan lama untuk [restoreMember].
  GroupMembership? takeMember(String key) {
    final previous = _members[key];
    if (previous == null) return null;
    _apply({key: null});
    return previous;
  }

  /// Kembalikan keanggotaan dari [takeMember]; diabaikan bila grupnya sudah
  /// tidak ada, album sudah masuk grup lain, atau jenis grup sudah berubah.
  void restoreMember(String key, GroupMembership membership) {
    if (!_groups.containsKey(membership.groupId) || _members[key] != null) {
      return;
    }
    final groupKind = kindOfGroup(membership.groupId);
    final keyKind = kindOfKey(key);
    if (groupKind != null && keyKind != null && groupKind != keyKind) {
      return;
    }
    _apply({key: membership});
  }

  void _apply(Map<String, GroupMembership?> changes) {
    if (changes.isEmpty) return;
    changes.forEach((key, m) {
      if (!_loaded) _touchedBeforeLoad.add(key);
      if (m == null) {
        _members.remove(key);
      } else {
        _members[key] = m;
      }
    });
    final snapshot = Map.of(changes);
    _write((db) async {
      final batch = db.batch();
      snapshot.forEach((key, m) {
        if (m == null) {
          batch.delete(
            'album_group_members',
            where: 'member_key = ?',
            whereArgs: [key],
          );
        } else {
          batch.insert('album_group_members', {
            'member_key': key,
            'group_id': m.groupId,
            'added_at': m.addedAt,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      });
      await batch.commit(noResult: true);
    });
    _changed();
  }

  // ---------------------------------------------------------------------------

  void _changed() {
    if (_disposed) return;
    notifyListeners();
  }

  void _write(Future<void> Function(Database db) op) {
    _writes = _writes.then((_) async {
      try {
        await op(await _db.database);
      } catch (e) {
        debugPrint('Tulis grup album gagal: $e');
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
