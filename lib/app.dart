import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/theme/app_theme.dart';
import 'data/album_cover_store.dart';
import 'data/album_group_store.dart';
import 'data/album_sort_store.dart';
import 'data/asset_note_store.dart';
import 'data/backup_service.dart';
import 'data/cinematic_store.dart';
import 'data/clip_basket_store.dart';
import 'data/clip_origin_store.dart';
import 'data/color_preset_store.dart';
import 'data/episode_intro_store.dart';
import 'data/favorites_store.dart';
import 'data/gallery_controller.dart';
import 'data/gallery_controller_scope.dart';
import 'data/local_db.dart';
import 'data/marathon_prefs_store.dart';
import 'data/media_index_cache.dart';
import 'data/media_trash.dart';
import 'data/original_backup_store.dart';
import 'data/tag_store.dart';
import 'data/thumb_disk_cache.dart';
import 'data/thumb_prewarmer.dart';
import 'data/vault_store.dart';
import 'data/virtual_album_store.dart';
import 'data/watch_progress_store.dart';
import 'features/album_groups/album_group_scope.dart';
import 'features/shell/gallery_shell.dart';
import 'features/tags/tag_sheet.dart';
import 'features/trash/trash_flow.dart';
import 'features/vault/vault_scope.dart';
import 'features/virtual_albums/virtual_album_scope.dart';
import 'player/mini_player_controller.dart';
import 'player/widgets/mini_player_overlay.dart';
import 'widgets/asset_tile.dart' show ThumbnailCache;

class GallieraApp extends StatefulWidget {
  const GallieraApp({super.key});

  @override
  State<GallieraApp> createState() => _GallieraAppState();
}

class _GallieraAppState extends State<GallieraApp> with WidgetsBindingObserver {
  final LocalDb _db = LocalDb();
  late final GalleryController _controller = GalleryController(
    indexCache: MediaIndexCache(_db),
  );
  late final FavoritesStore _favorites = FavoritesStore(_db);
  late final TagStore _tags = TagStore(_db);
  late final ClipOriginStore _clips = ClipOriginStore(_db);
  late final ClipBasketStore _clipBasket = ClipBasketStore(_db);
  late final OriginalBackupStore _backups = OriginalBackupStore(_db);
  late final CinematicStore _cinematic = CinematicStore(_db);
  late final ColorPresetStore _colorPresets = ColorPresetStore(_db);
  late final VirtualAlbumStore _virtualAlbums = VirtualAlbumStore(_db, _clips);
  late final AlbumGroupStore _groups = AlbumGroupStore(_db);
  late final AlbumCoverStore _albumCovers = AlbumCoverStore(_db);
  late final MarathonPrefsStore _marathonPrefs = MarathonPrefsStore(_db);
  late final EpisodeIntroStore _episodeIntros = EpisodeIntroStore(_db);
  late final AssetNoteStore _assetNotes = AssetNoteStore(_db);
  late final AlbumSortStore _albumSort = AlbumSortStore(_db);
  late final WatchProgressStore _watchProgress = WatchProgressStore(_db);
  late final VaultStore _vault = VaultStore(_db);
  late final TrashStore _trash = TrashStore(_controller);
  late final MiniPlayerController _miniPlayer = MiniPlayerController(
    watchProgress: _watchProgress,
  );
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  final ThumbPrewarmer _prewarmer = ThumbPrewarmer();
  late final BackupService _backup = BackupService(
    db: _db,
    favorites: _favorites,
    tags: _tags,
    virtualAlbums: _virtualAlbums,
    groups: _groups,
    cinematic: _cinematic,
    colorPresets: _colorPresets,
    albumCovers: _albumCovers,
    marathonPrefs: _marathonPrefs,
    episodeIntros: _episodeIntros,
    assetNotes: _assetNotes,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Batasi imageCache Flutter agar lega untuk fling lintas beberapa bulan
    // namun tetap aman di perangkat ber-RAM ketat.
    final imageCache = PaintingBinding.instance.imageCache;
    imageCache.maximumSize = 750;
    imageCache.maximumSizeBytes = 128 << 20;
    // Hangatkan indeks cache thumbnail disk sedini mungkin (tidak memakai
    // executor sqflite) agar `cachedFileSync` sudah hit sejak frame cold start.
    unawaited(ThumbDiskCache.instance.warmIndexInBackground());
    // Prioritaskan bootstrap galeri & media_cache sebelum store sekunder agar
    // pembacaan index grid tidak mengantre di executor sqflite.
    _controller.addListener(_onGalleryStatus);
    _controller.addListener(_onGalleryForPrewarm);
    unawaited(_controller.bootstrap());
    unawaited(
      _controller.initialCacheReady.then((_) => _loadSecondaryStores()),
    );
  }

  final Completer<void> _virtualAlbumsLoaded = Completer<void>();
  bool _secondaryLoaded = false;
  bool _coversLoaded = false;

