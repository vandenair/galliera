import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/features/gif/gif_trimmer.dart';

void main() {
  // Regresi: playhead tersembunyi pernah membuat Stack trimmer menyusut ke
  // lebar 0 sehingga trimmer melompat ke tengah layar (Column center).
  testWidgets('trimmer tetap selebar layar saat playhead tersembunyi', (
    tester,
  ) async {
    final playhead = ValueNotifier<Duration?>(null);
    addTearDown(playhead.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              GifTrimmer(
                windowStart: Duration.zero,
                windowEnd: const Duration(seconds: 6),
                start: Duration.zero,
                end: const Duration(seconds: 6),
                minLength: const Duration(milliseconds: 500),
                maxLength: const Duration(seconds: 6),
                playhead: playhead,
                onChanged: (_, _) {},
              ),
            ],
          ),
        ),
      ),
    );

    final screen = tester.getSize(find.byType(Scaffold));
    final trimmer = tester.getRect(find.byType(GifTrimmer));
    expect(trimmer.left, 0);
    expect(trimmer.width, screen.width);

    // Handle kiri di tepi kiri, bukan di tengah.
    final left = tester.getRect(find.bySemanticsLabel('Awal GIF'));
    expect(left.left, lessThan(30));

    // Playhead muncul lalu hilang lagi: ukuran tidak berubah.
    playhead.value = const Duration(seconds: 3);
    await tester.pump();
    playhead.value = null;
    await tester.pump();
    expect(tester.getRect(find.byType(GifTrimmer)).width, screen.width);
  });
}
