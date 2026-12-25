import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/album_group_store.dart';
import 'package:galliera/data/local_db.dart';
import 'package:galliera/data/tag_store.dart';

void main() {
  group('TagStore.renameTag & deleteTag', () {
    late TagStore tags;

    setUp(() {
      tags = TagStore(LocalDb());
    });

    tearDown(() {
      tags.dispose();
    });

    test('renameTag mengganti nama, menormalisasi, dan bisa diurungkan', () {
      tags.setMany(['1', '2'], 'liburan', true);
      expect(tags.countOf('liburan'), 2);

      final prev = tags.renameTag('liburan', 'Liburan Bali!');
      expect(prev.length, 2);
      expect(tags.countOf('liburan'), 0);
      expect(tags.countOf('liburan_bali'), 2);
      expect(tags.tagsOf('1'), {'liburan_bali'});

      tags.restore(prev);
      expect(tags.countOf('liburan'), 2);
      expect(tags.countOf('liburan_bali'), 0);
    });

    test('renameTag menggabungkan item bila nama target sudah ada', () {
      tags.setMany(['1', '2'], 'lama', true);
      tags.setMany(['2', '3'], 'baru', true);

      final prev = tags.renameTag('lama', 'baru');
      expect(prev.length, 2);
      expect(tags.countOf('lama'), 0);
      expect(tags.countOf('baru'), 3);
      expect(tags.tagsOf('1'), {'baru'});
      expect(tags.tagsOf('2'), {'baru'});
      expect(tags.tagsOf('3'), {'baru'});

      tags.restore(prev);
      expect(tags.countOf('lama'), 2);
      expect(tags.countOf('baru'), 2);
    });

    test('deleteTag menghapus dari semua item dan bisa diurungkan', () {
      tags.setMany(['10', '11', '12'], 'hapusku', true);
      final prev = tags.deleteTag('hapusku');
      expect(prev.length, 3);
      expect(tags.countOf('hapusku'), 0);
      expect(tags.byUsage, isEmpty);

      tags.restore(prev);
      expect(tags.countOf('hapusku'), 3);
    });
  });

  group('computeAutoSortedAlbumKeys & AlbumGroupStore.clearOrder', () {
    const sample = [
      (key: 'folder:b', name: 'beta', count: 5),
      (key: 'folder:a', name: 'Alpha', count: 12),
      (key: 'folder:c', name: 'gamma', count: 12),
      (key: 'valbum:1', name: 'CapCut', count: 3),
    ];

    test('nameAsc dan nameDesc mengurutkan case-insensitive', () {
      expect(
        computeAutoSortedAlbumKeys(sample, AlbumAutoSort.nameAsc),
        ['folder:a', 'folder:b', 'valbum:1', 'folder:c'],
      );
      expect(
        computeAutoSortedAlbumKeys(sample, AlbumAutoSort.nameDesc),
        ['folder:c', 'valbum:1', 'folder:b', 'folder:a'],
      );
    });

    test('countDesc mengurutkan terbanyak dulu dengan tie-break nama A-Z', () {
      expect(
        computeAutoSortedAlbumKeys(sample, AlbumAutoSort.countDesc),
        ['folder:a', 'folder:c', 'folder:b', 'valbum:1'],
      );
    });

    test('clearOrder menghapus posisi manual sehingga kembali ke urutan bawaan', () {
      final groups = AlbumGroupStore(LocalDb());
      addTearDown(groups.dispose);

      groups.reorder(['folder:c', 'folder:a', 'folder:b']);
      expect(groups.positionOf('folder:c'), 0);
      expect(groups.positionOf('folder:a'), 1);
      expect(groups.orderCount, 3);

      groups.clearOrder(['folder:c', 'folder:a', 'folder:b']);
      expect(groups.positionOf('folder:c'), isNull);
      expect(groups.orderCount, 0);
    });
  });
}
