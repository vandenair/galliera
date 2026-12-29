import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:reorderable_grid/reorderable_grid.dart';

import '../../core/theme/app_theme.dart';
import '../../data/album_cover_store.dart';
import '../../data/album_group_store.dart';
import '../../data/album_memory_cache.dart';
import '../../data/album_sort_store.dart';
import '../../data/episode_intro_store.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../data/gallery_repository.dart';
import '../../data/marathon_prefs_store.dart';
import '../../data/virtual_album_store.dart';
import '../../models/date_section.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../../widgets/pinch_grid_columns.dart';
import '../album_groups/album_group_scope.dart';
import '../selection/drag_select_region.dart';
import '../selection/selection_bars.dart';
import '../selection/selection_controller.dart';
import '../viewer/media_viewer_page.dart';
import '../virtual_albums/album_name_dialog.dart';
import '../virtual_albums/item_picker_page.dart';
import '../virtual_albums/virtual_album_scope.dart';
import 'album_cover_picker_page.dart';
import 'marathon_prefs_sheet.dart';

/// Isi satu album dalam grid. Generik: album folder perangkat maupun album
/// otomatis (Favorit) lewat [loadAssets].
class AlbumDetailPage extends StatefulWidget {
  const AlbumDetailPage({
    super.key,
    required this.title,
    required this.controller,
    required this.favorites,
    required this.loadAssets,
    this.albumKey,
    this.emptyMessage = 'Album kosong',
    this.reloadOn,
    this.refreshOn,
    this.loadPage,
    this.loadCount,
    this.virtualAlbumId,
    this.initialAssets,
    this.initialHasMore,
    this.forceBackgroundRefresh = false,
    this.storeVersion,
  });

  final String title;
  final String? albumKey;
  final GalleryController controller;
  final FavoritesStore favorites;

  /// Muat isi album. Argumen = entitas yang sudah tampil (kunci id), agar
  /// pemuatan ulang tidak meminta ulang semuanya ke platform.
  final Future<List<AssetEntity>> Function(Map<String, AssetEntity> known)
  loadAssets;
  final String emptyMessage;

  /// Bila diberikan, isi dimuat ulang setiap [reloadOn] berubah.
  final Listenable? reloadOn;

  /// Bila diberikan, isi dimuat ulang **tanpa memakai entitas lama** setiap
  /// [refreshOn] berubah (galeri berubah: tanggal/nama item bisa berubah,
  /// sedangkan entitas `AssetEntity` lama menyimpan nilai lama).
  final Listenable? refreshOn;

  /// Bila diberikan, isi dipaging: [loadAssets] = halaman pertama, halaman
  /// berikutnya dimuat saat scroll (atau swipe di viewer) mendekati ujung.
  final Future<List<AssetEntity>> Function(int page)? loadPage;

  /// Bila diberikan (bersama [loadPage]), muat ulang mengambil semua item
  /// yang sudah termuat (`count` item pertama, satu kueri) agar grid tidak
  /// terpotong ke halaman pertama dan posisi scroll tetap.
  final Future<List<AssetEntity>> Function(int count)? loadCount;

  /// Bila diberikan, halaman ini isi album virtual: judul mengikuti nama
  /// album, ada tombol tambah item, menu Ganti nama / Hapus album, dan aksi
  /// Keluarkan di mode pilih.
  final int? virtualAlbumId;

  /// Data awal instan dari feed memori (Terbaru / Video) agar frame pertama
  /// langsung tampil tanpa spinner/skeleton.
  final List<AssetEntity>? initialAssets;
  final bool? initialHasMore;
  final bool forceBackgroundRefresh;

  /// Versi store lokal (Favorit / Album Virtual) untuk validasi cache LRU.
  final int Function()? storeVersion;

  @override
  State<AlbumDetailPage> createState() => _AlbumDetailPageState();
}

class _AlbumDetailPageState extends State<AlbumDetailPage> {
  List<AssetEntity>? _assets;
  int _generation = 0;

