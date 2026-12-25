import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/local_db.dart';
import 'package:galliera/data/vault_crypto_helper.dart';
import 'package:galliera/data/vault_store.dart';
import 'package:sqflite/sqflite.dart';

class _FakeVaultDb extends LocalDb {
  _FakeVaultDb();

  final _db = _InMemoryVaultDatabase();

  @override
  Future<Database> get database async => _db;
}

class _InMemoryVaultDatabase implements Database {
  final Map<String, Map<String, Object?>> rows = {};

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    if (table != 'vault_items') return const [];
    final list = rows.values.toList()
      ..sort(
        (a, b) => ((b['added_at'] as int?) ?? 0).compareTo(
          (a['added_at'] as int?) ?? 0,
        ),
      );
    return list;
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    if (table == 'vault_items') {
      final id = values['id'] as String;
      rows[id] = Map<String, Object?>.from(values);
    }
    return 1;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    if (table == 'vault_items' && whereArgs != null && whereArgs.isNotEmpty) {
      return rows.remove(whereArgs.first) != null ? 1 : 0;
    }
    return 0;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Directory tempDir;
  late Directory vaultDir;
  late Directory cacheDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('galliera_vault_test_');
    vaultDir = Directory('${tempDir.path}${Platform.pathSeparator}vault')
      ..createSync(recursive: true);
    cacheDir = Directory('${tempDir.path}${Platform.pathSeparator}vault_tmp')
      ..createSync(recursive: true);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('VaultKeyManager & VaultCryptoHelper', () {
    test('validasi PIN hanya menerima 4–6 digit angka', () {
      expect(VaultKeyManager.isValidPin('1234'), isTrue);
      expect(VaultKeyManager.isValidPin('000000'), isTrue);
      expect(VaultKeyManager.isValidPin('123'), isFalse);
      expect(VaultKeyManager.isValidPin('1234567'), isFalse);
      expect(VaultKeyManager.isValidPin('12ab'), isFalse);
    });

    test(
      'setup, unwrap benar/salah, dan ganti PIN menjaga Master Key sama',
      () async {
        final metaFile = File(
          '${vaultDir.path}${Platform.pathSeparator}meta.json',
        );
        final km = VaultKeyManager(metaFile, iterations: 1000);

        final initialKey = await km.setupPin('2580');
        expect(initialKey.length, 32);
        final initialCopy = Uint8List.fromList(initialKey);

        // PIN salah wajib gagal.
        expect(await km.verifyAndUnwrapPin('0000'), isNull);

        // PIN benar menghasilkan Master Key identik.
        final unwrapped = await km.verifyAndUnwrapPin('2580');
        expect(unwrapped, equals(initialCopy));

        // Ganti PIN dengan PIN lama salah wajib ditolak.
        expect(await km.changePin(oldPin: '9999', newPin: '147258'), isFalse);

        // Ganti PIN sukses -> PIN lama ditolak, PIN baru membuka Master Key sama.
        expect(await km.changePin(oldPin: '2580', newPin: '147258'), isTrue);
        expect(await km.verifyAndUnwrapPin('2580'), isNull);
        final afterChange = await km.verifyAndUnwrapPin('147258');
        expect(afterChange, equals(initialCopy));
      },
    );

    test('unwrapMasterKey menolak tag MAC yang dimodifikasi', () {
      final masterKey = VaultCryptoHelper.randomBytes(32);
      final kek = VaultCryptoHelper.randomBytes(32);
      final nonce = VaultCryptoHelper.randomBytes(16);

      final wrapped = VaultCryptoHelper.wrapMasterKey(
        masterKey: masterKey,
        kek: kek,
        nonce16: nonce,
      );
      final tamperedMac = Uint8List.fromList(wrapped.macTag);
      tamperedMac[0] ^= 0x01;

      expect(
        VaultCryptoHelper.unwrapMasterKey(
          wrappedKey: wrapped.wrappedKey,
          macTag: tamperedMac,
          kek: kek,
          nonce16: nonce,
        ),
        isNull,
      );
    });
  });

