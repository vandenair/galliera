import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

import 'package:galliera/data/backup_codec.dart';
import 'package:galliera/data/backup_saf.dart';
import 'package:galliera/data/local_db.dart';

class _RecordingDb implements Database {
  _RecordingDb({
    this.existingTables = const {},
    this.tableRows = const {},
    this.rawQueryRows = const {},
    this.failWhenSqlContains,
  });

  final Set<String> existingTables;
  final Map<String, List<Map<String, Object?>>> tableRows;
  final Map<String, List<Map<String, Object?>>> rawQueryRows;
  final String? failWhenSqlContains;

  final List<String> executedSql = [];

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    if (failWhenSqlContains != null && sql.contains(failWhenSqlContains!)) {
      throw StateError('Simulasi migrasi gagal pada: $failWhenSqlContains');
    }
    executedSql.add(sql);
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) async {
    if (sql.contains('sqlite_master')) {
      return [
        for (final t in existingTables) {'name': t},
      ];
    }
    for (final entry in rawQueryRows.entries) {
      if (sql.contains(entry.key)) return entry.value;
    }
    return const [];
  }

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
  }) async => tableRows[table] ?? const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSaf implements BackupSafBackend {
  _FakeSaf({this.fingerprints = const {}});

  final Map<String, MediaFingerprint> fingerprints;

  @override
  Future<bool> hasFolderAccess(String treeUri) async => true;

  @override
  Future<BackupFolderInfo?> pickFolder() async => null;

  @override
  Future<BackupReadFile?> pickAndReadBackup() async => null;

  @override
  Future<List<MediaFingerprint>> queryAllFingerprints() async =>
      fingerprints.values.toList();

  @override
  Future<Map<String, MediaFingerprint>> queryFingerprintsByIds(
    List<String> ids,
  ) async => {
    for (final id in ids)
      if (fingerprints.containsKey(id)) id: fingerprints[id]!,
  };

  @override
  Future<BackupWriteResult> writeBackup({
    required String treeUri,
    required String fileName,
    required String content,
    int maxVersions = 3,
  }) async => BackupWriteResult(ok: true, fileName: fileName, kept: 1);
}

Uint8List _makeSqliteHeaderBytes(int userVersion, {int totalLength = 128}) {
  final bytes = Uint8List(totalLength);
  const magic = 'SQLite format 3\x00';
  for (var i = 0; i < magic.length; i++) {
    bytes[i] = magic.codeUnitAt(i);
  }
  ByteData.sublistView(bytes).setInt32(60, userVersion, Endian.big);
  return bytes;
}

