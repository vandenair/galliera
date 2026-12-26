import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/album_cover_store.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import 'album_card.dart';
import 'album_entries.dart';

/// "Lihat semua": album otomatis (Terbaru, Favorit, Video) lalu semua folder
/// perangkat (termasuk Kamera/Screenshot/Download) dengan nama aslinya,
/// urut abjad.
class AllAlbumsPage extends StatelessWidget {
  const AllAlbumsPage({
    super.key,
    required this.controller,
    required this.favorites,
  });

  final GalleryController controller;
  final FavoritesStore favorites;

  @override
  Widget build(BuildContext context) {
    final albumCovers = AlbumCoverScope.maybeOf(context);
    final make = AlbumEntries(controller, favorites, null, null, albumCovers);
    return Scaffold(
      appBar: AppBar(title: const Text('Semua album')),
      body: ListenableBuilder(
        listenable: Listenable.merge([controller, favorites, ?albumCovers]),
        builder: (context, _) {
          final folders =
              [
                for (final a in controller.albums)
                  if (!a.isAll) a,
              ]..sort(
                (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
              );
          final entries = [
            ?make.recent(),
            make.favoritesAlbum(),
            ?make.video(),
            for (final a in folders) make.folder(a),
          ];
          return CustomScrollView(
            cacheExtent: 1000,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.xl,
                ),
                sliver: AlbumGrid(entries: entries, onOpen: make.open),
              ),
            ],
          );
        },
      ),
    );
  }
}
