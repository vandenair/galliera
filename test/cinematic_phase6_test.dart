import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/cinematic_detector.dart';
import 'package:galliera/data/cinematic_store.dart';
import 'package:galliera/data/clip_cutter.dart';
import 'package:galliera/data/rust_bridge.dart';

const _plain = FrameMetrics(
  lumaMean: 0.65,
  lumaStd: 0.18,
  topBarPct: 0.0,
  bottomBarPct: 0.0,
);

FrameMetrics _letterbox(double barPct) => FrameMetrics(
  lumaMean: 0.55,
  lumaStd: 0.22,
  topBarPct: barPct,
  bottomBarPct: barPct,
);

void main() {
  group('CinematicDetector.buildSegmentsFromSamples', () {
    test('mengelompokkan letterbox, toleransi 1 gap, dan mengabaikan segmen terlalu pendek', () {
      final samples = [
        CinematicSample(timeMs: 0, metrics: _plain),
        CinematicSample(timeMs: 2000, metrics: _letterbox(0.10)),
        // 1 frame transisi non-letterbox di tengah tetap digabung.
        CinematicSample(timeMs: 4000, metrics: _plain),
        CinematicSample(timeMs: 6000, metrics: _letterbox(0.14)),
        CinematicSample(timeMs: 8000, metrics: _plain),
        CinematicSample(timeMs: 10000, metrics: _plain),
        CinematicSample(timeMs: 12000, metrics: _letterbox(0.12)),
      ];

      final result = CinematicDetector.buildSegmentsFromSamples(
        assetId: 'vid-1',
        durationMs: 14000,
        samples: samples,
        stepMs: 2000,
      );

      expect(result.length, 2);
      expect(result[0].startMs, 2000);
      expect(result[0].endMs, 8000);
      expect(result[0].barPct, closeTo(0.12, 0.001));
      expect(result[1].startMs, 12000);
      expect(result[1].endMs, 14000);
      expect(result[1].barPct, closeTo(0.12, 0.001));
    });

    test('mengabaikan segmen lebih pendek dari minSegmentMs dan clamp barPct', () {
      final samples = [
        CinematicSample(timeMs: 0, metrics: _letterbox(0.25)),
        CinematicSample(timeMs: 4000, metrics: _letterbox(0.05)),
      ];
      final result = CinematicDetector.buildSegmentsFromSamples(
        assetId: 'vid-2',
        durationMs: 4500,
        samples: samples,
        stepMs: 1000,
      );
      expect(result, isEmpty);

      final clamped = CinematicDetector.buildSegmentsFromSamples(
        assetId: 'vid-2',
        durationMs: 5000,
        samples: [CinematicSample(timeMs: 0, metrics: _letterbox(0.25))],
        stepMs: 2000,
      );
      expect(clamped.single.barPct, 0.18);
    });
  });

  group('ClipCutter.buildCinematicVideoFilter', () {
    test('mengembalikan null jika tidak ada segmen beririsan', () {
      const segs = [
        CinematicSegment(
          assetId: 'vid-1',
          startMs: 10000,
          endMs: 15000,
          barPct: 0.10,
        ),
      ];
      final filter = ClipCutter.buildCinematicVideoFilter(
        segs,
        const Duration(seconds: 0),
        const Duration(seconds: 5),
      );
      expect(filter, isNull);
    });

    test('menghitung offset relatif terhadap clipStart untuk filter drawbox', () {
      const segs = [
        CinematicSegment(
          assetId: 'vid-1',
          startMs: 8000,
          endMs: 14000,
          barPct: 0.12,
        ),
        CinematicSegment(
          assetId: 'vid-1',
          startMs: 18000,
          endMs: 25000,
          barPct: 0.10,
        ),
      ];
      final filter = ClipCutter.buildCinematicVideoFilter(
        segs,
        const Duration(seconds: 10),
        const Duration(seconds: 20),
      );
      expect(filter, isNotNull);
      expect(
        filter,
        contains("drawbox=x=0:y=0:w=iw:h=ih*0.120:color=black:t=fill:enable='between(t,0.000,4.000)'"),
      );
      expect(
        filter,
        contains("drawbox=x=0:y=ih*(1-0.120):w=iw:h=ih*0.120:color=black:t=fill:enable='between(t,0.000,4.000)'"),
      );
      expect(
        filter,
        contains("drawbox=x=0:y=0:w=iw:h=ih*0.100:color=black:t=fill:enable='between(t,8.000,10.000)'"),
      );
    });
  });
}