  void _loadSecondaryStores() {
    if (!mounted || _secondaryLoaded) return;
    _secondaryLoaded = true;
    final favoritesLoaded = _favorites.load();
    final tagsLoaded = _tags.load();
    final groupsLoaded = _groups.load();
    final albumCoversLoaded = _albumCovers.load();
    final marathonPrefsLoaded = _marathonPrefs.load();
    final episodeIntrosLoaded = _episodeIntros.load();
    final assetNotesLoaded = _assetNotes.load();
    unawaited(_clips.load());
    unawaited(_clipBasket.load());
    unawaited(_albumSort.load());
    unawaited(_watchProgress.load());
    unawaited(_backups.load());
    unawaited(_vault.load());
    final cinematicLoaded = _cinematic.load();
    final colorPresetsLoaded = _colorPresets.load();
    final valbumFuture = _virtualAlbums.load().whenComplete(() {
      if (!_virtualAlbumsLoaded.isCompleted) {
        _virtualAlbumsLoaded.complete();
      }
    });
    unawaited(
      _backup.load(
        storesLoaded: Future.wait([
          favoritesLoaded,
          tagsLoaded,
          groupsLoaded,
          cinematicLoaded,
          colorPresetsLoaded,
          albumCoversLoaded,
          marathonPrefsLoaded,
          episodeIntrosLoaded,
          assetNotesLoaded,
          valbumFuture,
        ]),
      ),
    );
  }

  void _onGalleryStatus() {
    final status = _controller.status;
    if (_coversLoaded ||
        !_controller.hasAccess ||
        (status != GalleryStatus.ready && status != GalleryStatus.empty)) {
      return;
    }
    _coversLoaded = true;
    _controller.removeListener(_onGalleryStatus);
    unawaited(_favorites.refreshCover());
    unawaited(_albumCovers.resolveAll());
    unawaited(
      _virtualAlbumsLoaded.future.then(
        (_) => _virtualAlbums.refreshCoversIfStale(),
      ),
    );
    // Jumlah item Sampah untuk baris Sampah di tab Album.
    unawaited(_trash.load());
  }

  void _onGalleryForPrewarm() {
    if (!_controller.hasAccess) return;
    final recents = _controller.recents;
    if (recents.isNotEmpty) {
      _prewarmer.schedule(recents);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _miniPlayer.handleAppLifecycleState(state);
    if (state == AppLifecycleState.hidden) {
      _prewarmer.pause();
      _vault.lock();
    } else if (state == AppLifecycleState.paused) {
      _prewarmer.pause();
      _vault.lock();
      // Pangkas ringan cache bytes saja; biarkan `imageCache` & live images
      // tetap hidup agar kembali dari Home / switch app tidak memutihkan grid.
      ThumbnailCache.trimTo(400);
    } else if (state == AppLifecycleState.resumed) {
      _prewarmer.resume();
      _controller.refreshOnResume();
    }
  }

  @override
  void didHaveMemoryPressure() {
    // Pembersihan penuh hanya dijalankan saat OS mengirim sinyal tekanan memori.
    final imageCache = PaintingBinding.instance.imageCache;
    imageCache.clear();
    imageCache.clearLiveImages();
    ThumbnailCache.trimTo(60);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onGalleryStatus);
    _controller.removeListener(_onGalleryForPrewarm);
    _prewarmer.dispose();
    _controller.dispose();
    _favorites.dispose();
    _tags.dispose();
    _virtualAlbums.dispose();
    _clips.dispose();
    _clipBasket.dispose();
    _backups.dispose();
    _cinematic.dispose();
    _colorPresets.dispose();
    _groups.dispose();
    _albumCovers.dispose();
    _marathonPrefs.dispose();
    _episodeIntros.dispose();
    _assetNotes.dispose();
    _albumSort.dispose();
    _watchProgress.dispose();
    _miniPlayer.dispose();
    _vault.dispose();
    _trash.dispose();
    _backup.dispose();
    unawaited(_db.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GalleryControllerScope(
      controller: _controller,
      child: BackupScope(
        service: _backup,
        child: WatchProgressScope(
          store: _watchProgress,
          child: AlbumSortScope(
            store: _albumSort,
            child: AlbumCoverScope(
              store: _albumCovers,
              child: MarathonPrefsScope(
                store: _marathonPrefs,
                child: EpisodeIntroScope(
                  store: _episodeIntros,
                  child: AssetNoteScope(
                    store: _assetNotes,
                    child: ClipBasketScope(
                      store: _clipBasket,
                      child: CinematicScope(
                        store: _cinematic,
                        child: ColorPresetScope(
                          store: _colorPresets,
                          child: OriginalBackupScope(
                            store: _backups,
                            child: ClipOriginScope(
                              store: _clips,
                              child: TagScope(
                                store: _tags,
                                child: VirtualAlbumScope(
                                  store: _virtualAlbums,
                                  child: AlbumGroupScope(
                                    store: _groups,
                                    child: VaultScope(
                                      store: _vault,
                                      child: TrashScope(
                                        store: _trash,
                                        child: MiniPlayerScope(
                                          controller: _miniPlayer,
                                          child: MaterialApp(
                                            navigatorKey: _navigatorKey,
                                            title: 'Galliera',
                                            debugShowCheckedModeBanner: false,
                                            theme: AppTheme.light(),
                                            darkTheme: AppTheme.dark(),
                                            themeMode: ThemeMode.system,
                                            // UI berbahasa Indonesia: date/time picker, tooltip bawaan, dll.
                                            locale: const Locale('id'),
                                            supportedLocales: const [
                                              Locale('id'),
                                            ],
                                            localizationsDelegates:
                                                GlobalMaterialLocalizations
                                                    .delegates,
                                            builder: (context, child) =>
                                                MiniPlayerOverlay(
                                                  navigatorKey: _navigatorKey,
                                                  child:
                                                      child ??
                                                      const SizedBox.shrink(),
                                                ),
                                            home: GalleryShell(
                                              controller: _controller,
                                              favorites: _favorites,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
