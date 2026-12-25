import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/album_memory_cache.dart';
import 'package:galliera/data/favorites_store.dart';
import 'package:galliera/data/gallery_controller.dart';
import 'package:galliera/data/gallery_repository.dart';
import 'package:galliera/data/local_db.dart';
import 'package:galliera/features/albums/album_detail_page.dart';
import 'package:galliera/widgets/asset_tile.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopRepository extends GalleryRepository {
  @override
  void dispose() {}
}

AssetEntity _asset(String id) => AssetEntity(
  id: id,
  typeInt: 1,
  width: 200,
  height: 200,
  title: 'IMG_$id.jpg',
  createDateSecond: 1700000000,
  modifiedDateSecond: 1700000000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AlbumMemoryCache', () {
    test('LRU mempertahankan hingga maxEntries dan membuang yang paling lama', () {
      final cache = AlbumMemoryCache(maxEntries: 3);
      for (var i = 1; i <= 3; i++) {
        cache.put(
          'k$i',
          CachedAlbumEntry(
            assets: [_asset('$i')],
            page: 0,
            hasMore: false,
            libraryVersion: 1,
          ),
        );
      }
      // Sentuh k1 agar menjadi MRU; k2 sekarang paling lama.
      expect(cache.get('k1')?.assets.single.id, '1');

      cache.put(
        'k4',
        CachedAlbumEntry(
          assets: [_asset('4')],
          page: 0,
          hasMore: false,
          libraryVersion: 1,
        ),
      );

      expect(cache.length, 3);
      expect(cache.get('k2'), isNull);
      expect(cache.get('k1'), isNotNull);
      expect(cache.get('k3'), isNotNull);
      expect(cache.get('k4'), isNotNull);

      cache.invalidate('k3');
      expect(cache.length, 2);
      cache.clear();
      expect(cache.length, 0);
    });

    test('isFresh memeriksa libraryVersion dan storeVersion', () {
      final entry = CachedAlbumEntry(
        assets: [_asset('a')],
        page: 0,
        hasMore: false,
        libraryVersion: 5,
        storeVersion: 2,
      );
      expect(entry.isFresh(libraryVersion: 5, storeVersion: 2), isTrue);
      expect(entry.isFresh(libraryVersion: 6, storeVersion: 2), isFalse);
      expect(entry.isFresh(libraryVersion: 5, storeVersion: 3), isFalse);
    });
  });

  group('AlbumDetailPage skeleton & cache instan', () {
    testWidgets('menampilkan skeleton grid tonal (tanpa spinner) lalu mengisi cache LRU', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GalleryController(repository: _NoopRepository());
      final favorites = FavoritesStore(LocalDb());
      addTearDown(controller.dispose);
      addTearDown(favorites.dispose);

      final gate = Completer<List<AssetEntity>>();
      await tester.pumpWidget(
        MaterialApp(
          home: AlbumDetailPage(
            title: 'WhatsApp Images',
            albumKey: 'folder:wa',
            controller: controller,
            favorites: favorites,
            loadAssets: (_) => gate.future,
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(AssetTile), findsNothing);

      gate.complete([_asset('1'), _asset('2')]);
      await tester.pumpAndSettle();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(AssetTile), findsNWidgets(2));
      expect(controller.albumCache.get('folder:wa')?.assets.length, 2);
    });

    testWidgets('tampil instan di frame 1 saat cache atau initialAssets tersedia', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final controller = GalleryController(repository: _NoopRepository());
      final favorites = FavoritesStore(LocalDb());
      addTearDown(controller.dispose);
      addTearDown(favorites.dispose);

      var loadCalls = 0;
      controller.albumCache.put(
        'folder:cached',
        CachedAlbumEntry(
          assets: [_asset('c1'), _asset('c2'), _asset('c3')],
          page: 0,
          hasMore: false,
          libraryVersion: controller.libraryChanges.value,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: AlbumDetailPage(
            title: 'Kamera',
            albumKey: 'folder:cached',
            controller: controller,
            favorites: favorites,
            loadAssets: (_) async {
              loadCalls++;
              return const [];
            },
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(AssetTile), findsNWidgets(3));
      expect(loadCalls, 0);
    });
  });
}
