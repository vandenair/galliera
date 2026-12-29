import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/pictures/grid_filter_helper.dart';
import '../models/date_section.dart';
import 'album_memory_cache.dart';
import 'album_sections.dart';
import 'gallery_repository.dart';
import 'media_edit.dart';
import 'media_index_cache.dart';

export 'album_sections.dart' show ImportantFolder;
export '../features/pictures/grid_filter_helper.dart'
    show GridAspectRatio, GridFilterKind, GridFilterOptions;

enum GalleryStatus { unknown, denied, loading, ready, empty, error }

/// Filter chip di halaman Gambar.
enum GalleryFilter {
  all,
  photo,
  video,
  favorites,
  screenshot,
  uncategorized,
  edited,
  tag,
}

/// Satu sumber grid yang dipaging: Semua, Foto, atau Video.
class _Feed {
  List<AssetEntity> items = const [];
  int page = 0;
  bool hasMore = false;
  bool loaded = false;
  bool seededFromCache = false;
  bool loadingMore = false;

  /// Naik setiap halaman pertama dimuat ulang; hasil usang dibuang.
  int generation = 0;
}

/// Cover + jumlah item sebuah album, dimuat sekali lalu dibaca langsung oleh
/// kartu album (tidak diminta ulang setiap kartu muncul saat scroll).
class AlbumSummary {
  const AlbumSummary({required this.cover, required this.count});

  final AssetEntity? cover;
  final int count;
}

class GalleryController extends ChangeNotifier {
  GalleryController({
    GalleryRepository? repository,
    MediaIndexCache? indexCache,
  }) : _repository = repository ?? GalleryRepository(),
       _indexCache = indexCache {
    MediaEdit.changes.addListener(refreshNow);
  }

  final GalleryRepository _repository;
  final MediaIndexCache? _indexCache;
  final Completer<void> _initialCacheCompleter = Completer<void>();

  /// Selesai segera setelah pembacaan awal `media_cache` selesai, dipakai
  /// oleh [GallieraApp] untuk menunda store sekunder agar `media_cache` tidak
  /// berebut executor tunggal `sqflite` saat cold start.
  Future<void> get initialCacheReady => _initialCacheCompleter.future;

  GalleryStatus status = GalleryStatus.unknown;
  PermissionState? permission;
  bool get hasAccess => permission?.hasAccess ?? false;
  String? errorMessage;
  String searchQuery = '';

  /// Filter grid Gambar. Semua/Foto/Video masing-masing punya feed paging
  /// sendiri yang dimuat lebih dulu di background, jadi ganti chip instan
  /// dan posisi paging tiap filter diingat. Favorit diurus halaman Gambar
  /// (daftar dari FavoritesStore), begitu juga Tag (daftar dari TagStore).
  GalleryFilter filter = GalleryFilter.all;

  /// Nama tag saat [filter] = [GalleryFilter.tag].
  String? tagFilter;

  final Map<RequestType, _Feed> _feeds = {
    RequestType.common: _Feed(),
    RequestType.image: _Feed(),
    RequestType.video: _Feed(),
  };

  /// Cache LRU isi album yang baru dibuka (maks 8 album) agar buka ulang
  /// album besar instan tanpa spinner/skeleton (`R6b-lib`).
  final AlbumMemoryCache albumCache = AlbumMemoryCache();

  /// Feed yang sudah termuat di memori untuk [type] (`common` = Terbaru,
  /// `video` = Video), atau `null` bila belum pernah dimuat.
  List<AssetEntity>? cachedFeedFor(RequestType type) {
    final feed = _feeds[type];
    if (feed == null || !feed.loaded) return null;
    return feed.items;
  }

  bool feedHasMore(RequestType type) => _feeds[type]?.hasMore ?? false;

  bool isFeedSeededFromCache(RequestType type) =>
      _feeds[type]?.seededFromCache ?? false;

  static RequestType _typeOf(GalleryFilter filter) => switch (filter) {
    GalleryFilter.photo || GalleryFilter.screenshot => RequestType.image,
    GalleryFilter.video => RequestType.video,
    GalleryFilter.all ||
    GalleryFilter.favorites ||
    GalleryFilter.uncategorized ||
    GalleryFilter.edited ||
    GalleryFilter.tag => RequestType.common,
  };