void main() {
  group('Audit skema & migrasi LocalDb (v1 -> v17)', () {
    test(
      'seluruh versi 1..LocalDb.version terdaftar berurutan tanpa celah',
      () {
        expect(LocalDb.version, 17);
        expect(LocalDb.migrationVersions, [
          1,
          2,
          3,
          4,
          5,
          6,
          7,
          8,
          9,
          10,
          11,
          12,
          13,
          14,
          15,
          16,
          17,
        ]);
      },
    );

    test(
      'seluruh DDL CREATE TABLE & CREATE INDEX memakai IF NOT EXISTS',
      () async {
        final db = _RecordingDb();
        await LocalDb.runMigrations(db, 0, LocalDb.version);

        expect(db.executedSql, isNotEmpty);
        final ddlStatements = [
          for (final sql in db.executedSql)
            sql.replaceAll(RegExp(r'\s+'), ' ').trim(),
        ];

        final createTables = [
          for (final sql in ddlStatements)
            if (sql.toUpperCase().contains('CREATE TABLE')) sql,
        ];
        final createIndexes = [
          for (final sql in ddlStatements)
            if (sql.toUpperCase().contains('CREATE INDEX')) sql,
        ];

        expect(createTables.length, 22);
        expect(createTables.any((s) => s.contains('asset_notes')), isTrue);
        for (final stmt in createTables) {
          expect(stmt.toUpperCase(), contains('CREATE TABLE IF NOT EXISTS'));
        }
        expect(createIndexes.length, 9);
        for (final stmt in createIndexes) {
          expect(stmt.toUpperCase(), contains('CREATE INDEX IF NOT EXISTS'));
        }
      },
    );

    test(
      'runMigrations berjalan bersih dari setiap versi awal 0..12 ke 13 & idempoten',
      () async {
        for (var from = 0; from < LocalDb.version; from++) {
          final db = _RecordingDb();
          await LocalDb.runMigrations(db, from, LocalDb.version);
          expect(db.executedSql, isNotEmpty);

          // Jalankan ulang migrasi yang sama (simulasi skema parsial / re-run).
          final countBefore = db.executedSql.length;
          await LocalDb.runMigrations(db, from, LocalDb.version);
          expect(db.executedSql.length, countBefore * 2);
          for (final sql in db.executedSql) {
            final norm = sql.replaceAll(RegExp(r'\s+'), ' ').toUpperCase();
            expect(norm.contains('IF NOT EXISTS'), isTrue);
          }
        }
      },
    );
  });

  group('Deteksi versi SQLite & backup file DB pra-migrasi', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('galliera_i2_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      'readSqliteUserVersion membaca v1, v5, v8 serta menolak file korup/kosong',
      () async {
        final missing = File('${tempDir.path}/tidak_ada.db');
        expect(await LocalDb.readSqliteUserVersion(missing), isNull);

        final shortFile = File('${tempDir.path}/pendek.db')
          ..writeAsBytesSync([1, 2, 3, 4]);
        expect(await LocalDb.readSqliteUserVersion(shortFile), isNull);

        final corruptFile = File('${tempDir.path}/korup.db')
          ..writeAsBytesSync(Uint8List(128));
        expect(await LocalDb.readSqliteUserVersion(corruptFile), isNull);

        for (final v in [1, 5, 8, 12, 13]) {
          final valid = File('${tempDir.path}/v$v.db')
            ..writeAsBytesSync(_makeSqliteHeaderBytes(v));
          expect(await LocalDb.readSqliteUserVersion(valid), v);
        }
      },
    );

    test(
      'vault_items (v13) sengaja DIKECUALIKAN dari ekspor JSON Backup I1',
      () async {
        final db = _RecordingDb(
          existingTables: {'favorites', 'vault_items'},
          tableRows: {
            'favorites': [
              {'asset_id': 'pub_1', 'added_at': 1000},
            ],
            'vault_items': [
              {
                'id': 'secret_1',
                'original_filename': 'rahasia_pribadi.jpg',
                'original_rel_path': 'DCIM/Camera/',
                'media_type': 1,
                'width': 1000,
                'height': 1000,
                'duration_ms': 0,
                'file_size': 50000,
                'date_taken_ms': 1000,
                'enc_file_name': 'secret_1.glv',
                'added_at': 1000,
              },
            ],
          },
        );
        final payload = await LocalDb.buildPreMigrationPayload(db);
        final encoded = payload.encode();
        expect(encoded, isNot(contains('rahasia_pribadi.jpg')));
        expect(encoded, isNot(contains('secret_1')));
        expect(encoded, isNot(contains('vault_items')));
        expect(payload.favorites.length, 1);
      },
    );

    test(
      'backupDatabaseFile menyalin .db + -wal/-shm & merotasi maks 3 versi',
      () async {
        final dbFile = File('${tempDir.path}/galliera.db')
          ..writeAsBytesSync(_makeSqliteHeaderBytes(5, totalLength: 256));
        final walFile = File('${dbFile.path}-wal')
          ..writeAsBytesSync([10, 20, 30]);
        final shmFile = File('${dbFile.path}-shm')..writeAsBytesSync([40, 50]);

        final created = <File>[];
        for (var i = 0; i < 4; i++) {
          final copied = await LocalDb.backupDatabaseFile(
            dbFile,
            fromVersion: 5,
            toVersion: 8,
          );
          expect(copied, isNotNull);
          created.add(copied!);
        }

        final backupDir = Directory(
          '${tempDir.path}${Platform.pathSeparator}${LocalDb.preMigrationBackupDirName}',
        );
        expect(backupDir.existsSync(), isTrue);

        final dbBackups = backupDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.db'))
            .toList();
        expect(dbBackups.length, 3);
        // File backup pertama harus sudah terhapus oleh rotasi maks 3 versi.
        expect(created.first.existsSync(), isFalse);
        expect(File('${created.first.path}-wal').existsSync(), isFalse);
        expect(File('${created.first.path}-shm').existsSync(), isFalse);

        // Backup terbaru utuh bersama sidecar WAL/SHM.
        final newest = created.last;
        expect(newest.existsSync(), isTrue);
        expect(newest.readAsBytesSync(), equals(dbFile.readAsBytesSync()));
        expect(
          File('${newest.path}-wal').readAsBytesSync(),
          equals(walFile.readAsBytesSync()),
        );
        expect(
          File('${newest.path}-shm').readAsBytesSync(),
          equals(shmFile.readAsBytesSync()),
        );
      },
    );

    test(
      'bila migrasi gagal, galliera.db asli dan backup pra-migrasi tetap utuh',
      () async {
        final originalBytes = _makeSqliteHeaderBytes(4, totalLength: 256);
        final dbFile = File('${tempDir.path}/galliera.db')
          ..writeAsBytesSync(originalBytes);

        final backup = await LocalDb.backupDatabaseFile(
          dbFile,
          fromVersion: 4,
          toVersion: 8,
        );
        expect(backup, isNotNull);

        final failingDb = _RecordingDb(failWhenSqlContains: 'clip_origins');
        await expectLater(
          LocalDb.runMigrations(failingDb, 4, 8),
          throwsStateError,
        );

        expect(dbFile.existsSync(), isTrue);
        expect(dbFile.readAsBytesSync(), equals(originalBytes));
        expect(backup!.existsSync(), isTrue);
        expect(backup.readAsBytesSync(), equals(originalBytes));
      },
    );
  });

  group('buildPreMigrationPayload untuk DB versi lama', () {
    test('aman membaca DB v1 yang baru memiliki tabel favorites', () async {
      final db = _RecordingDb(
        existingTables: const {'favorites'},
        tableRows: const {
          'favorites': [
            {'asset_id': '42', 'added_at': 1700000000000},
          ],
        },
      );
      final saf = _FakeSaf(
        fingerprints: const {
          '42': MediaFingerprint(
            id: '42',
            relPath: 'DCIM/Camera/',
            name: 'IMG_42.jpg',
            size: 1024,
            dateTaken: 1700000000000,
          ),
        },
      );

      final payload = await LocalDb.buildPreMigrationPayload(db, saf: saf);
      expect(payload.favorites.length, 1);
      expect(payload.favorites.single.assetKey, '42');
      expect(payload.assets['42']?.name, 'IMG_42.jpg');
      expect(payload.tags, isEmpty);
      expect(payload.virtualAlbums, isEmpty);
      expect(payload.albumGroups, isEmpty);
      expect(payload.albumOrder, isEmpty);
      expect(payload.cinematicSegments, isEmpty);
      expect(payload.colorPresets, isEmpty);

      final decoded = BackupPayload.decode(payload.encode());
      expect(decoded.favorites.single.assetKey, '42');
      expect(decoded.colorPresets, isEmpty);
    });

    test('membaca tabel color_presets pada skema v12', () async {
      final db = _RecordingDb(
        existingTables: const {'color_presets'},
        tableRows: const {
          'color_presets': [
            {
              'id': 123,
              'name': 'Senja',
              'filter_id': 'hangat',
              'filter_intensity': 0.8,
              'brightness': 10.0,
              'contrast': 15.0,
              'saturation': -5.0,
              'warmth': 20.0,
              'created_at': 1700000000000,
              'updated_at': 1700000001000,
            },
          ],
        },
      );

      final payload = await LocalDb.buildPreMigrationPayload(db);
      expect(payload.colorPresets.length, 1);
      expect(payload.colorPresets.single.name, 'Senja');
      expect(payload.colorPresets.single.filterId, 'hangat');
      expect(payload.colorPresets.single.warmth, 20.0);
    });

    test('membaca tabel album_covers pada skema v14', () async {
      final db = _RecordingDb(
        existingTables: const {'album_covers'},
        tableRows: const {
          'album_covers': [
            {
              'album_key': 'valbum:500',
              'asset_id': '777',
              'updated_at': 1700000002000,
            },
          ],
        },
      );

      final payload = await LocalDb.buildPreMigrationPayload(db);
      expect(payload.albumCovers.length, 1);
      expect(payload.albumCovers.single.albumKey, 'valbum:500');
      expect(payload.albumCovers.single.assetKey, '777');
      expect(payload.assets.containsKey('777'), isTrue);
    });

    test('membaca tabel album_marathon_prefs pada skema v15', () async {
      final db = _RecordingDb(
        existingTables: const {'album_marathon_prefs'},
        tableRows: const {
          'album_marathon_prefs': [
            {
              'album_key': 'valbum:500',
              'intro_skip_enabled': 1,
              'intro_duration_ms': 85000,
              'use_mkv_chapters': 1,
              'preferred_audio_lang': 'ja',
              'preferred_sub_lang': 'id',
              'updated_at': 1700000003000,
            },
          ],
        },
      );

      final payload = await LocalDb.buildPreMigrationPayload(db);
      expect(payload.albumMarathonPrefs.length, 1);
      final pref = payload.albumMarathonPrefs.single;
      expect(pref.albumKey, 'valbum:500');
      expect(pref.introSkipEnabled, isTrue);
      expect(pref.introDurationMs, 85000);
      expect(pref.useMkvChapters, isTrue);
      expect(pref.preferredAudioLang, 'ja');
      expect(pref.preferredSubLang, 'id');
    });

    test('membaca tabel episode_intros pada skema v16', () async {
      final db = _RecordingDb(
        existingTables: const {'episode_intros'},
        tableRows: const {
          'episode_intros': [
            {
              'asset_id': '888',
              'start_ms': 62000,
              'end_ms': 152000,
              'confidence': 0.91,
              'updated_at': 1700000004000,
            },
          ],
        },
      );

      final payload = await LocalDb.buildPreMigrationPayload(db);
      expect(payload.episodeIntros.length, 1);
      final intro = payload.episodeIntros.single;
      expect(intro.assetKey, '888');
      expect(intro.startMs, 62000);
      expect(intro.endMs, 152000);
      expect(intro.confidence, closeTo(0.91, 0.001));
      expect(payload.assets.containsKey('888'), isTrue);
    });

    test('membaca tabel album_covers pada skema v14', () async {
      final db = _RecordingDb(
        existingTables: const {'album_covers'},
        tableRows: const {
          'album_covers': [
            {
              'album_key': 'valbum:500',
              'asset_id': '777',
              'updated_at': 1700000002000,
            },
          ],
        },
      );

      final payload = await LocalDb.buildPreMigrationPayload(db);
      expect(payload.albumCovers.length, 1);
      expect(payload.albumCovers.single.albumKey, 'valbum:500');
      expect(payload.albumCovers.single.assetKey, '777');
      expect(payload.assets.containsKey('777'), isTrue);
    });

    test('membaca tabel album_marathon_prefs pada skema v15', () async {
      final db = _RecordingDb(
        existingTables: const {'album_marathon_prefs'},
        tableRows: const {
          'album_marathon_prefs': [
            {
              'album_key': 'valbum:500',
              'intro_skip_enabled': 1,
              'intro_duration_ms': 85000,
              'use_mkv_chapters': 1,
              'preferred_audio_lang': 'ja',
              'preferred_sub_lang': 'id',
              'updated_at': 1700000003000,
            },
          ],
        },
      );

      final payload = await LocalDb.buildPreMigrationPayload(db);
      expect(payload.albumMarathonPrefs.length, 1);
      final pref = payload.albumMarathonPrefs.single;
      expect(pref.albumKey, 'valbum:500');
      expect(pref.introSkipEnabled, isTrue);
      expect(pref.introDurationMs, 85000);
      expect(pref.useMkvChapters, isTrue);
      expect(pref.preferredAudioLang, 'ja');
      expect(pref.preferredSubLang, 'id');
    });

    test('membaca tabel episode_intros pada skema v16', () async {
      final db = _RecordingDb(
        existingTables: const {'episode_intros'},
        tableRows: const {
          'episode_intros': [
            {
              'asset_id': '888',
              'start_ms': 62000,
              'end_ms': 152000,
              'confidence': 0.91,
              'updated_at': 1700000004000,
            },
          ],
        },
      );

      final payload = await LocalDb.buildPreMigrationPayload(db);
      expect(payload.episodeIntros.length, 1);
      final intro = payload.episodeIntros.single;
      expect(intro.assetKey, '888');
      expect(intro.startMs, 62000);
      expect(intro.endMs, 152000);
      expect(intro.confidence, closeTo(0.91, 0.001));
      expect(payload.assets.containsKey('888'), isTrue);
    });

    test('membaca seluruh tabel kurasi lokal pada skema v8', () async {
      final db = _RecordingDb(
        existingTables: const {
          'favorites',
          'tags',
          'asset_tags',
          'valbums',
          'valbum_items',
          'album_groups',
          'album_group_members',
          'album_order',
          'cinematic_segments',
        },
        tableRows: const {
          'favorites': [
            {'asset_id': '10', 'added_at': 100},
          ],
          'valbums': [
            {'id': 500, 'name': 'Mentahan', 'created_at': 200},
          ],
          'valbum_items': [
            {'album_id': 500, 'asset_id': '20', 'added_at': 210},
          ],
          'album_groups': [
            {'id': 600, 'name': 'Grup', 'created_at': 300},
          ],
          'album_group_members': [
            {'member_key': 'valbum:500', 'group_id': 600, 'added_at': 310},
          ],
          'album_order': [
            {'item_key': 'group:600', 'position': 0},
          ],
          'cinematic_segments': [
            {
              'asset_id': '20',
              'start_ms': 1000,
              'end_ms': 5000,
              'bar_pct': 0.10,
              'transition_ms': 500,
            },
          ],
        },
        rawQueryRows: const {
          'FROM asset_tags': [
            {'asset_id': '10', 'name': 'vlog'},
          ],
        },
      );

      final payload = await LocalDb.buildPreMigrationPayload(db);
      expect(payload.favorites.single.assetKey, '10');
      expect(payload.tags.single.name, 'vlog');
      expect(payload.virtualAlbums.single.items.single.assetKey, '20');
      expect(payload.albumGroups.single.members.single.memberKey, 'valbum:500');
      expect(payload.albumOrder['group:600'], 0);
      expect(payload.cinematicSegments.single.startMs, 1000);
    });
  });
}
