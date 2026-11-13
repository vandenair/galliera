import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../data/gallery_controller.dart';
import '../../models/date_section.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../viewer/media_viewer_page.dart';

class PicturesPage extends StatefulWidget {
  const PicturesPage({super.key, required this.controller});

  final GalleryController controller;

  @override
  State<PicturesPage> createState() => _PicturesPageState();
}

class _PicturesPageState extends State<PicturesPage> {
  final _search = TextEditingController();
  bool _searching = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _openViewer(List<AssetEntity> assets, int index) {
    return Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaViewerPage(assets: assets, initialIndex: index),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.status == GalleryStatus.denied) {
          return PermissionView(onRequest: controller.bootstrap);
        }
        if (controller.status == GalleryStatus.loading && controller.recents.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }
        if (controller.status == GalleryStatus.error) {
          return EmptyGalleryView(message: controller.errorMessage ?? 'Gagal memuat galeri');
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

        return NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification.metrics.pixels >
                notification.metrics.maxScrollExtent - 800) {
              controller.loadMore();
            }
            return false;
          },
          child: CustomScrollView(
            slivers: [
              SliverAppBar(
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
                    icon: Icon(_searching ? Icons.close : Icons.search),
                  ),
                ],
              ),
              if (limited)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Card(
                      child: ListTile(
                        title: const Text('Akses terbatas'),
                        subtitle: const Text('Pilih lebih banyak item dari perangkat.'),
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
                  child: EmptyGalleryView(message: 'Tidak ada hasil pencarian'),
                )
              else
                for (final section in sections) ...[
                  SliverToBoxAdapter(child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SectionHeader(title: section.label),
                  )),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverGrid(
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        mainAxisSpacing: 6,
                        crossAxisSpacing: 6,
                      ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final asset = section.assets[index];
                          return AssetTile(
                            key: ValueKey(asset.id),
                            asset: asset,
                            onTap: () => _openViewer(assets, assetIndex[asset.id] ?? 0),
                          );
                        },
                        childCount: section.assets.length,
                        // Cocokkan tile lama ke posisi baru lewat key, jadi
                        // thumbnail tidak dimuat ulang saat list bergeser
                        // (mis. screenshot baru masuk di urutan paling atas).
                        findChildIndexCallback: (key) {
                          final id = (key as ValueKey<String>).value;
                          final i = section.assets.indexWhere((a) => a.id == id);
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
        );
      },
    );
  }
}
