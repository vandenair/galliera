import 'package:sqflite/sqflite.dart';

/// Database lokal Galliera (`galliera.db`).
///
/// Semua data tambahan (favorit, tag, album virtual, grup, urutan album, asal
/// klip)
/// terikat ke `AssetEntity.id`. Skema dinaikkan per versi lewat [_migrations]:
/// tambah entri baru + naikkan [version], jangan mengubah migrasi lama.
class LocalDb {
  static const fileName = 'galliera.db';
  static const version = 8;

  /// Migrasi ke versi N (kunci = versi tujuan).
  static final Map<int, Future<void> Function(Database db)> _migrations = {
    1: (db) => db.execute('''
      CREATE TABLE favorites(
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
  };

  Future<Database>? _opening;

  /// Dibuka sekali (lazy); pemanggil berikutnya memakai koneksi yang sama.
  Future<Database> get database => _opening ??= _open();

  Future<Database> _open() async {
    final dir = await getDatabasesPath();
    return openDatabase(
      '$dir/$fileName',
      version: version,
      onCreate: (db, to) => _migrate(db, 0, to),
      onUpgrade: _migrate,
    );
  }

  static Future<void> _migrate(Database db, int from, int to) async {
    for (var v = from + 1; v <= to; v++) {
      await _migrations[v]!(db);
    }
  }

  Future<void> close() async {
    final opening = _opening;
    _opening = null;
    if (opening != null) await (await opening).close();
  }
}
