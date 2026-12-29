import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'backup_codec.dart';
import 'backup_saf.dart';
import 'cinematic_store.dart';

/// Database lokal Galliera (`galliera.db`).
///
/// Semua data tambahan (favorit, tag, album virtual, grup, urutan album, asal
/// klip, segmen sinematik) terikat ke `AssetEntity.id`. Skema dinaikkan per
/// versi lewat [_migrations]: tambah entri baru + naikkan [version], jangan
/// mengubah migrasi lama selain menjaga idempotensinya (`IF NOT EXISTS`).
class LocalDb {
  LocalDb({BackupSafBackend saf = const MethodChannelBackupSaf()}) : _saf = saf;

  static const fileName = 'galliera.db';
  static const version = 17;

  static const preMigrationBackupDirName = 'pre_migration_backups';
  static const maxPreMigrationBackups = 3;
  static const _prefSafFolderUri = 'backup_saf_tree_uri_v1';
  static const _sqliteHeaderMagic = <int>[
    0x53, 0x51, 0x4c, 0x69, 0x74, 0x65, 0x20, 0x66, // "SQLite f"
    0x6f, 0x72, 0x6d, 0x61, 0x74, 0x20, 0x33, 0x00, // "ormat 3\0"
  ];

  final BackupSafBackend _saf;

  /// Lokasi file cadangan `.db` terakhir yang dibuat tepat sebelum migrasi.
  String? lastPreMigrationBackupPath;

  /// Error terakhir bila pembukaan/migrasi DB gagal.
  Object? lastMigrationError;