  group('VaultStore', () {
    test('lock() menolkan Master Key dan membersihkan vault_tmp', () async {
      final db = _FakeVaultDb();
      final store = VaultStore(
        db,
        vaultDirOverride: vaultDir,
        tempDirOverride: cacheDir,
        keyIterations: 1000,
      );
      addTearDown(store.dispose);

      // Siapkan sisa file sementara di vault_tmp untuk uji cleanup startup.
      final staleFile = File(
        '${cacheDir.path}${Platform.pathSeparator}stale.jpg',
      )..writeAsBytesSync([1, 2, 3]);
      await store.load();
      expect(staleFile.existsSync(), isFalse);

      expect(await store.setupInitialPin('1234'), isTrue);
      expect(store.isConfigured, isTrue);
      expect(store.isUnlocked, isTrue);
      final liveKeyRef = store.debugMasterKey!;

      final activeTmp = File(
        '${cacheDir.path}${Platform.pathSeparator}view.mp4',
      )..writeAsBytesSync([9, 8, 7]);
      store.lock();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(store.isUnlocked, isFalse);
      expect(store.debugMasterKey, isNull);
      expect(liveKeyRef.every((b) => b == 0), isTrue);
      expect(activeTmp.existsSync(), isFalse);
    });

    test('simpan & hapus permanen metadata serta file .glv', () async {
      final db = _FakeVaultDb();
      final store = VaultStore(
        db,
        vaultDirOverride: vaultDir,
        tempDirOverride: cacheDir,
        keyIterations: 1000,
      );
      addTearDown(store.dispose);
      await store.load();

      final encFile = File('${vaultDir.path}${Platform.pathSeparator}it1.glv')
        ..writeAsBytesSync([1, 2, 3, 4]);
      final thumbFile = File(
        '${vaultDir.path}${Platform.pathSeparator}it1.thumb.glv',
      )..writeAsBytesSync([5, 6]);

      const item = VaultItem(
        id: 'it1',
        originalFilename: 'rahasia.jpg',
        originalRelPath: 'DCIM/Camera/',
        mimeType: 'image/jpeg',
        mediaType: VaultMediaType.image,
        width: 1080,
        height: 1920,
        durationMs: 0,
        fileSize: 4096,
        dateTakenMs: 1700000000000,
        encFileName: 'it1.glv',
        thumbEncName: 'it1.thumb.glv',
        addedAt: 1700000001000,
      );
      await store.insertItemForTest(item);
      expect(store.itemCount, 1);

      await store.deleteFromVaultPermanently([item]);
      expect(store.itemCount, 0);
      expect(encFile.existsSync(), isFalse);
      expect(thumbFile.existsSync(), isFalse);
    });
  });

  group('VaultStore.resolveRestoreRelativePath', () {
    test('path kosong jatuh ke folder aman sesuai jenis media', () {
      expect(
        VaultStore.resolveRestoreRelativePath(
          originalRelPath: '',
          isVideo: false,
        ),
        'DCIM/Galliera/',
      );
      expect(
        VaultStore.resolveRestoreRelativePath(
          originalRelPath: '   ',
          isVideo: true,
        ),
        'Movies/Galliera/',
      );
    });

    test(
      'path valid dinormalisasi tanpa leading slash & dengan trailing slash',
      () {
        expect(
          VaultStore.resolveRestoreRelativePath(
            originalRelPath: 'DCIM/Liburan',
            isVideo: false,
          ),
          'DCIM/Liburan/',
        );
        expect(
          VaultStore.resolveRestoreRelativePath(
            originalRelPath: '/Pictures/Keluarga',
            isVideo: false,
          ),
          'Pictures/Keluarga/',
        );
        expect(
          VaultStore.resolveRestoreRelativePath(
            originalRelPath: 'Movies/Klip/',
            isVideo: true,
          ),
          'Movies/Klip/',
        );
        expect(
          VaultStore.resolveRestoreRelativePath(
            originalRelPath: '/DCIM/Camera',
            isVideo: true,
          ),
          'DCIM/Camera/',
        );
      },
    );

    test('path di luar root Scoped Storage jatuh ke folder aman', () {
      expect(
        VaultStore.resolveRestoreRelativePath(
          originalRelPath: 'Download/Arsip/',
          isVideo: false,
        ),
        'DCIM/Galliera/',
      );
      expect(
        VaultStore.resolveRestoreRelativePath(
          originalRelPath: 'Pictures/VideoLama/',
          isVideo: true,
        ),
        'Movies/Galliera/',
      );
      expect(
        VaultStore.resolveRestoreRelativePath(
          originalRelPath: 'WhatsApp/Media/',
          isVideo: false,
        ),
        'DCIM/Galliera/',
      );
    });
  });
}
