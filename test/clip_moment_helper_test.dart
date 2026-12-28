import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/moment_detector_service.dart';
import 'package:galliera/data/rust_bridge.dart';
import 'package:galliera/data/waveform_service.dart';
import 'package:galliera/features/clip/clip_moment_helper.dart';
import 'package:galliera/features/clip/zoomable_timeline.dart';

Uint8List _pcm16FromSamples(List<int> samples) {
  final bytes = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    bytes.setInt16(i * 2, samples[i].clamp(-32768, 32767), Endian.little);
  }
  return bytes.buffer.asUint8List();
}

void main() {
  group('WaveformService (F12b-tsf)', () {
    test('downsamplePcm16ToWaveform menormalisasi puncak ke 0.0..1.0', () {
      final pcm = _pcm16FromSamples([
        0, 8192, // bucket 0 -> 0.25
        0, 32767, // bucket 1 -> 1.0
        -16384, 0, // bucket 2 -> 0.5
        0, 0, // bucket 3 -> 0.0
      ]);
      final peaks = downsamplePcm16ToWaveform(pcm, bucketCount: 4);
      expect(peaks.length, 4);
      expect(peaks[0], closeTo(0.25, 0.001));
      expect(peaks[1], closeTo(1.0, 0.001));
      expect(peaks[2], closeTo(0.5, 0.001));
      expect(peaks[3], closeTo(0.0, 0.001));
    });

    test(
      'downsamplePcm16ToWaveform aman untuk audio hening & buffer kosong',
      () {
        final silent = _pcm16FromSamples(List.filled(64, 0));
        final silentPeaks = downsamplePcm16ToWaveform(silent, bucketCount: 8);
        expect(silentPeaks.length, 8);
        expect(silentPeaks.every((v) => v == 0.0 && v.isFinite), isTrue);

        expect(downsamplePcm16ToWaveform(Uint8List(0)), isEmpty);
        expect(downsamplePcm16ToWaveform(Uint8List(1)), isEmpty);
        expect(downsamplePcm16ToWaveform(silent, bucketCount: 0), isEmpty);
      },
    );

    test(
      'sliceWaveformForRange memotong sesuai rentang zoom dan clamp aman',
      () {
        final wf = [0.0, 0.2, 0.4, 0.6, 0.8, 1.0, 0.8, 0.6, 0.4, 0.2];
        final mid = sliceWaveformForRange(
          wf,
          totalMs: 10000,
          startMs: 3000,
          endMs: 6000,
        );
        expect(mid, [0.6, 0.8, 1.0]);

        final clamped = sliceWaveformForRange(
          wf,
          totalMs: 10000,
          startMs: -500,
          endMs: 1500,
        );
        expect(clamped, [0.0, 0.2]);

        expect(
          sliceWaveformForRange(wf, totalMs: 0, startMs: 0, endMs: 1000),
          isEmpty,
        );
        expect(
          sliceWaveformForRange(wf, totalMs: 1000, startMs: 500, endMs: 500),
          isEmpty,
        );
      },
    );
  });

  group('Marker Editable & MomentCache v3 (F12b-tsf)', () {
    test('addManualMarker clamp, cegah duplikat, dan urut kronologis', () {
      final base = [
        const MomentMarker(
          timestampMs: 5000,
          kind: MomentKind.beat,
          strength: 0.8,
        ),
        const MomentMarker(
          timestampMs: 15000,
          kind: MomentKind.scene,
          strength: 0.9,
        ),
      ];

      final added = addManualMarker(base, timestampMs: 8000, durationMs: 20000);
      expect(added.markers.length, 3);
      expect(added.addedIndex, 1);
      expect(added.markers[1].kind, MomentKind.manual);
      expect(added.markers[1].timestampMs, 8000);

      // Duplikat persis tidak menggandakan item.
      final dup = addManualMarker(
        added.markers,
        timestampMs: 8000,
        durationMs: 20000,
      );
      expect(dup.markers.length, 3);
      expect(dup.addedIndex, 1);

      // Melebihi durasi di-clamp ke durationMs.
      final clamped = addManualMarker(
        added.markers,
        timestampMs: 99000,
        durationMs: 20000,
      );
      expect(clamped.markers.last.timestampMs, 20000);
    });

    test(
      'moveClipMarker clamp, mempertahankan kind, & urut ulang saat melompat',
      () {
        final base = [
          const MomentMarker(
            timestampMs: 3000,
            kind: MomentKind.beat,
            strength: 0.7,
          ),
          const MomentMarker(
            timestampMs: 10000,
            kind: MomentKind.manual,
            strength: 1.0,
          ),
          const MomentMarker(
            timestampMs: 18000,
            kind: MomentKind.scene,
            strength: 0.9,
          ),
        ];

        final moved = moveClipMarker(
          base,
          index: 1,
          newTimestampMs: 19500,
          durationMs: 20000,
        );
        expect(moved.movedIndex, 2);
        expect(moved.markers[2].kind, MomentKind.manual);
        expect(moved.markers[2].timestampMs, 19500);

        final clampedMin = moveClipMarker(
          moved.markers,
          index: 2,
          newTimestampMs: -500,
          durationMs: 20000,
        );
        expect(clampedMin.movedIndex, 0);
        expect(clampedMin.markers[0].timestampMs, 0);
      },
    );

    test(
      'removeClipMarker dan filterClipMarkers mempertahankan marker manual',
      () {
        final base = [
          const MomentMarker(
            timestampMs: 2000,
            kind: MomentKind.beat,
            strength: 0.7,
          ),
          const MomentMarker(
            timestampMs: 5000,
            kind: MomentKind.scene,
            strength: 0.8,
          ),
          const MomentMarker(
            timestampMs: 9000,
            kind: MomentKind.manual,
            strength: 1.0,
          ),
        ];

        final beats = filterClipMarkers(base, ClipMarkerFilter.beatOnly);
        expect(beats.map((m) => m.kind), [MomentKind.beat, MomentKind.manual]);

        final scenes = filterClipMarkers(base, ClipMarkerFilter.sceneOnly);
        expect(scenes.map((m) => m.kind), [
          MomentKind.scene,
          MomentKind.manual,
        ]);

        final removed = removeClipMarker(base, 1);
        expect(removed.length, 2);
        expect(removed.any((m) => m.kind == MomentKind.scene), isFalse);
        expect(hasManualOrEditedMarkers(removed, hasUserEdits: false), isTrue);
        expect(
          hasManualOrEditedMarkers([base.first], hasUserEdits: false),
          isFalse,
        );
        expect(
          hasManualOrEditedMarkers([base.first], hasUserEdits: true),
          isTrue,
        );
      },
    );

    test(
      'MomentCache v3 mendukung round-trip manual & kompatibel cache lama',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'galliera_mcache_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });

        final fakeVideo = File(
          '${tempDir.path}${Platform.pathSeparator}sample.mp4',
        );
        await fakeVideo.writeAsBytes(const [1, 2, 3, 4]);
        final stat = await fakeVideo.stat();

        final cache = MomentCache(cacheDirOverride: tempDir);
        final key = buildMomentCacheKey(
          path: fakeVideo.path,
          fileSize: stat.size,
          modifiedMs: stat.modified.millisecondsSinceEpoch,
          mode: MomentDetectionMode.beatOnly,
          cooldownMs: kMomentDefaultCooldownMs,
          sensitivity: 1.0,
          maxMarkers: kMomentDefaultMaxMarkers,
        );

        final markers = [
          const MomentMarker(
            timestampMs: 4000,
            kind: MomentKind.beat,
            strength: 0.75,
          ),
          const MomentMarker(
            timestampMs: 7500,
            kind: MomentKind.manual,
            strength: 1.0,
          ),
        ];
        await cache.write(key, markers);
        cache.clearMemory();

        final hit = await readCachedMomentsAnyMode(
          videoPath: fakeVideo.path,
          cache: cache,
        );
        expect(hit, isNotNull);
        expect(hit!.mode, MomentDetectionMode.beatOnly);
        expect(hit.markers, markers);

        // Kompatibilitas mundur: payload JSON v3 lama tanpa entri 'manual'.
        final legacyDecoded = MomentMarker.fromJson(
          jsonDecode('{"t":12000,"k":"scene","s":0.85}')
              as Map<Object?, Object?>,
        );
        expect(legacyDecoded, isNotNull);
        expect(legacyDecoded!.kind, MomentKind.scene);
        expect(legacyDecoded.timestampMs, 12000);
      },
    );
  });

  group('Snap-to-Marker (F12b-tsf)', () {
    const markers = [
      MomentMarker(timestampMs: 10000, kind: MomentKind.beat, strength: 0.8),
      MomentMarker(timestampMs: 10150, kind: MomentKind.manual, strength: 1.0),
      MomentMarker(timestampMs: 25000, kind: MomentKind.scene, strength: 0.9),
    ];

    test(
      'toleransi dp->ms otomatis makin presisi saat zoom 1x -> 4x -> 16x',
      () {
        // Total 60.000 ms di lebar 300 dp:
        // - 1x: 12 dp = 2.400 ms
        // - 4x: 12 dp = 600 ms
        // - 16x: 12 dp = 150 ms
        const vp1 = TimelineViewport(
          totalMs: 60000,
          zoom: 1,
          viewportWidth: 300,
        );
        const vp4 = TimelineViewport(
          totalMs: 60000,
          zoom: 4,
          viewportWidth: 300,
        );
        const vp16 = TimelineViewport(
          totalMs: 60000,
          zoom: 16,
          viewportWidth: 300,
        );

        // Jarak 500 ms dari marker 25000 ms: snap di 1x & 4x, bebas di 16x.
        final s1 = snapTimestampToMarkers(
          candidateMs: 25500,
          markers: markers,
          viewport: vp1,
          snapEnabled: true,
        );
        expect(s1.timestampMs, 25000);
        expect(s1.snapped?.kind, MomentKind.scene);

        final s4 = snapTimestampToMarkers(
          candidateMs: 25500,
          markers: markers,
          viewport: vp4,
          snapEnabled: true,
        );
        expect(s4.timestampMs, 25000);
        expect(s4.snapped, isNotNull);

        final s16 = snapTimestampToMarkers(
          candidateMs: 25500,
          markers: markers,
          viewport: vp16,
          snapEnabled: true,
        );
        expect(s16.timestampMs, 25500);
        expect(s16.snapped, isNull);
      },
    );

    test('toggle snap mati selalu mengembalikan candidateMs asli', () {
      const vp = TimelineViewport(totalMs: 60000, zoom: 1, viewportWidth: 300);
      final off = snapTimestampToMarkers(
        candidateMs: 10020,
        markers: markers,
        viewport: vp,
        snapEnabled: false,
      );
      expect(off.timestampMs, 10020);
      expect(off.snapped, isNull);
    });
  });

  testWidgets(
    'ZoomableTimeline merender waveform, marker & drag pin terpilih',
    (tester) async {
      int? movedTo;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: ZoomableTimeline(
                total: const Duration(seconds: 20),
                start: const Duration(seconds: 2),
                end: const Duration(seconds: 16),
                minLength: const Duration(milliseconds: 500),
                frames: const [],
                playhead: ValueNotifier<Duration?>(const Duration(seconds: 5)),
                waveform: const [0.1, 0.4, 0.8, 1.0, 0.6, 0.3, 0.5, 0.9],
                momentMarkers: const [
                  MomentMarker(
                    timestampMs: 10000,
                    kind: MomentKind.manual,
                    strength: 1.0,
                  ),
                ],
                selectedMarkerIndex: 0,
                snapToMarkers: true,
                onSelectMarker: (_) {},
                onMoveMarker: (_, ms) => movedTo = ms,
                onMoveMarkerEnd: (_, ms) => movedTo = ms,
                onTrimChanged: (_, _) {},
                onTrimEnd: () {},
                onPlayheadChanged: (_) {},
                onPlayheadEnd: () {},
              ),
            ),
          ),
        ),
      );

      final pin = find.byKey(const ValueKey('timeline_selected_marker_pin'));
      expect(pin, findsOneWidget);

      await tester.drag(pin, const Offset(32, 0));
      await tester.pump();
      expect(movedTo, isNotNull);
      expect(movedTo!, greaterThan(10000));
    },
  );
}