  _Feed get _current => _feeds[_typeOf(filter)]!;

  /// Semua foto + video (tanpa filter); dipakai Cerita dan status kosong.
  List<AssetEntity> get recents => _feeds[RequestType.common]!.items;

  /// Isi grid Gambar untuk filter Semua/Foto/Video.
  List<AssetEntity> get filteredAssets => _current.items;

  /// Feed paging yang sedang tampil: hasil cari nama, atau feed filter.
  _Feed get _shown => _nameSearchActive && _search.loaded ? _search : _current;

  bool get hasMore => _shown.hasMore;
  bool get isLoadingMore => _shown.loadingMore;

  // ------------------------------------------------- cari nama (ISU-008)

  /// Hasil cari nama dari MediaStore (semua item, bukan hanya yang sudah
  /// termuat di grid), dipaging seperti feed biasa.
  final _Feed _search = _Feed();
  Timer? _searchDebounce;

  /// Cari nama file aktif (bukan `#tag`, bukan Favorit/Tag yang menyaring
  /// daftarnya sendiri).
  bool get _nameSearchActive =>
      searchQuery.trim().isNotEmpty && !isTagSearch && !usesOwnList;

  /// Cari nama sedang menunggu hasil pertama dari MediaStore.
  bool get searchPending => _nameSearchActive && !_search.loaded;

  /// Jalankan ulang kueri cari nama. [keepCount] = muat ulang sebanyak hasil
  /// yang sudah termuat (refresh galeri), bukan halaman pertama saja.
  Future<void> _runSearch({bool keepCount = false}) async {
    if (!_nameSearchActive) return;
    final feed = _search;
    final generation = ++feed.generation;
    final query = searchQuery.trim();
    final type = _typeOf(filter);
    final pages = keepCount && feed.loaded ? feed.page + 1 : 1;
    final count = pages * GalleryRepository.pageSize;
    List<AssetEntity> items;
    try {
      items = await _repository.searchRange(type, query, count);
    } catch (e) {
      // Kueri ditolak: pakai saringan item yang sudah termuat.
      debugPrint('Cari nama gagal: $e');
      items = applySearch(filteredAssets);
      if (generation != feed.generation) return;
      feed
        ..items = items
        ..hasMore = false
        ..loaded = true;
      notifyListeners();
      return;
    }
    if (generation != feed.generation) return;
    feed
      ..items = items
      ..page = pages - 1
      ..hasMore = items.length >= count
      ..loaded = true
      ..seededFromCache = false
      ..loadingMore = false;
    notifyListeners();
  }

  /// Kata kunci / filter berubah: hasil lama tidak berlaku. Selama kueri
  /// baru berjalan grid menampilkan saringan item yang sudah termuat.
  void _scheduleSearch() {
    _searchDebounce?.cancel();
    _search
      ..generation += 1
      ..loaded = false
      ..items = const []
      ..loadingMore = false;
    if (!_nameSearchActive) return;
    _searchDebounce = Timer(
      const Duration(milliseconds: 300),
      () => unawaited(_runSearch()),
    );
  }

  /// Feed filter aktif belum pernah termuat (jarang: prefetch belum selesai).
  bool get filterLoading => !usesOwnList && !_current.loaded;

  /// Filter yang isinya diurus halaman Gambar (bukan feed paging).
  bool get usesOwnList =>
      filter == GalleryFilter.favorites || filter == GalleryFilter.tag;

  /// Pencarian tag (`#...`): disaring halaman Gambar, bukan nama file.
  bool get isTagSearch => searchQuery.trim().startsWith('#');

  List<AssetPathEntity> albums = const [];

  /// Ringkasan per album (kunci: `AssetPathEntity.id`). Saat refresh,
  /// ringkasan lama tetap dipakai sampai yang baru siap, agar tidak berkedip.
  Map<String, AlbumSummary> albumSummaries = const {};
  int _summaryGeneration = 0;

