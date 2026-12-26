import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_repository.dart';
import '../../widgets/asset_tile.dart';

/// Hasil dari [AlbumCoverPickerPage].
sealed class AlbumCoverPickResult {
  const AlbumCoverPickResult();
}

/// Pengguna memilih foto atau video sebagai sampul album baru.
final class SelectedAlbumCover extends AlbumCoverPickResult {
  const SelectedAlbumCover(this.asset);
  final AssetEntity asset;
}

/// Pengguna mengembalikan sampul album ke bawaan (item terbaru/pertama).
final class ResetAlbumCover extends AlbumCoverPickResult {
  const ResetAlbumCover();
}

/// Halaman pemilih sampul album: menampilkan foto dan video yang ada di dalam
/// album agar pengguna dapat mengetuk satu item sebagai sampul kartu album.
class AlbumCoverPickerPage extends StatefulWidget {
  const AlbumCoverPickerPage({
    super.key,
    required this.albumName,
    required this.initialAssets,
    required this.favorites,
    this.columns = 3,
    this.currentCoverId,
    this.initialPage = 0,
    this.initialHasMore = false,
    this.loadPage,
  });

  final String albumName;
  final List<AssetEntity> initialAssets;
  final FavoritesStore favorites;
  final int columns;
  final String? currentCoverId;
  final int initialPage;
  final bool initialHasMore;
  final Future<List<AssetEntity>> Function(int page)? loadPage;

  @override
  State<AlbumCoverPickerPage> createState() => _AlbumCoverPickerPageState();
}

class _AlbumCoverPickerPageState extends State<AlbumCoverPickerPage> {
  late List<AssetEntity> _assets = List.of(widget.initialAssets);
  late int _page = widget.initialPage;
  late bool _hasMore = widget.initialHasMore;
  bool _loadingMore = false;

  Future<void> _loadMore() async {
    final loadPage = widget.loadPage;
    if (loadPage == null || !_hasMore || _loadingMore) return;
    _loadingMore = true;
    try {
      final next = _page + 1;
      final extra = await loadPage(next);
      if (!mounted) return;
      final seen = {for (final a in _assets) a.id};
      final unique = [
        for (final a in extra)
          if (seen.add(a.id)) a,
      ];
      setState(() {
        if (unique.isNotEmpty) {
          _assets = [..._assets, ...unique];
        }
        _page = next;
        _hasMore = extra.length >= GalleryRepository.pageSize;
      });
    } catch (e) {
      debugPrint('Muat lanjutan pemilih sampul album gagal: $e');
    } finally {
      _loadingMore = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final media = GallieraColors.of(context);
    final currentId = widget.currentCoverId;
    final indexOf = <String, int>{
      for (var i = 0; i < _assets.length; i++) _assets[i].id: i,
    };

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Tutup',
          icon: const Icon(Symbols.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Pilih sampul album'),
            Text(
              widget.albumName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: [
          if (currentId != null)
            TextButton(
              onPressed: () =>
                  Navigator.of(context).pop(const ResetAlbumCover()),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: const Text('Bawaan'),
            ),
        ],
      ),
      body: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.metrics.axis == Axis.vertical &&
              notification.metrics.pixels >
                  notification.metrics.maxScrollExtent - 800) {
            _loadMore();
          }
          return false;
        },
        child: CustomScrollView(
          cacheExtent: 900.0,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.md,
                ),
                child: Text(
                  'Ketuk foto atau thumbnail video untuk dijadikan sampul.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                0,
                AppSpacing.lg,
                AppSpacing.xl,
              ),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: widget.columns.clamp(3, 5),
                  mainAxisSpacing: AppSpacing.grid,
                  crossAxisSpacing: AppSpacing.grid,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final asset = _assets[index];
                    final isCurrent = asset.id == currentId;
                    final tile = AssetTile(
                      key: ValueKey(asset.id),
                      asset: asset,
                      favorites: widget.favorites,
                      onTap: () =>
                          Navigator.of(context).pop(SelectedAlbumCover(asset)),
                    );
                    if (!isCurrent) return tile;
                    return Stack(
                      key: ValueKey(asset.id),
                      fit: StackFit.expand,
                      children: [
                        tile,
                        IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(AppRadius.xs),
                              border: Border.all(
                                color: scheme.primary,
                                width: 2.5,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: AppSpacing.xs,
                          left: AppSpacing.xs,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: media.onMedia,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Symbols.check_circle_rounded,
                                fill: 1,
                                size: 22,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                  childCount: _assets.length,
                  findChildIndexCallback: (key) =>
                      indexOf[(key as ValueKey<String>).value],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
