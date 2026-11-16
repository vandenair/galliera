import 'package:flutter/material.dart';

import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../models/date_section.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../viewer/media_viewer_page.dart';

class StoriesPage extends StatelessWidget {
  const StoriesPage({
    super.key,
    required this.controller,
    required this.favorites,
  });

  final GalleryController controller;
  final FavoritesStore favorites;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.status == GalleryStatus.denied) {
          return PermissionView(
            onRequest: controller.bootstrap,
            onOpenSettings: controller.openSettings,
          );
        }
        if (controller.status == GalleryStatus.loading && controller.recents.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }

        final stories = GalleryGrouping.stories(controller.recents);
        return CustomScrollView(
          slivers: [
            const SliverAppBar(pinned: true, title: Text('Cerita')),
            if (stories.isEmpty)
              const SliverFillRemaining(
                child: EmptyGalleryView(
                  message: 'Cerita otomatis muncul dari hari dengan 4+ foto',
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                sliver: SliverList.separated(
                  itemCount: stories.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 14),
                  itemBuilder: (context, index) {
                    final story = stories[index];
                    final covers = story.assets.take(4).toList();
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => MediaViewerPage(
                                assets: story.assets,
                                favorites: favorites,
                                initialIndex: 0,
                              ),
                            ),
                          );
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              height: 180,
                              child: Row(
                                children: [
                                  for (var i = 0; i < covers.length; i++)
                                    Expanded(
                                      child: Padding(
                                        padding: EdgeInsets.only(left: i == 0 ? 0 : 2),
                                        child: AssetTile(
                                          asset: covers[i],
                                          radius: 0,
                                          showDuration: false,
                                          onTap: () {
                                            Navigator.of(context).push(
                                              MaterialPageRoute(
                                                builder: (_) => MediaViewerPage(
                                                  assets: story.assets,
                                                  favorites: favorites,
                                                  initialIndex: i,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    story.title,
                                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    story.subtitle,
                                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: Theme.of(context).colorScheme.onSurface.withValues(
                                        alpha: 0.55,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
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