  /// Path "semua video" (album Video) + ringkasannya. Disimpan terpisah dari
  /// [albumSummaries]: id path "semua" sama untuk tiap jenis media.
  AssetPathEntity? videoAlbum;
  AlbumSummary? videoSummary;

  /// Path "semua" foto + video (album Terbaru).
  AssetPathEntity? get allAlbum => albums.where((a) => a.isAll).firstOrNull;

  /// Folder Kamera/Screenshot/Download untuk "Album penting" (lihat
  /// [pickImportantFolders]). Dihitung ulang saat album/ringkasan berubah.
  Map<ImportantFolder, AssetPathEntity> get importantFolders =>
      _importantFolders ??= pickImportantFolders(
        albums.where((a) => !a.isAll),
        nameOf: (a) => a.name,
        countOf: (a) => albumSummaries[a.id]?.count,
      );
  Map<ImportantFolder, AssetPathEntity>? _importantFolders;

  /// Folder perangkat di luar "Album penting" (section "Album saya").
  List<AssetPathEntity> get otherAlbums {
    final important = {for (final a in importantFolders.values) a.id};
    return [
      for (final a in albums)
        if (!a.isAll && !important.contains(a.id)) a,
    ];
  }

  /// Jumlah kolom grid foto (pinch 2 jari), diingat di preferensi lokal.
  static const minGridColumns = 3;
  static const maxGridColumns = 5;
  static const _gridColumnsKey = 'grid_columns_v1';
  int gridColumns = 4;

  /// Notifier khusus jumlah kolom agar grid album tidak ikut rebuild oleh
  /// notifikasi controller lain (ISU-011).
  final ValueNotifier<int> gridColumnsNotifier = ValueNotifier<int>(4);

  /// Pengelompokan tanggal di halaman isi album (Hari/Bulan/Tahun),
  /// diingat di preferensi lokal.
  static const _albumGroupingKey = 'album_date_grouping_v1';
  DateGrouping albumGrouping = DateGrouping.day;

  /// Notifier khusus pengelompokan tanggal album agar grid album ikut
  /// rebuild tanpa mendengarkan seluruh [GalleryController] (ISU-011).
  final ValueNotifier<DateGrouping> albumGroupingNotifier =
      ValueNotifier<DateGrouping>(DateGrouping.day);

  /// Rasio petak grid (`1:1` / `3:4` / `4:5`), diingat di `SharedPreferences`
  /// (`F13a-lib`).
  static const _gridAspectRatioKey = 'grid_aspect_ratio_v1';
  GridAspectRatio gridAspectRatio = GridAspectRatio.square;
  final ValueNotifier<GridAspectRatio> gridAspectRatioNotifier =
      ValueNotifier<GridAspectRatio>(GridAspectRatio.square);

  /// Preferensi filter & eksklusi harian Tab Gambar (`F13a-lib`).
  static const _hideScreenshotsKey = 'hide_screenshots_pictures_v1';
  static const _hideSmallFilesKey = 'hide_small_files_v1';
  static const _excludedFoldersKey = 'excluded_folders_v1';
  bool hideScreenshotsInPictures = false;
  bool hideSmallFiles = true;
  Set<String> excludedFolders = const {};

  /// Naik tiap kali toggle Screenshot / `< 1 KB` / Exclude Folder berubah
  /// agar hanya listener terkait yang rebuild (tanpa `notifyListeners()` global).
  final ValueNotifier<int> gridFilterPrefsNotifier = ValueNotifier<int>(0);

  GridFilterOptions get gridFilterOptions => GridFilterOptions(
    hideScreenshotsInPictures: hideScreenshotsInPictures,
    hideSmallFiles: hideSmallFiles,
    excludedFolderKeys: excludedFolders,
  );

  /// Naik setiap kali isi galeri dimuat ulang karena berubah (perubahan
  /// MediaStore yang di-debounce, atau kembali ke aplikasi). Didengar halaman
  /// yang memuat isinya sendiri (isi album folder) — terpisah dari
  /// [notifyListeners] yang juga berbunyi saat ketik cari / ganti kolom.
  final ValueNotifier<int> libraryChanges = ValueNotifier(0);

