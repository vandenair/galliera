import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';

import 'package:galliera/data/rust_bridge.dart';
import 'package:galliera/data/thumb_prewarmer.dart';

AssetEntity _makeAsset(String id, {int typeInt = 1, int modified = 100}) {
  return AssetEntity(
    id: id,
    typeInt: typeInt,
    width: 1080,
    height: 1080,
    modifiedDateSecond: modified,
  );
}

void main() {
  test('RustBridge aman dipanggil di host non-Android (fallback null/0)', () async {
    expect(Platform.isAndroid, isFalse);
    expect(RustBridge.instance.isAvailable, isFalse);
    expect(RustBridge.instance.abiVersion(), isNull);
    expect(RustBridge.instance.addSmoke(2, 3), isNull);
    expect(
      await RustBridge.instance.generateThumbsBatch([
        (inputPath: 'a.jpg', outputPath: 'b.jpg'),
      ]),
      0,
    );
  });

  group('ThumbPrewarmer', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('galliera_prewarm_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('hanya memproses foto, melewati output yang sudah ada, dan memecah batch', () async {
      final existingOut = File('${tempDir.path}${Platform.pathSeparator}img_existing_100.jpg')
        ..writeAsBytesSync([1, 2, 3]);
      final batches = <List<ThumbBatchPair>>[];

      final prewarmer = ThumbPrewarmer(
        isEngineAvailable: () => true,
        debounceDelay: Duration.zero,
        batchSize: 2,
        outputPathFor: (key) async =>
            '${tempDir.path}${Platform.pathSeparator}$key.jpg',
        inputPathFor: (asset) async => '/src/${asset.id}.jpg',
        batchRunner: (pairs) async {
          batches.add(pairs);
          return pairs.length;
        },
      );

      prewarmer.schedule([
        _makeAsset('img_existing', typeInt: 1),
        _makeAsset('vid_skip', typeInt: 2),
        _makeAsset('img_1', typeInt: 1),
        _makeAsset('img_2', typeInt: 1),
        _makeAsset('img_3', typeInt: 1),
      ]);

      await Future<void>.delayed(const Duration(milliseconds: 250));
      prewarmer.dispose();

      expect(existingOut.existsSync(), isTrue);
      expect(batches.length, 2);
      expect(batches[0].map((p) => p.inputPath).toList(), [
        '/src/img_1.jpg',
        '/src/img_2.jpg',
      ]);
      expect(batches[1].map((p) => p.inputPath).toList(), ['/src/img_3.jpg']);
    });

    test('berhenti saat pause() dipanggil sebelum batch berikutnya', () async {
      var calls = 0;
      final firstBatchStarted = Completer<void>();
      final releaseFirstBatch = Completer<void>();

      final prewarmer = ThumbPrewarmer(
        isEngineAvailable: () => true,
        debounceDelay: Duration.zero,
        batchSize: 2,
        outputPathFor: (key) async =>
            '${tempDir.path}${Platform.pathSeparator}$key.jpg',
        inputPathFor: (asset) async => '/src/${asset.id}.jpg',
        batchRunner: (pairs) async {
          calls++;
          if (!firstBatchStarted.isCompleted) firstBatchStarted.complete();
          await releaseFirstBatch.future;
          return pairs.length;
        },
      );

      prewarmer.schedule([
        _makeAsset('a1'),
        _makeAsset('a2'),
        _makeAsset('a3'),
        _makeAsset('a4'),
      ]);

      await firstBatchStarted.future;
      prewarmer.pause();
      releaseFirstBatch.complete();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      prewarmer.dispose();

      expect(calls, 1);
    });
  });
}