  /// Migrasi ke versi N (kunci = versi tujuan).
  /// Seluruh DDL memakai `IF NOT EXISTS` agar aman dari skema parsial.
  static final Map<int, Future<void> Function(Database db)> _migrations = {
    1: (db) => db.execute('''
      CREATE TABLE IF NOT EXISTS favorites(
        asset_id TEXT PRIMARY KEY,
        added_at INTEGER NOT NULL
      )
    '''),
    // IF NOT EXISTS: migrasi yang terputus (mis. hot restart / crash saat
    // DB dibuka) bisa meninggalkan tabel tanpa versi naik; tanpa ini DB
    // gagal dibuka dan favorit tampak hilang.
    2: (db) async {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS tags(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE,
          created_at INTEGER NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS asset_tags(
          asset_id TEXT NOT NULL,
          tag_id INTEGER NOT NULL,
          PRIMARY KEY(asset_id, tag_id)
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_asset_tags_tag ON asset_tags(tag_id)',
      );
    },
    // Album virtual (3b). id dibuat aplikasi (ms epoch) agar UI tidak
    // menunggu DB saat album dibuat.
    3: (db) async {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS valbums(
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          created_at INTEGER NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS valbum_items(
          album_id INTEGER NOT NULL,
          asset_id TEXT NOT NULL,
          added_at INTEGER NOT NULL,
          PRIMARY KEY(album_id, asset_id)
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_valbum_items_asset '
        'ON valbum_items(asset_id)',
      );
    },
    // Grup album (3c). member_key = 'folder:<bucket id>' atau
    // 'valbum:<id>'; PRIMARY KEY menjamin satu album hanya di satu grup.
    4: (db) async {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS album_groups(
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          created_at INTEGER NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS album_group_members(
          member_key TEXT PRIMARY KEY,
          group_id INTEGER NOT NULL,
          added_at INTEGER NOT NULL
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_group_members_group '
        'ON album_group_members(group_id)',
      );
    },
    // Urutan manual "Album saya" & isi grup (3d). item_key = member key
    // album atau 'group:<id>'; tiap daftar diurutkan menurut position.
    5: (db) => db.execute('''
      CREATE TABLE IF NOT EXISTS album_order(
        item_key TEXT PRIMARY KEY,
        position INTEGER NOT NULL
      )
    '''),
    // Asal klip (5b): klip buatan Galliera → video asal paling awal +
    // tanggalnya, untuk ikon gunting & urutan di album virtual.
    6: (db) => db.execute('''
      CREATE TABLE IF NOT EXISTS clip_origins(
        clip_id TEXT PRIMARY KEY,
        source_id TEXT NOT NULL,
        source_date INTEGER NOT NULL,
        created_at INTEGER NOT NULL
      )
    '''),
    // Cadangan file asli sebelum "Timpa asli" (5a): disimpan 30 hari.
    7: (db) => db.execute('''
      CREATE TABLE IF NOT EXISTS original_backups(
        asset_id TEXT PRIMARY KEY,
        path TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    '''),
    // Segmen Mode Sinematik otomatis per video (Fase 6a).
    8: (db) async {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS cinematic_segments(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          asset_id TEXT NOT NULL,
          start_ms INTEGER NOT NULL,
          end_ms INTEGER NOT NULL,
          bar_pct REAL NOT NULL,
          transition_ms INTEGER NOT NULL
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_cinematic_segments_asset '
        'ON cinematic_segments(asset_id)',
      );
    },
    // Keranjang klip (Fase 7): daftar potongan lintas video + urutan posisi.
    9: (db) async {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS clip_basket(
          id INTEGER PRIMARY KEY,
          source_asset_id TEXT NOT NULL,
          start_ms INTEGER NOT NULL,
          end_ms INTEGER NOT NULL,
          position INTEGER NOT NULL,
          created_at INTEGER NOT NULL
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_clip_basket_pos '
        'ON clip_basket(position)',
      );
    },
    // Maraton album (Fase 8): progres tonton video >= 3 menit & urutan per album.
    10: (db) async {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS watch_progress(
          asset_id TEXT PRIMARY KEY,
          position_ms INTEGER NOT NULL,
          duration_ms INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_watch_progress_updated '
        'ON watch_progress(updated_at DESC)',
      );
      await db.execute('''
        CREATE TABLE IF NOT EXISTS album_sort_prefs(
          album_key TEXT PRIMARY KEY,
          mode TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS album_item_order(
          album_key TEXT NOT NULL,
          asset_id TEXT NOT NULL,
          position INTEGER NOT NULL,
          PRIMARY KEY(album_key, asset_id)
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_album_item_order_album '
        'ON album_item_order(album_key)',
      );
    },
    // Cache metadata indeks grid (Selipan 1B): agar cold start langsung
    // menampilkan foto/video terbaru tanpa menunggu kueri penuh MediaStore.
    11: (db) async {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS media_cache(
          asset_id TEXT PRIMARY KEY,
          type_int INTEGER NOT NULL,
          title TEXT,
          width INTEGER NOT NULL,
          height INTEGER NOT NULL,
          duration INTEGER NOT NULL,
          orientation INTEGER NOT NULL,
          create_dt INTEGER NOT NULL,
          modified_dt INTEGER NOT NULL,
          mime_type TEXT,
          position INTEGER NOT NULL
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_media_cache_pos '
        'ON media_cache(position)',
      );
    },
    // Preset warna kustom (F9d-xmf): disinkronkan antara Editor Foto (5a) dan
    // Pemutar Video (F9b-gvf) serta ikut cadangan JSON I1.
    12: (db) async {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS color_presets(
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL COLLATE NOCASE UNIQUE,
          filter_id TEXT NOT NULL,
          filter_intensity REAL NOT NULL,
          brightness REAL NOT NULL,
          contrast REAL NOT NULL,
          saturation REAL NOT NULL,
          warmth REAL NOT NULL,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
    },
    // Brankas Pribadi (F10a-lib): metadata media terenkripsi GLV1 di folder
    // privat aplikasi. Sengaja DIKECUALIKAN dari ekspor JSON polos Backup I1.
    13: (db) async {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS vault_items(
          id TEXT PRIMARY KEY,
          original_filename TEXT NOT NULL,
          original_rel_path TEXT NOT NULL,
          mime_type TEXT,
          media_type INTEGER NOT NULL,
          width INTEGER NOT NULL,
          height INTEGER NOT NULL,
          duration_ms INTEGER NOT NULL,
          file_size INTEGER NOT NULL,
          date_taken_ms INTEGER NOT NULL,
          enc_file_name TEXT NOT NULL,
          thumb_enc_name TEXT,
          added_at INTEGER NOT NULL
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_vault_items_added '
        'ON vault_items(added_at DESC)',
      );
    },
    // Sampul album kustom (pilih thumbnail dari foto/video di dalam album)
    // serta ikut cadangan JSON I1.
    14: (db) => db.execute('''
      CREATE TABLE IF NOT EXISTS album_covers(
        album_key TEXT PRIMARY KEY,
        asset_id TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    '''),
    // Pengaturan maraton per album (`F11b-lib`): Lewati Intro hybrid &
    // preferensi bahasa audio/subtitle. Ikut cadangan JSON I1.
    15: (db) => db.execute('''
      CREATE TABLE IF NOT EXISTS album_marathon_prefs(
        album_key TEXT PRIMARY KEY,
        intro_skip_enabled INTEGER NOT NULL DEFAULT 0,
        intro_duration_ms INTEGER NOT NULL DEFAULT 90000,
        use_mkv_chapters INTEGER NOT NULL DEFAULT 1,
        preferred_audio_lang TEXT,
        preferred_sub_lang TEXT,
        updated_at INTEGER NOT NULL
      )
    '''),
    // Hasil deteksi intro otomatis lintas episode (audio correlation Rust).
    // Ikut cadangan JSON I1.
    16: (db) => db.execute('''
      CREATE TABLE IF NOT EXISTS episode_intros(
        asset_id TEXT PRIMARY KEY,
        start_ms INTEGER NOT NULL,
        end_ms INTEGER NOT NULL,
        confidence REAL NOT NULL,
        updated_at INTEGER NOT NULL
      )
    '''),
    // Catatan teks lokal per media (`F13d-xmf`). Ikut cadangan JSON I1;
    // media Private Vault dikecualikan di level aplikasi.
    17: (db) => db.execute('''
      CREATE TABLE IF NOT EXISTS asset_notes(
        asset_id TEXT PRIMARY KEY,
        note TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    '''),
  };

  /// Daftar nomor versi migrasi yang terdaftar (untuk audit & pengujian).
  @visibleForTesting
  static List<int> get migrationVersions => _migrations.keys.toList()..sort();

  Future<Database>? _opening;

  /// Dibuka sekali (lazy); pemanggil berikutnya memakai koneksi yang sama.
  Future<Database> get database => _opening ??= _open();

  Future<Database> _open() async {
    final dir = await getDatabasesPath();
    final dbPath = '$dir/$fileName';
    final dbFile = File(dbPath);

    // Salin file galliera.db (+ WAL/SHM) sebelum migrasi naik versi agar data
    // asli tetap aman bila upgrade gagal atau terhenti di tengah jalan.
    try {
      final storedVersion = await readSqliteUserVersion(dbFile);
      if (storedVersion != null &&
          storedVersion > 0 &&
          storedVersion < version) {
        final backup = await backupDatabaseFile(
          dbFile,
          fromVersion: storedVersion,
          toVersion: version,
        );
        lastPreMigrationBackupPath = backup?.path;
      }
    } catch (e) {
      debugPrint('Backup file DB pra-migrasi gagal: $e');
    }

    try {
      final db = await openDatabase(
        dbPath,
        version: version,
        onCreate: (db, to) => runMigrations(db, 0, to),
        onUpgrade: (db, from, to) async {
          await _tryExportPreMigrationJson(db, from, to);
          await runMigrations(db, from, to);
        },
      );
      lastMigrationError = null;
      return db;
    } catch (e) {
      // Jangan pernah menghapus atau menimpa galliera.db saat migrasi gagal;
      // sqflite otomatis rollback transaksi DDL onUpgrade ke versi lama.
      lastMigrationError = e;
      _opening = null;
      debugPrint('Migrasi DB gagal, file DB asli dipertahankan: $e');
      rethrow;
    }
  }

  /// Jalankan seluruh langkah migrasi dari [from] (eksklusif) ke [to] (inklusif).
  @visibleForTesting
  static Future<void> runMigrations(Database db, int from, int to) async {
    for (var v = from + 1; v <= to; v++) {
      final step = _migrations[v];
      if (step == null) {
        throw StateError('Migrasi DB versi $v tidak ditemukan');
      }
      await step(db);
    }
  }

  /// Baca `PRAGMA user_version` langsung dari header SQLite (offset 60..63)
  /// sebelum membuka file dengan `sqflite`. Mengembalikan `null` jika file
  /// tidak ada, terlalu pendek, atau bukan file SQLite valid.
  @visibleForTesting
  static Future<int?> readSqliteUserVersion(File dbFile) async {
    try {
      if (!await dbFile.exists()) return null;
      final raf = await dbFile.open();
      try {
        final length = await raf.length();
        if (length < 64) return null;
        final header = await raf.read(64);
        if (header.length < 64) return null;
        for (var i = 0; i < _sqliteHeaderMagic.length; i++) {
          if (header[i] != _sqliteHeaderMagic[i]) return null;
        }
        return ByteData.sublistView(header).getInt32(60, Endian.big);
      } finally {
        await raf.close();
      }
    } catch (e) {
      debugPrint('Baca header SQLite gagal: $e');
      return null;
    }
  }

  /// Salin file `galliera.db` (beserta `-wal` dan `-shm` bila ada) ke folder
  /// cadangan pra-migrasi dengan rotasi maks [maxBackups] versi terbaru.
  @visibleForTesting
  static Future<File?> backupDatabaseFile(
    File dbFile, {
    required int fromVersion,
    required int toVersion,
    Directory? backupDir,
    int maxBackups = maxPreMigrationBackups,
  }) async {
    if (!await dbFile.exists()) return null;
    final dir =
        backupDir ??
        Directory(
          '${dbFile.parent.path}${Platform.pathSeparator}'
          '$preMigrationBackupDirName',
        );
    await dir.create(recursive: true);

    final stamp = DateTime.now().microsecondsSinceEpoch;
    var baseName = 'galliera_v${fromVersion}_to_v${toVersion}_$stamp';
    var target = File('${dir.path}${Platform.pathSeparator}$baseName.db');
    var suffix = 1;
    while (await target.exists()) {
      baseName = 'galliera_v${fromVersion}_to_v${toVersion}_${stamp}_$suffix';
      target = File('${dir.path}${Platform.pathSeparator}$baseName.db');
      suffix++;
    }

    await dbFile.copy(target.path);
    for (final ext in const ['-wal', '-shm']) {
      final sidecar = File('${dbFile.path}$ext');
      if (await sidecar.exists()) {
        await sidecar.copy('${target.path}$ext');
      }
    }

    await _prunePreMigrationBackups(dir, maxBackups.clamp(1, 20));
    return target;
  }

  static Future<void> _prunePreMigrationBackups(
    Directory dir,
    int maxBackups,
  ) async {
    final entries = <({File file, int stamp})>[];
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.lastOrNull ?? '';
      if (!name.startsWith('galliera_v') || !name.endsWith('.db')) continue;
      entries.add((file: entity, stamp: _extractBackupStamp(entity, name)));
    }
    entries.sort((a, b) {
      final byStamp = b.stamp.compareTo(a.stamp);
      return byStamp != 0 ? byStamp : b.file.path.compareTo(a.file.path);
    });
    if (entries.length <= maxBackups) return;
    for (final old in entries.skip(maxBackups)) {
      for (final suffix in const ['', '-wal', '-shm']) {
        final f = File('${old.file.path}$suffix');
        if (await f.exists()) {
          await f.delete();
        }
      }
    }
  }

  static int _extractBackupStamp(File file, String name) {
    final match = RegExp(r'_(\d+)(?:_(\d+))?\.db$').firstMatch(name);
    if (match != null) {
      final primary = int.tryParse(match.group(1)!) ?? 0;
      return primary;
    }
    return file.statSync().modified.microsecondsSinceEpoch;
  }

  /// Snapshot JSON kurasi lokal dari tabel yang sudah ada di [db], aman
  /// dipanggil dari skema versi lama mana pun (`v1`..`version`).
  @visibleForTesting
  static Future<BackupPayload> buildPreMigrationPayload(
    Database db, {
    BackupSafBackend? saf,
  }) async {
    final masterRows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    final tables = <String>{
      for (final row in masterRows)
        if (row['name'] is String) row['name'] as String,
    };

    final favorites = <BackupFavorite>[];
    final assetIds = <String>{};
    if (tables.contains('favorites')) {
      final rows = await db.query('favorites');
      for (final row in rows) {
        final id = row['asset_id'] as String?;
        if (id == null || id.isEmpty) continue;
        assetIds.add(id);
        favorites.add(
          BackupFavorite(
            assetKey: id,
            addedAt: (row['added_at'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    }
    favorites.sort((a, b) => a.assetKey.compareTo(b.assetKey));

    final tags = <BackupTag>[];
    if (tables.contains('tags') && tables.contains('asset_tags')) {
      final rows = await db.rawQuery(
        'SELECT at.asset_id, t.name FROM asset_tags at '
        'JOIN tags t ON t.id = at.tag_id',
      );
      final byTag = <String, Set<String>>{};
      for (final row in rows) {
        final assetId = row['asset_id'] as String?;
        final name = row['name'] as String?;
        if (assetId == null || name == null) continue;
        assetIds.add(assetId);
        (byTag[name] ??= {}).add(assetId);
      }
      final names = byTag.keys.toList()..sort();
      for (final name in names) {
        tags.add(BackupTag(name: name, assets: byTag[name]!.toList()..sort()));
      }
    }

    final virtualAlbums = <BackupVirtualAlbum>[];
    if (tables.contains('valbums')) {
      final albumRows = await db.query('valbums');
      final itemsByAlbum = <int, List<BackupVirtualAlbumItem>>{};
      if (tables.contains('valbum_items')) {
        final itemRows = await db.query('valbum_items');
        for (final row in itemRows) {
          final albumId = (row['album_id'] as num?)?.toInt();
          final assetId = row['asset_id'] as String?;
          if (albumId == null || assetId == null) continue;
          assetIds.add(assetId);
          (itemsByAlbum[albumId] ??= []).add(
            BackupVirtualAlbumItem(
              assetKey: assetId,
              addedAt: (row['added_at'] as num?)?.toInt() ?? 0,
            ),
          );
        }
      }
      for (final row in albumRows) {
        final id = (row['id'] as num?)?.toInt();
        final name = row['name'] as String?;
        if (id == null || name == null) continue;
        final items = itemsByAlbum[id] ?? <BackupVirtualAlbumItem>[]
          ..sort((a, b) => a.assetKey.compareTo(b.assetKey));
        virtualAlbums.add(
          BackupVirtualAlbum(
            id: id,
            name: name,
            createdAt: (row['created_at'] as num?)?.toInt() ?? 0,
            items: items,
          ),
        );
      }
      virtualAlbums.sort((a, b) => a.id.compareTo(b.id));
    }

    final albumGroups = <BackupAlbumGroup>[];
    if (tables.contains('album_groups')) {
      final groupRows = await db.query('album_groups');
      final membersByGroup = <int, List<BackupGroupMember>>{};
      if (tables.contains('album_group_members')) {
        final memberRows = await db.query('album_group_members');
        for (final row in memberRows) {
          final groupId = (row['group_id'] as num?)?.toInt();
          final memberKey = row['member_key'] as String?;
          if (groupId == null || memberKey == null) continue;
          (membersByGroup[groupId] ??= []).add(
            BackupGroupMember(
              memberKey: memberKey,
              addedAt: (row['added_at'] as num?)?.toInt() ?? 0,
            ),
          );
        }
      }
      for (final row in groupRows) {
        final id = (row['id'] as num?)?.toInt();
        final name = row['name'] as String?;
        if (id == null || name == null) continue;
        final members = membersByGroup[id] ?? <BackupGroupMember>[]
          ..sort((a, b) => a.memberKey.compareTo(b.memberKey));
        albumGroups.add(
          BackupAlbumGroup(
            id: id,
            name: name,
            createdAt: (row['created_at'] as num?)?.toInt() ?? 0,
            members: members,
          ),
        );
      }
      albumGroups.sort((a, b) => a.id.compareTo(b.id));
    }

    final albumOrder = <String, int>{};
    if (tables.contains('album_order')) {
      final orderRows = await db.query('album_order');
      for (final row in orderRows) {
        final key = row['item_key'] as String?;
        final pos = (row['position'] as num?)?.toInt();
        if (key != null && pos != null) albumOrder[key] = pos;
      }
    }

    final cinematicSegments = <BackupCinematicSegment>[];
    if (tables.contains('cinematic_segments')) {
      final segRows = await db.query(
        'cinematic_segments',
        orderBy: 'asset_id ASC, start_ms ASC',
      );
      for (final row in segRows) {
        final assetId = row['asset_id'] as String?;
        if (assetId == null) continue;
        assetIds.add(assetId);
        cinematicSegments.add(
          BackupCinematicSegment(
            assetKey: assetId,
            startMs: (row['start_ms'] as num?)?.toInt() ?? 0,
            endMs: (row['end_ms'] as num?)?.toInt() ?? 0,
            barPct: (row['bar_pct'] as num?)?.toDouble() ?? kCinematicBarPct,
            transitionMs:
                (row['transition_ms'] as num?)?.toInt() ??
                kCinematicTransitionMs,
          ),
        );
      }
    }

    final colorPresets = <BackupColorPreset>[];
    if (tables.contains('color_presets')) {
      final presetRows = await db.query('color_presets', orderBy: 'id ASC');
      for (final row in presetRows) {
        final id = (row['id'] as num?)?.toInt();
        final name = row['name'] as String?;
        if (id == null || name == null || name.trim().isEmpty) continue;
        colorPresets.add(
          BackupColorPreset(
            id: id,
            name: name.trim(),
            filterId: (row['filter_id'] as String?) ?? 'asli',
            filterIntensity:
                (row['filter_intensity'] as num?)?.toDouble() ?? 1.0,
            brightness: (row['brightness'] as num?)?.toDouble() ?? 0.0,
            contrast: (row['contrast'] as num?)?.toDouble() ?? 0.0,
            saturation: (row['saturation'] as num?)?.toDouble() ?? 0.0,
            warmth: (row['warmth'] as num?)?.toDouble() ?? 0.0,
            createdAt: (row['created_at'] as num?)?.toInt() ?? 0,
            updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    }

    final albumCovers = <BackupAlbumCover>[];
    if (tables.contains('album_covers')) {
      final coverRows = await db.query(
        'album_covers',
        orderBy: 'album_key ASC',
      );
      for (final row in coverRows) {
        final albumKey = row['album_key'] as String?;
        final assetId = row['asset_id'] as String?;
        if (albumKey == null ||
            albumKey.isEmpty ||
            assetId == null ||
            assetId.isEmpty) {
          continue;
        }
        assetIds.add(assetId);
        albumCovers.add(
          BackupAlbumCover(
            albumKey: albumKey,
            assetKey: assetId,
            updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    }

    final albumMarathonPrefs = <BackupAlbumMarathonPrefs>[];
    if (tables.contains('album_marathon_prefs')) {
      final rows = await db.query(
        'album_marathon_prefs',
        orderBy: 'album_key ASC',
      );
      for (final row in rows) {
        final albumKey = row['album_key'] as String?;
        if (albumKey == null || albumKey.isEmpty) continue;
        albumMarathonPrefs.add(
          BackupAlbumMarathonPrefs(
            albumKey: albumKey,
            introSkipEnabled:
                ((row['intro_skip_enabled'] as num?)?.toInt() ?? 0) != 0,
            introDurationMs:
                (row['intro_duration_ms'] as num?)?.toInt() ?? 90000,
            useMkvChapters:
                ((row['use_mkv_chapters'] as num?)?.toInt() ?? 1) != 0,
            preferredAudioLang: row['preferred_audio_lang'] as String?,
            preferredSubLang: row['preferred_sub_lang'] as String?,
            updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    }

    final episodeIntros = <BackupEpisodeIntro>[];
    if (tables.contains('episode_intros')) {
      final rows = await db.query('episode_intros', orderBy: 'asset_id ASC');
      for (final row in rows) {
        final assetId = row['asset_id'] as String?;
        if (assetId == null || assetId.isEmpty) continue;
        final startMs = (row['start_ms'] as num?)?.toInt() ?? 0;
        final endMs = (row['end_ms'] as num?)?.toInt() ?? 0;
        if (endMs <= startMs) continue;
        assetIds.add(assetId);
        episodeIntros.add(
          BackupEpisodeIntro(
            assetKey: assetId,
            startMs: startMs,
            endMs: endMs,
            confidence: (row['confidence'] as num?)?.toDouble() ?? 0.0,
            updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    }

    final assetNotes = <BackupAssetNote>[];
    if (tables.contains('asset_notes')) {
      final rows = await db.query('asset_notes', orderBy: 'asset_id ASC');
      for (final row in rows) {
        final assetId = row['asset_id'] as String?;
        final note = (row['note'] as String?)?.trim();
        if (assetId == null ||
            assetId.isEmpty ||
            note == null ||
            note.isEmpty) {
          continue;
        }
        assetIds.add(assetId);
        assetNotes.add(
          BackupAssetNote(
            assetKey: assetId,
            note: note,
            updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
          ),
        );
      }
    }

    var fingerprints = const <String, MediaFingerprint>{};
    if (saf != null && assetIds.isNotEmpty) {
      try {
        fingerprints = await saf.queryFingerprintsByIds(assetIds.toList());
      } catch (_) {}
    }

    final assets = <String, BackupAssetKey>{};
    for (final id in assetIds) {
      final fp = fingerprints[id];
      assets[id] = BackupAssetKey(
        relPath: fp?.relPath ?? '',
        name: fp?.name ?? '',
        size: fp?.size ?? 0,
        dateTaken: fp?.dateTaken ?? 0,
        hintId: id,
      );
    }

    return BackupPayload(
      exportedAt: DateTime.now().millisecondsSinceEpoch,
      assets: assets,
      favorites: favorites,
      tags: tags,
      virtualAlbums: virtualAlbums,
      albumGroups: albumGroups,
      albumOrder: albumOrder,
      cinematicSegments: cinematicSegments,
      colorPresets: colorPresets,
      albumCovers: albumCovers,
      albumMarathonPrefs: albumMarathonPrefs,
      episodeIntros: episodeIntros,
      assetNotes: assetNotes,
    );
  }

  Future<void> _tryExportPreMigrationJson(Database db, int from, int to) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final treeUri = prefs.getString(_prefSafFolderUri);
      if (treeUri == null || treeUri.isEmpty) return;
      if (!await _saf.hasFolderAccess(treeUri)) return;
      final payload = await buildPreMigrationPayload(db, saf: _saf);
      if (payload.assets.isEmpty &&
          payload.virtualAlbums.isEmpty &&
          payload.albumGroups.isEmpty &&
          payload.albumOrder.isEmpty &&
          payload.colorPresets.isEmpty &&
          payload.albumCovers.isEmpty &&
          payload.albumMarathonPrefs.isEmpty &&
          payload.episodeIntros.isEmpty &&
          payload.assetNotes.isEmpty) {
        return;
      }
      final ts = DateTime.now().millisecondsSinceEpoch;
      await _saf.writeBackup(
        treeUri: treeUri,
        fileName: 'galliera-premig-v${from}to$to-$ts.json',
        content: payload.encode(),
      );
    } catch (e) {
      debugPrint('Ekspor JSON pra-migrasi (best-effort) gagal: $e');
    }
  }

  Future<void> close() async {
    final opening = _opening;
    _opening = null;
    if (opening != null) await (await opening).close();
  }
}
