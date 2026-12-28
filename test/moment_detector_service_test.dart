import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/moment_detector_service.dart';
import 'package:galliera/data/rust_bridge.dart';

void main() {
  group('parseMomentsTsv', () {
    test('mem-parsing baris valid dan mengabaikan baris rusak', () {
      const raw = '''
1200\tbeat\t0.8500
invalid\tline
3500\tscene\t1.0000
-10\tbeat\t0.5
4000\tunknown\t0.7
5200\tbeat\tNaN
6000\tscene\t1.4000
''';
      final parsed = parseMomentsTsv(raw);
      expect(parsed.length, 3);
      expect(
        parsed[0],
        const MomentMarker(
          timestampMs: 1200,
          kind: MomentKind.beat,
          strength: 0.85,
        ),
      );
      expect(
        parsed[1],
        const MomentMarker(
          timestampMs: 3500,
          kind: MomentKind.scene,
          strength: 1.0,
        ),
      );
      // Kekuatan di atas 1.0 di-clamp aman ke 1.0.
      expect(parsed[2].timestampMs, 6000);
      expect(parsed[2].kind, MomentKind.scene);
      expect(parsed[2].strength, 1.0);
    });
  });

  group('limitAndSortMarkers', () {
    test('deduplikasi (timestamp, kind), ambil terkuat, & urut kronologis', () {
      final input = [
        const MomentMarker(
          timestampMs: 5000,
          kind: MomentKind.beat,
          strength: 0.4,
        ),
        const MomentMarker(
          timestampMs: 1000,
          kind: MomentKind.beat,
          strength: 0.3,
        ),
        const MomentMarker(
          timestampMs: 1000,
          kind: MomentKind.beat,
          strength: 0.9,
        ),
        const MomentMarker(
          timestampMs: 3000,
          kind: MomentKind.scene,
          strength: 0.8,
        ),
        const MomentMarker(
          timestampMs: 3000,
          kind: MomentKind.beat,
          strength: 0.7,
        ),
        const MomentMarker(
          timestampMs: 7000,
          kind: MomentKind.scene,
          strength: 0.95,
        ),
      ];

      final result = limitAndSortMarkers(input, maxMarkers: 4);
      // 1000 beat (0.9), 3000 scene (0.8), 3000 beat (0.7), 7000 scene (0.95)
      // (5000 beat 0.4 terbuang karena di luar 4 puncak terkuat)
      expect(result.length, 4);
      expect(result[0].timestampMs, 1000);
      expect(result[0].strength, closeTo(0.9, 1e-6));
      expect(result[1].timestampMs, 3000);
      expect(result[1].kind, MomentKind.scene);
      expect(result[2].timestampMs, 3000);
      expect(result[2].kind, MomentKind.beat);
      expect(result[3].timestampMs, 7000);
      expect(result[3].kind, MomentKind.scene);
    });
  });

  group('MomentCache & buildMomentCacheKey', () {
    test('kunci berubah bila ukuran, waktu ubah, atau mode berbeda', () {
      final k1 = buildMomentCacheKey(
        path: '/storage/a.mp4',
        fileSize: 1024,
        modifiedMs: 1000,
        mode: MomentDetectionMode.all,
        cooldownMs: 1500,
        sensitivity: 1.0,
        maxMarkers: 60,
      );
      final k2 = buildMomentCacheKey(
        path: '/storage/a.mp4',
        fileSize: 2048,
        modifiedMs: 1000,
        mode: MomentDetectionMode.all,
        cooldownMs: 1500,
        sensitivity: 1.0,
        maxMarkers: 60,
      );
      final k3 = buildMomentCacheKey(
        path: '/storage/a.mp4',
        fileSize: 1024,
        modifiedMs: 1000,
        mode: MomentDetectionMode.beatOnly,
        cooldownMs: 1500,
        sensitivity: 1.0,
        maxMarkers: 60,
      );
      expect(k1, isNot(equals(k2)));
      expect(k1, isNot(equals(k3)));
    });

    test(
      'round-trip memori LRU & disk JSON serta guard allowDisk=false',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('moment_cache_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final cache = MomentCache(
          maxMemoryEntries: 2,
          cacheDirOverride: tempDir,
        );
        const markersA = [
          MomentMarker(
            timestampMs: 2000,
            kind: MomentKind.beat,
            strength: 0.75,
          ),
          MomentMarker(
            timestampMs: 4500,
            kind: MomentKind.scene,
            strength: 1.0,
          ),
        ];
        const markersB = [
          MomentMarker(
            timestampMs: 1000,
            kind: MomentKind.scene,
            strength: 0.6,
          ),
        ];
        const markersC = [
          MomentMarker(timestampMs: 9000, kind: MomentKind.beat, strength: 0.8),
        ];

        await cache.write('keyA', markersA, allowDisk: true);
        await cache.write('keyB', markersB, allowDisk: true);
        // Entri C menyingkirkan keyA dari LRU memori (max 2), namun disk tetap menyimpan keyA.
        await cache.write('keyC', markersC, allowDisk: false);

        expect(cache.getMemory('keyA'), isNull);
        expect(cache.getMemory('keyB'), equals(markersB));
        expect(cache.getMemory('keyC'), equals(markersC));

        // Baca keyA dari disk.
        final fromDisk = await cache.read('keyA', allowDisk: true);
        expect(fromDisk, equals(markersA));

        // Clear memori -> keyC (allowDisk=false) tidak ada di disk.
        cache.clearMemory();
        expect(await cache.read('keyC', allowDisk: true), isNull);

        await cache.clearAll();
        expect(await cache.read('keyA', allowDisk: true), isNull);
      },
    );
  });

  group('mapMomentStageProgress', () {
    test('memetakan progres tahap secara monoton dan tidak pernah mundur', () {
      var last = 0.0;
      last = mapMomentStageProgress(
        stageFraction: 0.5,
        rangeStart: 0.0,
        rangeEnd: 0.38,
        lastFraction: last,
      );
      expect(last, closeTo(0.19, 1e-6));

      // Even if a noisy callback reports a lower fraction, it stays monotonic.
      last = mapMomentStageProgress(
        stageFraction: 0.2,
        rangeStart: 0.0,
        rangeEnd: 0.38,
        lastFraction: last,
      );
      expect(last, closeTo(0.19, 1e-6));

      last = mapMomentStageProgress(
        stageFraction: 1.0,
        rangeStart: 0.38,
        rangeEnd: 0.85,
        lastFraction: last,
      );
      expect(last, closeTo(0.85, 1e-6));

      last = mapMomentStageProgress(
        stageFraction: 1.0,
        rangeStart: 0.85,
        rangeEnd: 1.0,
        lastFraction: last,
      );
      expect(last, closeTo(1.0, 1e-6));
    });
  });

  group('RustBridge fallback non-Android ABI v6', () {
    test(
      'supportsMomentDetection false & detectMoments aman di host',
      () async {
        expect(Platform.isAndroid, isFalse);
        final bridge = RustBridge.instance;
        expect(bridge.supportsMomentDetection, isFalse);
        expect(bridge.getMomentProgress(bridge.nextMomentJobId()), 0);
        expect(
          await bridge.detectMoments(
            jobId: 1,
            pcmPath: '/tmp/none.pcm',
            lumaPath: '/tmp/none.raw',
          ),
          isNull,
        );
      },
    );
  });
}