  // Debounce untuk perubahan galeri (mis. setelah simpan screenshot/GIF),
  // agar satu burst notifikasi tidak memicu banyak refresh beruntun.
  Timer? _changeDebounce;

  List<AssetEntity> get visibleRecents {
    if (_nameSearchActive && _search.loaded) return _search.items;
    return applySearch(filteredAssets);
  }

  /// Saring [assets] dengan kata kunci pencarian (nama file).
  List<AssetEntity> applySearch(List<AssetEntity> assets) {
    final query = searchQuery.trim().toLowerCase();
    if (query.isEmpty || isTagSearch) return assets;
    return assets.where((asset) {
      final title = asset.title?.toLowerCase() ?? '';
      return title.contains(query);
    }).toList();
  }

  void setFilter(GalleryFilter next, {String? tag}) {
    final nextTag = next == GalleryFilter.tag ? tag : null;
    if (next == filter && nextTag == tagFilter) return;
    filter = next;
    tagFilter = nextTag;
    // Hasil cari nama mengikuti chip (Semua / Foto / Video).
    if (searchQuery.trim().isNotEmpty) _scheduleSearch();
    notifyListeners();
    if (filterLoading) unawaited(_reloadFeed(_typeOf(next)));
  }

  /// Muat (ulang) satu feed. Feed yang belum termuat mengambil halaman
  /// pertama; feed yang sudah termuat mengambil ulang semua halaman yang
  /// sudah ada (`(page + 1) × pageSize`, satu kueri), agar refresh (resume,
  /// simpan screenshot/GIF) tidak memotong grid ke 120 item dan posisi
  /// scroll tidak melompat. Isi lama tetap tampil sampai yang baru siap.
  Future<void> _reloadFeed(RequestType type, {bool notify = true}) async {
    final feed = _feeds[type]!;
    final generation = ++feed.generation;
    final pages = feed.loaded ? feed.page + 1 : 1;
    final count = pages * GalleryRepository.pageSize;
    List<AssetEntity> items;
    try {
      items = pages == 1
          ? await _repository.loadPage(type, 0)
          : await _repository.loadRange(type, count);
    } catch (e) {
      debugPrint('Muat ulang feed gagal: $e');
      items = const [];
    }
    if (generation != feed.generation) return;
    feed
      ..items = items
      ..page = pages - 1
      ..hasMore = items.length >= count
      ..loaded = true
      ..seededFromCache = false
      ..loadingMore = false;
    if (notify) notifyListeners();
  }

  Future<void> bootstrap() async {
    if (_indexCache == null) {
      status = GalleryStatus.loading;
      notifyListeners();
    }

    final permFuture = _repository.requestAccess();
    final gridFuture = _loadGridColumns();
    final cacheFuture =
        _indexCache?.loadRecents() ?? Future.value(const <AssetEntity>[]);

    await gridFuture;
    final cached = await cacheFuture;
    if (!_initialCacheCompleter.isCompleted) {
      _initialCacheCompleter.complete();
    }

    final hadCached = cached.isNotEmpty;
    if (hadCached) {
      final cachedPages =
          (cached.length / GalleryRepository.pageSize).ceil() - 1;
      _feeds[RequestType.common]!
        ..items = cached
        ..page = cachedPages < 0 ? 0 : cachedPages
        ..hasMore = true
        ..loaded = true
        ..seededFromCache = true
        ..loadingMore = false;
      _feeds[RequestType.image]!
        ..items = [
          for (final a in cached)
            if (a.type == AssetType.image) a,
        ]
        ..page = 0
        ..hasMore = true
        ..loaded = true
        ..seededFromCache = true
        ..loadingMore = false;
      _feeds[RequestType.video]!
        ..items = [
          for (final a in cached)
            if (a.type == AssetType.video) a,
        ]
        ..page = 0
        ..hasMore = true
        ..loaded = true
        ..seededFromCache = true
        ..loadingMore = false;
      status = GalleryStatus.ready;
      notifyListeners();
    } else if (status != GalleryStatus.loading) {
      status = GalleryStatus.loading;
      notifyListeners();
    }

    try {
      permission = await permFuture;
      if (!(permission?.hasAccess ?? false)) {
        if (hadCached) {
          unawaited(_indexCache?.clear());
          for (final feed in _feeds.values) {
            feed
              ..items = const []
              ..page = 0
              ..hasMore = false
              ..loaded = false
              ..loadingMore = false;
          }
        }
      }
      await _startIfGranted(silent: hadCached);
    } catch (error) {
      if (!hadCached) {
        _fail(error);
        notifyListeners();
      } else {
        debugPrint('Bootstrap galeri gagal (memakai cache): $error');
      }
    }
  }