  /// Pemuatan pertama gagal (belum ada isi untuk ditampilkan).
  bool _failed = false;

  // Paging album folder.
  int _page = 0;
  bool _hasMore = false;
  bool _loadingMore = false;
  final SelectionController _selection = SelectionController(numbered: true);
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.reloadOn?.addListener(_load);
    widget.refreshOn?.addListener(_refresh);
    _initAssets();
  }

  void _initAssets() {
    final libVer = widget.controller.libraryChanges.value;
    final rev = widget.storeVersion?.call() ?? 0;
    final cached = widget.controller.albumCache.get(_albumKey);
    if (cached != null) {
      _assets = cached.assets;
      _page = cached.page;
      _hasMore = cached.hasMore;
      if (!cached.isFresh(libraryVersion: libVer, storeVersion: rev)) {
        unawaited(_load(fresh: cached.libraryVersion != libVer));
      }
      return;
    }

    final initial = widget.initialAssets;
    if (initial != null) {
      _assets = initial;
      _page = initial.isEmpty
          ? 0
          : (initial.length - 1) ~/ GalleryRepository.pageSize;
      _hasMore =
          widget.initialHasMore ??
          (initial.length >= GalleryRepository.pageSize);
      _saveToCache();
      if (widget.forceBackgroundRefresh) {
        unawaited(_load());
      }
      return;
    }

    unawaited(_load());
  }

  void _saveToCache() {
    final assets = _assets;
    if (assets == null) return;
    widget.controller.albumCache.put(
      _albumKey,
      CachedAlbumEntry(
        assets: assets,
        page: _page,
        hasMore: _hasMore,
        libraryVersion: widget.controller.libraryChanges.value,
        storeVersion: widget.storeVersion?.call() ?? 0,
      ),
    );
  }

  @override
  void dispose() {
    widget.reloadOn?.removeListener(_load);
    widget.refreshOn?.removeListener(_refresh);
    _selection.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _refresh() => _load(fresh: true);

  /// Muat ulang `fresh` sedang berjalan. Muat ulang biasa yang menyusul
  /// (mis. store memberi tahu sampul berubah di tengah muat ulang) ikut
  /// `fresh`; tanpa ini hasil fresh dibuang dan entitas lama (tanggal lama)
  /// dipakai lagi, sehingga urutan baru berubah setelah keluar-masuk album.
  bool _freshPending = false;

  /// Isi lama tetap tampil sampai hasil baru siap (tanpa kedip spinner).
  /// [fresh]: entitas yang sudah tampil tidak dipakai lagi (diminta ulang).
  Future<void> _load({bool fresh = false}) async {
    fresh = fresh || _freshPending;
    if (fresh) _freshPending = true;
    final generation = ++_generation;
    final known = fresh
        ? const <String, AssetEntity>{}
        : {for (final a in _assets ?? const <AssetEntity>[]) a.id: a};
    // Sudah lebih dari satu halaman: ambil ulang semuanya sekaligus.
    final loadCount = widget.loadCount;
    final pages = loadCount != null && _assets != null ? _page + 1 : 1;
    final count = pages * GalleryRepository.pageSize;
    try {
      final assets = pages > 1
          ? await loadCount!(count)
          : await widget.loadAssets(known);
      if (!mounted || generation != _generation) return;
      _freshPending = false;
      setState(() {
        _assets = assets;
        _failed = false;
        _page = pages - 1;
        _hasMore = widget.loadPage != null && assets.length >= count;
      });
      _saveToCache();
    } catch (e) {
      debugPrint('Muat album gagal: $e');
      if (generation == _generation) _freshPending = false;
      // Isi lama tetap tampil bila muat ulang gagal.
      if (mounted && generation == _generation && _assets == null) {
        setState(() => _failed = true);
      }
    }
  }

  void _retry() {
    setState(() => _failed = false);
    _load();
  }

  /// Muat halaman berikutnya (album folder). Hasil usang dibuang.
  Future<void> _loadMore() async {
    final loadPage = widget.loadPage;
    final current = _assets;
    if (loadPage == null || current == null || !_hasMore || _loadingMore) {
      return;
    }
    _loadingMore = true;
    final generation = _generation;
    try {
      final next = _page + 1;
      final extra = await loadPage(next);
      if (!mounted || generation != _generation) return;
      setState(() {
        _assets = [...current, ...extra];
        _page = next;
        _hasMore = extra.length >= GalleryRepository.pageSize;
      });
      _saveToCache();
    } catch (e) {
      debugPrint('Muat lanjutan album gagal: $e');
    } finally {
      _loadingMore = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Album virtual
  // ---------------------------------------------------------------------------

  VirtualAlbumStore? _virtualStore;
  AlbumSortStore? _sortStore;
  AlbumCoverStore? _coverStore;
  MarathonPrefsStore? _marathonStore;

  String get _albumKey =>
      widget.albumKey ??
      (widget.virtualAlbumId != null
          ? 'valbum:${widget.virtualAlbumId}'
          : 'title:${widget.title}');

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.virtualAlbumId != null) {
      _virtualStore ??= VirtualAlbumScope.of(context);
    }
    _sortStore ??= AlbumSortScope.maybeOf(context);
    _coverStore ??= AlbumCoverScope.maybeOf(context);
    _marathonStore ??= MarathonPrefsScope.maybeOf(context);
  }

  // Memo hasil pengelompokan tanggal agar tidak dihitung ulang tiap rebuild
  // selama daftar `assets` dan `albumGrouping` belum berubah.
  List<AssetEntity>? _memoAssets;
  DateGrouping? _memoGrouping;
  List<DateSection> _memoSections = const [];
  List<AssetEntity> _memoOrdered = const [];
  Map<String, int> _memoIndexOf = const {};
  List<String> _memoUniverse = const [];
  List<Map<String, int>> _memoSectionIndexMaps = const [];

  void _syncDateMemo(List<AssetEntity> assets, DateGrouping grouping) {
    if (identical(assets, _memoAssets) && grouping == _memoGrouping) return;
    _memoAssets = assets;
    _memoGrouping = grouping;
    final sections = _sections(assets);
    _memoSections = sections;
    final ordered = [for (final s in sections) ...s.assets];
    _memoOrdered = ordered;
    _memoIndexOf = {for (var i = 0; i < ordered.length; i++) ordered[i].id: i};
    _memoUniverse = [for (final a in ordered) a.id];
    _memoSectionIndexMaps = [
      for (final s in sections)
        {for (var i = 0; i < s.assets.length; i++) s.assets[i].id: i},
    ];
  }

  /// Kelompok tanggal isi album. Album virtual: klip memakai tanggal video
  /// asalnya (berada di samping videonya).
  List<DateSection> _sections(List<AssetEntity> assets) {
    final grouping = widget.controller.albumGrouping;
    final store = _virtualStore;
    if (store == null) return GalleryGrouping.group(assets, grouping);
    return GalleryGrouping.group(
      assets,
      grouping,
      dateOf: store.albumDateOf(assets),
    );
  }

  VirtualAlbum? get _virtualAlbum {
    final id = widget.virtualAlbumId;
    return id == null ? null : _virtualStore?.byId(id);
  }

  /// Buka pemilih item untuk menambah isi album virtual.
  void _addItems() {
    final album = _virtualAlbum;
    final store = _virtualStore;
    if (album == null || store == null) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ItemPickerPage(
          controller: widget.controller,
          albumName: album.name,
          alreadyIn: {for (final a in _assets ?? const <AssetEntity>[]) a.id},
          onSubmit: (ids) => store.addMany(album.id, ids),
        ),
      ),
    );
  }

  Future<void> _rename() async {
    final album = _virtualAlbum;
    final store = _virtualStore;
    if (album == null || store == null) return;
    final name = await showAlbumNameDialog(context, store: store, album: album);
    if (name != null) store.rename(album.id, name);
  }

  /// Hapus album virtual: konfirmasi → tutup halaman → snackbar "Urungkan".
  /// File tidak ikut dihapus.
  Future<void> _delete() async {
    final album = _virtualAlbum;
    final store = _virtualStore;
    if (album == null || store == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Hapus album "${album.name}"?'),
        content: const Text(
          'Hanya albumnya yang dihapus. Foto dan video di dalamnya tetap ada '
          'di galeri.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final groups = AlbumGroupScope.of(context);
    Navigator.of(context).pop();
    final deleted = store.delete(album.id);
    if (deleted == null) return;
    // Keluar dari grupnya; "Urungkan" mengembalikannya ke grup yang sama.
    final groupKey = AlbumGroupStore.virtualAlbumKey(album.id);
    final membership = groups.takeMember(groupKey);
    final customCover = _coverStore?.takeCover(_albumKey);
    final marathonPrefs = _marathonStore?.takePrefs(_albumKey);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Album "${album.name}" dihapus'),
          duration: const Duration(seconds: 5),
          persist: false,
          action: SnackBarAction(
            label: 'Urungkan',
            onPressed: () {
              store.restoreAlbum(deleted);
              if (membership != null) {
                groups.restoreMember(groupKey, membership);
              }
              if (customCover != null) {
                _coverStore?.restoreCover(customCover);
              }
              if (marathonPrefs != null) {
                _marathonStore?.restorePrefs(marathonPrefs);
              }
            },
          ),
        ),
      );
  }

  List<AssetEntity> _orderedAssets(List<AssetEntity> assets) {
    final sortStore = _sortStore;
    final mode = sortStore?.modeOf(_albumKey) ?? AlbumSortMode.date;
    if (mode != AlbumSortMode.date && sortStore != null) {
      return sortStore.sortAssets(_albumKey, assets);
    }
    return [for (final s in _sections(assets)) ...s.assets];
  }

  Future<void> _pickAlbumCover() async {
    final assets = _assets;
    final coverStore = _coverStore;
    if (assets == null || assets.isEmpty || coverStore == null || !mounted) {
      return;
    }
    final ordered = _orderedAssets(assets);
    final result = await Navigator.of(context).push<AlbumCoverPickResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => AlbumCoverPickerPage(
          albumName: _virtualAlbum?.name ?? widget.title,
          initialAssets: ordered,
          favorites: widget.favorites,
          columns: widget.controller.gridColumns,
          currentCoverId: coverStore.customAssetIdOf(_albumKey),
          initialPage: _page,
          initialHasMore: _hasMore,
          loadPage: widget.loadPage,
        ),
      ),
    );
    if (!mounted || result == null) return;
    switch (result) {
      case SelectedAlbumCover(:final asset):
        coverStore.setCover(_albumKey, asset);
      case ResetAlbumCover():
        coverStore.clearCover(_albumKey);
    }
  }

  List<Widget> _virtualActions() => [
    IconButton(
      tooltip: 'Tambah item',
      icon: const Icon(Symbols.add_rounded),
      onPressed: _addItems,
    ),
  ];

  void _openMarathonPrefs() {
    final store = _marathonStore;
    if (store == null || !mounted) return;
    final videos = [
      for (final a in _assets ?? const <AssetEntity>[])
        if (a.type == AssetType.video) a,
    ];
    unawaited(
      showMarathonPrefsSheet(
        context,
        albumKey: _albumKey,
        albumName: _virtualAlbum?.name ?? widget.title,
        store: store,
        introStore: EpisodeIntroScope.maybeOf(context),
        videos: videos,
      ),
    );
  }

  Widget _moreMenu() {
    final assets = _assets;
    final hasItems = assets != null && assets.isNotEmpty;
    final hasVideo = hasItems && assets.any((a) => a.type == AssetType.video);
    final canPickCover = _coverStore != null && hasItems;
    final hasCustomCover =
        canPickCover && _coverStore!.customAssetIdOf(_albumKey) != null;
    final isVirtual = widget.virtualAlbumId != null;
    final deviceFolder = isVirtual
        ? null
        : widget.controller.albums
              .where((a) => !a.isAll && 'folder:${a.id}' == _albumKey)
              .firstOrNull;
    final canConfigureMarathon =
        _marathonStore != null && (isVirtual || hasVideo);

    return PopupMenuButton<String>(
      tooltip: 'Lainnya',
      icon: const Icon(Symbols.more_vert_rounded),
      onSelected: (value) => switch (value) {
        'pick_cover' => _pickAlbumCover(),
        'reset_cover' => _coverStore?.clearCover(_albumKey),
        'marathon_prefs' => _openMarathonPrefs(),
        'toggle_exclude' =>
          deviceFolder != null
              ? widget.controller.toggleExcludedFolder(deviceFolder.name)
              : null,
        'rename' => _rename(),
        'delete' => _delete(),
        _ => null,
      },
      itemBuilder: (_) => [
        if (canPickCover)
          const PopupMenuItem(
            value: 'pick_cover',
            child: Text('Pilih sampul album'),
          ),
        if (hasCustomCover)
          const PopupMenuItem(
            value: 'reset_cover',
            child: Text('Kembalikan sampul bawaan'),
          ),
        if (canConfigureMarathon)
          PopupMenuItem(
            value: 'marathon_prefs',
            child: Text(
              _marathonStore!.hasCustomPrefs(_albumKey)
                  ? 'Pengaturan Maraton (aktif)'
                  : 'Pengaturan Maraton',
            ),
          ),
        if (deviceFolder != null)
          PopupMenuItem(
            value: 'toggle_exclude',
            child: Text(
              widget.controller.isFolderKeyExcluded(deviceFolder.name)
                  ? 'Tampilkan di tab Gambar'
                  : 'Sembunyikan dari tab Gambar',
            ),
          ),
        if ((canPickCover || canConfigureMarathon) && isVirtual)
          const PopupMenuDivider(),
        if (isVirtual) ...const [
          PopupMenuItem(value: 'rename', child: Text('Ganti nama')),
          PopupMenuItem(value: 'delete', child: Text('Hapus album')),
        ],
      ],
    );
  }

  Widget _emptyView() {
    if (widget.virtualAlbumId == null) {
      return EmptyGalleryView(message: widget.emptyMessage);
    }
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Album kosong',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.tonalIcon(
              onPressed: _addItems,
              icon: const Icon(Symbols.add_rounded),
              label: const Text('Tambah item'),
            ),
          ],
        ),
      ),
    );
  }

  /// Tombol filter: kelompokkan per Hari / Bulan / Tahun.
  Widget _groupingMenu() {
    final controller = widget.controller;
    return PopupMenuButton<DateGrouping>(
      tooltip: 'Kelompokkan menurut tanggal',
      icon: const Icon(Symbols.filter_list_rounded),
      initialValue: controller.albumGrouping,
      onSelected: (value) {
        if (value == controller.albumGrouping) return;
        // Tunda rebuild struktur sliver ke post-frame agar frame tap dan
        // animasi tutup popup tidak membeku.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_scroll.hasClients && _scroll.offset > 0) _scroll.jumpTo(0);
          controller.setAlbumGrouping(value);
        });
      },
      itemBuilder: (context) => [
        for (final g in DateGrouping.values)
          CheckedPopupMenuItem(
            value: g,
            checked: g == controller.albumGrouping,
            child: Text(g.label),
          ),
      ],
    );
  }

  /// Menu urutan isi album: Tanggal / Nama (alami) / Manual (Fase 8).
  Widget _sortMenu() {
    final sortStore = _sortStore;
    if (sortStore == null) return const SizedBox.shrink();
    final current = sortStore.modeOf(_albumKey);
    return PopupMenuButton<AlbumSortMode>(
      tooltip: 'Urutkan isi album',
      icon: const Icon(Symbols.sort_rounded),
      initialValue: current,
      onSelected: (mode) => sortStore.setMode(_albumKey, mode),
      itemBuilder: (context) => [
        for (final mode in AlbumSortMode.values)
          CheckedPopupMenuItem(
            value: mode,
            checked: mode == current,
            child: Text(mode.label),
          ),
      ],
    );
  }

  void _openViewer(List<AssetEntity> ordered, int index) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaViewerPage(
          assets: ordered,
          initialIndex: index,
          favorites: widget.favorites,
          fromAlbum: true,
          albumKey: _albumKey,
          // Swipe mencakup seluruh isi album, urut seperti di grid.
          onLoadMore: widget.loadPage == null
              ? null
              : () async {
                  await _loadMore();
                  final assets = _assets;
                  if (assets == null) return null;
                  return _orderedAssets(assets);
                },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final favorites = widget.favorites;
    final assets = _assets;
    final selection = _selection;

    return SelectionBackGuard(
      selection: selection,
      child: Scaffold(
        // Hanya bilah atas & toolbar yang mendengarkan seleksi (bukan grid).
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(kToolbarHeight),
          child: ListenableBuilder(
            listenable: Listenable.merge([
              selection,
              controller.albumGroupingNotifier,
              ?_virtualStore,
              ?_sortStore,
              ?_coverStore,
              ?_marathonStore,
            ]),
            builder: (context, _) {
              final sortMode =
                  _sortStore?.modeOf(_albumKey) ?? AlbumSortMode.date;
              return selection.active
                  ? AppBar(
                      leading: SelectionCloseButton(selection: selection),
                      title: SelectionTitle(selection: selection),
                      actions: [
                        SelectAllButton(selection: selection),
                        SelectionMoreMenu(
                          selection: selection,
                          virtualAlbumId: widget.virtualAlbumId,
                          controller: controller,
                          favorites: favorites,
                        ),
                      ],
                    )
                  : AppBar(
                      title: Text(_virtualAlbum?.name ?? widget.title),
                      actions: [
                        if (widget.virtualAlbumId != null) ..._virtualActions(),
                        if (assets != null && assets.isNotEmpty) ...[
                          _sortMenu(),
                          if (sortMode == AlbumSortMode.date) _groupingMenu(),
                          StartSelectionButton(selection: selection),
                        ],
                        if ((assets != null &&
                                assets.isNotEmpty &&
                                _coverStore != null) ||
                            widget.virtualAlbumId != null)
                          _moreMenu(),
                      ],
                    );
            },
          ),
        ),
        bottomNavigationBar: ListenableBuilder(
          listenable: selection,
          builder: (context, _) => selection.active
              ? SelectionToolbar(selection: selection, favorites: favorites)
              : const SizedBox.shrink(),
        ),
        body: assets == null && _failed
            ? EmptyGalleryView(
                icon: Symbols.error_rounded,
                message: 'Album tidak bisa dimuat',
                actionLabel: 'Coba lagi',
                onAction: _retry,
              )
            : assets == null
            ? ListenableBuilder(
                listenable: Listenable.merge([
                  controller.gridColumnsNotifier,
                  controller.gridAspectRatioNotifier,
                  ?_sortStore,
                ]),
                builder: (context, _) {
                  final sortMode =
                      _sortStore?.modeOf(_albumKey) ?? AlbumSortMode.date;
                  return _AlbumSkeletonGrid(
                    columns: controller.gridColumns,
                    aspectRatio: controller.gridAspectRatio.ratio,
                    showDateHeader: sortMode == AlbumSortMode.date,
                  );
                },
              )
            : assets.isEmpty
            ? _emptyView()
            // Jumlah kolom sama dengan halaman Gambar (pinch 2 jari 3–5).
            // Ikon hati di tile mendengarkan store sendiri.
            : ListenableBuilder(
                listenable: Listenable.merge([
                  controller.gridColumnsNotifier,
                  controller.gridAspectRatioNotifier,
                  controller.albumGroupingNotifier,
                  ?_sortStore,
                ]),
                builder: (context, _) {
                  final sortStore = _sortStore;
                  final sortMode =
                      sortStore?.modeOf(_albumKey) ?? AlbumSortMode.date;
                  final aspectRatio = controller.gridAspectRatio.ratio;
                  final flatMode = sortMode != AlbumSortMode.date;
                  final List<DateSection> sections;
                  final List<AssetEntity> ordered;
                  final Map<String, int> indexOf;
                  if (flatMode) {
                    sections = const <DateSection>[];
                    ordered = sortStore != null
                        ? sortStore.sortAssets(_albumKey, assets)
                        : assets;
                    indexOf = {
                      for (var i = 0; i < ordered.length; i++) ordered[i].id: i,
                    };
                    selection.universe = [for (final a in ordered) a.id];
                  } else {
                    _syncDateMemo(assets, controller.albumGrouping);
                    sections = _memoSections;
                    ordered = _memoOrdered;
                    indexOf = _memoIndexOf;
                    selection.universe = _memoUniverse;
                  }
                  final theme = Theme.of(context);
                  return PinchGridColumns(
                    columns: controller.gridColumns,
                    min: GalleryController.minGridColumns,
                    max: GalleryController.maxGridColumns,
                    onChanged: controller.setGridColumns,
                    builder: (context, physics) {
                      final scrollView = NotificationListener<ScrollNotification>(
                        onNotification: (notification) {
                          if (notification.metrics.axis == Axis.vertical &&
                              notification.metrics.pixels >
                                  notification.metrics.maxScrollExtent - 800) {
                            _loadMore();
                          }
                          return false;
                        },
                        child: CustomScrollView(
                          controller: _scroll,
                          physics: physics,
                          cacheExtent: 900.0,
                          slivers: [
                            if (flatMode)
                              ListenableBuilder(
                                listenable: selection,
                                builder: (context, _) => _flatGrid(
                                  ordered,
                                  columns: controller.gridColumns,
                                  aspectRatio: aspectRatio,
                                  reorderable:
                                      sortMode == AlbumSortMode.manual &&
                                      !selection.active,
                                  onReorder: (from, to) {
                                    if (sortStore == null) return;
                                    final ids = [for (final a in ordered) a.id];
                                    ids.insert(to, ids.removeAt(from));
                                    sortStore.reorderItems(_albumKey, ids);
                                  },
                                  onTap: (asset) {
                                    if (selection.active) {
                                      selection.toggle(asset.id);
                                    } else {
                                      _openViewer(
                                        ordered,
                                        indexOf[asset.id] ?? 0,
                                      );
                                    }
                                  },
                                ),
                              )
                            else
                              for (
                                var sIdx = 0;
                                sIdx < sections.length;
                                sIdx++
                              ) ...[
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: AppSpacing.lg,
                                    ),
                                    child: SectionHeader(
                                      title: sections[sIdx].label,
                                      trailing: Text(
                                        '${sections[sIdx].assets.length} item',
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                              color: theme
                                                  .colorScheme
                                                  .onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                  ),
                                ),
                                _sectionGrid(
                                  sections[sIdx],
                                  localIndex: _memoSectionIndexMaps[sIdx],
                                  columns: controller.gridColumns,
                                  aspectRatio: aspectRatio,
                                  onTap: (asset) {
                                    if (selection.active) {
                                      selection.toggle(asset.id);
                                    } else {
                                      _openViewer(
                                        ordered,
                                        indexOf[asset.id] ?? 0,
                                      );
                                    }
                                  },
                                ),
                              ],
                            const SliverToBoxAdapter(
                              child: SizedBox(height: AppSpacing.xl),
                            ),
                          ],
                        ),
                      );
                      // Di mode Manual (saat tidak memilih), long-press dipakai
                      // untuk drag-and-drop urutan, bukan seleksi seret.
                      return ListenableBuilder(
                        listenable: selection,
                        builder: (context, child) {
                          if (sortMode == AlbumSortMode.manual &&
                              !selection.active) {
                            return child!;
                          }
                          return DragSelectRegion(
                            selection: selection,
                            scroll: _scroll,
                            child: child!,
                          );
                        },
                        child: scrollView,
                      );
                    },
                  );
                },
              ),
      ),
    );
  }

  Widget _flatGrid(
    List<AssetEntity> items, {
    required int columns,
    required double aspectRatio,
    required bool reorderable,
    required void Function(int from, int to) onReorder,
    required void Function(AssetEntity asset) onTap,
  }) {
    final gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      childAspectRatio: aspectRatio,
      mainAxisSpacing: AppSpacing.grid,
      crossAxisSpacing: AppSpacing.grid,
    );
    if (reorderable) {
      return SliverPadding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          0,
        ),
        sliver: SliverReorderableGrid(
          gridDelegate: gridDelegate,
          itemCount: items.length,
          onReorderStart: (_) => HapticFeedback.mediumImpact(),
          onReorder: onReorder,
          itemBuilder: (context, index) {
            final asset = items[index];
            return ReorderableGridDelayedDragStartListener(
              key: ValueKey(asset.id),
              index: index,
              child: AssetTile(
                asset: asset,
                favorites: widget.favorites,
                selection: _selection,
                onTap: () => onTap(asset),
              ),
            );
          },
        ),
      );
    }
    final local = <String, int>{
      for (var i = 0; i < items.length; i++) items[i].id: i,
    };
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        0,
      ),
      sliver: SliverGrid(
        gridDelegate: gridDelegate,
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final asset = items[index];
            return AssetTile(
              key: ValueKey(asset.id),
              asset: asset,
              favorites: widget.favorites,
              selection: _selection,
              onTap: () => onTap(asset),
            );
          },
          childCount: items.length,
          findChildIndexCallback: (key) =>
              local[(key as ValueKey<String>).value],
        ),
      ),
    );
  }

  Widget _sectionGrid(
    DateSection section, {
    required Map<String, int> localIndex,
    required int columns,
    required double aspectRatio,
    required void Function(AssetEntity asset) onTap,
  }) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          childAspectRatio: aspectRatio,
          mainAxisSpacing: AppSpacing.grid,
          crossAxisSpacing: AppSpacing.grid,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final asset = section.assets[index];
            return AssetTile(
              key: ValueKey(asset.id),
              asset: asset,
              favorites: widget.favorites,
              selection: _selection,
              onTap: () => onTap(asset),
            );
          },
          childCount: section.assets.length,
          // Aturan performa #1: key + findChildIndexCallback.
          findChildIndexCallback: (key) =>
              localIndex[(key as ValueKey<String>).value],
        ),
      ),
    );
  }
}

