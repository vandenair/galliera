import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';

import 'package:galliera/data/album_cover_store.dart';
import 'package:galliera/data/favorites_store.dart';
import 'package:galliera/data/local_db.dart';
import 'package:galliera/data/media_trash.dart';
import 'package:galliera/features/albums/album_cover_picker_page.dart';

AssetEntity _fakeAsset(String id, {AssetType type = AssetType.image}) =>
    AssetEntity(
      id: id,
      typeInt: type.index,
      width: 1080,
      height: 1920,
      duration: type == AssetType.video ? 30 : 0,
    );

void main() {
  group('AlbumCoverStore', () {
    tearDown(() {
      MediaTrash.trashedIds.clear();
    });

    test(
      'setCover, clearCover, takeCover, dan restoreCover bekerja sinkron',
      () {
        final db = LocalDb();
        final store = AlbumCoverStore(db);
        addTearDown(store.dispose);

        final img = _fakeAsset('img_1');
        final vid = _fakeAsset('vid_2', type: AssetType.video);

        expect(store.isEmpty, isTrue);
        expect(store.customCoverOf('valbum:10'), isNull);

        store.setCover('valbum:10', img);
        expect(store.isEmpty, isFalse);
        expect(store.customAssetIdOf('valbum:10'), 'img_1');
        expect(store.customCoverOf('valbum:10')?.id, 'img_1');

        // Ganti ke thumbnail video yang ada.
        store.setCover('valbum:10', vid);
        expect(store.customAssetIdOf('valbum:10'), 'vid_2');
        expect(store.customCoverOf('valbum:10')?.id, 'vid_2');

        // takeCover melepas entri & restoreCover mengembalikannya (untuk Undo).
        final taken = store.takeCover('valbum:10');
        expect(taken, isNotNull);
        expect(taken!.assetId, 'vid_2');
        expect(store.customAssetIdOf('valbum:10'), isNull);

        store.restoreCover(taken);
        expect(store.customAssetIdOf('valbum:10'), 'vid_2');

        store.clearCover('valbum:10');
        expect(store.customAssetIdOf('valbum:10'), isNull);
        expect(store.isEmpty, isTrue);
      },
    );

    test(
      'menyembunyikan sampul kustom sementara saat asset berada di Sampah',
      () {
        final db = LocalDb();
        final store = AlbumCoverStore(db);
        addTearDown(store.dispose);

        final vid = _fakeAsset('vid_trash', type: AssetType.video);
        store.setCover('folder:42', vid);
        expect(store.customCoverOf('folder:42')?.id, 'vid_trash');

        MediaTrash.trashedIds.add('vid_trash');
        expect(store.customCoverOf('folder:42'), isNull);

        MediaTrash.trashedIds.clear();
        expect(store.customCoverOf('folder:42')?.id, 'vid_trash');
      },
    );
  });

  group('AlbumCoverPickerPage', () {
    testWidgets(
      'mengetuk foto/video mengembalikan SelectedAlbumCover dan tombol Bawaan mengembalikan ResetAlbumCover',
      (tester) async {
        final db = LocalDb();
        final favorites = FavoritesStore(db);
        addTearDown(favorites.dispose);

        final img = _fakeAsset('img_a');
        final vid = _fakeAsset('vid_b', type: AssetType.video);
        AlbumCoverPickResult? result;

        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      result = await Navigator.of(context).push(
                        MaterialPageRoute<AlbumCoverPickResult>(
                          builder: (_) => AlbumCoverPickerPage(
                            albumName: 'Liburan',
                            initialAssets: [img, vid],
                            favorites: favorites,
                            currentCoverId: img.id,
                          ),
                        ),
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

        expect(find.text('Pilih sampul album'), findsOneWidget);
        expect(find.text('Liburan'), findsOneWidget);
        expect(find.text('Bawaan'), findsOneWidget);

        // Ketuk tile video kedua.
        await tester.tap(find.byKey(ValueKey(vid.id)));
        await tester.pumpAndSettle();
        expect(result, isA<SelectedAlbumCover>());
        expect((result! as SelectedAlbumCover).asset.id, vid.id);

        // Buka lagi dan ketuk Bawaan.
        result = null;
        await tester.tap(find.text('Buka'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bawaan'));
        await tester.pumpAndSettle();
        expect(result, isA<ResetAlbumCover>());
      },
    );
  });
}
