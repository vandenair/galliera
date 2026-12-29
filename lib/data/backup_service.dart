import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'album_cover_store.dart';
import 'album_group_store.dart';
import 'asset_note_store.dart';
import 'backup_codec.dart';
import 'backup_saf.dart';
import 'cinematic_store.dart';
import 'color_preset_store.dart';
import 'episode_intro_store.dart';
import 'favorites_store.dart';
import 'local_db.dart';
import 'marathon_prefs_store.dart';
import 'tag_store.dart';
import 'virtual_album_store.dart';
import '../editor/color_filters.dart';

/// Ringkasan hasil pemulihan cadangan JSON.
@immutable
class BackupRestoreSummary {
  const BackupRestoreSummary({
    required this.matchedItems,
    required this.totalItems,
    required this.favoritesRestored,
    required this.tagsRestored,
    required this.virtualAlbumsRestored,
    required this.albumGroupsRestored,
    required this.orderEntriesRestored,
    required this.cinematicSegmentsRestored,
    this.colorPresetsRestored = 0,
    this.albumCoversRestored = 0,
    this.marathonPrefsRestored = 0,
    this.episodeIntrosRestored = 0,
    this.assetNotesRestored = 0,
  });

  final int matchedItems;
  final int totalItems;
  final int favoritesRestored;
  final int tagsRestored;
  final int virtualAlbumsRestored;
  final int albumGroupsRestored;
  final int orderEntriesRestored;
  final int cinematicSegmentsRestored;
  final int colorPresetsRestored;
  final int albumCoversRestored;
  final int marathonPrefsRestored;
  final int episodeIntrosRestored;
  final int assetNotesRestored;

  /// Ringkasan utama sesuai PRD: "182 dari 190 item ditemukan".
  String get summaryLine => '$matchedItems dari $totalItems item ditemukan';
}

/// Servis backup & pulihkan kurasi lokal (I1).
///
/// - Menyimpan lokasi folder SAF sekali di `SharedPreferences`.
/// - Mendengarkan perubahan album virtual, grup, urutan, tag, favorit,
///   segmen sinematik, dan preset warna kustom lalu mengekspor JSON v1
///   otomatis setelah debounce 10 dtk (maks 3 versi terakhir dikelola di
///   native `BackupSafHandler`).
/// - Memulihkan JSON lewat pencocokan berlapis terhadap MediaStore lalu
///   memuat ulang seluruh store.
class BackupService extends ChangeNotifier {
  BackupService({
    required LocalDb db,
    required FavoritesStore favorites,
    required TagStore tags,
    required VirtualAlbumStore virtualAlbums,
    required AlbumGroupStore groups,
    required CinematicStore cinematic,
    ColorPresetStore? colorPresets,
    AlbumCoverStore? albumCovers,
    MarathonPrefsStore? marathonPrefs,
    EpisodeIntroStore? episodeIntros,
    AssetNoteStore? assetNotes,
    BackupSafBackend saf = const MethodChannelBackupSaf(),
    Duration debounceDuration = const Duration(seconds: 10),
  }) : _db = db,
       _favorites = favorites,
       _tags = tags,
       _virtualAlbums = virtualAlbums,
       _groups = groups,
       _cinematic = cinematic,
       _colorPresets = colorPresets,
       _albumCovers = albumCovers,
       _marathonPrefs = marathonPrefs,
       _episodeIntros = episodeIntros,
       _assetNotes = assetNotes,
       _saf = saf,
       _debounceDuration = debounceDuration;

  static const _prefFolderUri = 'backup_saf_tree_uri_v1';
  static const _prefFolderName = 'backup_saf_folder_name_v1';
  static const _prefLastBackupAt = 'backup_last_at_v1';
  static const _prefPromptDismissed = 'backup_prompt_dismissed_v1';
  static const int maxVersions = 3;

  final LocalDb _db;
  final FavoritesStore _favorites;
  final TagStore _tags;
  final VirtualAlbumStore _virtualAlbums;
  final AlbumGroupStore _groups;
  final CinematicStore _cinematic;
  final ColorPresetStore? _colorPresets;
  final AlbumCoverStore? _albumCovers;
  final MarathonPrefsStore? _marathonPrefs;
  final EpisodeIntroStore? _episodeIntros;
  final AssetNoteStore? _assetNotes;
  final BackupSafBackend _saf;
  final Duration _debounceDuration;

