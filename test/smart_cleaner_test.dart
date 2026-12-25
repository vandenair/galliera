import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/features/cleaner/cleaner_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

CleanCandidate _candidate(
  String id, {
  bool isVideo = false,
  int sizeBytes = 1024,
  DateTime? createdAt,
  String? relativePath,
  String? title,
}) {
  return CleanCandidate(
    id: id,
    isVideo: isVideo,
    sizeBytes: sizeBytes,
    createdAt: createdAt ?? DateTime(2026, 10, 1),
    width: 1080,
    height: 1920,
    durationSeconds: isVideo ? 60 : 0,
    relativePath: relativePath,
    title: title,
  );
}

void main() {
  group('Filter Video Besar (> 200 MB)', () {
    test('menyaring hanya video >= 200 MB dan mengurutkan terbesar dulu', () {
      const mb200 = 200 * 1024 * 1024;
      final items = [
        CleanMediaMeta(
          id: 'vid_small',
          isVideo: true,
          sizeBytes: mb200 - 1,
          createdAt: DateTime(2026, 11, 1),
        ),
        CleanMediaMeta(
          id: 'vid_250',
          isVideo: true,
          sizeBytes: 250 * 1024 * 1024,
          createdAt: DateTime(2026, 11, 2),
        ),
        CleanMediaMeta(
          id: 'photo_huge',
          isVideo: false,
          sizeBytes: 400 * 1024 * 1024,
          createdAt: DateTime(2026, 11, 3),
        ),
        CleanMediaMeta(
          id: 'vid_500',
          isVideo: true,
          sizeBytes: 500 * 1024 * 1024,
          createdAt: DateTime(2026, 11, 4),
        ),
      ];

      final filtered = items.where(isLargeVideo).toList();
      final sorted = sortLargeVideos(filtered, (e) => e.sizeBytes);
      expect(sorted.map((e) => e.id).toList(), ['vid_500', 'vid_250']);
    });
  });

  group('Filter Screenshot Lama (> 30 hari)', () {
    test('mendeteksi path/nama screenshot & mengecualikan foto biasa', () {
      expect(
        isScreenshotPathOrName(relativePath: 'Pictures/Screenshots/'),
        isTrue,
      );
      expect(
        isScreenshotPathOrName(
          relativePath: 'DCIM/Camera/',
          title: 'Screenshot_20261101.png',
        ),
        isTrue,
      );
      expect(
        isScreenshotPathOrName(
          relativePath: 'DCIM/Camera/',
          title: 'IMG_20261101.jpg',
        ),
        isFalse,
      );
    });

    test('menyaring umur >= 30 hari dan mengurutkan terlama dulu', () {
      final now = DateTime(2026, 12, 25);
      final items = [
        CleanMediaMeta(
          id: 'ss_new',
          isVideo: false,
          sizeBytes: 500000,
          createdAt: now.subtract(const Duration(days: 10)),
          relativePath: 'Pictures/Screenshots/',
        ),
        CleanMediaMeta(
          id: 'ss_60d',
          isVideo: false,
          sizeBytes: 500000,
          createdAt: now.subtract(const Duration(days: 60)),
          relativePath: 'DCIM/Screenshots/',
        ),
        CleanMediaMeta(
          id: 'ss_35d',
          isVideo: false,
          sizeBytes: 500000,
          createdAt: now.subtract(const Duration(days: 35)),
          title: 'Screenshot_2026.png',
        ),
        CleanMediaMeta(
          id: 'cam_old',
          isVideo: false,
          sizeBytes: 500000,
          createdAt: now.subtract(const Duration(days: 90)),
          relativePath: 'DCIM/Camera/',
          title: 'IMG_001.jpg',
        ),
        CleanMediaMeta(
          id: 'vid_ss_old',
          isVideo: true,
          sizeBytes: 500000,
          createdAt: now.subtract(const Duration(days: 90)),
          relativePath: 'Pictures/Screenshots/',
        ),
      ];

      final filtered = items
          .where((m) => isOldScreenshot(m, now: now))
          .toList();
      final sorted = sortOldScreenshots(filtered, (e) => e.createdAt);
      expect(sorted.map((e) => e.id).toList(), ['ss_60d', 'ss_35d']);
    });
  });

  group('SwipeCleanSession', () {
    test('staging hapus, pertahankan, album virtual, dan undo instan', () {
      final session = SwipeCleanSession();
      addTearDown(session.dispose);

      final c1 = _candidate('1', sizeBytes: 10 * 1024 * 1024);
      final c2 = _candidate('2', sizeBytes: 20 * 1024 * 1024);
      final c3 = _candidate('3', sizeBytes: 30 * 1024 * 1024);
      session.startDeck([c1, c2, c3]);

      expect(session.current?.id, '1');
      session.stageCurrentForTrash();
      expect(session.stagedCount, 1);
      expect(session.stagedBytes, 10 * 1024 * 1024);
      expect(session.current?.id, '2');

      session.keepCurrent();
      expect(session.current?.id, '3');

      session.recordVirtualAlbumForCurrent(
        albumId: 7,
        previous: const {'3': null},
      );
      expect(session.isDone, isTrue);

      // Undo album virtual
      final u1 = session.undoLast();
      expect(u1?.action, CleanAction.addVirtualAlbum);
      expect(u1?.virtualAlbumId, 7);
      expect(u1?.virtualAlbumPrevious, const {'3': null});
      expect(session.current?.id, '3');

      // Undo keep
      final u2 = session.undoLast();
      expect(u2?.action, CleanAction.keep);
      expect(session.current?.id, '2');

      // Undo staging trash
      final u3 = session.undoLast();
      expect(u3?.action, CleanAction.stageTrash);
      expect(session.stagedCount, 0);
      expect(session.stagedBytes, 0);
      expect(session.current?.id, '1');
      expect(session.canUndo, isFalse);
    });

    test('removeFromStaged & clearStagedByIds menghitung byte dibebaskan', () {
      final session = SwipeCleanSession();
      addTearDown(session.dispose);

      session.startDeck([
        _candidate('a', sizeBytes: 100),
        _candidate('b', sizeBytes: 250),
        _candidate('c', sizeBytes: 400),
      ]);
      session.stageCurrentForTrash();
      session.stageCurrentForTrash();
      session.stageCurrentForTrash();
      expect(session.stagedCount, 3);
      expect(session.stagedBytes, 750);

      session.removeFromStaged('b');
      expect(session.stagedCount, 2);
      expect(session.stagedBytes, 500);

      final freed = session.clearStagedByIds({'a', 'c'});
      expect(freed, 500);
      expect(session.stagedCount, 0);
      expect(session.stagedBytes, 0);
    });
  });

  group('CleanerKeptStore', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('simpan, muat ulang, remove, dan reset', () async {
      final store = CleanerKeptStore();
      addTearDown(store.dispose);
      await store.load();
      expect(store.count, 0);

      await store.add('id_1');
      await store.add('id_2');
      expect(store.contains('id_1'), isTrue);
      expect(store.count, 2);

      // Muat ulang pada instance baru.
      final reloaded = CleanerKeptStore();
      addTearDown(reloaded.dispose);
      await reloaded.load();
      expect(reloaded.contains('id_1'), isTrue);
      expect(reloaded.contains('id_2'), isTrue);

      await reloaded.remove('id_1');
      expect(reloaded.contains('id_1'), isFalse);
      expect(reloaded.count, 1);

      await reloaded.reset();
      expect(reloaded.count, 0);
    });

    test('menghormati batas aman FIFO maxKeptIds', () async {
      final initial = [
        for (var i = 0; i < CleanerKeptStore.maxKeptIds + 25; i++) 'id_$i',
      ];
      SharedPreferences.setMockInitialValues({'cleaner_kept_ids_v1': initial});

      final store = CleanerKeptStore();
      addTearDown(store.dispose);
      await store.load();

      expect(store.count, CleanerKeptStore.maxKeptIds);
      expect(store.contains('id_0'), isFalse);
      expect(store.contains('id_${CleanerKeptStore.maxKeptIds + 24}'), isTrue);
    });
  });
}