  /// Izin sudah ada → muat galeri + dengarkan perubahan; belum → `denied`.
  Future<void> _startIfGranted({bool silent = false}) async {
    if (!(permission?.hasAccess ?? false)) {
      status = GalleryStatus.denied;
      notifyListeners();
      return;
    }
    await refresh(silent: silent);
    if (!_listening) {
      _listening = true;
      _repository.addChangeListener(_onLibraryChanged);
    }
  }

  bool _listening = false;
  bool _recheckingPermission = false;
  bool _dirtySinceRefresh = false;
  bool _checkingResume = false;
  DateTime? _lastResumeCheckAt;
  int? _lastKnownCount;
  String? _lastKnownTopId;
  int? _lastKnownTopModified;

  /// Kembali dari Pengaturan dengan status `denied`: cek izin tanpa dialog.
  Future<void> _recheckPermission() async {
    if (_recheckingPermission) return;
    _recheckingPermission = true;
    try {
      final state = await _repository.permissionState();
      if (!state.hasAccess || status != GalleryStatus.denied) return;
      permission = state;
      status = GalleryStatus.loading;
      notifyListeners();
      await _startIfGranted();
    } catch (error) {
      _fail(error);
      notifyListeners();
    } finally {
      _recheckingPermission = false;
    }
  }

  /// Halaman Pengaturan aplikasi (izin ditolak permanen).
  Future<void> openSettings() => _repository.openSettings();

  void _fail(Object error) {
    debugPrint('Muat galeri gagal: $error');
    status = GalleryStatus.error;
    // Pesan untuk pengguna; detail teknis hanya di log.
    errorMessage = 'Galeri tidak bisa dimuat';
  }

  // Dipanggil oleh PhotoManager tiap galeri berubah. Di-debounce supaya
  // simpan satu file tidak menyebabkan reload berkali-kali.
  void _onLibraryChanged() {
    _dirtySinceRefresh = true;
    _changeDebounce?.cancel();
    _changeDebounce = Timer(const Duration(milliseconds: 1000), () {
      // silent: jangan set status loading supaya grid tidak flicker,
      // list sudah terisi dan key pada tile menjaga thumbnail tetap.
      refresh(silent: true);
    });
  }

  /// Aplikasi kembali ke depan: lakukan dirty check ringan dulu agar tidak
  /// mengulang query penuh MediaStore setiap kali keluar-masuk ke Home.
  void refreshOnResume() {
    if (status == GalleryStatus.denied) {
      unawaited(_recheckPermission());
      return;
    }
    if (status != GalleryStatus.ready && status != GalleryStatus.empty) {
      return;
    }
    if (_dirtySinceRefresh) {
      refreshNow();
      return;
    }
    final now = DateTime.now();
    if (_lastResumeCheckAt != null &&
        now.difference(_lastResumeCheckAt!) < const Duration(seconds: 3)) {
      return;
    }
    _lastResumeCheckAt = now;
    unawaited(_checkAndRefreshIfDirty());
  }

  Future<void> _checkAndRefreshIfDirty() async {
    if (_checkingResume) return;
    _checkingResume = true;
    try {
      final all = allAlbum;
      if (all == null) {
        refreshNow();
        return;
      }
      final results = await Future.wait<Object?>([
        all.assetCountAsync,
        all.getAssetListRange(start: 0, end: 1),
      ]);
      final count = results[0] as int;
      final top = (results[1] as List<AssetEntity>).firstOrNull;
      final changed =
          (_lastKnownCount != null && count != _lastKnownCount) ||
          top?.id != _lastKnownTopId ||
          top?.modifiedDateSecond != _lastKnownTopModified;
      if (changed) {
        refreshNow();
      }
    } catch (_) {
      refreshNow();
    } finally {
      _checkingResume = false;
    }
  }

