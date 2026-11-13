import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/gallery_controller.dart';
import 'package:galliera/features/shell/gallery_shell.dart';

void main() {
  testWidgets('shell menampilkan tab One UI Gallery', (tester) async {
    final controller = GalleryController()..status = GalleryStatus.denied;

    await tester.pumpWidget(
      MaterialApp(home: GalleryShell(controller: controller)),
    );

    expect(find.text('Gambar'), findsWidgets);
    expect(find.text('Album'), findsOneWidget);
    expect(find.text('Cerita'), findsOneWidget);
  });
}
