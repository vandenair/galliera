import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../models/date_section.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../../widgets/pinch_grid_columns.dart';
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

class _PicturesPageState extends State<PicturesPage> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  bool _searching = false;

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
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

        final assets = controller.visibleRecents;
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
                  if (assets.isEmpty)
                    const SliverFillRemaining(
                      child: EmptyGalleryView(
                        message: 'Tidak ada hasil pencarian',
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
                              style: Theme.of(context).textTheme.labelMedium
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
