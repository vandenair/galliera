import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';

/// Batas aman panjang karakter catatan lokal per media (`F13d-xmf`).
const int kMaxAssetNoteLength = 1000;

/// Satu catatan teks lokal terikat ke `AssetEntity.id` (`asset_notes`, DB v17).
@immutable
class AssetNoteEntry {
  const AssetNoteEntry({
    required this.assetId,
    required this.note,
    required this.updatedAt,
  });

  final String assetId;
  final String note;
  final int updatedAt;

  @override
  bool operator ==(Object other) =>
      other is AssetNoteEntry &&
      other.assetId == assetId &&
      other.note == note &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(assetId, note, updatedAt);
}

/// Penyimpanan **Catatan Lokal per Media** (`F13d-xmf`, tabel `asset_notes`
/// pada `galliera.db v17`).
///
/// - Dimuat sekali ke memori saat bootstrap agar panel Info dan pencarian
///   membaca sinkron tanpa query DB per tile (`R6b-lib`).
/// - Penulisan DB berjalan berurutan di latar belakang lewat antrean `_writes`.
/// - **Guard Private Vault (`F10a-lib`):** pemanggil wajib meneruskan
///   `isPrivateVault: true` agar media brankas tidak pernah ditulis ke tabel
///   publik maupun cadangan JSON `I1`.
class AssetNoteStore extends ChangeNotifier {
  AssetNoteStore(this._db);

  final LocalDb _db;
  final Map<String, AssetNoteEntry> _entries = {};
  final Set<String> _touchedBeforeLoad = {};
  bool _loaded = false;
  bool _disposed = false;
  Future<void> _writes = Future.value();

  String? noteOf(String assetId) => _entries[assetId]?.note;

  AssetNoteEntry? entryOf(String assetId) => _entries[assetId];

  bool hasNote(String assetId) => _entries.containsKey(assetId);

  bool get isEmpty => _entries.isEmpty;

  Map<String, AssetNoteEntry> get entriesSnapshot => Map.unmodifiable(_entries);

