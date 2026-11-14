import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/album_group_store.dart';
import 'package:galliera/data/local_db.dart';

void main() {
  // DB dibuka lazy di antrean tulis; di tes kegagalan tulis hanya dicatat,
  // jadi yang diuji keadaan memori.
  AlbumGroupStore make() => AlbumGroupStore(LocalDb());

  final folderA = AlbumGroupStore.folderKey('111');
  final folderB = AlbumGroupStore.folderKey('222');
  final valbum = AlbumGroupStore.virtualAlbumKey(5);

  test('buat grup: terbaru dulu, nama dirapikan', () {
    final store = make();
    final a = store.create('  Liburan ');
    final b = store.create('Kerja');
    expect(a.name, 'Liburan');
    expect(store.groups.map((g) => g.name), ['Kerja', 'Liburan']);
    expect(b.id, isNot(a.id));
  });

  test('validasi nama grup', () {
    final store = make();
    final a = store.create('Liburan');
    expect(store.validateName(' '), isNotNull);
    expect(store.validateName('x' * 51), isNotNull);
    expect(store.validateName('LIBURAN'), 'Nama grup sudah dipakai');
    expect(store.validateName('LIBURAN', exceptId: a.id), isNull);
  });

  test('atur anggota: tambah, keluarkan, anggota tersembunyi dibiarkan', () {
    final store = make();
    final g = store.create('G');
    store.setMembers(
      g.id,
      visibleKeys: {folderA, folderB, valbum},
      selected: {folderA, valbum},
    );
    expect(store.groupOf(folderA), g.id);
    expect(store.groupOf(valbum), g.id);
    expect(store.groupOf(folderB), isNull);

    // folderA tidak tampil (folder hilang) → tetap anggota.
    store.setMembers(g.id, visibleKeys: {folderB, valbum}, selected: {folderB});
    expect(store.keysOf(g.id), {folderA, folderB});
  });

  test('satu album hanya di satu grup', () {
    final store = make();
    final g1 = store.create('A');
    final g2 = store.create('B');
    store.setMembers(g1.id, visibleKeys: {folderA}, selected: {folderA});
    store.setMembers(g2.id, visibleKeys: {folderA}, selected: {folderA});
    expect(store.groupOf(folderA), g2.id);
    expect(store.keysOf(g1.id), isEmpty);
  });

  test('hapus grup + Urungkan', () {
    final store = make();
    final g = store.create('G');
    store.setMembers(
      g.id,
      visibleKeys: {folderA, folderB},
      selected: {folderA, folderB},
    );
    final deleted = store.delete(g.id)!;
    expect(store.groups, isEmpty);
    expect(store.groupOf(folderA), isNull);

    // Sementara itu folderB masuk grup lain → tetap di sana.
    final other = store.create('Lain');
    store.setMembers(other.id, visibleKeys: {folderB}, selected: {folderB});

    store.restoreGroup(deleted);
    expect(store.byId(g.id)?.name, 'G');
    expect(store.groupOf(folderA), g.id);
    expect(store.groupOf(folderB), other.id);
  });

  test('album virtual dihapus lalu diurungkan kembali ke grupnya', () {
    final store = make();
    final g = store.create('G');
    store.setMembers(g.id, visibleKeys: {valbum}, selected: {valbum});
    final membership = store.takeMember(valbum)!;
    expect(store.groupOf(valbum), isNull);
    store.restoreMember(valbum, membership);
    expect(store.groupOf(valbum), g.id);

    // Grup sudah dihapus → diabaikan.
    final again = store.takeMember(valbum)!;
    store.delete(g.id);
    store.restoreMember(valbum, again);
    expect(store.groupOf(valbum), isNull);
  });
}
