import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/player/playback_rate.dart';
import 'package:galliera/player/widgets/video_gesture_layer.dart';

void main() {
  group('playback_rate helpers', () {
    test('kPlaybackRates berisi 7 preset termasuk 0.25×', () {
      expect(kPlaybackRates, [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0]);
    });

    test('formatPlaybackRate memformat semua preset dengan tanda ×', () {
      expect(formatPlaybackRate(0.25), '0.25×');
      expect(formatPlaybackRate(0.5), '0.5×');
      expect(formatPlaybackRate(0.75), '0.75×');
      expect(formatPlaybackRate(1.0), '1×');
      expect(formatPlaybackRate(1.25), '1.25×');
      expect(formatPlaybackRate(1.5), '1.5×');
      expect(formatPlaybackRate(2.0), '2×');
    });

    test('normalizePlaybackRate menangani nilai tidak valid dan membulatkan ke preset terdekat', () {
      expect(normalizePlaybackRate(double.nan), kDefaultPlaybackRate);
      expect(normalizePlaybackRate(double.infinity), kDefaultPlaybackRate);
      expect(normalizePlaybackRate(0), kDefaultPlaybackRate);
      expect(normalizePlaybackRate(-1.5), kDefaultPlaybackRate);
      expect(normalizePlaybackRate(0.1), 0.25);
      expect(normalizePlaybackRate(0.35), 0.25);
      expect(normalizePlaybackRate(0.4), 0.5);
      expect(normalizePlaybackRate(0.65), 0.75);
      expect(normalizePlaybackRate(1.1), 1.0);
      expect(normalizePlaybackRate(1.3), 1.25);
      expect(normalizePlaybackRate(1.6), 1.5);
      expect(normalizePlaybackRate(3.0), 2.0);
    });

    test('shouldResumeAfterScrub hanya melanjutkan bila tidak terkunci', () {
      expect(
        shouldResumeAfterScrub(wasPlaying: true, isLocked: false),
        isTrue,
      );
      expect(
        shouldResumeAfterScrub(wasPlaying: false, isLocked: false),
        isFalse,
      );
      expect(
        shouldResumeAfterScrub(wasPlaying: true, isLocked: true),
        isFalse,
      );
      expect(
        shouldResumeAfterScrub(wasPlaying: false, isLocked: true),
        isFalse,
      );
    });
  });

  group('VideoGestureLayer', () {
    Future<void> pumpLayer(
      WidgetTester tester, {
      required bool locked,
      required VideoAdjustController adjust,
      required VoidCallback onTap,
      required VoidCallback onDoubleTapLeft,
      required VoidCallback onDoubleTapRight,
      required VoidCallback onScrubStart,
      required ValueChanged<int> onScrubUpdate,
      required VoidCallback onScrubEnd,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 800,
              child: VideoGestureLayer(
                adjust: adjust,
                locked: locked,
                onTap: onTap,
                onDoubleTapLeft: onDoubleTapLeft,
                onDoubleTapRight: onDoubleTapRight,
                onScrubStart: onScrubStart,
                onScrubUpdate: onScrubUpdate,
                onScrubEnd: onScrubEnd,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('saat tidak terkunci: tap, double-tap, drag vertikal, dan scrub aktif', (tester) async {
      final adjust = VideoAdjustController();
      var taps = 0;
      var doubleLeft = 0;
      var doubleRight = 0;
      var scrubStarts = 0;
      final scrubFrames = <int>[];
      var scrubEnds = 0;

      await pumpLayer(
        tester,
        locked: false,
        adjust: adjust,
        onTap: () => taps++,
        onDoubleTapLeft: () => doubleLeft++,
        onDoubleTapRight: () => doubleRight++,
        onScrubStart: () => scrubStarts++,
        onScrubUpdate: scrubFrames.add,
        onScrubEnd: () => scrubEnds++,
      );

      // Tap tunggal
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 350));
      expect(taps, 1);

      // Double-tap kiri
      await tester.tapAt(const Offset(80, 400));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(80, 400));
      await tester.pump(const Duration(milliseconds: 350));
      expect(doubleLeft, 1);

      // Double-tap kanan
      await tester.tapAt(const Offset(320, 400));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(320, 400));
      await tester.pump(const Duration(milliseconds: 350));
      expect(doubleRight, 1);

      // Drag vertikal kiri (kecerahan)
      final startBrightness = adjust.brightness;
      await tester.dragFrom(const Offset(80, 400), const Offset(0, -100));
      await tester.pump(const Duration(milliseconds: 700));
      expect(adjust.brightness, greaterThan(startBrightness));

      // Long-press + geser horizontal (scrub)
      final gesture = await tester.startGesture(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveBy(const Offset(24, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(scrubStarts, 1);
      expect(scrubFrames, isNotEmpty);
      expect(scrubFrames.last, 4);
      expect(scrubEnds, 1);
    });

    testWidgets('saat terkunci: double-tap dan drag vertikal diblokir, tap dan scrub tetap aktif', (tester) async {
      final adjust = VideoAdjustController();
      var taps = 0;
      var doubleLeft = 0;
      var doubleRight = 0;
      var scrubStarts = 0;
      final scrubFrames = <int>[];
      var scrubEnds = 0;

      await pumpLayer(
        tester,
        locked: true,
        adjust: adjust,
        onTap: () => taps++,
        onDoubleTapLeft: () => doubleLeft++,
        onDoubleTapRight: () => doubleRight++,
        onScrubStart: () => scrubStarts++,
        onScrubUpdate: scrubFrames.add,
        onScrubEnd: () => scrubEnds++,
      );

      // Tap tunggal tetap aktif (untuk memunculkan tombol Buka kunci)
      await tester.tapAt(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 350));
      expect(taps, 1);

      // Double-tap kiri & kanan diblokir
      await tester.tapAt(const Offset(80, 400));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(80, 400));
      await tester.pump(const Duration(milliseconds: 350));
      expect(doubleLeft, 0);

      await tester.tapAt(const Offset(320, 400));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(const Offset(320, 400));
      await tester.pump(const Duration(milliseconds: 350));
      expect(doubleRight, 0);

      // Drag vertikal kiri & kanan diblokir
      final startBrightness = adjust.brightness;
      final startVolume = adjust.volume;
      await tester.dragFrom(const Offset(80, 400), const Offset(0, -120));
      await tester.pump();
      await tester.dragFrom(const Offset(320, 400), const Offset(0, -120));
      await tester.pump();
      expect(adjust.brightness, startBrightness);
      expect(adjust.volume, startVolume);
      expect(adjust.kind, isNull);

      // Long-press + geser horizontal (scrub) tetap aktif
      final gesture = await tester.startGesture(const Offset(200, 400));
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveBy(const Offset(18, 0));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(scrubStarts, 1);
      expect(scrubFrames, isNotEmpty);
      expect(scrubFrames.last, 3);
      expect(scrubEnds, 1);
    });
  });
}
