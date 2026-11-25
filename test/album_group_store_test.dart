import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/album_group_store.dart';
import 'package:galliera/data/local_db.dart';

void main() {
  // DB dibuka lazy di antrean tulis; di tes kegagalan tulis hanya dicatat,
  // jadi yang diuji keadaan memori.
  AlbumGroupStore make() => AlbumGroupStore(LocalDb());

  final folderA = AlbumGroupStore.folderKey('111');
  final folderB = AlbumGroupStore.folderKey('222');
  final folderC = AlbumGroupStore.folderKey('333');
  final valbum = AlbumGroupStore.virtualAlbumKey(5);
  final valbum2 = AlbumGroupStore.virtualAlbumKey(6);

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
      visibleKeys: {folderA, folderB, folderC},
      selected: {folderA, folderC},
    );
    expect(store.groupOf(folderA), g.id);
    expect(store.groupOf(folderC), g.id);
    expect(store.groupOf(folderB), isNull);

    // folderA tidak tampil (folder hilang) → tetap anggota.
    store.setMembers(g.id, visibleKeys: {folderB, folderC}, selected: {folderB});
    expect(store.keysOf(g.id), {folderA, folderB});
  });

  test('grup homogen (R2): tidak boleh mencampur album asli dan virtual', () {
    final store = make();
    final g = store.create('G');
    store.setMembers(
      g.id,
      visibleKeys: {folderA, valbum, valbum2},
      selected: {folderA, valbum},
    );
    expect(store.kindOfGroup(g.id), AlbumGroupKind.folder);
    expect(store.groupOf(folderA), g.id);
    expect(store.groupOf(valbum), isNull);

    // Kosongkan grup → bebas ganti ke album virtual.
    store.setMembers(g.id, visibleKeys: {folderA, valbum, valbum2}, selected: {});
    expect(store.kindOfGroup(g.id), isNull);
    store.setMembers(
      g.id,
      visibleKeys: {folderA, valbum, valbum2},
      selected: {valbum, valbum2},
    );
    expect(store.kindOfGroup(g.id), AlbumGroupKind.virtual);
    expect(store.keysOf(g.id), {valbum, valbum2});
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

  group('urutan manual', () {
    String id(String s) => s;

    test('belum diurutkan → urutan bawaan; item baru di depan', () {
      final store = make();
      expect(store.sortByPosition(['a', 'b', 'c'], id), ['a', 'b', 'c']);
      store.reorder(['c', 'a', 'b']);
      expect(store.sortByPosition(['a', 'b', 'c'], id), ['c', 'a', 'b']);
      // 'x' baru (tanpa posisi) → paling depan.
      expect(store.sortByPosition(['x', 'a', 'b', 'c'], id), [
        'x',
        'c',
        'a',
        'b',
      ]);
    });

    test('pindah grup → posisi dihapus (tampil di depan daftar baru)', () {
      final store = make();
      final g = store.create('G');
      store.reorder([folderB, folderA, AlbumGroupStore.groupKey(g.id)]);
      store.setMembers(g.id, visibleKeys: {folderA}, selected: {folderA});
      expect(store.positionOf(folderA), isNull);
      expect(store.positionOf(folderB), 0);
    });

    test('hapus grup + Urungkan mengembalikan posisi grup & anggota', () {
      final store = make();
      final g = store.create('G');
      final gk = AlbumGroupStore.groupKey(g.id);
      store.setMembers(
        g.id,
        visibleKeys: {folderA, folderB},
        selected: {folderA, folderB},
      );
      store.reorder([folderB, folderA]); // isi grup
      store.reorder([valbum, gk]); // "Album saya"
      final deleted = store.delete(g.id)!;
      expect(store.positionOf(gk), isNull);
      expect(store.positionOf(folderA), isNull);
      expect(store.positionOf(valbum), 0);

      store.restoreGroup(deleted);
      expect(store.positionOf(gk), 1);
      expect(store.positionOf(folderB), 0);
      expect(store.positionOf(folderA), 1);
    });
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