  /// Muat ulang sekarang (silent), tanpa menunggu debounce change listener.
  /// Dipakai setelah aksi Galliera sendiri mengubah galeri (buang ke
  /// Sampah, pulihkan, hapus) agar grid langsung mengikuti.
  void refreshNow() {
    if (status != GalleryStatus.ready && status != GalleryStatus.empty) return;
    _changeDebounce?.cancel();
    unawaited(refresh(silent: true));
  }

  Future<void> refresh({bool silent = false}) async {
    if (!silent) {
      status = GalleryStatus.loading;
      notifyListeners();
    }

    try {
      albums = await _repository.loadAlbums();
      _importantFolders = null;
      await _reloadFeed(RequestType.common, notify: false);
      // Filter aktif (bila Foto/Video) ikut dimuat sebelum tampil.
      final type = _typeOf(filter);
      if (type != RequestType.common) {
        await _reloadFeed(type, notify: false);
      }
      status = recents.isEmpty ? GalleryStatus.empty : GalleryStatus.ready;
      _dirtySinceRefresh = false;
      final top = recents.firstOrNull;
      _lastKnownTopId = top?.id;
      _lastKnownTopModified = top?.modifiedDateSecond;
      if (recents.isNotEmpty) {
        unawaited(_indexCache?.saveRecents(recents));
      } else {
        unawaited(_indexCache?.clear());
      }
    } catch (error) {
      if (!silent || recents.isEmpty) {
        _fail(error);
      } else {
        debugPrint('Silent refresh galeri gagal: $error');
      }
    }
    notifyListeners();
    if (silent) {
      libraryChanges.value++;
      unawaited(_runSearch(keepCount: true));
    }
    unawaited(_loadAlbumSummaries());
    // Feed filter lain dimuat di background agar ganti chip instan.
    unawaited(_prefetchOtherFeeds());
  }

  Future<void> _prefetchOtherFeeds() async {
    final active = _typeOf(filter);
    await Future.wait([
      for (final type in const [RequestType.image, RequestType.video])
        if (type != active) _reloadFeed(type),
    ]);
  }

  /// Muat cover + jumlah semua album sekaligus (paralel), lalu satu
  /// notifyListeners. Hasil usang (refresh baru sudah dimulai) dibuang.
  Future<void> _loadAlbumSummaries() async {
    final generation = ++_summaryGeneration;
    final list = albums;
    Future<AlbumSummary> summarize(AssetPathEntity album) async {
      final results = await Future.wait<Object?>([
        album.getAssetListRange(start: 0, end: 1),
        album.assetCountAsync,
      ]);
      final covers = results[0] as List<AssetEntity>;
      return AlbumSummary(cover: covers.firstOrNull, count: results[1] as int);
    }

    try {
      final video = await _repository.videoAlbum();
      final results = await Future.wait([
        Future.wait(
          list.map((album) async => MapEntry(album.id, await summarize(album))),
        ),
        if (video != null) summarize(video),
      ]);
      if (generation != _summaryGeneration) return;
      albumSummaries = Map.fromEntries(
        results[0] as List<MapEntry<String, AlbumSummary>>,
      );
      _importantFolders = null;
      videoAlbum = video;
      videoSummary = video == null ? null : results[1] as AlbumSummary;
      final all = allAlbum;
      if (all != null) {
        _lastKnownCount = albumSummaries[all.id]?.count;
      }
      notifyListeners();
    } catch (e) {
      debugPrint('Muat ringkasan album gagal: $e');
    }
  }

