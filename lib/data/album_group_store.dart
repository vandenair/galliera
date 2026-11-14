import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';

/// Grup album di "Album saya": wadah berisi folder perangkat dan/atau album
/// virtual. Hanya pengelompokan tampilan — tidak ada file/album yang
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
  const DeletedAlbumGroup(this.group, this.members);

  final AlbumGroup group;

  /// member key → waktu ditambahkan.
  final Map<String, int> members;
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

  final Map<int, AlbumGroup> _groups = {};

  /// member key → keanggotaan.
  final Map<String, GroupMembership> _members = {};

  /// Grup yang dihapus / anggota yang diubah sebelum [load] selesai; nilai
  /// memori dipertahankan.
  final Set<int> _deletedBeforeLoad = {};
  final Set<String> _touchedBeforeLoad = {};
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

  // ---------------------------------------------------------------------------
  // Muat
  // ---------------------------------------------------------------------------

  Future<void> load() async {
    try {
      final db = await _db.database;
      final groups = await db.query('album_groups');
      final members = await db.query('album_group_members');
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
    } catch (e) {
      debugPrint('Muat grup album gagal: $e');
    }
    _loaded = true;
    _deletedBeforeLoad.clear();
    _touchedBeforeLoad.clear();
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
    _write((db) async {
      final batch = db.batch()
        ..delete('album_group_members', where: 'group_id = ?', whereArgs: [id])
        ..delete('album_groups', where: 'id = ?', whereArgs: [id]);
      await batch.commit(noResult: true);
    });
    _changed();
    return DeletedAlbumGroup(group, members);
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
  void setMembers(
    int groupId, {
    required Set<String> visibleKeys,
    required Set<String> selected,
  }) {
    if (!_groups.containsKey(groupId)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final changes = <String, GroupMembership?>{};
    var i = 0;
    for (final key in selected) {
      if (_members[key]?.groupId == groupId) continue;
      changes[key] = GroupMembership(groupId, now - i++);
    }
    for (final key in visibleKeys) {
      if (selected.contains(key)) continue;
      if (_members[key]?.groupId == groupId) changes[key] = null;
    }
    _apply(changes);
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
  /// tidak ada atau album sudah masuk grup lain.
  void restoreMember(String key, GroupMembership membership) {
    if (!_groups.containsKey(membership.groupId) || _members[key] != null) {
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
