import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/features/clip/zoomable_timeline.dart';

void main() {
  group('TimelineViewport', () {
    test('contentWidth dan visibleWindowMs sesuai zoom', () {
      const vp1 = TimelineViewport(
        totalMs: 60000,
        zoom: 1.0,
        viewportWidth: 300,
      );
      expect(vp1.contentWidth, 300);
      expect(vp1.visibleWindowMs, 60000);

      const vp4 = TimelineViewport(
        totalMs: 60000,
        zoom: 4.0,
        viewportWidth: 300,
      );
      expect(vp4.contentWidth, 1200);
      expect(vp4.visibleWindowMs, 15000);
    });

    test('msToX dan xToMs bolak-balik akurat di zoom 1x dan 4x', () {
      for (final zoom in [1.0, 4.0]) {
        final vp = TimelineViewport(
          totalMs: 120000,
          zoom: zoom,
          viewportWidth: 320,
        );
        for (final ms in [0, 15000, 60000, 95500, 120000]) {
          final x = vp.msToX(ms);
          expect(vp.xToMs(x), ms);
        }
        expect(vp.msToX(-500), 0);
        expect(vp.msToX(200000), vp.contentWidth);
        expect(vp.xToMs(-10), 0);
        expect(vp.xToMs(vp.contentWidth + 50), 120000);
      }
    });

    test('tickIntervalMs memilih interval penggaris yang rapi', () {
      const short = TimelineViewport(
        totalMs: 10000,
        zoom: 1.0,
        viewportWidth: 300,
      );
      expect(short.tickIntervalMs(), 5000);

      const twoMin = TimelineViewport(
        totalMs: 120000,
        zoom: 1.0,
        viewportWidth: 300,
      );
      expect(twoMin.tickIntervalMs(), 30000);

      const thirtyMin = TimelineViewport(
        totalMs: 1800000,
        zoom: 1.0,
        viewportWidth: 300,
      );
      expect(thirtyMin.tickIntervalMs(), 600000);
    });
  });

  group('clampTrimStart & clampTrimEnd', () {
    const total = Duration(seconds: 60);
    const minLen = Duration(milliseconds: 500);

    test('clampTrimStart menghormati 0 dan end - minLength', () {
      expect(
        clampTrimStart(const Duration(seconds: -5), const Duration(seconds: 10), minLen),
        Duration.zero,
      );
      expect(
        clampTrimStart(const Duration(seconds: 10), const Duration(seconds: 10), minLen),
        const Duration(milliseconds: 9500),
      );
      expect(
        clampTrimStart(const Duration(seconds: 4), const Duration(seconds: 10), minLen),
        const Duration(seconds: 4),
      );
    });

    test('clampTrimEnd menghormati start + minLength dan total', () {
      expect(
        clampTrimEnd(const Duration(seconds: 10), const Duration(seconds: 10), total, minLen),
        const Duration(milliseconds: 10500),
      );
      expect(
        clampTrimEnd(const Duration(seconds: 80), const Duration(seconds: 10), total, minLen),
        total,
      );
      expect(
        clampTrimEnd(const Duration(seconds: 30), const Duration(seconds: 10), total, minLen),
        const Duration(seconds: 30),
      );
    });
  });

  group('ZoomableTimeline widget', () {
    Future<void> pumpTimeline(
      WidgetTester tester, {
      required double zoom,
      required ValueNotifier<Duration?> playhead,
      required void Function(Duration, Duration) onTrimChanged,
      required VoidCallback onTrimEnd,
      required ValueChanged<Duration> onPlayheadChanged,
      required VoidCallback onPlayheadEnd,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 360,
                child: ZoomableTimeline(
                  total: const Duration(seconds: 60),
                  start: const Duration(seconds: 10),
                  end: const Duration(seconds: 50),
                  minLength: const Duration(milliseconds: 500),
                  zoom: zoom,
                  frames: const [],
                  playhead: playhead,
                  onTrimChanged: onTrimChanged,
                  onTrimEnd: onTrimEnd,
                  onPlayheadChanged: onPlayheadChanged,
                  onPlayheadEnd: onPlayheadEnd,
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('render tanpa overflow di zoom 1x dan 4x', (tester) async {
      final playhead = ValueNotifier<Duration?>(const Duration(seconds: 20));
      addTearDown(playhead.dispose);

      for (final zoom in [1.0, 4.0]) {
        await pumpTimeline(
          tester,
          zoom: zoom,
          playhead: playhead,
          onTrimChanged: (_, _) {},
          onTrimEnd: () {},
          onPlayheadChanged: (_) {},
          onPlayheadEnd: () {},
        );
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('drag handle kiri & kanan memanggil onTrimChanged dan onTrimEnd', (tester) async {
      final playhead = ValueNotifier<Duration?>(const Duration(seconds: 20));
      addTearDown(playhead.dispose);
      Duration? lastStart;
      Duration? lastEnd;
      var trimEndCount = 0;

      await pumpTimeline(
        tester,
        zoom: 1.0,
        playhead: playhead,
        onTrimChanged: (s, e) {
          lastStart = s;
          lastEnd = e;
        },
        onTrimEnd: () => trimEndCount++,
        onPlayheadChanged: (_) {},
        onPlayheadEnd: () {},
      );

      await tester.drag(
        find.byKey(const ValueKey('timeline_handle_start')),
        const Offset(40, 0),
      );
      await tester.pump();
      expect(lastStart, isNotNull);
      expect(lastStart!, greaterThan(const Duration(seconds: 10)));
      expect(trimEndCount, 1);

      await tester.drag(
        find.byKey(const ValueKey('timeline_handle_end')),
        const Offset(-40, 0),
      );
      await tester.pump();
      expect(lastEnd, isNotNull);
      expect(lastEnd!, lessThan(const Duration(seconds: 50)));
      expect(trimEndCount, 2);
    });

    testWidgets('tap penggaris memanggil onPlayheadChanged dan onPlayheadEnd', (tester) async {
      final playhead = ValueNotifier<Duration?>(const Duration(seconds: 20));
      addTearDown(playhead.dispose);
      Duration? picked;
      var endCount = 0;

      await pumpTimeline(
        tester,
        zoom: 1.0,
        playhead: playhead,
        onTrimChanged: (_, _) {},
        onTrimEnd: () {},
        onPlayheadChanged: (d) => picked = d,
        onPlayheadEnd: () => endCount++,
      );

      await tester.tap(find.byKey(const ValueKey('timeline_ruler')));
      await tester.pump();
      expect(picked, isNotNull);
      expect(picked!, greaterThan(const Duration(seconds: 20)));
      expect(picked!, lessThan(const Duration(seconds: 40)));
      expect(endCount, 1);
    });
  });
}
