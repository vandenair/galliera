import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:galliera/data/album_cover_store.dart';
import 'package:galliera/data/album_group_store.dart';
import 'package:galliera/data/backup_codec.dart';
import 'package:galliera/data/backup_saf.dart';
import 'package:galliera/data/backup_service.dart';
import 'package:galliera/data/cinematic_store.dart';
import 'package:galliera/data/clip_origin_store.dart';
import 'package:galliera/data/color_preset_store.dart';
import 'package:galliera/data/episode_intro_store.dart';
import 'package:galliera/data/favorites_store.dart';
import 'package:galliera/data/local_db.dart';
import 'package:galliera/data/marathon_prefs_store.dart';
import 'package:galliera/data/tag_store.dart';
import 'package:galliera/data/virtual_album_store.dart';
import 'package:galliera/editor/photo_edit_state.dart';
import 'package:photo_manager/photo_manager.dart';

class _FakeBackupSaf implements BackupSafBackend {
  BackupFolderInfo? folderToPick;
  bool folderAccess = true;
  BackupReadFile? fileToRead;
  Map<String, MediaFingerprint> byId = {};
  List<MediaFingerprint> allMedia = [];
  final List<
    ({String treeUri, String fileName, String content, int maxVersions})
  >
  writes = [];

  @override
  Future<BackupFolderInfo?> pickFolder() async => folderToPick;

  @override
  Future<bool> hasFolderAccess(String treeUri) async => folderAccess;

  @override
  Future<BackupWriteResult> writeBackup({
    required String treeUri,
    required String fileName,
    required String content,
    int maxVersions = 3,
  }) async {
    writes.add((
      treeUri: treeUri,
      fileName: fileName,
      content: content,
      maxVersions: maxVersions,
    ));
    return BackupWriteResult(ok: true, fileName: fileName, kept: 1);
  }

  @override
  Future<BackupReadFile?> pickAndReadBackup() async => fileToRead;

  @override
  Future<Map<String, MediaFingerprint>> queryFingerprintsByIds(
    List<String> ids,
  ) async => {
    for (final id in ids)
      if (byId.containsKey(id)) id: byId[id]!,
  };

  @override
  Future<List<MediaFingerprint>> queryAllFingerprints() async => allMedia;
}