  String? _folderUri;
  String? _folderName;
  bool _folderAccessLost = false;
  DateTime? _lastBackupAt;
  bool _promptDismissed = false;
  bool _ready = false;
  bool _backingUp = false;
  bool _restoring = false;
  String? _lastError;
  bool _disposed = false;
  bool _listening = false;

  Timer? _debounceTimer;
  String? _lastExportedCanonical;

  String? get folderUri => _folderUri;
  String? get folderName => _folderName;
  bool get folderAccessLost => _folderAccessLost;
  bool get hasFolder => _folderUri != null && !_folderAccessLost;
  DateTime? get lastBackupAt => _lastBackupAt;
  bool get promptDismissed => _promptDismissed;
  bool get isReady => _ready;
  bool get isBackingUp => _backingUp;
  bool get isRestoring => _restoring;
  String? get lastError => _lastError;

  /// True bila belum ada data kurasi lokal sama sekali di perangkat ini.
  bool get isLocalDbEmpty =>
      _favorites.count == 0 &&
      _tags.byUsage.isEmpty &&
      _virtualAlbums.albums.isEmpty &&
      _groups.groups.isEmpty &&
      _groups.orderCount == 0 &&
      !_cinematic.hasAny &&
      (_colorPresets?.isEmpty ?? true) &&
      (_albumCovers?.isEmpty ?? true) &&
      (_marathonPrefs?.isEmpty ?? true) &&
      (_episodeIntros?.isEmpty ?? true) &&
      (_assetNotes?.isEmpty ?? true);

  /// Kartu "Punya cadangan Galliera? Pulihkan" tampil saat instal baru &
  /// DB lokal kosong, selama belum ditutup pengguna dan belum pernah backup.
  bool get shouldShowRestorePrompt =>
      _ready && isLocalDbEmpty && !_promptDismissed && _lastBackupAt == null;

  /// Muat preferensi backup dan mulai mendengarkan perubahan store setelah
  /// pemuatan awal seluruh store selesai (mencegah kedipan kartu pemulihan
  /// dan ekspor palsu saat bootstrap).
  Future<void> load({Future<void>? storesLoaded}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _folderUri = prefs.getString(_prefFolderUri);
      _folderName = prefs.getString(_prefFolderName);
      final lastMs = prefs.getInt(_prefLastBackupAt);
      _lastBackupAt = lastMs != null
          ? DateTime.fromMillisecondsSinceEpoch(lastMs)
          : null;
      _promptDismissed = prefs.getBool(_prefPromptDismissed) ?? false;

      if (_folderUri != null) {
        final ok = await _saf.hasFolderAccess(_folderUri!);
        _folderAccessLost = !ok;
      }
    } catch (e) {
      debugPrint('Muat pengaturan backup gagal: $e');
    }

    if (storesLoaded != null) {
      try {
        await storesLoaded;
      } catch (_) {}
    }

