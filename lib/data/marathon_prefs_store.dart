import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';

/// Preferensi maraton per album (`album_marathon_prefs` di `galliera.db` `v15`).
@immutable
class AlbumMarathonPrefs {
  const AlbumMarathonPrefs({
    required this.albumKey,
    this.introSkipEnabled = false,
    this.introDurationMs = defaultIntroDurationMs,
    this.useMkvChapters = true,
    this.preferredAudioLang,
    this.preferredSubLang,
    this.updatedAt = 0,
  });

  static const int defaultIntroDurationMs = 90000; // 1:30 (Anime)
  static const int minIntroDurationMs = 5000; // 5 dtk
  static const int maxIntroDurationMs = 600000; // 10 mnt
  static const String subOffValue = 'off';

  final String albumKey;
  final bool introSkipEnabled;
  final int introDurationMs;
  final bool useMkvChapters;

  /// Kode/label bahasa audio pilihan album; `null` = bawaan video.
  final String? preferredAudioLang;

  /// Kode/label bahasa subtitle pilihan album, `'off'` = selalu mati, atau
  /// `null` = bawaan video.
  final String? preferredSubLang;
  final int updatedAt;

  /// Nilai default untuk album yang belum pernah diatur.
  factory AlbumMarathonPrefs.defaults(String albumKey) =>
      AlbumMarathonPrefs(albumKey: albumKey);

  bool get isDefault =>
      !introSkipEnabled &&
      introDurationMs == defaultIntroDurationMs &&
      useMkvChapters &&
      (preferredAudioLang == null || preferredAudioLang!.trim().isEmpty) &&
      (preferredSubLang == null || preferredSubLang!.trim().isEmpty);

