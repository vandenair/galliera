import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../models/date_section.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../../widgets/pinch_grid_columns.dart';
import '../albums/albums_page.dart';
import '../selection/drag_select_region.dart';
import '../selection/selection_bars.dart';
import '../selection/selection_controller.dart';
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

  /// Fade singkat isi grid saat ganti chip.
  late final AnimationController _fade;
  late final Animation<double> _fadeCurve;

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
  }

  @override
  void dispose() {
    widget.favorites.removeListener(_onFavoritesChanged);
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

  /// Mulai memuat daftar Favorit sekali, setelah galeri siap. Wajib menunggu
  /// izin galeri: tanpa izin `fromId` gagal dan favorit akan dianggap file
  /// yang sudah dihapus lalu dibersihkan dari DB.
  void _ensureFavorites() {
    if (_favoritesRequested ||
        widget.controller.status != GalleryStatus.ready) {
      return;
    }
    _favoritesRequested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _loadFavorites();
    });
  }

  Future<void> _loadFavorites() async {
    if (widget.controller.status != GalleryStatus.ready) return;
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
    if (controller.searchQuery.trim().isNotEmpty) {
      return 'Tidak ada hasil pencarian';
    }
    return switch (controller.filter) {
      GalleryFilter.all => 'Belum ada foto atau video',
      GalleryFilter.photo => 'Belum ada foto',
      GalleryFilter.video => 'Belum ada video',
      GalleryFilter.favorites => AlbumsPage.favoritesEmptyMessage,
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
          // berikutnya saat mendekati ujung (Favorit sudah lengkap).
          onLoadMore: widget.controller.filter == GalleryFilter.favorites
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
          return PermissionView(onRequest: controller.bootstrap);
        }
        if (controller.status == GalleryStatus.loading &&
            controller.recents.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        if (controller.status == GalleryStatus.error) {
          return EmptyGalleryView(
            message: controller.errorMessage ?? 'Gagal memuat galeri',
          );
        }
        if (controller.status == GalleryStatus.empty) {
          return const EmptyGalleryView(message: 'Belum ada foto atau video');
        }

        _ensureFavorites();
        final favoritesFilter = controller.filter == GalleryFilter.favorites;
        final assets = favoritesFilter
            ? controller.applySearch(_favoriteAssets ?? const [])
            : controller.visibleRecents;
        final switching =
            controller.filterLoading ||
            (favoritesFilter && _favoriteAssets == null);
        final sections = GalleryGrouping.byDay(assets);
        final limited = controller.permission?.isLimited ?? false;

        // Peta id -> index agar buka viewer tidak pakai indexOf O(n) tiap tap
        final assetIndex = <String, int>{
          for (var i = 0; i < assets.length; i++) assets[i].id: i,
        };

        final columns = controller.gridColumns;
        selection.universe = [for (final a in assets) a.id];

        return PinchGridColumns(
          columns: columns,
          min: GalleryController.minGridColumns,
          max: GalleryController.maxGridColumns,
          onChanged: _setColumns,
          builder: (context, physics) => NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.metrics.pixels >
                  notification.metrics.maxScrollExtent - 800) {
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
                slivers: [
                  // Hanya bilah atas yang mendengarkan seleksi (bukan grid).
                  ListenableBuilder(
                    listenable: selection,
                    builder: (context, _) => selection.active
                        ? SliverAppBar(
                            pinned: true,
                            leading: SelectionCloseButton(selection: selection),
                            title: SelectionTitle(selection: selection),
                            actions: [SelectAllButton(selection: selection)],
                          )
                        : SliverAppBar(
                            pinned: true,
                            title: _searching
                                ? SearchBar(
                                    controller: _search,
                                    hintText: 'Cari di Galeri',
                                    onChanged: controller.setSearch,
                                    autoFocus: true,
                                    leading: const Icon(Icons.search),
                                  )
                                : const Text('Gambar'),
                            actions: [
                              IconButton(
                                tooltip: 'Cari',
                                onPressed: () {
                                  setState(() {
                                    _searching = !_searching;
                                    if (!_searching) {
                                      _search.clear();
                                      controller.setSearch('');
                                    }
                                  });
                                },
                                icon: Icon(
                                  _searching ? Icons.close : Icons.search,
                                ),
                              ),
                              StartSelectionButton(selection: selection),
                            ],
                          ),
                  ),
                  // Chip filter; disembunyikan selama mode pilih agar
                  // pilihan tidak bercampur antar-filter.
                  ListenableBuilder(
                    listenable: selection,
                    builder: (context, _) => SliverToBoxAdapter(
                      child: selection.active
                          ? const SizedBox.shrink()
                          : _FilterChips(
                              filter: controller.filter,
                              onSelected: _setFilter,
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
                  // Isi grid memudar masuk saat ganti chip.
                  SliverFadeTransition(
                    opacity: _fadeCurve,
                    sliver: SliverMainAxisGroup(
                      slivers: [
                        if (switching)
                          const SliverFillRemaining(
                            child: Center(child: CircularProgressIndicator()),
                          )
                        else if (assets.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: EmptyGalleryView(
                              message: _emptyMessage(controller),
                            ),
                          )
                        else
                          for (final section in sections) ...[
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.lg,
                                ),
                                child: SectionHeader(
                                  title: section.label,
                                  trailing: Text(
                                    '${section.assets.length} item',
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
                                    final asset = section.assets[index];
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
                                  childCount: section.assets.length,
                                  // Cocokkan tile lama ke posisi baru lewat key, jadi
                                  // thumbnail tidak dimuat ulang saat list bergeser
                                  // (mis. screenshot baru masuk di urutan paling atas).
                                  findChildIndexCallback: (key) {
                                    final id = (key as ValueKey<String>).value;
                                    final i = section.assets.indexWhere(
                                      (a) => a.id == id,
                                    );
                                    return i >= 0 ? i : null;
                                  },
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
                  const SliverToBoxAdapter(child: SizedBox(height: 24)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Chip filter Gambar (DESIGN.md → Gambar): Semua, Foto, Video, Favorit.
/// Chip tag menyusul di fase Tag.
class _FilterChips extends StatelessWidget {
  const _FilterChips({required this.filter, required this.onSelected});

  final GalleryFilter filter;
  final ValueChanged<GalleryFilter> onSelected;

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
      child: Row(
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
        ],
      ),
    );
  }
}