/// Skeleton grid tonal MD3 (1 layar penuh tanpa animasi shimmer) saat
/// album dibuka pertama kali dan belum ada cache di memori (`R6b-lib`).
class _AlbumSkeletonGrid extends StatelessWidget {
  const _AlbumSkeletonGrid({
    required this.columns,
    required this.aspectRatio,
    required this.showDateHeader,
  });

  final int columns;
  final double aspectRatio;
  final bool showDateHeader;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final gridWidth =
        (size.width - AppSpacing.lg * 2 - AppSpacing.grid * (columns - 1))
            .clamp(120.0, size.width);
    final tileExtent = (gridWidth / columns) / aspectRatio;
    final rows =
        ((size.height - kToolbarHeight) / (tileExtent + AppSpacing.grid))
            .ceil()
            .clamp(3, 8);
    final tileCount = rows * columns;

    return IgnorePointer(
      child: CustomScrollView(
        physics: const NeverScrollableScrollPhysics(),
        slivers: [
          if (showDateHeader)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: SizedBox(
                  height: 48,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                      ),
                      child: const SizedBox(width: 112, height: 16),
                    ),
                  ),
                ),
              ),
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.lg,
              showDateHeader ? 0 : AppSpacing.sm,
              AppSpacing.lg,
              0,
            ),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                childAspectRatio: aspectRatio,
                mainAxisSpacing: AppSpacing.grid,
                crossAxisSpacing: AppSpacing.grid,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, _) => DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                ),
                childCount: tileCount,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
