import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/local_db.dart';
import 'package:galliera/data/tag_store.dart';

void main() {
  group('TagStore.normalize', () {
    test('huruf kecil, spasi jadi _', () {
      expect(TagStore.normalize('Liburan Bali'), 'liburan_bali');
      expect(TagStore.normalize('  #Liburan   Bali  '), 'liburan_bali');
    });

    test('hanya huruf/angka/_', () {
      expect(TagStore.normalize('Café-2026!'), 'caf2026');
      expect(TagStore.normalize('a__b'), 'a_b');
      expect(TagStore.normalize('_x_'), 'x');
      expect(TagStore.normalize('!!!'), '');
    });

    test('maks 25 karakter', () {
      final n = TagStore.normalize('a' * 40);
      expect(n.length, TagStore.maxLength);
    });
  });

  test('setMany + restore (memori)', () {
    // DB dibuka lazy di antrean tulis; kegagalan tulis hanya dicatat.
    final tags = TagStore(LocalDb());
    final previous = tags.setMany(['1', '2'], 'Liburan Bali', true);
    expect(previous.keys, ['1', '2']);
    expect(tags.tagsOf('1'), {'liburan_bali'});
    expect(tags.countOf('liburan_bali'), 2);
    expect(tags.suggest('lib'), ['liburan_bali']);

    tags.add('1', 'pantai');
    expect(tags.byUsage, ['liburan_bali', 'pantai']);

    tags.restore(previous);
    expect(tags.hasTags('2'), isFalse);
    expect(tags.exists('liburan_bali'), isFalse);
    // restore hanya untuk item yang berubah di setMany: '1' kembali ke
    // keadaan sebelumnya (tanpa tag), jadi pantai ikut hilang.
    expect(tags.tagsOf('1'), isEmpty);
  });
}
