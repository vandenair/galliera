import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../data/gallery_controller.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../viewer/media_viewer_page.dart';

class AlbumsPage extends StatelessWidget {
  const AlbumsPage({super.key, required this.controller});

  final GalleryController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.status == GalleryStatus.denied) {
          return PermissionView(onRequest: controller.bootstrap);
        }
        if (controller.status == GalleryStatus.loading && controller.albums.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }

        final albums = controller.albums;
        return CustomScrollView(
          slivers: [
            const SliverAppBar(pinned: true, title: Text('Album')),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 14,
                  childAspectRatio: 0.92,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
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
                  },
                  childCount: albums.length,
                ),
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
    return FutureBuilder<List<AssetEntity>>(
      future: album.getAssetListRange(start: 0, end: 1),
      builder: (context, snapshot) {
        final cover = snapshot.data?.firstOrNull;
        return GestureDetector(
          onTap: onOpen,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: cover == null
                    ? Material(
                        color: Theme.of(context).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(18),
                      )
                    : AssetTile(asset: cover, radius: 18, onTap: onOpen, showDuration: false),
              ),
              const SizedBox(height: 8),
              Text(
                album.isAll ? 'Semua' : album.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
              FutureBuilder<int>(
                future: album.assetCountAsync,
                builder: (context, count) {
                  return Text(
                    '${count.data ?? 0}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

class AlbumDetailPage extends StatefulWidget {
  const AlbumDetailPage({super.key, required this.album, required this.controller});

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
    return Scaffold(
      appBar: AppBar(title: Text(widget.album.isAll ? 'Semua' : widget.album.name)),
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
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
            ),
            itemCount: assets.length,
            itemBuilder: (context, index) {
              final asset = assets[index];
              return AssetTile(
                asset: asset,
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => MediaViewerPage(assets: assets, initialIndex: index),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}
