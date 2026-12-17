import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/album_group_store.dart';
import 'package:galliera/data/clip_origin_store.dart';
import 'package:galliera/data/favorites_store.dart';
import 'package:galliera/data/gallery_controller.dart';
import 'package:galliera/data/local_db.dart';
import 'package:galliera/data/tag_store.dart';
import 'package:galliera/data/virtual_album_store.dart';
import 'package:galliera/features/album_groups/album_group_scope.dart';
import 'package:galliera/features/shell/gallery_shell.dart';
import 'package:galliera/features/tags/tag_sheet.dart';
import 'package:galliera/features/virtual_albums/virtual_album_scope.dart';

void main() {
  testWidgets('shell menampilkan tab One UI Gallery', (tester) async {
    final controller = GalleryController()..status = GalleryStatus.denied;
    // DB dibuka lazy; tidak tersentuh selama load() tidak dipanggil.
    final db = LocalDb();
    final favorites = FavoritesStore(db);
    final tags = TagStore(db);

    await tester.pumpWidget(
      TagScope(
        store: tags,
        child: VirtualAlbumScope(
          store: VirtualAlbumStore(db, ClipOriginStore(db)),
          child: AlbumGroupScope(
            store: AlbumGroupStore(db),
            child: MaterialApp(
              home: GalleryShell(controller: controller, favorites: favorites),
            ),
          ),
        ),
      ),
    );

    expect(find.text('Gambar'), findsWidgets);
    expect(find.text('Album'), findsOneWidget);
    expect(find.text('Studio'), findsOneWidget);
    expect(find.text('Jelajah'), findsOneWidget);
  });
}