  Future<void> loadMore() async {
    if (_nameSearchActive) return _loadMoreSearch();
    final feed = _current;
    if (usesOwnList ||
        !feed.loaded ||
        !feed.hasMore ||
        feed.loadingMore ||
        searchQuery.isNotEmpty) {
      return;
    }
    final type = _typeOf(filter);
    final generation = feed.generation;
    feed.loadingMore = true;
    notifyListeners();

    try {
      final nextPage = feed.page + 1;
      final extra = await _repository.loadPage(type, nextPage);
      if (generation != feed.generation) return;
      feed
        ..items = [...feed.items, ...extra]
        ..hasMore = extra.length >= GalleryRepository.pageSize
        ..page = nextPage;
    } catch (e) {
      debugPrint('Muat halaman berikutnya gagal: $e');
    } finally {
      if (generation == feed.generation) feed.loadingMore = false;
      notifyListeners();
    }
  }

  Future<void> _loadGridColumns() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(_gridColumnsKey);
      if (saved != null) {
        gridColumns = saved.clamp(minGridColumns, maxGridColumns);
        gridColumnsNotifier.value = gridColumns;
      }
      final grouping = prefs.getString(_albumGroupingKey);
      albumGrouping = DateGrouping.values.firstWhere(
        (g) => g.name == grouping,
        orElse: () => DateGrouping.day,
      );
      albumGroupingNotifier.value = albumGrouping;

      final savedRatio = prefs.getString(_gridAspectRatioKey);
      gridAspectRatio = GridAspectRatio.fromName(savedRatio);
      gridAspectRatioNotifier.value = gridAspectRatio;

      hideScreenshotsInPictures = prefs.getBool(_hideScreenshotsKey) ?? false;
      hideSmallFiles = prefs.getBool(_hideSmallFilesKey) ?? true;
      _repository.setHideSmallFiles(hideSmallFiles);

