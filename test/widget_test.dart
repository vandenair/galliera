import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/favorites_store.dart';
import 'package:galliera/data/gallery_controller.dart';
import 'package:galliera/data/local_db.dart';
import 'package:galliera/features/shell/gallery_shell.dart';

void main() {
  testWidgets('shell menampilkan tab One UI Gallery', (tester) async {
    final controller = GalleryController()..status = GalleryStatus.denied;
    // DB dibuka lazy; tidak tersentuh selama load() tidak dipanggil.
    final favorites = FavoritesStore(LocalDb());

    await tester.pumpWidget(
      MaterialApp(
        home: GalleryShell(controller: controller, favorites: favorites),
      ),
    );

    expect(find.text('Gambar'), findsWidgets);
    expect(find.text('Album'), findsOneWidget);
    expect(find.text('Cerita'), findsOneWidget);
  });
}