void main() {
  group('BackupPayload codec', () {
    test('encode dan decode round-trip seluruh bagian JSON v1', () {
      const payload = BackupPayload(
        exportedAt: 1732612345678,
        assets: {
          '101': BackupAssetKey(
            relPath: 'DCIM/Camera/',
            name: 'IMG_001.jpg',
            size: 123456,
            dateTaken: 1732600000000,
            hintId: '101',
          ),
          '202': BackupAssetKey(
            relPath: 'Movies/Klip/',
            name: 'VID_002.mp4',
            size: 9876543,
            dateTaken: 1732605000000,
            hintId: '202',
          ),
        },
        favorites: [BackupFavorite(assetKey: '101', addedAt: 1732601000000)],
        tags: [
          BackupTag(name: 'liburan', assets: ['101', '202']),
        ],
        virtualAlbums: [
          BackupVirtualAlbum(
            id: 5001,
            name: 'CapCut Mentahan',
            createdAt: 1732600100000,
            items: [
              BackupVirtualAlbumItem(assetKey: '202', addedAt: 1732600200000),
            ],
          ),
        ],
        albumGroups: [
          BackupAlbumGroup(
            id: 6001,
            name: 'Proyek',
            createdAt: 1732600300000,
            members: [
              BackupGroupMember(
                memberKey: 'valbum:5001',
                addedAt: 1732600400000,
              ),
            ],
          ),
        ],
        albumOrder: {'group:6001': 0, 'valbum:5001': 0},
        cinematicSegments: [
          BackupCinematicSegment(
            assetKey: '202',
            startMs: 3000,
            endMs: 9000,
            barPct: 0.10,
            transitionMs: 500,
          ),
        ],
        colorPresets: [
          BackupColorPreset(
            id: 7001,
            name: 'Senja Hangat',
            filterId: 'hangat',
            filterIntensity: 0.85,
            brightness: 8,
            contrast: 12,
            saturation: 5,
            warmth: 24,
            createdAt: 1732600500000,
            updatedAt: 1732600600000,
          ),
        ],
        albumCovers: [
          BackupAlbumCover(
            albumKey: 'valbum:5001',
            assetKey: '202',
            updatedAt: 1732600700000,
          ),
        ],
        albumMarathonPrefs: [
          BackupAlbumMarathonPrefs(
            albumKey: 'valbum:5001',
            introSkipEnabled: true,
            introDurationMs: 90000,
            useMkvChapters: true,
            preferredAudioLang: 'ja',
            preferredSubLang: 'id',
            updatedAt: 1732600800000,
          ),
        ],
        episodeIntros: [
          BackupEpisodeIntro(
            assetKey: '202',
            startMs: 60000,
            endMs: 150000,
            confidence: 0.92,
            updatedAt: 1732600900000,
          ),
        ],
      );

      final raw = payload.encode();
      final decoded = BackupPayload.decode(raw);

      expect(decoded.version, kBackupSchemaVersion);
      expect(decoded.exportedAt, 1732612345678);
      expect(decoded.assets.length, 2);
      expect(decoded.assets['101']!.relPath, 'DCIM/Camera/');
      expect(decoded.favorites.single.assetKey, '101');
      expect(decoded.tags.single.name, 'liburan');
      expect(decoded.tags.single.assets, ['101', '202']);
      expect(decoded.virtualAlbums.single.name, 'CapCut Mentahan');
      expect(decoded.virtualAlbums.single.items.single.assetKey, '202');
      expect(
        decoded.albumGroups.single.members.single.memberKey,
        'valbum:5001',
      );
      expect(decoded.albumOrder['group:6001'], 0);
      expect(decoded.cinematicSegments.single.startMs, 3000);
      expect(decoded.cinematicSegments.single.endMs, 9000);
      expect(decoded.colorPresets.single.name, 'Senja Hangat');
      expect(decoded.colorPresets.single.filterId, 'hangat');
      expect(decoded.colorPresets.single.filterIntensity, 0.85);
      expect(decoded.colorPresets.single.warmth, 24);
      expect(decoded.albumCovers.single.albumKey, 'valbum:5001');
      expect(decoded.albumCovers.single.assetKey, '202');
      expect(decoded.albumCovers.single.updatedAt, 1732600700000);
      expect(decoded.albumMarathonPrefs.single.albumKey, 'valbum:5001');
      expect(decoded.albumMarathonPrefs.single.introSkipEnabled, isTrue);
      expect(decoded.albumMarathonPrefs.single.introDurationMs, 90000);
      expect(decoded.albumMarathonPrefs.single.useMkvChapters, isTrue);
      expect(decoded.albumMarathonPrefs.single.preferredAudioLang, 'ja');
      expect(decoded.albumMarathonPrefs.single.preferredSubLang, 'id');
      expect(decoded.episodeIntros.single.assetKey, '202');
      expect(decoded.episodeIntros.single.startMs, 60000);
      expect(decoded.episodeIntros.single.endMs, 150000);
      expect(decoded.episodeIntros.single.confidence, closeTo(0.92, 0.001));
    });

    test('decode tetap kompatibel dengan JSON lama tanpa colorPresets', () {
      const legacyJson = '''
      {
        "version": 1,
        "exportedAt": 1732612345678,
        "app": "galliera",
        "assets": {},
        "favorites": [],
        "tags": [],
        "virtualAlbums": [],
        "albumGroups": [],
        "albumOrder": {},
        "cinematicSegments": []
      }
      ''';
      final decoded = BackupPayload.decode(legacyJson);
      expect(decoded.version, kBackupSchemaVersion);
      expect(decoded.colorPresets, isEmpty);
      expect(decoded.albumCovers, isEmpty);
      expect(decoded.albumMarathonPrefs, isEmpty);
      expect(decoded.episodeIntros, isEmpty);
    });

    test('encodeCanonical mengabaikan perbedaan exportedAt', () {
      const a = BackupPayload(
        exportedAt: 1000,
        assets: {},
        favorites: [BackupFavorite(assetKey: '1', addedAt: 10)],
        tags: [],
        virtualAlbums: [],
        albumGroups: [],
        albumOrder: {},
        cinematicSegments: [],
      );
      const b = BackupPayload(
        exportedAt: 999999,
        assets: {},
        favorites: [BackupFavorite(assetKey: '1', addedAt: 10)],
        tags: [],
        virtualAlbums: [],
        albumGroups: [],
        albumOrder: {},
        cinematicSegments: [],
      );
      expect(a.encodeCanonical(), equals(b.encodeCanonical()));
    });

    test('decode menolak JSON rusak dan versi tak didukung', () {
      expect(() => BackupPayload.decode('bukan json'), throwsFormatException);
      expect(() => BackupPayload.decode('{}'), throwsFormatException);
      expect(
        () => BackupPayload.decode('{"version": 99}'),
        throwsFormatException,
      );
    });
  });

  group('BackupMatcher pencocokan berlapis', () {
    test('mencocokkan lapisan 1 sampai 5 dan melewati item yang hilang', () {
      const backupAssets = {
        // Lapisan 1: hintId + nama sama
        'k1': BackupAssetKey(
          relPath: 'DCIM/Camera/',
          name: 'IMG_1.jpg',
          size: 1000,
          dateTaken: 100000,
          hintId: '10',
        ),
        // Lapisan 2: hintId berubah, relPath + name + size cocok
        'k2': BackupAssetKey(
          relPath: 'DCIM/Camera/',
          name: 'IMG_2.jpg',
          size: 2000,
          dateTaken: 200000,
          hintId: '999',
        ),
        // Lapisan 3: pindah folder, name + size + dateTaken (±2 dtk) cocok
        'k3': BackupAssetKey(
          relPath: 'DCIM/Lama/',
          name: 'VID_3.mp4',
          size: 3000,
          dateTaken: 300000,
          hintId: '998',
        ),
        // Lapisan 4: name + size cocok, pilih dateTaken terdekat
        'k4': BackupAssetKey(
          relPath: 'Download/',
          name: 'DUP.jpg',
          size: 4000,
          dateTaken: 450000,
          hintId: '997',
        ),
        // Lapisan 5: ukuran berubah (edit/EXIF), relPath + name cocok
        'k5': BackupAssetKey(
          relPath: 'Pictures/Edit/',
          name: 'EDITED.jpg',
          size: 5000,
          dateTaken: 500000,
          hintId: '996',
        ),
        // Hilang: tidak ada di perangkat (hintId dipakai file lain)
        'k_missing': BackupAssetKey(
          relPath: 'DCIM/Camera/',
          name: 'DELETED.jpg',
          size: 9999,
          dateTaken: 600000,
          hintId: '77',
        ),
      };

      const deviceMedia = [
        MediaFingerprint(
          id: '10',
          relPath: 'DCIM/Camera/',
          name: 'IMG_1.jpg',
          size: 1000,
          dateTaken: 100000,
        ),
        MediaFingerprint(
          id: '20',
          relPath: 'DCIM/Camera/',
          name: 'img_2.JPG',
          size: 2000,
          dateTaken: 200000,
        ),
        MediaFingerprint(
          id: '30',
          relPath: 'Movies/Baru/',
          name: 'VID_3.mp4',
          size: 3000,
          dateTaken: 301500, // dalam toleransi ±2000 ms
        ),
        MediaFingerprint(
          id: '40a',
          relPath: 'Pictures/A/',
          name: 'DUP.jpg',
          size: 4000,
          dateTaken: 100000,
        ),
        MediaFingerprint(
          id: '40b',
          relPath: 'Pictures/B/',
          name: 'DUP.jpg',
          size: 4000,
          dateTaken: 440000, // lebih dekat ke 450000
        ),
        MediaFingerprint(
          id: '50',
          relPath: 'Pictures/Edit/',
          name: 'EDITED.jpg',
          size: 5234, // ukuran berubah
          dateTaken: 500000,
        ),
        // ID 77 dipakai file berbeda sama sekali → tidak boleh false match
        MediaFingerprint(
          id: '77',
          relPath: 'Download/',
          name: 'LAIN.png',
          size: 123,
          dateTaken: 700000,
        ),
      ];

      final res = BackupMatcher.match(backupAssets, deviceMedia);
      expect(res.totalCount, 6);
      expect(res.matchedCount, 5);
      expect(res.resolvedIds['k1'], '10');
      expect(res.resolvedIds['k2'], '20');
      expect(res.resolvedIds['k3'], '30');
      expect(res.resolvedIds['k4'], '40b');
      expect(res.resolvedIds['k5'], '50');
      expect(res.resolvedIds.containsKey('k_missing'), isFalse);
    });
  });

  group('formatBackupRelativeTime', () {
    test('memformat waktu relatif bahasa Indonesia', () {
      final now = DateTime(2026, 11, 26, 16, 0, 0);
      expect(formatBackupRelativeTime(null, now: now), 'Belum pernah');
      expect(
        formatBackupRelativeTime(
          now.subtract(const Duration(seconds: 30)),
          now: now,
        ),
        'Baru saja',
      );
      expect(
        formatBackupRelativeTime(
          now.subtract(const Duration(minutes: 12)),
          now: now,
        ),
        '12 menit lalu',
      );
      expect(
        formatBackupRelativeTime(
          now.subtract(const Duration(hours: 3)),
          now: now,
        ),
        '3 jam lalu',
      );
      expect(
        formatBackupRelativeTime(
          now.subtract(const Duration(days: 2)),
          now: now,
        ),
        '2 hari lalu',
      );
      expect(
        formatBackupRelativeTime(
          now.subtract(const Duration(days: 14)),
          now: now,
        ),
        '2 minggu lalu',
      );
      expect(
        formatBackupRelativeTime(DateTime(2026, 9, 5, 10, 0), now: now),
        '05/09/2026',
      );
    });
  });

  group('BackupService auto-export debounce & restore prompt', () {
    test(
      'debounce menggabungkan perubahan cepat & kartu hilang saat DB terisi',
      () async {
        SharedPreferences.setMockInitialValues({});
        final db = LocalDb();
        final favorites = FavoritesStore(db);
        final tags = TagStore(db);
        final clips = ClipOriginStore(db);
        final virtualAlbums = VirtualAlbumStore(db, clips);
        final groups = AlbumGroupStore(db);
        final cinematic = CinematicStore(db);
        final colorPresets = ColorPresetStore(db);
        final albumCovers = AlbumCoverStore(db);
        final marathonPrefs = MarathonPrefsStore(db);
        final episodeIntros = EpisodeIntroStore(db);
        final saf = _FakeBackupSaf()
          ..folderToPick = const BackupFolderInfo(
            uri: 'content://tree/backup',
            displayName: 'Download/Galliera',
          )
          ..byId = {
            '101': const MediaFingerprint(
              id: '101',
              relPath: 'DCIM/Camera/',
              name: 'IMG_101.jpg',
              size: 1024,
              dateTaken: 1732600000000,
            ),
          };

        final service = BackupService(
          db: db,
          favorites: favorites,
          tags: tags,
          virtualAlbums: virtualAlbums,
          groups: groups,
          cinematic: cinematic,
          colorPresets: colorPresets,
          albumCovers: albumCovers,
          marathonPrefs: marathonPrefs,
          episodeIntros: episodeIntros,
          saf: saf,
          debounceDuration: const Duration(milliseconds: 50),
        );

        await service.load();
        expect(service.shouldShowRestorePrompt, isTrue);

        final picked = await service.pickFolder();
        expect(picked, isTrue);
        expect(service.hasFolder, isTrue);
        expect(service.folderName, 'Download/Galliera');

        // Perubahan beruntun → harus di-debounce jadi 1 kali tulis.
        favorites.setFavorite('101', true);
        tags.add('101', 'favoritku');
        colorPresets.create(
          name: 'Preset Uji',
          edit: const PhotoEdit(
            filterId: 'hangat',
            intensity: 0.7,
            adjust: {AdjustTool.warmth: 15},
          ),
        );
        albumCovers.setCover(
          '__favorites__',
          AssetEntity(id: '101', typeInt: 1, width: 100, height: 100),
        );
        marathonPrefs.save(
          const AlbumMarathonPrefs(
            albumKey: 'valbum:5001',
            introSkipEnabled: true,
            introDurationMs: 90000,
            preferredAudioLang: 'ja',
            preferredSubLang: 'id',
          ),
        );
        episodeIntros.saveBatch(const [
          EpisodeIntro(
            assetId: '101',
            startMs: 12000,
            endMs: 102000,
            confidence: 0.89,
            updatedAt: 1732600900000,
          ),
        ]);
        expect(service.shouldShowRestorePrompt, isFalse);

        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(saf.writes.length, 1);
        expect(saf.writes.single.maxVersions, 3);
        expect(saf.writes.single.fileName, startsWith('galliera-backup-'));
        expect(saf.writes.single.fileName, endsWith('.json'));

        final exported = BackupPayload.decode(saf.writes.single.content);
        expect(exported.favorites.single.assetKey, '101');
        expect(exported.assets['101']!.name, 'IMG_101.jpg');
        expect(exported.tags.single.name, 'favoritku');
        expect(exported.colorPresets.single.name, 'Preset Uji');
        expect(exported.colorPresets.single.warmth, 15);
        expect(exported.albumCovers.single.albumKey, '__favorites__');
        expect(exported.albumCovers.single.assetKey, '101');
        expect(exported.albumMarathonPrefs.single.albumKey, 'valbum:5001');
        expect(exported.albumMarathonPrefs.single.preferredAudioLang, 'ja');
        expect(exported.albumMarathonPrefs.single.preferredSubLang, 'id');
        expect(exported.episodeIntros.single.assetKey, '101');
        expect(exported.episodeIntros.single.startMs, 12000);
        expect(exported.episodeIntros.single.endMs, 102000);

        service.dispose();
        favorites.dispose();
        tags.dispose();
        virtualAlbums.dispose();
        groups.dispose();
        cinematic.dispose();
        colorPresets.dispose();
        albumCovers.dispose();
        marathonPrefs.dispose();
        episodeIntros.dispose();
      },
    );

    test('BackupRestoreSummary format ringkasan sesuai PRD', () {
      const summary = BackupRestoreSummary(
        matchedItems: 182,
        totalItems: 190,
        favoritesRestored: 40,
        tagsRestored: 5,
        virtualAlbumsRestored: 3,
        albumGroupsRestored: 1,
        orderEntriesRestored: 4,
        cinematicSegmentsRestored: 2,
        colorPresetsRestored: 3,
        albumCoversRestored: 2,
        marathonPrefsRestored: 1,
        episodeIntrosRestored: 6,
      );
      expect(summary.summaryLine, '182 dari 190 item ditemukan');
      expect(summary.colorPresetsRestored, 3);
      expect(summary.albumCoversRestored, 2);
      expect(summary.marathonPrefsRestored, 1);
      expect(summary.episodeIntrosRestored, 6);
    });
  });
}
