import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/backup_service.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../data/media_trash.dart';
import '../../data/tag_store.dart';
import '../../models/date_section.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../../widgets/pinch_grid_columns.dart';
import '../albums/albums_page.dart';
import '../selection/drag_select_region.dart';
import '../selection/selection_bars.dart';
import '../selection/selection_controller.dart';
import '../settings/backup_flow.dart';
import '../settings/settings_page.dart';
import '../tags/tag_sheet.dart';
import '../viewer/media_viewer_page.dart';

class PicturesPage extends StatefulWidget {
  const PicturesPage({
    super.key,
    required this.controller,
    required this.favorites,
    required this.selection,
  });

  final GalleryController controller;
  final FavoritesStore favorites;

  /// Mode pilih banyak; milik shell (yang menukar nav bar dengan toolbar).
  final SelectionController selection;

  @override
  State<PicturesPage> createState() => _PicturesPageState();
}

class _PicturesPageState extends State<PicturesPage>
    with SingleTickerProviderStateMixin {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  bool _searching = false;

  /// Isi filter Favorit (semua favorit, urut tanggal dibuat). Dimuat di
  /// background setelah galeri siap dan diperbarui tiap favorit berubah,
  /// jadi chip Favorit tampil instan. null = belum dimuat.
  List<AssetEntity>? _favoriteAssets;
  int _favoritesGeneration = 0;
  bool _favoritesRequested = false;

  /// Isi per tag (chip tag / cari `#tag`), urut tanggal dibuat. Dimuat saat
  /// tag itu pertama ditampilkan (galeri sudah siap = izin pasti ada).
  final Map<String, List<AssetEntity>> _tagAssets = {};
  final Map<String, int> _tagRequests = {};
  int _tagGeneration = 0;
  TagStore? _tagStore;

  /// Fade singkat isi grid saat ganti chip.
  late final AnimationController _fade;
  late final Animation<double> _fadeCurve;

  // Memoize hasil pengelompokan grid agar tidak dihitung ulang tiap
  // notifyListeners() ketika daftar `assets` tidak berubah (ISU-011).
  List<AssetEntity>? _memoAssets;
  List<DateSection> _memoSections = const [];
  Map<String, int> _memoAssetIndex = const {};
  List<String> _memoUniverse = const [];
  List<Map<String, int>> _memoSectionIndexMaps = const [];

  void _syncMemo(List<AssetEntity> assets) {
    if (identical(assets, _memoAssets)) return;
    _memoAssets = assets;
    final sections = GalleryGrouping.byDay(assets);
    _memoSections = sections;
    _memoAssetIndex = {
      for (var i = 0; i < assets.length; i++) assets[i].id: i,
    };
    _memoUniverse = [for (final a in assets) a.id];
    _memoSectionIndexMaps = [
      for (final s in sections)
        {for (var i = 0; i < s.assets.length; i++) s.assets[i].id: i},
    ];
  }

  @override
  void initState() {
    super.initState();
    // Dibuat di sini (bukan lazy) agar dispose() tidak membuatnya saat
    // grid tidak pernah tampil (mis. izin ditolak).
    _fade = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      value: 1,
    );
    _fadeCurve = CurvedAnimation(parent: _fade, curve: Curves.easeOut);
    widget.favorites.addListener(_onFavoritesChanged);
    MediaTrash.changes.addListener(_onTrashChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Kurung: listener hanya dipasang sekali (saat store pertama diambil).
    _tagStore ??= (TagScope.of(context)..addListener(_onTagsChanged));
  }

  TagStore get _tags => _tagStore!;

  @override
  void dispose() {
    _tagStore?.removeListener(_onTagsChanged);
    widget.favorites.removeListener(_onFavoritesChanged);
    MediaTrash.changes.removeListener(_onTrashChanged);
    _fade.dispose();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  bool get _showingFavorites =>
      widget.controller.filter == GalleryFilter.favorites;

  void _onFavoritesChanged() {
    if (_favoritesRequested) _loadFavorites();
  }

  /// Item dibuang ke Sampah / dipulihkan: daftar Favorit & Tag (cache
  /// entitas sendiri, bukan feed controller) ikut dimuat ulang.
  void _onTrashChanged() {
    _onFavoritesChanged();
    _onTagsChanged();
  }

  /// Mulai memuat daftar Favorit sekali, setelah galeri & izin siap. Wajib
  /// menunggu izin galeri: tanpa izin `fromId` gagal dan favorit akan dianggap
  /// file yang sudah dihapus lalu dibersihkan dari DB.
  void _ensureFavorites() {
    if (_favoritesRequested ||
        !widget.controller.hasAccess ||
        widget.controller.status != GalleryStatus.ready) {
      return;
    }
    _favoritesRequested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadFavorites();
    });
  }

  Future<void> _loadFavorites() async {
    if (!widget.controller.hasAccess ||
        widget.controller.status != GalleryStatus.ready) {
      return;
    }
    final generation = ++_favoritesGeneration;
    final known = {
      for (final a in _favoriteAssets ?? const <AssetEntity>[]) a.id: a,
    };
    final assets = await widget.favorites.loadAssets(known: known);
    if (!mounted || generation != _favoritesGeneration) return;
    // Dikelompokkan per tanggal seperti grid Gambar → urut tanggal dibuat.
    assets.sort((a, b) => b.createDateTime.compareTo(a.createDateTime));
    // Di filter lain cukup disimpan (grid tidak perlu dibangun ulang; ikon
    // hati di tile sudah berubah sendiri).
    if (_showingFavorites) {
      setState(() => _favoriteAssets = assets);
    } else {
      _favoriteAssets = assets;
    }
  }

  /// Tag yang isinya sedang ditampilkan grid: pencarian `#tag` yang cocok
  /// persis, atau chip tag aktif.
  String? get _shownTag {
    final controller = widget.controller;
    if (controller.isTagSearch) {
      final name = TagStore.normalize(controller.searchQuery);
      return _tags.exists(name) ? name : null;
    }
    if (controller.filter == GalleryFilter.tag) return controller.tagFilter;
    return null;
  }

  /// Tag berubah: daftar tag lain dibuang (dimuat ulang saat dibuka lagi),
  /// tag yang sedang tampil dimuat ulang. Grid hanya dibangun ulang bila
  /// memang sedang menampilkan tag.
  void _onTagsChanged() {
    final shown = _shownTag;
    _tagAssets.removeWhere((tag, _) => tag != shown);
    _tagRequests.removeWhere((tag, _) => tag != shown);
    if (shown != null) _loadTag(shown);
    if (widget.controller.isTagSearch) setState(() {});
  }

  /// Minta daftar [tag] bila belum pernah diminta (dipanggil dari build).
  void _ensureTag(String tag) {
    if (_tagRequests.containsKey(tag)) return;
    _tagRequests[tag] = -1;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadTag(tag);
    });
  }

  Future<void> _loadTag(String tag) async {
    if (widget.controller.status != GalleryStatus.ready) {
      // Diminta lagi di build berikutnya (setelah galeri siap).
      _tagRequests.remove(tag);
      return;
    }
    final generation = _tagRequests[tag] = ++_tagGeneration;
    final known = {
      for (final a in _tagAssets[tag] ?? const <AssetEntity>[]) a.id: a,
    };
    final assets = await _tags.loadAssets(tag, known: known);
    if (!mounted || _tagRequests[tag] != generation) return;
    if (_shownTag == tag) {
      setState(() => _tagAssets[tag] = assets);
    } else {
      _tagAssets[tag] = assets;
    }
  }

  void _setTagFilter(String tag) {
    final controller = widget.controller;
    if (controller.filter == GalleryFilter.tag && controller.tagFilter == tag) {
      return;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
    controller.setFilter(GalleryFilter.tag, tag: tag);
    _fade.forward(from: 0);
  }

  /// Tutup kolom cari dan kosongkan kata kunci.
  void _closeSearch() {
    setState(() {
      _searching = false;
      _search.clear();
    });
    widget.controller.setSearch('');
  }

  /// Aksi lanjut status kosong grid: hapus pencarian, atau kembali ke chip
  /// Semua dari filter yang kosong. null = tanpa aksi.
  (String, VoidCallback)? _emptyAction(GalleryController controller) {
    if (controller.searchQuery.trim().isNotEmpty) {
      return ('Hapus pencarian', _closeSearch);
    }
    if (controller.filter != GalleryFilter.all) {
      return ('Lihat semua', () => _setFilter(GalleryFilter.all));
    }
    return null;
  }

  /// Pilih tag dari daftar hasil `#`: kolom cari menjadi `#tag`.
  void _searchTag(String tag) {
    final text = '#$tag';
    _search.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    widget.controller.setSearch(text);
    _fade.forward(from: 0);
  }

  void _setFilter(GalleryFilter next) {
    final controller = widget.controller;
    if (next == controller.filter) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    controller.setFilter(next);
    if (next == GalleryFilter.favorites && _favoriteAssets == null) {
      _loadFavorites();
    }
    _fade.forward(from: 0);
  }

  String _emptyMessage(GalleryController controller) {
    final query = controller.searchQuery.trim();
    if (query.isNotEmpty) {
      return 'Tidak ada yang cocok dengan “$query”';
    }
    if (controller.filter == GalleryFilter.tag) {
      return 'Belum ada item dengan #${controller.tagFilter}';
    }
    return switch (controller.filter) {
      GalleryFilter.all => 'Belum ada foto atau video',
      GalleryFilter.photo => 'Belum ada foto',
      GalleryFilter.video => 'Belum ada video',
      GalleryFilter.favorites => AlbumsPage.favoritesEmptyMessage,
      GalleryFilter.tag => '',
    };
  }

  /// Ganti jumlah kolom sambil menjaga posisi scroll kira-kira tetap:
  /// tinggi baris berbanding terbalik dengan jumlah kolom.
  void _setColumns(int next) {
    final controller = widget.controller;
    final old = controller.gridColumns;
    if (next == old) return;
    final offset = _scroll.hasClients ? _scroll.offset : 0.0;
    controller.setGridColumns(next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final target = (offset * old / next).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      _scroll.jumpTo(target);
    });
  }

  Future<void> _openViewer(List<AssetEntity> assets, int index) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaViewerPage(
          assets: assets,
          initialIndex: index,
          favorites: widget.favorites,
          // Swipe mencakup seluruh filter aktif: viewer memuat halaman
          // berikutnya saat mendekati ujung (Favorit/Tag sudah lengkap).
          onLoadMore:
              widget.controller.usesOwnList || widget.controller.isTagSearch
              ? null
              : () async {
                  await widget.controller.loadMore();
                  return widget.controller.visibleRecents;
                },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final favorites = widget.favorites;
    final selection = widget.selection;

    // Favorit tidak ikut di sini: ikon hati di tile mendengarkan store
    // sendiri, jadi toggle favorit tidak membangun ulang seluruh grid.
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.status == GalleryStatus.denied) {
          return PermissionView(
            onRequest: controller.bootstrap,
            onOpenSettings: controller.openSettings,
          );
        }
        if (controller.status == GalleryStatus.loading &&
            controller.recents.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        if (controller.status == GalleryStatus.error) {
          return EmptyGalleryView(
            icon: Symbols.error_rounded,
            message: controller.errorMessage ?? 'Galeri tidak bisa dimuat',
            actionLabel: 'Coba lagi',
            onAction: controller.bootstrap,
          );
        }
        if (controller.status == GalleryStatus.empty) {
          return const EmptyGalleryView(
            icon: Symbols.photo_library_rounded,
            message: 'Belum ada foto atau video',
          );
        }

        _ensureFavorites();
        final favoritesFilter = controller.filter == GalleryFilter.favorites;
        final shownTag = _shownTag;
        if (shownTag != null) _ensureTag(shownTag);
        // Mengetik `#` tanpa tag yang cocok persis -> daftar tag + jumlah.
        final tagList = controller.isTagSearch && shownTag == null;
        final List<AssetEntity> assets;
        final bool switching;
        if (tagList) {
          assets = const [];
          switching = false;
        } else if (shownTag != null) {
          final list = _tagAssets[shownTag];
          assets = controller.applySearch(list ?? const []);
          switching = list == null;
        } else if (favoritesFilter) {
          assets = controller.applySearch(_favoriteAssets ?? const []);
          switching = _favoriteAssets == null;
        } else {
          assets = controller.visibleRecents;
          // Saringan lokal kosong selagi kueri cari berjalan: tunggu hasil
          // (jangan sempat tampil "Tidak ada yang cocok").
          switching =
              controller.filterLoading ||
              (assets.isEmpty && controller.searchPending);
        }
        _syncMemo(assets);
        final sections = _memoSections;
        final limited = controller.permission?.isLimited ?? false;

        // Peta id -> index agar buka viewer tidak pakai indexOf O(n) tiap tap
        final assetIndex = _memoAssetIndex;

        final columns = controller.gridColumns;
        selection.universe = _memoUniverse;

        return PinchGridColumns(
          columns: columns,
          min: GalleryController.minGridColumns,
          max: GalleryController.maxGridColumns,
          onChanged: _setColumns,
          builder: (context, physics) => NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              // Hanya scroll grid (vertikal). Scroll horizontal baris chip
              // juga naik ke sini; tanpa cek ini setiap geser chip memanggil
              // loadMore dan membangun ulang seluruh grid.
              if (notification.metrics.axis == Axis.vertical &&
                  notification.metrics.pixels >
                      notification.metrics.maxScrollExtent - 2400) {
                controller.loadMore();
              }
              return false;
            },
            child: DragSelectRegion(
              selection: selection,
              scroll: _scroll,
              child: CustomScrollView(
                controller: _scroll,
                physics: physics,
                cacheExtent: 900.0,
                slivers: [
                  // Hanya bilah atas yang mendengarkan seleksi (bukan grid).
                  ListenableBuilder(
                    listenable: selection,
                    builder: (context, _) => selection.active
                        ? SliverAppBar(
                            pinned: true,
                            leading: SelectionCloseButton(selection: selection),
                            title: SelectionTitle(selection: selection),
                            actions: [
                              SelectAllButton(selection: selection),
                              SelectionMoreMenu(selection: selection),
                            ],
                          )
                        : SliverAppBar(
                            pinned: true,
                            title: _searching
                                ? SearchBar(
                                    controller: _search,
                                    hintText: 'Cari di Galeri atau #tag',
                                    onChanged: controller.setSearch,
                                    autoFocus: true,
                                    leading: const Icon(Symbols.search_rounded),
                                  )
                                : const Text('Gambar'),
                            actions: [
                              IconButton(
                                tooltip: _searching
                                    ? 'Tutup pencarian'
                                    : 'Cari',
                                onPressed: _searching
                                    ? _closeSearch
                                    : () => setState(() => _searching = true),
                                icon: Icon(
                                  _searching
                                      ? Symbols.close_rounded
                                      : Symbols.search_rounded,
                                ),
                              ),
                              StartSelectionButton(selection: selection),
                              if (!_searching)
                                IconButton(
                                  tooltip: 'Pengaturan',
                                  onPressed: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => const SettingsPage(),
                                    ),
                                  ),
                                  icon: const Icon(Symbols.settings_rounded),
                                ),
                            ],
                          ),
                  ),
                  // Chip filter; selama mode pilih tetap tampil (redup, tidak
                  // bisa diketuk) agar pilihan tidak bercampur antar-filter
                  // dan tinggi bilah atas tidak berubah — grid tidak melompat
                  // di bawah jari saat seret-pilih dimulai.
                  SliverToBoxAdapter(
                    child: ListenableBuilder(
                      listenable: selection,
                      builder: (context, chips) => IgnorePointer(
                        ignoring: selection.active,
                        child: ExcludeSemantics(
                          excluding: selection.active,
                          child: AnimatedOpacity(
                            opacity: selection.active ? 0.38 : 1,
                            duration: const Duration(milliseconds: 150),
                            child: chips,
                          ),
                        ),
                      ),
                      child: _FilterChips(
                        filter: controller.filter,
                        tagFilter: controller.tagFilter,
                        tags: _tags,
                        onSelected: _setFilter,
                        onTagSelected: _setTagFilter,
                      ),
                    ),
                  ),
                  if (limited)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                        child: Card(
                          child: ListTile(
                            title: const Text('Akses terbatas'),
                            subtitle: const Text(
                              'Pilih lebih banyak item dari perangkat.',
                            ),
                            trailing: TextButton(
                              onPressed: controller.openLimitedPicker,
                              child: const Text('Kelola'),
                            ),
                          ),
                        ),
                      ),
                    ),
                  const _RestoreBackupCardSliver(),
                  // Isi grid memudar masuk saat ganti chip.
                  SliverFadeTransition(
                    opacity: _fadeCurve,
                    sliver: SliverMainAxisGroup(
                      slivers: [
                        if (controller.status == GalleryStatus.unknown)
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.lg,
                              vertical: AppSpacing.sm,
                            ),
                            sliver: SliverGrid(
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columns,
                                    mainAxisSpacing: AppSpacing.grid,
                                    crossAxisSpacing: AppSpacing.grid,
                                  ),
                              delegate: SliverChildBuilderDelegate(
                                (context, _) => DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.xs,
                                    ),
                                  ),
                                ),
                                childCount: 24,
                              ),
                            ),
                          )
                        else if (tagList)
                          _TagSearchResults(
                            tags: _tags,
                            query: controller.searchQuery,
                            onSelected: _searchTag,
                            onClear: _closeSearch,
                          )
                        else if (switching)
                          const SliverFillRemaining(
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else if (assets.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Builder(
                              builder: (context) {
                                final action = _emptyAction(controller);
                                return EmptyGalleryView(
                                  message: _emptyMessage(controller),
                                  actionLabel: action?.$1,
                                  onAction: action?.$2,
                                );
                              },
                            ),
                          )
                        else
                          for (var sIdx = 0; sIdx < sections.length; sIdx++) ...[
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.lg,
                                ),
                                child: SectionHeader(
                                  title: sections[sIdx].label,
                                  trailing: Text(
                                    '${sections[sIdx].assets.length} item',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(
                                          color: Theme.of(
                                            context,
                                          ).colorScheme.onSurfaceVariant,
                                        ),
                                  ),
                                ),
                              ),
                            ),
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.lg,
                              ),
                              sliver: SliverGrid(
                                gridDelegate:
                                    SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: columns,
                                      mainAxisSpacing: AppSpacing.grid,
                                      crossAxisSpacing: AppSpacing.grid,
                                    ),
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) {
                                    final asset = sections[sIdx].assets[index];
                                    return AssetTile(
                                      key: ValueKey(asset.id),
                                      asset: asset,
                                      favorites: favorites,
                                      selection: selection,
                                      onTap: () => selection.active
                                          ? selection.toggle(asset.id)
                                          : _openViewer(
                                              assets,
                                              assetIndex[asset.id] ?? 0,
                                            ),
                                    );
                                  },
                                  childCount: sections[sIdx].assets.length,
                                  // Cocokkan tile lama ke posisi baru lewat key
                                  // dalam O(1), jadi thumbnail tidak dimuat
                                  // ulang saat list bergeser.
                                  findChildIndexCallback: (key) =>
                                      _memoSectionIndexMaps[sIdx][(key
                                              as ValueKey<String>)
                                          .value],
                                ),
                              ),
                            ),
                          ],
                        if (controller.isLoadingMore)
                          const SliverToBoxAdapter(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Ruang nav bar mengambang (Scaffold shell extendBody).
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height:
                          AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Chip filter Gambar (DESIGN.md → Gambar): Semua, Foto, Video, Favorit,
/// lalu tag yang paling sering dipakai. Hanya baris chip yang mendengarkan
/// [tags] (bukan grid).
class _FilterChips extends StatelessWidget {
  const _FilterChips({
    required this.filter,
    required this.tagFilter,
    required this.tags,
    required this.onSelected,
    required this.onTagSelected,
  });

  final GalleryFilter filter;
  final String? tagFilter;
  final TagStore tags;
  final ValueChanged<GalleryFilter> onSelected;
  final ValueChanged<String> onTagSelected;

  static const _maxTagChips = 3;

  static const _labels = {
    GalleryFilter.all: 'Semua',
    GalleryFilter.photo: 'Foto',
    GalleryFilter.video: 'Video',
    GalleryFilter.favorites: 'Favorit',
  };

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xs,
        AppSpacing.lg,
        AppSpacing.xs,
      ),
      child: ListenableBuilder(
        listenable: tags,
        builder: (context, _) {
          final activeTag = filter == GalleryFilter.tag ? tagFilter : null;
          final tagChips = tags.byUsage.take(_maxTagChips).toList();
          // Tag aktif tetap tampil walau keluar dari 3 teratas / sudah
          // tidak dipakai.
          if (activeTag != null && !tagChips.contains(activeTag)) {
            tagChips.add(activeTag);
          }
          return Row(
            children: [
              for (final entry in _labels.entries) ...[
                if (entry.key != GalleryFilter.all)
                  const SizedBox(width: AppSpacing.sm),
                ChoiceChip(
                  label: Text(entry.value),
                  selected: filter == entry.key,
                  showCheckmark: false,
                  onSelected: (_) => onSelected(entry.key),
                ),
              ],
              for (final tag in tagChips) ...[
                const SizedBox(width: AppSpacing.sm),
                ChoiceChip(
                  label: Text('#$tag'),
                  selected: activeTag == tag,
                  showCheckmark: false,
                  onSelected: (_) => onTagSelected(tag),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Kartu tawaran pulihkan cadangan saat instal baru & DB lokal kosong (I1).
class _RestoreBackupCardSliver extends StatelessWidget {
  const _RestoreBackupCardSliver();

  @override
  Widget build(BuildContext context) {
    final backup = BackupScope.of(context);
    return ListenableBuilder(
      listenable: backup,
      builder: (context, _) {
        if (!backup.shouldShowRestorePrompt) {
          return const SliverToBoxAdapter(child: SizedBox.shrink());
        }
        return SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.xs,
              AppSpacing.lg,
              AppSpacing.sm,
            ),
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.md,
                  AppSpacing.sm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Symbols.restore_rounded),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Text(
                            'Punya cadangan Galliera?',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Pulihkan album virtual, grup, tag, dan favorit dari file cadangan.',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: backup.isRestoring
                              ? null
                              : () => backup.dismissRestorePrompt(),
                          child: const Text('Nanti'),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        FilledButton.tonal(
                          onPressed: backup.isRestoring
                              ? null
                              : () => runBackupRestoreFlow(context),
                          child: const Text('Pulihkan'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Hasil saat mengetik `#`: daftar tag (cocok awalan, paling sering dulu)
/// beserta jumlah item. Ketuk = cari `#tag`.
class _TagSearchResults extends StatelessWidget {
  const _TagSearchResults({
    required this.tags,
    required this.query,
    required this.onSelected,
    required this.onClear,
  });

  final TagStore tags;
  final String query;
  final ValueChanged<String> onSelected;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final matches = tags.suggest(query, limit: 1000);
    if (matches.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: EmptyGalleryView(
          message: tags.byUsage.isEmpty
              ? 'Belum ada tag'
              : 'Tidak ada tag yang cocok',
          actionLabel: 'Hapus pencarian',
          onAction: onClear,
        ),
      );
    }
    final theme = Theme.of(context);
    return SliverList.builder(
      itemCount: matches.length,
      itemBuilder: (context, index) {
        final tag = matches[index];
        return ListTile(
          leading: const Icon(Symbols.sell_rounded),
          title: Text('#$tag'),
          trailing: Text(
            '${tags.countOf(tag)}',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          onTap: () => onSelected(tag),
        );
      },
    );
  }
}
