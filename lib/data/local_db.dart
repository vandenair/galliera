import 'package:sqflite/sqflite.dart';

/// Database lokal Galliera (`galliera.db`).
///
/// Semua data tambahan (favorit, lalu tag, album virtual, grup, urutan album)
/// terikat ke `AssetEntity.id`. Skema dinaikkan per versi lewat [_migrations]:
/// tambah entri baru + naikkan [version], jangan mengubah migrasi lama.
class LocalDb {
  static const fileName = 'galliera.db';
  static const version = 2;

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
