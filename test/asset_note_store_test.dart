import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/asset_note_store.dart';
import 'package:galliera/data/backup_codec.dart';
import 'package:galliera/data/local_db.dart';

void main() {
  group('AssetNoteStore CRUD, batas panjang, & guard vault (F13d-xmf)', () {
    test('tambah, ubah, hapus dengan string kosong, & restore (Urungkan)', () {
      final store = AssetNoteStore(LocalDb());
      addTearDown(store.dispose);

      expect(store.isEmpty, isTrue);
      expect(store.noteOf('a1'), isNull);

      store.setNote('a1', '  Resep nasi goreng kampung  ');
      expect(store.hasNote('a1'), isTrue);
      expect(store.noteOf('a1'), 'Resep nasi goreng kampung');
      expect(store.isEmpty, isFalse);

      // Ubah catatan.
      final prev = store.setNote('a1', 'Resep nasi goreng spesial');
      expect(prev?.note, 'Resep nasi goreng kampung');
      expect(store.noteOf('a1'), 'Resep nasi goreng spesial');

      // String kosong / spasi = hapus baris.
      final removedByBlank = store.setNote('a1', '    ');
      expect(removedByBlank?.note, 'Resep nasi goreng spesial');
      expect(store.hasNote('a1'), isFalse);

      // Restore (Urungkan).
      store.restoreNote(removedByBlank!);
      expect(store.noteOf('a1'), 'Resep nasi goreng spesial');

      // Delete eksplisit + restore.
      final deleted = store.deleteNote('a1');
      expect(deleted?.note, 'Resep nasi goreng spesial');
      expect(store.hasNote('a1'), isFalse);
      store.restoreNote(deleted!);
      expect(store.hasNote('a1'), isTrue);
    });

    test('normalizeNote memangkas panjang maksimum ke 1000 karakter', () {
      final over = 'a' * (kMaxAssetNoteLength + 150);
      final normalized = AssetNoteStore.normalizeNote('  $over  ');
      expect(normalized.length, kMaxAssetNoteLength);
    });

    test('guard Private Vault menolak penyimpanan catatan ke tabel publik', () {
      final store = AssetNoteStore(LocalDb());
      addTearDown(store.dispose);

      var notified = 0;
      store.addListener(() => notified++);

      final res = store.setNote(
        'vault_item_1',
        'PIN rahasia 1234',
        isPrivateVault: true,
      );
      expect(res, isNull);
      expect(store.hasNote('vault_item_1'), isFalse);
      expect(store.isEmpty, isTrue);
      expect(notified, 0);
    });
  });

  group('Pencarian Catatan & Pengecualian Sampah (F13d-xmf)', () {
    test('matchingAssetIds case-insensitive & mengecualikan trashedIds', () {
      final store = AssetNoteStore(LocalDb());
      addTearDown(store.dispose);

      store.setNote('p1', 'Liburan ke Bromo bersama keluarga');
      store.setNote('p2', 'Nota pembelian kamera');
      store.setNote('p3', 'Sunset di BROMO 2026');

      final hits = store.matchingAssetIds('bromo', excludeIds: const {'p3'});
      expect(hits, ['p1']);

      final allHits = store.matchingAssetIds('Bromo');
      expect(allHits.toSet(), {'p1', 'p3'});
    });

    test(
      'mergeSearchResultsWithNotes gabung tanpa duplikat & saring Sampah',
      () {
        final merged = mergeSearchResultsWithNotes<String>(
          nameMatches: const ['p1', 'p2', 'p_trash'],
          noteMatches: const ['p2', 'p3', 'p_trash'],
          idOf: (id) => id,
          trashedIds: const {'p_trash'},
        );
        expect(merged, ['p1', 'p2', 'p3']);
      },
    );
  });

  group('Backup JSON I1 round-trip & kompatibilitas mundur (F13d-xmf)', () {
    test('BackupPayload encode/decode mempertahankan assetNotes', () {
      const payload = BackupPayload(
        exportedAt: 1735400000000,
        assets: {
          'a1': BackupAssetKey(
            relPath: 'DCIM/Camera/',
            name: 'IMG_001.jpg',
            size: 123456,
            dateTaken: 1735000000000,
            hintId: 'a1',
          ),
        },
        favorites: [],
        tags: [],
        virtualAlbums: [],
        albumGroups: [],
        albumOrder: {},
        cinematicSegments: [],
        assetNotes: [
          BackupAssetNote(
            assetKey: 'a1',
            note: 'Struk garansi laptop',
            updatedAt: 1735400000000,
          ),
        ],
      );

      final decoded = BackupPayload.decode(payload.encode());
      expect(decoded.assetNotes.length, 1);
      expect(decoded.assetNotes.first.assetKey, 'a1');
      expect(decoded.assetNotes.first.note, 'Struk garansi laptop');
      expect(decoded.assetNotes.first.updatedAt, 1735400000000);
    });

    test('Backup JSON lama tanpa key assetNotes pulih bersih', () {
      final legacyJson = jsonEncode({
        'version': kBackupSchemaVersion,
        'app': 'galliera',
        'exportedAt': 1735000000000,
        'assets': <String, Object?>{},
        'favorites': <Object?>[],
        'tags': <Object?>[],
        'virtualAlbums': <Object?>[],
        'albumGroups': <Object?>[],
        'albumOrder': <String, Object?>{},
        'cinematicSegments': <Object?>[],
      });

      final decoded = BackupPayload.decode(legacyJson);
      expect(decoded.assetNotes, isEmpty);
    });
  });
}
