import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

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

Future<String> _spawnTopLevelEcho(String value) =>
    Isolate.run(() => 'ok:$value');

class _UnsendableCaller {
  final ReceivePort _port = ReceivePort();

  Future<String> runWithProgressTimer(
    String value,
    void Function(double) onProgress,
  ) async {
    final timer = Timer.periodic(const Duration(milliseconds: 20), (_) {
      // Menangkap `this` (memiliki ReceivePort yang unsendable) + `onProgress`.
      if (!_port.isBroadcast) onProgress(0.5);
    });
    try {
      return await _spawnTopLevelEcho(value);
    } finally {
      timer.cancel();
    }
  }

  void close() => _port.close();
}

void main() {
  test(
    'RustBridge aman dipanggil di host non-Android (fallback null/0)',
    () async {
      expect(Platform.isAndroid, isFalse);
      expect(RustBridge.instance.isAvailable, isFalse);
      expect(RustBridge.instance.supportsGifEngine, isFalse);
      expect(RustBridge.instance.supportsPhotoAnalysis, isFalse);
      expect(RustBridge.instance.abiVersion(), isNull);
      expect(RustBridge.instance.addSmoke(2, 3), isNull);
      expect(RustBridge.instance.getGifProgress(), 0);
      expect(RustBridge.instance.getAnalysisProgress(), 0);
      final jobId = RustBridge.instance.nextGifJobId();
      expect(jobId, greaterThan(0));
      expect(RustBridge.instance.nextGifJobId(), greaterThan(jobId));
      final analysisJobId = RustBridge.instance.nextAnalysisJobId();
      expect(analysisJobId, greaterThan(0));
      expect(
        RustBridge.instance.nextAnalysisJobId(),
        greaterThan(analysisJobId),
      );
      expect(() => RustBridge.instance.cancelGifEncode(jobId), returnsNormally);
      expect(
        () => RustBridge.instance.cancelPhotoAnalysis(analysisJobId),
        returnsNormally,
      );
      expect(
        await RustBridge.instance.generateThumbsBatch([
          (inputPath: 'a.jpg', outputPath: 'b.jpg'),
        ]),
        0,
      );
      expect(
        await RustBridge.instance.analyzeFrameBytes(
          Uint8List.fromList([1, 2, 3]),
        ),
        isNull,
      );
      expect(
        await RustBridge.instance.processImageFile(
          inputPath: 'in.jpg',
          outputPath: 'out.jpg',
          maxLongSide: 654,
        ),
        isFalse,
      );
      expect(
        await RustBridge.instance.encodeGifFrames(
          jobId: jobId,
          frames: [(path: 'f1.jpg', barPct: 0.1)],
          outputPath: 'out.gif',
        ),
        -1,
      );
      expect(
        await RustBridge.instance.analyzePhotosBatch(
          jobId: analysisJobId,
          paths: ['a.jpg', 'b.jpg'],
        ),
        isNull,
      );
      expect(RustBridge.instance.supportsVaultCrypto, isFalse);
      final vaultJobId = RustBridge.instance.nextVaultJobId();
      expect(vaultJobId, greaterThan(0));
      expect(RustBridge.instance.nextVaultJobId(), greaterThan(vaultJobId));
      expect(RustBridge.instance.getVaultProgress(vaultJobId), 0);
      expect(
        () => RustBridge.instance.cancelVaultJob(vaultJobId),
        returnsNormally,
      );
      expect(
        await RustBridge.instance.vaultEncryptFile(
          jobId: vaultJobId,
          inputPath: 'in.jpg',
          outputPath: 'out.glv',
          key: Uint8List(16),
        ),
        VaultCryptoStatus.invalidArgs,
      );
      expect(
        await RustBridge.instance.vaultEncryptFile(
          jobId: vaultJobId,
          inputPath: 'in.jpg',
          outputPath: 'out.glv',
          key: Uint8List(32),
        ),
        VaultCryptoStatus.unsupported,
      );
      expect(
        await RustBridge.instance.vaultDecryptFile(
          jobId: vaultJobId,
          inputPath: 'out.glv',
          outputPath: 'dec.jpg',
          key: Uint8List(32),
        ),
        VaultCryptoStatus.unsupported,
      );
      expect(
        await RustBridge.instance.vaultDerivePinKey(
          pin: '123456',
          salt: Uint8List(16),
        ),
        isNull,
      );
      expect(await RustBridge.instance.vaultRandomBytes(32), isNull);
      expect(RustBridge.instance.supportsIntroDetection, isFalse);
      final introJobId = RustBridge.instance.nextIntroJobId();
      expect(introJobId, greaterThan(0));
      expect(RustBridge.instance.nextIntroJobId(), greaterThan(introJobId));
      expect(RustBridge.instance.getIntroProgress(), 0);
      expect(
        () => RustBridge.instance.cancelIntroDetection(introJobId),
        returnsNormally,
      );
      expect(
        await RustBridge.instance.detectIntrosBatch(
          jobId: introJobId,
          pcmPaths: const ['ep1.pcm', 'ep2.pcm'],
        ),
        isNull,
      );
    },
  );

  test('VaultCryptoStatus.fromCode memetakan seluruh kode return FFI', () {
    expect(VaultCryptoStatus.fromCode(1), VaultCryptoStatus.ok);
    expect(VaultCryptoStatus.fromCode(0), VaultCryptoStatus.cancelled);
    expect(VaultCryptoStatus.fromCode(-1), VaultCryptoStatus.invalidArgs);
    expect(VaultCryptoStatus.fromCode(-2), VaultCryptoStatus.ioError);
    expect(VaultCryptoStatus.fromCode(-3), VaultCryptoStatus.invalidFormat);
    expect(VaultCryptoStatus.fromCode(-4), VaultCryptoStatus.authFailed);
    expect(VaultCryptoStatus.fromCode(-99), VaultCryptoStatus.unsupported);
  });

  test('PhotoVisualHash.parseHash64Hex & formatHash64Hex aman 64-bit', () {
    const samples = [
      '0000000000000000',
      '8000000000000000',
      'ffffffffffffffff',
      '0123456789abcdef',
      'fedcba9876543210',
    ];
    for (final hex in samples) {
      final parsed = PhotoVisualHash.parseHash64Hex(hex);
      expect(PhotoVisualHash.formatHash64Hex(parsed), equals(hex));
    }
    expect(PhotoVisualHash.parseHash64Hex('0xFF'), equals(0xff));
    expect(PhotoVisualHash.parseHash64Hex(''), equals(0));
  });

  test(
    'top-level Isolate.run spawner aman dari shared closure context unsendable',
    () async {
      final caller = _UnsendableCaller();
      addTearDown(caller.close);
      final out = await caller.runWithProgressTimer('galliera', (_) {});
      expect(out, equals('ok:galliera'));
    },
  );

  test('FrameMetrics mendeteksi letterbox simetris dengan benar', () {
    const letterbox = FrameMetrics(
      lumaMean: 0.62,
      lumaStd: 0.25,
      topBarPct: 0.10,
      bottomBarPct: 0.10,
    );
    expect(letterbox.hasLetterbox, isTrue);
    expect(letterbox.symmetricBarPct, closeTo(0.10, 0.0001));

    const plain = FrameMetrics(
      lumaMean: 0.78,
      lumaStd: 0.02,
      topBarPct: 0.0,
      bottomBarPct: 0.0,
    );
    expect(plain.hasLetterbox, isFalse);

    const tooDark = FrameMetrics(
      lumaMean: 0.02,
      lumaStd: 0.01,
      topBarPct: 0.40,
      bottomBarPct: 0.40,
    );
    expect(tooDark.hasLetterbox, isFalse);

    const asymmetric = FrameMetrics(
      lumaMean: 0.55,
      lumaStd: 0.20,
      topBarPct: 0.12,
      bottomBarPct: 0.02,
    );
    expect(asymmetric.hasLetterbox, isFalse);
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

    test(
      'hanya memproses foto, melewati output yang sudah ada, dan memecah batch',
      () async {
        final existingOut = File(
          '${tempDir.path}${Platform.pathSeparator}img_existing_100.jpg',
        )..writeAsBytesSync([1, 2, 3]);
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
      },
    );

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
