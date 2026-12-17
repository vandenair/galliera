import 'package:flutter_test/flutter_test.dart';
import 'package:photo_manager/photo_manager.dart';

import 'package:galliera/data/album_sort_store.dart';
import 'package:galliera/data/local_db.dart';

AssetEntity _fakeAsset(String id, String title) => AssetEntity(
  id: id,
  typeInt: 1,
  width: 100,
  height: 100,
  title: title,
);

void main() {
  group('compareNatural', () {
    test('mengurutkan angka secara alami dan case-insensitive', () {
      final names = ['Ep 10.mp4', 'ep 2.mp4', 'Ep 1.mp4', 'ep 02.mp4', 'Intro.mp4'];
      names.sort(compareNatural);
      expect(names, ['Ep 1.mp4', 'ep 2.mp4', 'ep 02.mp4', 'Ep 10.mp4', 'Intro.mp4']);
    });

    test('aman untuk angka panjang tanpa overflow', () {
      expect(
        compareNatural('VID_20261217160000001.mp4', 'VID_20261217160000002.mp4'),
        lessThan(0),
      );
    });
  });

  group('AlbumSortStore', () {
    test('mode default date, ganti ke name & manual per albumKey', () {
      final store = AlbumSortStore(LocalDb());
      const key = 'folder:123';
      expect(store.modeOf(key), AlbumSortMode.date);

      final items = [
        _fakeAsset('1', 'Part 10.mp4'),
        _fakeAsset('2', 'Part 2.mp4'),
        _fakeAsset('3', 'Part 1.mp4'),
      ];

      // Date mode mempertahankan urutan input
      expect(store.sortAssets(key, items).map((a) => a.id).toList(), ['1', '2', '3']);

      // Name mode: pengurutan alami
      store.setMode(key, AlbumSortMode.name);
      expect(store.sortAssets(key, items).map((a) => a.id).toList(), ['3', '2', '1']);

      // Manual mode + reorderItems + item baru tanpa posisi tetap di belakang
      store.setMode(key, AlbumSortMode.manual);
      store.reorderItems(key, ['2', '1', '3']);
      final withNewItem = [...items, _fakeAsset('4', 'Part 99.mp4')];
      expect(
        store.sortAssets(key, withNewItem).map((a) => a.id).toList(),
        ['2', '1', '3', '4'],
      );
    });
  });
}
