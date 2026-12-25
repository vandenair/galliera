import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/cache_manager.dart';

void main() {
  group('formatCacheSize', () {
    test('memformat B, KB, MB, dan GB dengan koma desimal Indonesia', () {
      expect(formatCacheSize(0), '0 B');
      expect(formatCacheSize(-10), '0 B');
      expect(formatCacheSize(512), '512 B');
      expect(formatCacheSize(1024), '1,0 KB');
      expect(formatCacheSize(1536), '1,5 KB');
      expect(formatCacheSize(250 * 1024), '250 KB');
      expect(formatCacheSize(3 * 1024 * 1024 + 512 * 1024), '3,5 MB');
      expect(formatCacheSize(1024 * 1024 * 1024), '1,00 GB');
    });
  });

  group('computeCacheStats & clearThumbnailCaches', () {
    late Directory tempRoot;
    late Directory gridDir;
    late Directory videoDir;
    late Directory originalsDir;
    late File fakeDb;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('galliera_cache_test_');
      gridDir = Directory('${tempRoot.path}/grid_thumbs_v1')
        ..createSync(recursive: true);
      videoDir = Directory('${tempRoot.path}/video_thumbs_v2')
        ..createSync(recursive: true);
      originalsDir = Directory('${tempRoot.path}/originals')
        ..createSync(recursive: true);
      fakeDb = File('${tempRoot.path}/galliera.db')
        ..writeAsBytesSync(List<int>.filled(100, 1));
    });

    tearDown(() {
      if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    });

    test('menghitung ukuran akurat & membersihkan hanya folder cache', () async {
      File('${gridDir.path}/a.jpg').writeAsBytesSync(List<int>.filled(400, 2));
      File('${gridDir.path}/b.jpg').writeAsBytesSync(List<int>.filled(600, 3));
      File('${videoDir.path}/v_s.jpg')
          .writeAsBytesSync(List<int>.filled(1200, 4));
      final originalBackup = File('${originalsDir.path}/photo.jpg')
        ..writeAsBytesSync(List<int>.filled(500, 9));

      final before = await computeCacheStats(
        gridDir: gridDir,
        videoDir: videoDir,
      );
      expect(before.gridThumbFiles, 2);
      expect(before.gridThumbBytes, 1000);
      expect(before.videoThumbFiles, 1);
      expect(before.videoThumbBytes, 1200);
      expect(before.totalFiles, 3);
      expect(before.totalBytes, 2200);

      final after = await clearThumbnailCaches(
        gridDir: gridDir,
        videoDir: videoDir,
        clearInMemory: false,
      );
      expect(after.isEmpty, isTrue);
      expect(after.totalFiles, 0);
      expect(after.totalBytes, 0);

      // Pastikan database dan cadangan foto asli tidak tersentuh.
      expect(fakeDb.existsSync(), isTrue);
      expect(fakeDb.lengthSync(), 100);
      expect(originalBackup.existsSync(), isTrue);
      expect(originalBackup.lengthSync(), 500);
    });

    test('aman bila direktori cache belum ada', () async {
      final missingGrid = Directory('${tempRoot.path}/missing_grid');
      final missingVideo = Directory('${tempRoot.path}/missing_video');
      final stats = await computeCacheStats(
        gridDir: missingGrid,
        videoDir: missingVideo,
      );
      expect(stats.isEmpty, isTrue);
    });
  });
}
