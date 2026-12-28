import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/rust_bridge.dart';
import 'package:galliera/player/moment_marker_helper.dart';
import 'package:galliera/player/widgets/moment_detection_sheet.dart';

void main() {
  const sampleMarkers = [
    MomentMarker(timestampMs: 2000, kind: MomentKind.scene, strength: 0.9),
    MomentMarker(timestampMs: 6000, kind: MomentKind.beat, strength: 0.8),
    MomentMarker(timestampMs: 7000, kind: MomentKind.scene, strength: 0.7),
    MomentMarker(timestampMs: 45000, kind: MomentKind.beat, strength: 1.0),
  ];

  group('findPreviousMoment & findNextMoment', () {
    test('threshold mundur mencegah tombol ‹ Momen macet di penanda aktif', () {
      // Sedang tepat di atau sesaat setelah 6000 ms (selisih < 1500 ms) -> lompat ke 2000 ms.
      expect(findPreviousMoment(sampleMarkers, 6200)?.timestampMs, 2000);
      expect(findPreviousMoment(sampleMarkers, 7400)?.timestampMs, 2000);
      // Lebih dari 1500 ms setelah 6000 ms (di 8000 ms) -> kembali ke 6000 ms.
      expect(findPreviousMoment(sampleMarkers, 8000)?.timestampMs, 6000);
      // Di dekat penanda pertama -> null (tidak macet / tidak loop).
      expect(findPreviousMoment(sampleMarkers, 2500), isNull);
    });

    test('findNextMoment melewati penanda saat ini dengan ambang 250 ms', () {
      expect(findNextMoment(sampleMarkers, 1900)?.timestampMs, 6000);
      expect(findNextMoment(sampleMarkers, 6000)?.timestampMs, 7000);
      expect(findNextMoment(sampleMarkers, 45000), isNull);
    });
  });

  group('computeQuickMomentClipRange', () {
    test('rentang antar momen normal & snap ke penanda aktif <= 2 dtk', () {
      final range = computeQuickMomentClipRange(
        markers: sampleMarkers,
        positionMs: 2500, // <= 2 dtk dari 2000
        durationMs: 60000,
      );
      expect(range, isNotNull);
      expect(range!.startMs, 2000);
      expect(range.endMs, 6000);
    });

    test('clamp minimum 2 dtk saat dua penanda terlalu rapat', () {
      final range = computeQuickMomentClipRange(
        markers: sampleMarkers,
        positionMs: 6000,
        durationMs: 60000,
      );
      expect(range, isNotNull);
      expect(range!.startMs, 6000);
      expect(range.endMs, 8000);
    });

    test('clamp maksimum 30 dtk saat jarak antar penanda terlalu lebar', () {
      final range = computeQuickMomentClipRange(
        markers: sampleMarkers,
        positionMs: 7000,
        durationMs: 60000,
      );
      expect(range, isNotNull);
      expect(range!.startMs, 7000);
      expect(range.endMs, 37000);
    });

    test(
      'fallback [pos - 1 dtk, pos + 9 dtk] di penanda terakhir & clamp akhir video',
      () {
        final midLast = computeQuickMomentClipRange(
          markers: sampleMarkers,
          positionMs: 45000,
          durationMs: 60000,
        );
        expect(midLast, (startMs: 44000, endMs: 54000));

        final nearEnd = computeQuickMomentClipRange(
          markers: sampleMarkers,
          positionMs: 46500,
          durationMs: 47000,
        );
        expect(nearEnd, (startMs: 45000, endMs: 47000));

        final nearStart = computeQuickMomentClipRange(
          markers: const [],
          positionMs: 200,
          durationMs: 20000,
        );
        expect(nearStart, (startMs: 0, endMs: 9200));

        final tooShort = computeQuickMomentClipRange(
          markers: const [],
          positionMs: 100,
          durationMs: 300,
        );
        expect(tooShort, isNull);
      },
    );
  });

  group('showMomentDetectionSheet', () {
    testWidgets(
      'render 3 mode + aksi sembunyikan/pindai ulang tanpa overflow di landscape',
      (tester) async {
        tester.view.physicalSize = const Size(640, 320);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        MomentSheetAction? picked;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      picked = await showMomentDetectionSheet(
                        context,
                        hasMarkers: true,
                        currentMode: MomentDetectionMode.beatOnly,
                        markerCount: 12,
                        isScanning: false,
                      );
                    },
                    child: const Text('Buka'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Buka'));
        await tester.pumpAndSettle();

        expect(find.text('Deteksi Momen'), findsOneWidget);
        expect(find.text('Semua (Beat + Adegan)'), findsOneWidget);
        expect(find.text('Puncak Audio (Beat)'), findsOneWidget);
        expect(find.text('Perubahan Adegan'), findsOneWidget);
        expect(find.text('Pindai ulang'), findsOneWidget);
        expect(find.text('Sembunyikan penanda'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.text('Sembunyikan penanda'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sembunyikan penanda'));
        await tester.pumpAndSettle();
        expect(picked, isA<HideMomentMarkers>());

        await tester.tap(find.text('Buka'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Pindai ulang'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pindai ulang'));
        await tester.pumpAndSettle();
        expect(picked, isA<StartMomentScan>());
        final scan = picked! as StartMomentScan;
        expect(scan.mode, MomentDetectionMode.beatOnly);
        expect(scan.forceRefresh, isTrue);
      },
    );
  });
}