    if (_disposed) return;
    _ready = true;
    // Tandai kondisi awal sebagai baseline agar refresh sampul setelah
    // bootstrap tidak langsung memicu penulisan file cadangan baru.
    _lastExportedCanonical = _buildPayloadSync(const {}).encodeCanonical();
    _attachStoreListeners();
    notifyListeners();
  }

  void _attachStoreListeners() {
    if (_listening) return;
    _listening = true;
    _favorites.addListener(_onStoreChanged);
    _tags.addListener(_onStoreChanged);
    _virtualAlbums.addListener(_onStoreChanged);
    _groups.addListener(_onStoreChanged);
    _cinematic.addListener(_onStoreChanged);
    _colorPresets?.addListener(_onStoreChanged);
    _albumCovers?.addListener(_onStoreChanged);
    _marathonPrefs?.addListener(_onStoreChanged);
    _episodeIntros?.addListener(_onStoreChanged);
    _assetNotes?.addListener(_onStoreChanged);
  }

  void _onStoreChanged() {
    if (_disposed || _restoring) return;
    // Bila pengguna mulai membuat kurasi di instal baru, kartu pemulihan
    // langsung hilang.
    if (!isLocalDbEmpty && !_promptDismissed) {
      notifyListeners();
    }
    if (!hasFolder) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounceDuration, () {
      unawaited(_runAutoBackup());
    });
  }

  Future<void> _runAutoBackup() async {
    if (_disposed || _backingUp || _restoring || !hasFolder) return;
    final baselineCheck = _buildPayloadSync(const {}).encodeCanonical();
    if (baselineCheck == _lastExportedCanonical) return;
    await backupNow(silent: true);
  }

  /// Pilih folder SAF sekali untuk menyimpan cadangan JSON.
  Future<bool> pickFolder() async {
    try {
      final info = await _saf.pickFolder();
      if (info == null) return false;
      _folderUri = info.uri;
      _folderName = info.displayName;
      _folderAccessLost = false;
      _lastError = null;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefFolderUri, info.uri);
      await prefs.setString(_prefFolderName, info.displayName);
      if (!_disposed) notifyListeners();
      return true;
    } catch (e) {
      _lastError = 'Gagal memilih folder cadangan';
      debugPrint('Pilih folder backup gagal: $e');
      if (!_disposed) notifyListeners();
      return false;
    }
  }

  /// Tutup kartu "Punya cadangan Galliera?" agar tidak tampil lagi.
  Future<void> dismissRestorePrompt() async {
    if (_promptDismissed) return;
    _promptDismissed = true;
    if (!_disposed) notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefPromptDismissed, true);
    } catch (_) {}
  }

  /// Ekspor cadangan JSON sekarang ke folder SAF terpilih.
  Future<BackupWriteResult> backupNow({bool silent = false}) async {
    final uri = _folderUri;
    if (uri == null || _folderAccessLost) {
      return const BackupWriteResult(
        ok: false,
        error: 'Folder cadangan belum dipilih',
        permissionLost: true,
      );
    }
    if (_backingUp) {
      return const BackupWriteResult(
        ok: false,
        error: 'Pencadangan sedang berjalan',
      );
    }

    _debounceTimer?.cancel();
    _backingUp = true;
    if (!silent) _lastError = null;
    if (!_disposed) notifyListeners();

    try {
      final payload = await buildPayload();
      final now = DateTime.now();
      final fileName = _backupFileName(now);
      final res = await _saf.writeBackup(
        treeUri: uri,
        fileName: fileName,
        content: payload.encode(),
        maxVersions: maxVersions,
      );
      if (res.ok) {
        _lastBackupAt = now;
        _lastError = null;
        _lastExportedCanonical = _buildPayloadSync(const {}).encodeCanonical();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_prefLastBackupAt, now.millisecondsSinceEpoch);
      } else {
        if (res.permissionLost) _folderAccessLost = true;
        _lastError = res.permissionLost
            ? 'Izin folder cadangan hilang. Pilih folder lagi.'
            : (res.error ?? 'Gagal menulis file cadangan');
      }
      return res;
    } catch (e) {
      debugPrint('Backup sekarang gagal: $e');
      final msg = 'Pencadangan gagal: $e';
      _lastError = msg;
      return BackupWriteResult(ok: false, error: msg);
    } finally {
      _backingUp = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Buka pemilih file SAF, baca JSON, cocokkan ke MediaStore, dan pulihkan.
  /// Mengembalikan `null` bila pengguna membatalkan pemilih file.
  Future<BackupRestoreSummary?> restoreFromPicker() async {
    final file = await _saf.pickAndReadBackup();
    if (file == null) return null;
    return restoreFromJson(file.content);
  }

  /// Pulihkan dari teks JSON v1 (juga dipakai langsung oleh unit test).
  Future<BackupRestoreSummary> restoreFromJson(String jsonContent) async {
    final payload = BackupPayload.decode(jsonContent);
    _debounceTimer?.cancel();
    _restoring = true;
    _lastError = null;
    if (!_disposed) notifyListeners();

    try {
      final deviceMedia = await _saf.queryAllFingerprints();
      final matchResult = BackupMatcher.match(payload.assets, deviceMedia);
      final resolved = matchResult.resolvedIds;

      var favoritesRestored = 0;
      var tagsRestored = 0;
      var virtualAlbumsRestored = 0;
      var albumGroupsRestored = 0;
      var orderEntriesRestored = 0;
      var cinematicSegmentsRestored = 0;
      var colorPresetsRestored = 0;
      var albumCoversRestored = 0;
      var marathonPrefsRestored = 0;
      var episodeIntrosRestored = 0;
      var assetNotesRestored = 0;

      final db = await _db.database;
      await db.transaction((txn) async {
        // 1. Favorit
        for (final fav in payload.favorites) {
          final id = resolved[fav.assetKey];
          if (id == null) continue;
          await txn.insert('favorites', {
            'asset_id': id,
            'added_at': fav.addedAt,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          favoritesRestored++;
        }

        // 2. Tag
        final now = DateTime.now().millisecondsSinceEpoch;
        for (final tag in payload.tags) {
          final name = TagStore.normalize(tag.name);
          if (name.isEmpty) continue;
          final matchedAssetIds = [
            for (final key in tag.assets)
              if (resolved[key] != null) resolved[key]!,
          ];
          if (matchedAssetIds.isEmpty) continue;
          await txn.rawInsert(
            'INSERT OR IGNORE INTO tags(name, created_at) VALUES(?, ?)',
            [name, now],
          );
          final tagRows = await txn.query(
            'tags',
            columns: ['id'],
            where: 'name = ?',
            whereArgs: [name],
          );
          if (tagRows.isEmpty) continue;
          final tagId = (tagRows.first['id'] as num).toInt();
          for (final assetId in matchedAssetIds) {
            await txn.rawInsert(
              'INSERT OR IGNORE INTO asset_tags(asset_id, tag_id) VALUES(?, ?)',
              [assetId, tagId],
            );
          }
          tagsRestored++;
        }

        // 3. Album virtual (gabung bila nama sudah ada agar tidak kembar)
        final existingAlbums = await txn.query('valbums');
        final existingAlbumByLowerName = <String, int>{
          for (final row in existingAlbums)
            (row['name'] as String).toLowerCase(): (row['id'] as num).toInt(),
        };
        final albumIdMap = <int, int>{};

        for (final album in payload.virtualAlbums) {
          final trimmed = album.name.trim();
          if (trimmed.isEmpty) continue;
          final lower = trimmed.toLowerCase();
          final existingId = existingAlbumByLowerName[lower];
          final targetId = existingId ?? album.id;
          albumIdMap[album.id] = targetId;
          if (existingId == null) {
            await txn.insert('valbums', {
              'id': targetId,
              'name': trimmed,
              'created_at': album.createdAt,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
            existingAlbumByLowerName[lower] = targetId;
          }
          for (final item in album.items) {
            final assetId = resolved[item.assetKey];
            if (assetId == null) continue;
            await txn.insert('valbum_items', {
              'album_id': targetId,
              'asset_id': assetId,
              'added_at': item.addedAt,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
          virtualAlbumsRestored++;
        }

        // 4. Grup album (homogen, gabung bila nama sama)
        final existingGroups = await txn.query('album_groups');
        final existingGroupByLowerName = <String, int>{
          for (final row in existingGroups)
            (row['name'] as String).toLowerCase(): (row['id'] as num).toInt(),
        };
        final groupIdMap = <int, int>{};

        for (final group in payload.albumGroups) {
          final trimmed = group.name.trim();
          if (trimmed.isEmpty) continue;
          final lower = trimmed.toLowerCase();
          final existingId = existingGroupByLowerName[lower];
          final targetId = existingId ?? group.id;
          groupIdMap[group.id] = targetId;
          if (existingId == null) {
            await txn.insert('album_groups', {
              'id': targetId,
              'name': trimmed,
              'created_at': group.createdAt,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
            existingGroupByLowerName[lower] = targetId;
          }
          for (final member in group.members) {
            final mappedKey = _remapMemberKey(member.memberKey, albumIdMap);
            await txn.insert('album_group_members', {
              'member_key': mappedKey,
              'group_id': targetId,
              'added_at': member.addedAt,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
          albumGroupsRestored++;
        }

        // 5. Urutan manual album & grup
        for (final entry in payload.albumOrder.entries) {
          final mappedKey = _remapOrderKey(entry.key, albumIdMap, groupIdMap);
          await txn.insert('album_order', {
            'item_key': mappedKey,
            'position': entry.value,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          orderEntriesRestored++;
        }

        // 6. Segmen sinematik (hindari duplikat pada video yang sama)
        final existingSegs = await txn.query('cinematic_segments');
        final existingSegKeys = <String>{
          for (final row in existingSegs)
            '${row['asset_id']}:${row['start_ms']}:${row['end_ms']}',
        };
        for (final seg in payload.cinematicSegments) {
          if (seg.endMs <= seg.startMs) continue;
          final assetId = resolved[seg.assetKey];
          if (assetId == null) continue;
          final dedupKey = '$assetId:${seg.startMs}:${seg.endMs}';
          if (existingSegKeys.contains(dedupKey)) continue;
          existingSegKeys.add(dedupKey);
          await txn.insert('cinematic_segments', {
            'asset_id': assetId,
            'start_ms': seg.startMs,
            'end_ms': seg.endMs,
            'bar_pct': seg.barPct,
            'transition_ms': seg.transitionMs,
          });
          cinematicSegmentsRestored++;
        }

        // 7. Preset warna kustom (F9d-xmf: gabung tanpa menghapus preset lokal)
        if (payload.colorPresets.isNotEmpty) {
          final existingPresets = await txn.query('color_presets');
          final existingByLowerName = <String>{
            for (final row in existingPresets)
              ((row['name'] as String?) ?? '').trim().toLowerCase(),
          };
          final builtInLowerNames = <String>{
            for (final f in PhotoFilter.all) f.name.toLowerCase(),
          };
          final existingIds = <int>{};
          var maxId = 0;
          for (final row in existingPresets) {
            final id = (row['id'] as num?)?.toInt();
            if (id != null) {
              existingIds.add(id);
              if (id > maxId) maxId = id;
            }
          }
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          for (final preset in payload.colorPresets) {
            final trimmed = preset.name.trim();
            if (trimmed.isEmpty ||
                trimmed.length > ColorPresetStore.maxNameLength) {
              continue;
            }
            final lower = trimmed.toLowerCase();
            if (builtInLowerNames.contains(lower) ||
                existingByLowerName.contains(lower)) {
              continue;
            }
            var targetId = preset.id > 0 ? preset.id : ++maxId;
            if (existingIds.contains(targetId)) {
              targetId = maxId < nowMs ? nowMs : maxId + 1;
            }
            if (targetId > maxId) maxId = targetId;
            existingIds.add(targetId);
            existingByLowerName.add(lower);

            await txn.insert('color_presets', {
              'id': targetId,
              'name': trimmed,
              'filter_id': PhotoFilter.byId(preset.filterId).id,
              'filter_intensity': preset.filterIntensity.clamp(0.0, 1.0),
              'brightness': preset.brightness.clamp(-100.0, 100.0),
              'contrast': preset.contrast.clamp(-100.0, 100.0),
              'saturation': preset.saturation.clamp(-100.0, 100.0),
              'warmth': preset.warmth.clamp(-100.0, 100.0),
              'created_at': preset.createdAt > 0 ? preset.createdAt : nowMs,
              'updated_at': preset.updatedAt > 0 ? preset.updatedAt : nowMs,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
            colorPresetsRestored++;
          }
        }

        // 8. Sampul album kustom (remapping valbum:<id> & kecocokan asset)
        for (final cover in payload.albumCovers) {
          if (cover.albumKey.isEmpty) continue;
          final assetId = resolved[cover.assetKey];
          if (assetId == null) continue;
          final mappedAlbumKey = _remapMemberKey(cover.albumKey, albumIdMap);
          await txn.insert('album_covers', {
            'album_key': mappedAlbumKey,
            'asset_id': assetId,
            'updated_at': cover.updatedAt > 0
                ? cover.updatedAt
                : DateTime.now().millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          albumCoversRestored++;
        }

        // 9. Pengaturan maraton per album (`F11b-lib`, remapping valbum:<id>)
        for (final pref in payload.albumMarathonPrefs) {
          if (pref.albumKey.isEmpty) continue;
          final mappedAlbumKey = _remapMemberKey(pref.albumKey, albumIdMap);
          final clampedDur = pref.introDurationMs.clamp(
            AlbumMarathonPrefs.minIntroDurationMs,
            AlbumMarathonPrefs.maxIntroDurationMs,
          );
          await txn.insert('album_marathon_prefs', {
            'album_key': mappedAlbumKey,
            'intro_skip_enabled': pref.introSkipEnabled ? 1 : 0,
            'intro_duration_ms': clampedDur,
            'use_mkv_chapters': pref.useMkvChapters ? 1 : 0,
            'preferred_audio_lang':
                pref.preferredAudioLang?.trim().isEmpty == true
                ? null
                : pref.preferredAudioLang?.trim(),
            'preferred_sub_lang': pref.preferredSubLang?.trim().isEmpty == true
                ? null
                : pref.preferredSubLang?.trim(),
            'updated_at': pref.updatedAt > 0
                ? pref.updatedAt
                : DateTime.now().millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          marathonPrefsRestored++;
        }

        // 10. Hasil deteksi intro audio per episode (`episode_intros`)
        for (final intro in payload.episodeIntros) {
          if (intro.endMs <= intro.startMs) continue;
          final assetId = resolved[intro.assetKey];
          if (assetId == null) continue;
          await txn.insert('episode_intros', {
            'asset_id': assetId,
            'start_ms': intro.startMs,
            'end_ms': intro.endMs,
            'confidence': intro.confidence.clamp(0.0, 1.0),
            'updated_at': intro.updatedAt > 0
                ? intro.updatedAt
                : DateTime.now().millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          episodeIntrosRestored++;
        }

        // 11. Catatan lokal per media (`asset_notes`, F13d-xmf)
        for (final noteItem in payload.assetNotes) {
          final normalized = AssetNoteStore.normalizeNote(noteItem.note);
          if (normalized.isEmpty) continue;
          final assetId = resolved[noteItem.assetKey];
          if (assetId == null) continue;
          await txn.insert('asset_notes', {
            'asset_id': assetId,
            'note': normalized,
            'updated_at': noteItem.updatedAt > 0
                ? noteItem.updatedAt
                : DateTime.now().millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          assetNotesRestored++;
        }
      });

      // Muat ulang seluruh store dari DB.
      await Future.wait([
        _favorites.reload(),
        _tags.reload(),
        _virtualAlbums.reload(),
        _groups.reload(),
        _cinematic.reload(),
        if (_colorPresets != null) _colorPresets.reload(),
        if (_albumCovers != null) _albumCovers.reload(),
        if (_marathonPrefs != null) _marathonPrefs.reload(),
        if (_episodeIntros != null) _episodeIntros.reload(),
        if (_assetNotes != null) _assetNotes.reload(),
      ]);

      _promptDismissed = true;
      _lastExportedCanonical = _buildPayloadSync(const {}).encodeCanonical();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_prefPromptDismissed, true);
      } catch (_) {}

      return BackupRestoreSummary(
        matchedItems: matchResult.matchedCount,
        totalItems: matchResult.totalCount,
        favoritesRestored: favoritesRestored,
        tagsRestored: tagsRestored,
        virtualAlbumsRestored: virtualAlbumsRestored,
        albumGroupsRestored: albumGroupsRestored,
        orderEntriesRestored: orderEntriesRestored,
        cinematicSegmentsRestored: cinematicSegmentsRestored,
        colorPresetsRestored: colorPresetsRestored,
        albumCoversRestored: albumCoversRestored,
        marathonPrefsRestored: marathonPrefsRestored,
        episodeIntrosRestored: episodeIntrosRestored,
        assetNotesRestored: assetNotesRestored,
      );
    } finally {
      _restoring = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Susun [BackupPayload] lengkap dengan fingerprint MediaStore terkini.
  Future<BackupPayload> buildPayload() async {
    final ids = _collectAllCuratedAssetIds();
    final fingerprints = ids.isEmpty
        ? const <String, MediaFingerprint>{}
        : await _saf.queryFingerprintsByIds(ids.toList());
    return _buildPayloadSync(fingerprints);
  }

  Set<String> _collectAllCuratedAssetIds() {
    final ids = <String>{};
    ids.addAll(_favorites.entriesSnapshot.keys);
    for (final assets in _tags.byTagSnapshot.values) {
      ids.addAll(assets);
    }
    for (final album in _virtualAlbums.albums) {
      ids.addAll(_virtualAlbums.itemsOf(album.id).keys);
    }
    ids.addAll(_cinematic.allSegments.keys);
    final coverEntries = _albumCovers?.entriesSnapshot;
    if (coverEntries != null) {
      for (final c in coverEntries.values) {
        ids.add(c.assetId);
      }
    }
    final introEntries = _episodeIntros?.entriesSnapshot;
    if (introEntries != null) {
      ids.addAll(introEntries.keys);
    }
    final noteEntries = _assetNotes?.entriesSnapshot;
    if (noteEntries != null) {
      ids.addAll(noteEntries.keys);
    }
    return ids;
  }

  BackupPayload _buildPayloadSync(Map<String, MediaFingerprint> fingerprints) {
    final ids = _collectAllCuratedAssetIds();
    final assets = <String, BackupAssetKey>{};
    for (final id in ids) {
      final fp = fingerprints[id];
      assets[id] = BackupAssetKey(
        relPath: fp?.relPath ?? '',
        name: fp?.name ?? '',
        size: fp?.size ?? 0,
        dateTaken: fp?.dateTaken ?? 0,
        hintId: id,
      );
    }

    final favEntries = _favorites.entriesSnapshot.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final favorites = [
      for (final e in favEntries)
        BackupFavorite(assetKey: e.key, addedAt: e.value),
    ];

    final tagMap = _tags.byTagSnapshot;
    final tagNames = tagMap.keys.toList()..sort();
    final tags = [
      for (final name in tagNames)
        BackupTag(name: name, assets: tagMap[name]!.toList()..sort()),
    ];

    final sortedAlbums = _virtualAlbums.albums.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final virtualAlbums = [
      for (final album in sortedAlbums)
        BackupVirtualAlbum(
          id: album.id,
          name: album.name,
          createdAt: album.createdAt,
          items:
              (_virtualAlbums.itemsOf(album.id).entries.toList()
                    ..sort((a, b) => a.key.compareTo(b.key)))
                  .map(
                    (e) => BackupVirtualAlbumItem(
                      assetKey: e.key,
                      addedAt: e.value,
                    ),
                  )
                  .toList(),
        ),
    ];

    final allMembers = _groups.membersSnapshot;
    final sortedGroups = _groups.groups.toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    final albumGroups = [
      for (final g in sortedGroups)
        BackupAlbumGroup(
          id: g.id,
          name: g.name,
          createdAt: g.createdAt,
          members:
              (allMembers.entries.where((e) => e.value.groupId == g.id).toList()
                    ..sort((a, b) => a.key.compareTo(b.key)))
                  .map(
                    (e) => BackupGroupMember(
                      memberKey: e.key,
                      addedAt: e.value.addedAt,
                    ),
                  )
                  .toList(),
        ),
    ];

    final segMap = _cinematic.allSegments;
    final segAssets = segMap.keys.toList()..sort();
    final cinematicSegments = [
      for (final assetId in segAssets)
        for (final seg in segMap[assetId]!)
          BackupCinematicSegment(
            assetKey: assetId,
            startMs: seg.startMs,
            endMs: seg.endMs,
            barPct: seg.barPct,
            transitionMs: seg.transitionMs,
          ),
    ];

    final sortedPresets =
        (_colorPresets?.presets ?? const <ColorPreset>[]).toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    final colorPresets = [
      for (final p in sortedPresets)
        BackupColorPreset(
          id: p.id,
          name: p.name,
          filterId: p.filterId,
          filterIntensity: p.filterIntensity,
          brightness: p.brightness,
          contrast: p.contrast,
          saturation: p.saturation,
          warmth: p.warmth,
          createdAt: p.createdAt,
          updatedAt: p.updatedAt,
        ),
    ];

    final sortedCovers =
        (_albumCovers?.entriesSnapshot.values.toList() ?? const [])
          ..sort((a, b) => a.albumKey.compareTo(b.albumKey));
    final albumCovers = [
      for (final c in sortedCovers)
        BackupAlbumCover(
          albumKey: c.albumKey,
          assetKey: c.assetId,
          updatedAt: c.updatedAt,
        ),
    ];

    final sortedMarathonPrefs =
        (_marathonPrefs?.entriesSnapshot.values.toList() ?? const [])
          ..sort((a, b) => a.albumKey.compareTo(b.albumKey));
    final albumMarathonPrefs = [
      for (final m in sortedMarathonPrefs)
        BackupAlbumMarathonPrefs(
          albumKey: m.albumKey,
          introSkipEnabled: m.introSkipEnabled,
          introDurationMs: m.introDurationMs,
          useMkvChapters: m.useMkvChapters,
          preferredAudioLang: m.preferredAudioLang,
          preferredSubLang: m.preferredSubLang,
          updatedAt: m.updatedAt,
        ),
    ];

    final sortedIntros =
        (_episodeIntros?.entriesSnapshot.values.toList() ?? const [])
          ..sort((a, b) => a.assetId.compareTo(b.assetId));
    final episodeIntros = [
      for (final e in sortedIntros)
        BackupEpisodeIntro(
          assetKey: e.assetId,
          startMs: e.startMs,
          endMs: e.endMs,
          confidence: e.confidence,
          updatedAt: e.updatedAt,
        ),
    ];

    final sortedNotes =
        (_assetNotes?.entriesSnapshot.values.toList() ?? <AssetNoteEntry>[])
          ..sort((a, b) => a.assetId.compareTo(b.assetId));
    final assetNotes = [
      for (final n in sortedNotes)
        BackupAssetNote(
          assetKey: n.assetId,
          note: n.note,
          updatedAt: n.updatedAt,
        ),
    ];

    return BackupPayload(
      exportedAt: DateTime.now().millisecondsSinceEpoch,
      assets: assets,
      favorites: favorites,
      tags: tags,
      virtualAlbums: virtualAlbums,
      albumGroups: albumGroups,
      albumOrder: Map.of(_groups.positionsSnapshot),
      cinematicSegments: cinematicSegments,
      colorPresets: colorPresets,
      albumCovers: albumCovers,
      albumMarathonPrefs: albumMarathonPrefs,
      episodeIntros: episodeIntros,
      assetNotes: assetNotes,
    );
  }

  static String _remapMemberKey(String key, Map<int, int> albumIdMap) {
    if (!key.startsWith('valbum:')) return key;
    final oldId = int.tryParse(key.substring('valbum:'.length));
    if (oldId == null) return key;
    final mapped = albumIdMap[oldId];
    return mapped != null ? 'valbum:$mapped' : key;
  }

  static String _remapOrderKey(
    String key,
    Map<int, int> albumIdMap,
    Map<int, int> groupIdMap,
  ) {
    if (key.startsWith('valbum:')) return _remapMemberKey(key, albumIdMap);
    if (key.startsWith('group:')) {
      final oldId = int.tryParse(key.substring('group:'.length));
      if (oldId != null && groupIdMap.containsKey(oldId)) {
        return 'group:${groupIdMap[oldId]}';
      }
    }
    return key;
  }

  static String _backupFileName(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return 'galliera-backup-'
        '${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}.json';
  }

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    if (_listening) {
      _favorites.removeListener(_onStoreChanged);
      _tags.removeListener(_onStoreChanged);
      _virtualAlbums.removeListener(_onStoreChanged);
      _groups.removeListener(_onStoreChanged);
      _cinematic.removeListener(_onStoreChanged);
      _colorPresets?.removeListener(_onStoreChanged);
      _albumCovers?.removeListener(_onStoreChanged);
      _marathonPrefs?.removeListener(_onStoreChanged);
      _episodeIntros?.removeListener(_onStoreChanged);
      _assetNotes?.removeListener(_onStoreChanged);
    }
    super.dispose();
  }
}

/// Menyediakan [BackupService] ke seluruh subtree aplikasi.
class BackupScope extends InheritedWidget {
  const BackupScope({super.key, required this.service, required super.child});

  final BackupService service;

  static BackupService? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<BackupScope>()?.service;

  static BackupService of(BuildContext context) {
    final service = maybeOf(context);
    assert(service != null, 'BackupScope tidak ditemukan di tree');
    return service!;
  }

  @override
  bool updateShouldNotify(BackupScope oldWidget) =>
      service != oldWidget.service;
}