  /// Normalisasi teks catatan: buang spasi tepi dan batasi maks
  /// [kMaxAssetNoteLength] karakter.
  static String normalizeNote(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length <= kMaxAssetNoteLength) return trimmed;
    return trimmed.substring(0, kMaxAssetNoteLength).trimRight();
  }

  /// Simpan atau perbarui catatan untuk [assetId].
  ///
  /// - Bila `isPrivateVault == true`, operasi diabaikan demi keamanan privasi.
  /// - Bila [rawNote] kosong setelah di-trim, baris dihapus dari memori & DB.
  /// - Mengembalikan entri sebelumnya bila ada (berguna untuk aksi "Urungkan").
  AssetNoteEntry? setNote(
    String assetId,
    String rawNote, {
    bool isPrivateVault = false,
  }) {
    if (isPrivateVault || assetId.isEmpty) return null;
    final normalized = normalizeNote(rawNote);
    if (normalized.isEmpty) {
      return deleteNote(assetId);
    }

    final previous = _entries[assetId];
    if (previous != null && previous.note == normalized) {
      return previous;
    }

    final entry = AssetNoteEntry(
      assetId: assetId,
      note: normalized,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    if (!_loaded) _touchedBeforeLoad.add(assetId);
    _entries[assetId] = entry;
    if (!_disposed) notifyListeners();
    _enqueue(
      (db) => db.insert('asset_notes', {
        'asset_id': entry.assetId,
        'note': entry.note,
        'updated_at': entry.updatedAt,
      }, conflictAlgorithm: ConflictAlgorithm.replace),
    );
    return previous;
  }

  /// Hapus catatan [assetId] dan kembalikan salinan sebelumnya untuk "Urungkan".
  AssetNoteEntry? deleteNote(String assetId) {
    final removed = _entries.remove(assetId);
    if (removed == null) return null;
    if (!_loaded) _touchedBeforeLoad.add(assetId);
    if (!_disposed) notifyListeners();
    _enqueue(
      (db) =>
          db.delete('asset_notes', where: 'asset_id = ?', whereArgs: [assetId]),
    );
    return removed;
  }

  /// Pulihkan catatan yang baru dihapus (aksi "Urungkan").
  void restoreNote(AssetNoteEntry entry) {
    if (entry.assetId.isEmpty || entry.note.trim().isEmpty) return;
    if (!_loaded) _touchedBeforeLoad.add(entry.assetId);
    _entries[entry.assetId] = entry;
    if (!_disposed) notifyListeners();
    _enqueue(
      (db) => db.insert('asset_notes', {
        'asset_id': entry.assetId,
        'note': entry.note,
        'updated_at': entry.updatedAt,
      }, conflictAlgorithm: ConflictAlgorithm.replace),
    );
  }

  /// Daftar `asset_id` yang catatannya mengandung [query] (*case-insensitive*),
  /// mengecualikan [excludeIds] (mis. `MediaTrash.trashedIds`), diurutkan
  /// terbaru diubah lebih dulu.
  List<String> matchingAssetIds(
    String query, {
    Set<String> excludeIds = const {},
  }) {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty || _entries.isEmpty) return const [];
    final hits = <AssetNoteEntry>[];
    for (final entry in _entries.values) {
      if (excludeIds.contains(entry.assetId)) continue;
      if (entry.note.toLowerCase().contains(needle)) {
        hits.add(entry);
      }
    }
    hits.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return [for (final h in hits) h.assetId];
  }

  Future<void> load() async {
    try {
      final db = await _db.database;
      final rows = await db.query('asset_notes');
      for (final row in rows) {
        final id = row['asset_id'] as String?;
        final note = row['note'] as String?;
        final updatedAt = (row['updated_at'] as num?)?.toInt() ?? 0;
        if (id == null ||
            id.isEmpty ||
            note == null ||
            note.trim().isEmpty ||
            _touchedBeforeLoad.contains(id)) {
          continue;
        }
        _entries[id] = AssetNoteEntry(
          assetId: id,
          note: note,
          updatedAt: updatedAt,
        );
      }
      _loaded = true;
    } catch (e) {
      debugPrint('Muat catatan media gagal: $e');
    }
    if (!_disposed) notifyListeners();
  }

  /// Muat ulang seluruh catatan dari DB (dipakai setelah pemulihan cadangan I1).
  Future<void> reload() async {
    await _writes;
    _entries.clear();
    _touchedBeforeLoad.clear();
    _loaded = false;
    await load();
  }

  void _enqueue(Future<Object?> Function(Database db) op) {
    _writes = _writes.then((_) async => op(await _db.database)).catchError((
      Object e,
    ) {
      debugPrint('Tulis catatan media gagal: $e');
      return null;
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Gabungkan hasil pencarian nama file ([nameMatches]) dengan hasil kecocokan
/// catatan lokal ([noteMatches]) tanpa duplikat serta mengecualikan item di
/// Sampah ([trashedIds], `ISU-021`).
List<T> mergeSearchResultsWithNotes<T>({
  required List<T> nameMatches,
  required List<T> noteMatches,
  required String Function(T item) idOf,
  required Set<String> trashedIds,
}) {
  if (noteMatches.isEmpty && trashedIds.isEmpty) return nameMatches;
  final seen = <String>{};
  final merged = <T>[];
  for (final item in nameMatches) {
    final id = idOf(item);
    if (trashedIds.contains(id)) continue;
    if (seen.add(id)) merged.add(item);
  }
  for (final item in noteMatches) {
    final id = idOf(item);
    if (trashedIds.contains(id)) continue;
    if (seen.add(id)) merged.add(item);
  }
  return merged;
}

/// Menyediakan [AssetNoteStore] ke seluruh aplikasi.
class AssetNoteScope extends InheritedWidget {
  const AssetNoteScope({super.key, required this.store, required super.child});

  final AssetNoteStore store;

  /// Tanpa dependensi: pemakai mendengarkan store sendiri bila perlu.
  static AssetNoteStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AssetNoteScope>()?.store;

  static AssetNoteStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'AssetNoteScope tidak ditemukan');
    return store!;
  }

  @override
  bool updateShouldNotify(AssetNoteScope oldWidget) => store != oldWidget.store;
}
