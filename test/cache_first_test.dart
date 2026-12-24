import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sqflite/sqflite.dart';

import 'package:galliera/data/media_index_cache.dart';
import 'package:galliera/data/thumb_disk_cache.dart';

class _InMemoryMediaCacheBatch implements Batch {
  _InMemoryMediaCacheBatch(this._rows);

  final List<Map<String, Object?>> _rows;
  final List<Map<String, Object?>> _pendingInserts = [];

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    if (table == MediaIndexCache.tableName) {
      _pendingInserts.add(Map<String, Object?>.from(values));
    }
  }

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    for (final item in _pendingInserts) {
      _rows.removeWhere((r) => r['asset_id'] == item['asset_id']);
      _rows.add(item);
    }
    _pendingInserts.clear();
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _InMemoryMediaCacheTxn implements Transaction {
  _InMemoryMediaCacheTxn(this._rows);

  final List<Map<String, Object?>> _rows;

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    if (table == MediaIndexCache.tableName && where == null) {
      final count = _rows.length;
      _rows.clear();
      return count;
    }
    return 0;
  }

  @override
  Batch batch() => _InMemoryMediaCacheBatch(_rows);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _InMemoryMediaCacheDb implements Database {
  final List<Map<String, Object?>> rows = [];

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction txn) action, {
    bool? exclusive,
  }) {
    return action(_InMemoryMediaCacheTxn(rows));
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    if (table != MediaIndexCache.tableName) return const [];
    final copy = [for (final r in rows) Map<String, Object?>.from(r)];
    if (orderBy == 'position ASC') {
      copy.sort(
        (a, b) => ((a['position'] as int?) ?? 0).compareTo(
          (b['position'] as int?) ?? 0,
        ),
      );
    }
    if (limit != null && copy.length > limit) {
      return copy.sublist(0, limit);
    }
    return copy;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    if (table == MediaIndexCache.tableName && where == null) {
      final count = rows.length;
      rows.clear();
      return count;
    }
    return 0;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AssetEntity _makeAsset(
  String id, {
  int typeInt = 1,
  int width = 1080,
  int height = 1920,
  int duration = 0,
  int orientation = 0,
  String? title,
  int? createDt = 1700000000,
  int? modifiedDt = 1700000100,
  String? mimeType = 'image/jpeg',
}) {
  return AssetEntity(
    id: id,
    typeInt: typeInt,
    width: width,
    height: height,
    duration: duration,
    orientation: orientation,
    title: title ?? 'IMG_$id.jpg',
    createDateSecond: createDt,
    modifiedDateSecond: modifiedDt,
    mimeType: mimeType,
  );
}

void main() {
  group('ThumbDiskCache', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('galliera_thumb_disk_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('put, get, cache miss, sanitasi nama file, dan clear', () async {
      final cache = ThumbDiskCache.forTest(tempDir);

      expect(await cache.get('tidak_ada_0'), isNull);

      final sample = Uint8List.fromList([1, 2, 3, 4, 5, 6]);
      await cache.put('asset/123:456_789', sample);

      final hit = await cache.get('asset/123:456_789');
      expect(hit, equals(sample));
      expect(
        ThumbDiskCache.fileNameFor('asset/123:456_789'),
        'asset_123_456_789.jpg',
      );

      await cache.clear();
      expect(await cache.get('asset/123:456_789'), isNull);
    });

    test('cachedFileSync, getFile, markCached, dan warmIndexInBackground', () async {
      final cache = ThumbDiskCache.forTest(tempDir);
      final rawFile = File(
        '${tempDir.path}${Platform.pathSeparator}${ThumbDiskCache.fileNameFor('preexisting_99')}',
      )..writeAsBytesSync([7, 8, 9]);

      // Sebelum warm index, cachedFileSync masih null.
      expect(cache.cachedFileSync('preexisting_99'), isNull);

      await cache.warmIndexInBackground();
      expect(cache.cachedFileSync('preexisting_99')?.path, rawFile.path);

      // getFile untuk file yang baru dibuat setelah warm index langsung menandainya.
      final laterFile = File(
        '${tempDir.path}${Platform.pathSeparator}${ThumbDiskCache.fileNameFor('later_100')}',
      )..writeAsBytesSync([4, 5, 6]);
      expect(cache.cachedFileSync('later_100'), isNull);
      expect((await cache.getFile('later_100'))?.path, laterFile.path);
      expect(cache.cachedFileSync('later_100')?.path, laterFile.path);

      // markCached menandai path secara sinkron.
      cache.markCached('manual_101');
      expect(
        cache.cachedFileSync('manual_101')?.path,
        '${tempDir.path}${Platform.pathSeparator}${ThumbDiskCache.fileNameFor('manual_101')}',
      );
    });

    test('memangkas file tertua secara otomatis saat melebihi maxFiles', () async {
      final cache = ThumbDiskCache.forTest(tempDir, maxFiles: 5, pruneTo: 3);
      final bytes = Uint8List.fromList([9, 8, 7]);

      for (var i = 0; i < 5; i++) {
        await cache.put('k_$i', bytes);
        final file = File(
          '${tempDir.path}${Platform.pathSeparator}${ThumbDiskCache.fileNameFor('k_$i')}',
        );
        // Set timestamp berbeda agar urutan umur deterministik sebelum melewati maxFiles.
        file.setLastModifiedSync(DateTime.fromMillisecondsSinceEpoch(1000 + i * 1000));
      }
      // File ke-6 memicu pruning (k_5 paling baru, k_0 & k_1 paling lama).
      await cache.put('k_5', bytes);

      // Beri kesempatan pruning async di background selesai.
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final remaining = tempDir
          .listSync()
          .whereType<File>()
          .map((f) => f.path.split(Platform.pathSeparator).last)
          .toList();
      expect(remaining.length, lessThanOrEqualTo(3));
      expect(remaining, contains('k_5.jpg'));
      expect(remaining, isNot(contains('k_0.jpg')));
    });
  });

  group('MediaIndexCache', () {
    test('round-trip AssetEntity <-> baris media_cache mempertahankan seluruh metadata', () {
      final video = _makeAsset(
        'vid-99',
        typeInt: 2,
        width: 1920,
        height: 1080,
        duration: 185,
        orientation: 90,
        title: 'Holiday.mp4',
        createDt: 1710000000,
        modifiedDt: 1710000555,
        mimeType: 'video/mp4',
      );

      final row = MediaIndexCache.rowFromAsset(video, 7);
      expect(row['position'], 7);
      final restored = MediaIndexCache.assetFromRow(row);

      expect(restored.id, video.id);
      expect(restored.typeInt, video.typeInt);
      expect(restored.type, AssetType.video);
      expect(restored.width, video.width);
      expect(restored.height, video.height);
      expect(restored.duration, video.duration);
      expect(restored.orientation, video.orientation);
      expect(restored.title, video.title);
      expect(restored.createDateSecond, video.createDateSecond);
      expect(restored.modifiedDateSecond, video.modifiedDateSecond);
      expect(restored.mimeType, video.mimeType);
    });

    test('saveRecentsToDatabase membatasi maxCachedItems, menjaga urutan, dan replace isi lama', () async {
      final db = _InMemoryMediaCacheDb();
      final total = MediaIndexCache.maxCachedItems + 25;
      final items = [for (var i = 0; i < total; i++) _makeAsset('a_$i')];

      await MediaIndexCache.saveRecentsToDatabase(db, items);
      final loaded = await MediaIndexCache.loadRecentsFromDatabase(db);

      expect(loaded.length, MediaIndexCache.maxCachedItems);
      expect(loaded.first.id, 'a_0');
      expect(loaded.last.id, 'a_${MediaIndexCache.maxCachedItems - 1}');

      // Simpan ulang daftar baru menggantikan cache lama.
      await MediaIndexCache.saveRecentsToDatabase(db, [_makeAsset('baru_1')]);
      final reloaded = await MediaIndexCache.loadRecentsFromDatabase(db);
      expect(reloaded.map((e) => e.id).toList(), ['baru_1']);
    });
  });
}
