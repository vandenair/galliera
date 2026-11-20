import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/clip_origin_store.dart';
import 'package:galliera/data/local_db.dart';
import 'package:galliera/data/virtual_album_store.dart';

void main() {
  // DB dibuka lazy di antrean tulis; di tes kegagalan tulis hanya dicatat,
  // jadi yang diuji keadaan memori.
  VirtualAlbumStore make() {
    final db = LocalDb();
    return VirtualAlbumStore(db, ClipOriginStore(db));
  }

  test('buat album: id unik, terbaru dulu', () {
    final store = make();
    final a = store.create('  Liburan ');
    final b = store.create('Kerja');
    expect(a.name, 'Liburan');
    expect(a.id, isNot(b.id));
    expect(store.albums.map((x) => x.name), ['Kerja', 'Liburan']);
    expect(store.countOf(a.id), 0);
  });

  test('validasi nama: kosong, panjang, kembar tanpa beda huruf', () {
    final store = make();
    final a = store.create('Liburan');
    expect(store.validateName('   '), isNotNull);
    expect(store.validateName('x' * 51), isNotNull);
    expect(store.validateName('x' * 50), isNull);
    expect(store.validateName('liburan'), 'Nama album sudah dipakai');
    // Ganti nama album itu sendiri boleh (mis. ubah huruf besar).
    expect(store.validateName('LIBURAN', exceptId: a.id), isNull);
  });

  test('ganti nama', () {
    final store = make();
    final a = store.create('Lama');
    store.rename(a.id, 'Baru');
    expect(store.byId(a.id)!.name, 'Baru');
  });

  test('tambah + Urungkan, item kembar diabaikan', () {
    final store = make();
    final a = store.create('A');
    store.addMany(a.id, ['1']);
    final previous = store.addMany(a.id, ['1', '2', '3', '2']);
    expect(previous.keys, ['2', '3']);
    expect(store.countOf(a.id), 3);
    expect(store.inAnyAlbum('2'), isTrue);

    store.restoreItems(a.id, previous);
    expect(store.countOf(a.id), 1);
    expect(store.contains(a.id, '1'), isTrue);
    expect(store.inAnyAlbum('2'), isFalse);
  });

  test('keluarkan + Urungkan', () {
    final store = make();
    final a = store.create('A');
    store.addMany(a.id, ['1', '2', '3']);
    final previous = store.removeMany(a.id, ['2', '9']);
    expect(previous.keys, ['2']);
    expect(store.contains(a.id, '2'), isFalse);
    store.restoreItems(a.id, previous);
    expect(store.contains(a.id, '2'), isTrue);
    expect(store.countOf(a.id), 3);
  });

  test('hapus album + Urungkan memulihkan isi', () {
    final store = make();
    final a = store.create('A');
    store.addMany(a.id, ['1', '2']);
    final deleted = store.delete(a.id)!;
    expect(store.byId(a.id), isNull);
    expect(store.inAnyAlbum('1'), isFalse);
    // Nama bebas dipakai lagi setelah dihapus.
    expect(store.validateName('A'), isNull);

    store.restoreAlbum(deleted);
    expect(store.byId(a.id)!.name, 'A');
    expect(store.countOf(a.id), 2);
  });

  test('ringkasan album kosong tanpa cover', () {
    final store = make();
    final a = store.create('A');
    final summary = store.summaryOf(a.id);
    expect(summary.count, 0);
    expect(summary.cover, isNull);
  });
}
