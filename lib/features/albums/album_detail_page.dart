import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../data/gallery_repository.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../../widgets/pinch_grid_columns.dart';
import '../selection/drag_select_region.dart';
import '../selection/selection_bars.dart';
import '../selection/selection_controller.dart';
import '../viewer/media_viewer_page.dart';

/// Isi satu album dalam grid. Generik: album folder perangkat maupun album
/// otomatis (Favorit) lewat [loadAssets].
class AlbumDetailPage extends StatefulWidget {
  const AlbumDetailPage({
    super.key,
    required this.title,
    required this.controller,
    required this.favorites,
    required this.loadAssets,
    this.emptyMessage = 'Album kosong',
    this.reloadOn,
    this.loadPage,
  });

  final String title;
  final GalleryController controller;
  final FavoritesStore favorites;

  /// Muat isi album. Argumen = entitas yang sudah tampil (kunci id), agar
  /// pemuatan ulang tidak meminta ulang semuanya ke platform.
  final Future<List<AssetEntity>> Function(Map<String, AssetEntity> known)
  loadAssets;
  final String emptyMessage;

  /// Bila diberikan, isi dimuat ulang setiap [reloadOn] berubah.
  final Listenable? reloadOn;

  /// Bila diberikan, isi dipaging: [loadAssets] = halaman pertama, halaman
  /// berikutnya dimuat saat scroll (atau swipe di viewer) mendekati ujung.
  final Future<List<AssetEntity>> Function(int page)? loadPage;

  @override
  State<AlbumDetailPage> createState() => _AlbumDetailPageState();
}

class _AlbumDetailPageState extends State<AlbumDetailPage> {
  List<AssetEntity>? _assets;
  int _generation = 0;

  // Paging album folder.
  int _page = 0;
  bool _hasMore = false;
  bool _loadingMore = false;
  final SelectionController _selection = SelectionController();
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.reloadOn?.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.reloadOn?.removeListener(_load);
    _selection.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Isi lama tetap tampil sampai hasil baru siap (tanpa kedip spinner).
  Future<void> _load() async {
    final generation = ++_generation;
    final known = {for (final a in _assets ?? const <AssetEntity>[]) a.id: a};
    try {
      final assets = await widget.loadAssets(known);
      if (!mounted || generation != _generation) return;
      setState(() {
        _assets = assets;
        _page = 0;
        _hasMore =
            widget.loadPage != null &&
            assets.length >= GalleryRepository.pageSize;
      });
    } catch (e) {
      debugPrint('Muat album gagal: $e');
      if (mounted && generation == _generation && _assets == null) {
        setState(() => _assets = const []);
      }
    }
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
    } catch (e) {
      debugPrint('Muat lanjutan album gagal: $e');
    } finally {
      _loadingMore = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final favorites = widget.favorites;
    final assets = _assets;
    final selection = _selection;
    // Peta id → index untuk findChildIndexCallback (O(1), album bisa
    // ribuan item setelah dipaging).
    final indexOf = <String, int>{
      for (var i = 0; i < (assets?.length ?? 0); i++) assets![i].id: i,
    };
    selection.universe = [
      for (final a in assets ?? const <AssetEntity>[]) a.id,
    ];

    return SelectionBackGuard(
      selection: selection,
      child: Scaffold(
        // Hanya bilah atas & toolbar yang mendengarkan seleksi (bukan grid).
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(kToolbarHeight),
          child: ListenableBuilder(
            listenable: selection,
            builder: (context, _) => selection.active
                ? AppBar(
                    leading: SelectionCloseButton(selection: selection),
                    title: SelectionTitle(selection: selection),
                    actions: [SelectAllButton(selection: selection)],
                  )
                : AppBar(
                    title: Text(widget.title),
                    actions: [
                      if (assets != null && assets.isNotEmpty)
                        StartSelectionButton(selection: selection),
                    ],
                  ),
          ),
        ),
        bottomNavigationBar: ListenableBuilder(
          listenable: selection,
          builder: (context, _) => selection.active
              ? SelectionToolbar(selection: selection, favorites: favorites)
              : const SizedBox.shrink(),
        ),
        body: assets == null
            ? const Center(child: CircularProgressIndicator())
            : assets.isEmpty
            ? EmptyGalleryView(message: widget.emptyMessage)
            // Jumlah kolom sama dengan halaman Gambar (pinch 2 jari 3–5).
            // Ikon hati di tile mendengarkan store sendiri.
            : ListenableBuilder(
                listenable: controller,
                builder: (context, _) => PinchGridColumns(
                  columns: controller.gridColumns,
                  min: GalleryController.minGridColumns,
                  max: GalleryController.maxGridColumns,
                  onChanged: controller.setGridColumns,
                  builder: (context, physics) => DragSelectRegion(
                    selection: selection,
                    scroll: _scroll,
                    child: NotificationListener<ScrollNotification>(
                      onNotification: (notification) {
                        if (notification.metrics.axis == Axis.vertical &&
                            notification.metrics.pixels >
                                notification.metrics.maxScrollExtent - 800) {
                          _loadMore();
                        }
                        return false;
                      },
                      child: GridView.builder(
                        controller: _scroll,
                        physics: physics,
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.sm,
                          AppSpacing.lg,
                          AppSpacing.xl,
                        ),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: controller.gridColumns,
                          mainAxisSpacing: AppSpacing.grid,
                          crossAxisSpacing: AppSpacing.grid,
                        ),
                        itemCount: assets.length,
                        // Aturan performa #1: key + findChildIndexCallback.
                        findChildIndexCallback: (key) =>
                            indexOf[(key as ValueKey<String>).value],
                        itemBuilder: (context, index) {
                          final asset = assets[index];
                          return AssetTile(
                            key: ValueKey(asset.id),
                            asset: asset,
                            favorites: favorites,
                            selection: selection,
                            onTap: () {
                              if (selection.active) {
                                selection.toggle(asset.id);
                                return;
                              }
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => MediaViewerPage(
                                    assets: assets,
                                    initialIndex: index,
                                    favorites: favorites,
                                    // Swipe mencakup seluruh isi album.
                                    onLoadMore: widget.loadPage == null
                                        ? null
                                        : () async {
                                            await _loadMore();
                                            return _assets;
                                          },
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
