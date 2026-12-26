import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/video_thumbs.dart';
import 'package:photo_manager/photo_manager.dart';

AssetEntity _fakeVideoAsset({
  String id = 'vid_1',
  int modifiedDateSecond = 1700000000,
}) {
  return AssetEntity(
    id: id,
    typeInt: AssetType.video.index,
    width: 1920,
    height: 1080,
    duration: 120,
    modifiedDateSecond: modifiedDateSecond,
  );
}

void main() {
  late Directory tempDir;
  late Directory cacheDir;
  late Directory customDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('galliera_vcover_test_');
    cacheDir = Directory('${tempDir.path}${Platform.pathSeparator}smart_cache')
      ..createSync(recursive: true);
    customDir = Directory(
      '${tempDir.path}${Platform.pathSeparator}video_custom_thumbs',
    )..createSync(recursive: true);
    VideoThumbs.instance.configureForTest(
      cacheDir: cacheDir,
      customDir: customDir,
    );
  });

  tearDown(() {
    VideoThumbs.instance.resetForTest();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('VideoThumbs custom covers (F10c-gvf)', () {
    test(
      'saveCustomCoverBytes menyimpan file, indeks, dan memicu notifier',
      () async {
        final asset = _fakeVideoAsset();
        final events = <({int version, String? assetId})>[];
        void listener() =>
            events.add(VideoThumbs.instance.customCoverChanges.value);
        VideoThumbs.instance.customCoverChanges.addListener(listener);
        addTearDown(
          () =>
              VideoThumbs.instance.customCoverChanges.removeListener(listener),
        );

        final small = Uint8List.fromList([1, 2, 3, 4]);
        final large = Uint8List.fromList([10, 20, 30, 40, 50]);

        await VideoThumbs.instance.saveCustomCoverBytes(
          assetId: asset.id,
          smallBytes: small,
          largeBytes: large,
        );

        expect(VideoThumbs.instance.hasCustomCover(asset.id), isTrue);
        final syncFile = VideoThumbs.instance.cachedCustomSmallFileSync(
          asset.id,
        );
        expect(syncFile, isNotNull);
        expect(syncFile!.existsSync(), isTrue);
        expect(await VideoThumbs.instance.cachedSmall(asset), equals(small));
        expect(await VideoThumbs.instance.cachedLarge(asset), equals(large));
        expect(events, isNotEmpty);
        expect(events.last.assetId, asset.id);
        expect(events.last.version, greaterThan(0));
      },
    );

    test(
      'sampul manual selalu memprioritaskan diri di atas cache pintar (F2)',
      () async {
        final asset = _fakeVideoAsset(id: 'vid_priority');
        final key = VideoThumbs.keyOf(asset);
        final smartSmall = Uint8List.fromList([9, 9, 9]);
        final smartLarge = Uint8List.fromList([8, 8, 8]);
        final customSmall = Uint8List.fromList([1, 1, 1]);
        final customLarge = Uint8List.fromList([2, 2, 2]);

        await File(
          '${cacheDir.path}${Platform.pathSeparator}${key}_s.jpg',
        ).writeAsBytes(smartSmall);
        await File(
          '${cacheDir.path}${Platform.pathSeparator}${key}_l.jpg',
        ).writeAsBytes(smartLarge);

        // Sebelum sampul manual diatur, cache pintar yang dikembalikan.
        expect(
          await VideoThumbs.instance.cachedSmall(asset),
          equals(smartSmall),
        );
        expect(
          await VideoThumbs.instance.cachedLarge(asset),
          equals(smartLarge),
        );

        // Setelah sampul manual diatur, sampul manual menang dan needsCheck false.
        await VideoThumbs.instance.saveCustomCoverBytes(
          assetId: asset.id,
          smallBytes: customSmall,
          largeBytes: customLarge,
        );
        expect(VideoThumbs.instance.needsCheck(asset), isFalse);
        expect(
          await VideoThumbs.instance.cachedSmall(asset),
          equals(customSmall),
        );
        expect(
          await VideoThumbs.instance.cachedLarge(asset),
          equals(customLarge),
        );
        expect(
          await VideoThumbs.instance.resolve(asset, Uint8List.fromList([0])),
          equals(customSmall),
        );
      },
    );

    test(
      'clearCache() menghapus cache pintar tetapi menjaga sampul manual',
      () async {
        final asset = _fakeVideoAsset(id: 'vid_keep');
        final key = VideoThumbs.keyOf(asset);
        final smartFile = File(
          '${cacheDir.path}${Platform.pathSeparator}${key}_s.jpg',
        )..writeAsBytesSync([7, 7, 7]);
        final customSmall = Uint8List.fromList([5, 4, 3]);
        final customLarge = Uint8List.fromList([6, 5, 4]);

        await VideoThumbs.instance.saveCustomCoverBytes(
          assetId: asset.id,
          smallBytes: customSmall,
          largeBytes: customLarge,
        );

        await VideoThumbs.instance.clearCache();

        expect(smartFile.existsSync(), isFalse);
        expect(VideoThumbs.instance.hasCustomCover(asset.id), isTrue);
        expect(
          await VideoThumbs.instance.cachedSmall(asset),
          equals(customSmall),
        );
        expect(
          await VideoThumbs.instance.cachedLarge(asset),
          equals(customLarge),
        );
      },
    );

    test(
      'resetCustomCover menghapus file dan jatuh kembali ke cache pintar/null',
      () async {
        final asset = _fakeVideoAsset(id: 'vid_reset');
        final key = VideoThumbs.keyOf(asset);
        final smartSmall = Uint8List.fromList([42, 43]);
        await File(
          '${cacheDir.path}${Platform.pathSeparator}${key}_s.jpg',
        ).writeAsBytes(smartSmall);

        await VideoThumbs.instance.saveCustomCoverBytes(
          assetId: asset.id,
          smallBytes: Uint8List.fromList([1, 2]),
          largeBytes: Uint8List.fromList([3, 4]),
        );
        final versionBeforeReset =
            VideoThumbs.instance.customCoverChanges.value.version;

        await VideoThumbs.instance.resetCustomCover(asset.id);

        expect(VideoThumbs.instance.hasCustomCover(asset.id), isFalse);
        expect(
          VideoThumbs.instance.cachedCustomSmallFileSync(asset.id),
          isNull,
        );
        expect(
          VideoThumbs.instance.customCoverChanges.value.version,
          greaterThan(versionBeforeReset),
        );
        expect(VideoThumbs.instance.customCoverChanges.value.assetId, asset.id);
        // Kembali memakai cache pintar yang tersedia.
        expect(
          await VideoThumbs.instance.cachedSmall(asset),
          equals(smartSmall),
        );
        // File fisik benar-benar terhapus.
        expect(
          File(
            '${customDir.path}${Platform.pathSeparator}${asset.id}_s.jpg',
          ).existsSync(),
          isFalse,
        );
        expect(
          File(
            '${customDir.path}${Platform.pathSeparator}${asset.id}_l.jpg',
          ).existsSync(),
          isFalse,
        );
      },
    );
  });
}