      final savedExcluded = prefs.getStringList(_excludedFoldersKey);
      excludedFolders = savedExcluded == null
          ? const {}
          : Set.unmodifiable({
              for (final raw in savedExcluded)
                if (normalizeFolderKey(raw).isNotEmpty) normalizeFolderKey(raw),
            });
      gridFilterPrefsNotifier.value++;
    } catch (e) {
      debugPrint('Baca preferensi tampilan grid gagal: $e');
    }
  }

  void setGridAspectRatio(GridAspectRatio value) {
    if (value == gridAspectRatio) return;
    gridAspectRatio = value;
    gridAspectRatioNotifier.value = value;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_gridAspectRatioKey, value.name);
      } catch (e) {
        debugPrint('Simpan rasio grid gagal: $e');
      }
    }());
  }

  void setHideScreenshotsInPictures(bool value) {
    if (value == hideScreenshotsInPictures) return;
    hideScreenshotsInPictures = value;
    gridFilterPrefsNotifier.value++;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_hideScreenshotsKey, value);
      } catch (e) {
        debugPrint('Simpan filter screenshot gagal: $e');
      }
    }());
  }

  void setHideSmallFiles(bool value) {
    if (value == hideSmallFiles) return;
    hideSmallFiles = value;
    _repository.setHideSmallFiles(value);
    gridFilterPrefsNotifier.value++;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_hideSmallFilesKey, value);
      } catch (e) {
        debugPrint('Simpan filter file kecil gagal: $e');
      }
    }());
    refreshNow();
  }

  bool isFolderKeyExcluded(String folderNameOrPath) {
    final key = normalizeFolderKey(folderNameOrPath);
    return key.isNotEmpty && excludedFolders.contains(key);
  }

  void setExcludedFolders(Set<String> keys) {
    final normalized = <String>{
      for (final raw in keys)
        if (normalizeFolderKey(raw).isNotEmpty) normalizeFolderKey(raw),
    };
    if (setEquals(normalized, excludedFolders)) return;
    excludedFolders = Set.unmodifiable(normalized);
    gridFilterPrefsNotifier.value++;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setStringList(
          _excludedFoldersKey,
          normalized.toList()..sort(),
        );
      } catch (e) {
        debugPrint('Simpan folder tersembunyi gagal: $e');
      }
    }());
  }

  void toggleExcludedFolder(String folderNameOrPath) {
    final key = normalizeFolderKey(folderNameOrPath);
    if (key.isEmpty) return;
    final next = Set<String>.from(excludedFolders);
    if (!next.remove(key)) {
      next.add(key);
    }
    setExcludedFolders(next);
  }

  void resetDisplayFilters() {
    if (!hideScreenshotsInPictures && excludedFolders.isEmpty) return;
    hideScreenshotsInPictures = false;
    excludedFolders = const {};
    gridFilterPrefsNotifier.value++;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_hideScreenshotsKey, false);
        await prefs.remove(_excludedFoldersKey);
      } catch (e) {
        debugPrint('Reset filter tampilan gagal: $e');
      }
    }());
  }

  void setAlbumGrouping(DateGrouping value) {
    if (value == albumGrouping) return;
    albumGrouping = value;
    // Hanya AlbumDetailPage yang membaca albumGrouping lewat
    // albumGroupingNotifier; jangan panggil notifyListeners() agar tab lain
    // (PicturesPage, AlbumsPage, ExplorePage, StudioPage) dan ThumbPrewarmer
    // tidak ikut terpicu saat mengganti filter tanggal.
    albumGroupingNotifier.value = value;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_albumGroupingKey, value.name);
      } catch (e) {
        debugPrint('Simpan pengelompokan album gagal: $e');
      }
    }());
  }

  void setGridColumns(int value) {
    final next = value.clamp(minGridColumns, maxGridColumns);
    if (next == gridColumns) return;
    gridColumns = next;
    // Hanya PicturesPage & AlbumDetailPage yang mendengar gridColumnsNotifier;
    // jangan panggil notifyListeners() global agar tab lain di IndexedStack
    // dan ThumbPrewarmer tidak ikut terpicu saat pinch-to-zoom.
    gridColumnsNotifier.value = next;
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_gridColumnsKey, next);
      } catch (e) {
        debugPrint('Simpan jumlah kolom gagal: $e');
      }
    }());
  }

  Future<void> _loadMoreSearch() async {
    final feed = _search;
    if (!feed.loaded || !feed.hasMore || feed.loadingMore) return;
    final generation = feed.generation;
    final query = searchQuery.trim();
    feed.loadingMore = true;
    notifyListeners();
    try {
      final nextPage = feed.page + 1;
      final extra = await _repository.searchPage(
        _typeOf(filter),
        query,
        nextPage,
      );
      if (generation != feed.generation) return;
      feed
        ..items = [...feed.items, ...extra]
        ..hasMore = extra.length >= GalleryRepository.pageSize
        ..page = nextPage;
    } catch (e) {
      debugPrint('Muat lanjutan cari gagal: $e');
    } finally {
      if (generation == feed.generation) feed.loadingMore = false;
      notifyListeners();
    }
  }

  void setSearch(String value) {
    final changed = value.trim() != searchQuery.trim();
    searchQuery = value;
    if (changed) _scheduleSearch();
    notifyListeners();
  }

  Future<void> openLimitedPicker() => _repository.openLimitedPicker();

  /// [count] item pertama isi album (muat ulang tanpa memotong paging).
  Future<List<AssetEntity>> assetsForAlbumCount(
    AssetPathEntity album,
    int count,
  ) => album.getAssetListRange(start: 0, end: count);

  /// Satu halaman isi album (per [GalleryRepository.pageSize]).
  Future<List<AssetEntity>> assetsForAlbum(
    AssetPathEntity album, {
    int page = 0,
  }) {
    return _repository.assetsForAlbum(album, page: page);
  }

  /// Satu halaman foto saja (dipakai pemilih kolase cepat di Studio).
  Future<List<AssetEntity>> loadPhotoPage(int page) =>
      _repository.loadPage(RequestType.image, page);

  /// Satu halaman video saja (dipakai pemilih multi-video di Studio).
  Future<List<AssetEntity>> loadVideoPage(int page) =>
      _repository.loadPage(RequestType.video, page);

  @override
  void dispose() {
    MediaEdit.changes.removeListener(refreshNow);
    _changeDebounce?.cancel();
    _searchDebounce?.cancel();
    libraryChanges.dispose();
    gridColumnsNotifier.dispose();
    albumGroupingNotifier.dispose();
    gridAspectRatioNotifier.dispose();
    gridFilterPrefsNotifier.dispose();
    albumCache.clear();
    _repository.dispose();
    super.dispose();
  }
}
