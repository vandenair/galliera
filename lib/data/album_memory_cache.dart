import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

/// Snapshot isi satu album di memori agar buka ulang album besar
/// tidak menampilkan loading/skeleton lagi.
@immutable
class CachedAlbumEntry {
  const CachedAlbumEntry({
    required this.assets,
    required this.page,
    required this.hasMore,
    required this.libraryVersion,
    this.storeVersion = 0,
  });

  final List<AssetEntity> assets;
  final int page;
  final bool hasMore;
  final int libraryVersion;
  final int storeVersion;

  bool isFresh({required int libraryVersion, int storeVersion = 0}) =>
      this.libraryVersion == libraryVersion &&
      this.storeVersion == storeVersion;
}

/// LRU cache ringan di memori per album (bawaan maksimal 8 album terakhir).
class AlbumMemoryCache {
  AlbumMemoryCache({this.maxEntries = defaultMaxEntries});

  static const int defaultMaxEntries = 8;

  final int maxEntries;
  final Map<String, CachedAlbumEntry> _entries = {};

  @visibleForTesting
  int get length => _entries.length;

  @visibleForTesting
  Iterable<String> get keys => _entries.keys;

  CachedAlbumEntry? get(String key) {
    final entry = _entries.remove(key);
    if (entry != null) _entries[key] = entry;
    return entry;
  }

  void put(String key, CachedAlbumEntry entry) {
    _entries.remove(key);
    _entries[key] = entry;
    while (_entries.length > maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  void invalidate(String key) => _entries.remove(key);

  void clear() => _entries.clear();
}
