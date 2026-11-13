import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/gallery_controller.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../../widgets/pinch_grid_columns.dart';
import '../viewer/media_viewer_page.dart';

class AlbumsPage extends StatelessWidget {
  const AlbumsPage({super.key, required this.controller});

  final GalleryController controller;

  /// Grid album 3 kolom (mock Album).
  static const _columns = 3;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.status == GalleryStatus.denied) {
          return PermissionView(onRequest: controller.bootstrap);
        }
        if (controller.status == GalleryStatus.loading &&
            controller.albums.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }

        final albums = controller.albums;
        return CustomScrollView(
          slivers: [
            const SliverAppBar(pinned: true, title: Text('Album')),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                AppSpacing.xl,
              ),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  const gap = AppSpacing.md;
                  final cell =
                      (constraints.crossAxisExtent - gap * (_columns - 1)) /
                      _columns;
                  // Tinggi teks di bawah cover: jarak + labelLarge (20) +
                  // labelMedium (16), ikut skala font sistem.
                  final scaler = MediaQuery.textScalerOf(context);
                  final textHeight =
                      AppSpacing.sm + scaler.scale(20) + scaler.scale(16) + 2;

                  return SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: _columns,
                      mainAxisSpacing: AppSpacing.lg,
                      crossAxisSpacing: gap,
                      mainAxisExtent: cell + textHeight,
                    ),
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final album = albums[index];
                      return _AlbumCard(
                        album: album,
                        onOpen: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => AlbumDetailPage(
                                album: album,
                                controller: controller,
                              ),
                            ),
                          );
                        },
                      );
                    }, childCount: albums.length),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}

class _AlbumCard extends StatelessWidget {
  const _AlbumCard({required this.album, required this.onOpen});

  final AssetPathEntity album;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = album.isAll ? 'Semua' : album.name;

    return FutureBuilder<List<AssetEntity>>(
      future: album.getAssetListRange(start: 0, end: 1),
      builder: (context, snapshot) {
        final cover = snapshot.data?.firstOrNull;
        return Semantics(
          button: true,
          label: 'Album $name',
          child: GestureDetector(
            onTap: onOpen,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 1,
                  child: cover == null
                      ? Material(
                          color: theme.colorScheme.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        )
                      : AssetTile(
                          asset: cover,
                          radius: AppRadius.md,
                          onTap: onOpen,
                          showDuration: false,
                        ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
                FutureBuilder<int>(
                  future: album.assetCountAsync,
                  builder: (context, count) {
                    return Text(
                      _formatCount(count.data ?? 0),
                      maxLines: 1,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Angka dengan pemisah ribuan gaya Indonesia: 1284 menjadi "1.284".
String _formatCount(int value) {
  final digits = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write('.');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}

class AlbumDetailPage extends StatefulWidget {
  const AlbumDetailPage({
    super.key,
    required this.album,
    required this.controller,
  });

  final AssetPathEntity album;
  final GalleryController controller;

  @override
  State<AlbumDetailPage> createState() => _AlbumDetailPageState();
}

class _AlbumDetailPageState extends State<AlbumDetailPage> {
  late Future<List<AssetEntity>> _future;

  @override
  void initState() {
    super.initState();
    _future = widget.controller.assetsForAlbum(widget.album);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.album.isAll ? 'Semua' : widget.album.name),
      ),
      body: FutureBuilder<List<AssetEntity>>(
        future: _future,
        builder: (context, snapshot) {
          final assets = snapshot.data;
          if (assets == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (assets.isEmpty) {
            return const EmptyGalleryView(message: 'Album kosong');
          }

          // Jumlah kolom sama dengan halaman Gambar (pinch 2 jari 3–5).
          return ListenableBuilder(
            listenable: controller,
            builder: (context, _) => PinchGridColumns(
              columns: controller.gridColumns,
              min: GalleryController.minGridColumns,
              max: GalleryController.maxGridColumns,
              onChanged: controller.setGridColumns,
              builder: (context, physics) => GridView.builder(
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
                findChildIndexCallback: (key) {
                  final id = (key as ValueKey<String>).value;
                  final i = assets.indexWhere((a) => a.id == id);
                  return i >= 0 ? i : null;
                },
                itemBuilder: (context, index) {
                  final asset = assets[index];
                  return AssetTile(
                    key: ValueKey(asset.id),
                    asset: asset,
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => MediaViewerPage(
                            assets: assets,
                            initialIndex: index,
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}