  AlbumMarathonPrefs copyWith({
    bool? introSkipEnabled,
    int? introDurationMs,
    bool? useMkvChapters,
    String? preferredAudioLang,
    bool clearAudioLang = false,
    String? preferredSubLang,
    bool clearSubLang = false,
    int? updatedAt,
  }) {
    final nextDuration = (introDurationMs ?? this.introDurationMs).clamp(
      minIntroDurationMs,
      maxIntroDurationMs,
    );
    return AlbumMarathonPrefs(
      albumKey: albumKey,
      introSkipEnabled: introSkipEnabled ?? this.introSkipEnabled,
      introDurationMs: nextDuration,
      useMkvChapters: useMkvChapters ?? this.useMkvChapters,
      preferredAudioLang: clearAudioLang
          ? null
          : _normalizeLang(preferredAudioLang ?? this.preferredAudioLang),
      preferredSubLang: clearSubLang
          ? null
          : _normalizeLang(preferredSubLang ?? this.preferredSubLang),
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  static String? _normalizeLang(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

/// Menyimpan pengaturan maraton per album (`album_key`) ke memori (bacaan
/// sinkron instan) dan `galliera.db` (`album_marathon_prefs`) di background.
class MarathonPrefsStore extends ChangeNotifier {
  MarathonPrefsStore(this._db);

  final LocalDb _db;
  final Map<String, AlbumMarathonPrefs> _entries = {};
  final Set<String> _touchedBeforeLoad = {};
  Future<void> _writes = Future.value();
  bool _disposed = false;

  bool get isEmpty => _entries.isEmpty;

  Map<String, AlbumMarathonPrefs> get entriesSnapshot =>
      Map.unmodifiable(_entries);

  /// Ambil preferensi untuk [albumKey] (selalu non-null; fallback default).
  AlbumMarathonPrefs prefsOf(String albumKey) =>
      _entries[albumKey] ?? AlbumMarathonPrefs.defaults(albumKey);

  bool hasCustomPrefs(String albumKey) => _entries.containsKey(albumKey);

  Future<void> load() async {
    try {
      final db = await _db.database;
      final rows = await db.query('album_marathon_prefs');
      for (final row in rows) {
        final albumKey = row['album_key'] as String?;
        if (albumKey == null || albumKey.isEmpty) continue;
        if (_touchedBeforeLoad.contains(albumKey)) continue;
        final rawDur = (row['intro_duration_ms'] as num?)?.toInt();
        final prefs = AlbumMarathonPrefs(
          albumKey: albumKey,
          introSkipEnabled:
              ((row['intro_skip_enabled'] as num?)?.toInt() ?? 0) != 0,
          introDurationMs: (rawDur ?? AlbumMarathonPrefs.defaultIntroDurationMs)
              .clamp(
                AlbumMarathonPrefs.minIntroDurationMs,
                AlbumMarathonPrefs.maxIntroDurationMs,
              ),
          useMkvChapters:
              ((row['use_mkv_chapters'] as num?)?.toInt() ?? 1) != 0,
          preferredAudioLang: AlbumMarathonPrefs._normalizeLang(
            row['preferred_audio_lang'] as String?,
          ),
          preferredSubLang: AlbumMarathonPrefs._normalizeLang(
            row['preferred_sub_lang'] as String?,
          ),
          updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
        );
        if (!prefs.isDefault) {
          _entries[albumKey] = prefs;
        }
      }
    } catch (e) {
      debugPrint('Muat preferensi maraton album gagal: $e');
    }
    _touchedBeforeLoad.clear();
    _changed();
  }

  /// Muat ulang seluruh entri dari DB (dipakai setelah pemulihan Backup I1).
  Future<void> reload() async {
    await _writes;
    _entries.clear();
    _touchedBeforeLoad.clear();
    await load();
  }

  /// Simpan preferensi [prefs] untuk albumnya (otomatis hapus baris DB bila
  /// kembali ke nilai default agar tabel tetap ramping).
  void save(AlbumMarathonPrefs prefs) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final normalized = prefs.copyWith(updatedAt: now);
    _touchedBeforeLoad.add(normalized.albumKey);

    if (normalized.isDefault) {
      final existed = _entries.remove(normalized.albumKey) != null;
      _write((db) async {
        await db.delete(
          'album_marathon_prefs',
          where: 'album_key = ?',
          whereArgs: [normalized.albumKey],
        );
      });
      if (existed) _changed();
      return;
    }

    _entries[normalized.albumKey] = normalized;
    _write((db) async {
      await db.insert('album_marathon_prefs', {
        'album_key': normalized.albumKey,
        'intro_skip_enabled': normalized.introSkipEnabled ? 1 : 0,
        'intro_duration_ms': normalized.introDurationMs,
        'use_mkv_chapters': normalized.useMkvChapters ? 1 : 0,
        'preferred_audio_lang': normalized.preferredAudioLang,
        'preferred_sub_lang': normalized.preferredSubLang,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    _changed();
  }

  /// Lepas preferensi saat album virtual dihapus (untuk dipulihkan bila Undo).
  AlbumMarathonPrefs? takePrefs(String albumKey) {
    final entry = _entries.remove(albumKey);
    if (entry == null) return null;
    _touchedBeforeLoad.add(albumKey);
    _write((db) async {
      await db.delete(
        'album_marathon_prefs',
        where: 'album_key = ?',
        whereArgs: [albumKey],
      );
    });
    _changed();
    return entry;
  }

  /// Pulihkan preferensi setelah Undo hapus album virtual.
  void restorePrefs(AlbumMarathonPrefs entry) {
    save(entry);
  }

  void _write(Future<void> Function(Database db) op) {
    _writes = _writes.then((_) async {
      try {
        await op(await _db.database);
      } catch (e) {
        debugPrint('Tulis preferensi maraton album gagal: $e');
      }
    });
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Menyediakan [MarathonPrefsStore] ke seluruh aplikasi.
class MarathonPrefsScope extends InheritedWidget {
  const MarathonPrefsScope({
    super.key,
    required this.store,
    required super.child,
  });

  final MarathonPrefsStore store;

  static MarathonPrefsStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MarathonPrefsScope>()?.store;

  static MarathonPrefsStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'MarathonPrefsScope tidak ditemukan di tree');
    return store!;
  }

  @override
  bool updateShouldNotify(MarathonPrefsScope oldWidget) =>
      store != oldWidget.store;
}
