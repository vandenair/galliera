import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../widgets/permission_view.dart';
import '../virtual_albums/album_name_dialog.dart';
import '../virtual_albums/item_picker_page.dart';
import '../virtual_albums/virtual_album_scope.dart';
import 'album_card.dart';
import 'album_entries.dart';
import 'all_albums_page.dart';

/// Tab Album: section "Album penting" (Terbaru, Favorit, Kamera, Screenshot,
/// Video, Download) + "Lihat semua", lalu "Album saya" (folder perangkat
/// lain + album virtual; grup menyusul di 3c).
class AlbumsPage extends StatelessWidget {
  const AlbumsPage({
    super.key,
    required this.controller,
    required this.favorites,
  });

  final GalleryController controller;
  final FavoritesStore favorites;

  static const favoritesEmptyMessage = AlbumEntries.favoritesEmptyMessage;

  /// Album penting berurutan tetap. Yang kosong / foldernya tidak ada
  /// disembunyikan, kecuali Favorit (agar fiturnya tetap terlihat). Selama
  /// jumlah belum termuat kartu tetap tampil (placeholder).
  List<AlbumEntry> _important(AlbumEntries make) {
    final folders = controller.importantFolders;
    AlbumEntry? folder(ImportantFolder kind) {
      final album = folders[kind];
      return album == null ? null : make.important(kind, album);
    }

    bool hasItems(AlbumEntry? e) => e != null && e.summary?.count != 0;

    return [
      ?_keepIf(make.recent(), hasItems),
      make.favoritesAlbum(),
      ?_keepIf(folder(ImportantFolder.camera), hasItems),
      ?_keepIf(folder(ImportantFolder.screenshots), hasItems),
      ?_keepIf(make.video(), hasItems),
      ?_keepIf(folder(ImportantFolder.download), hasItems),
    ];
  }

  /// Tombol +: dialog nama → buat album → buka isinya, dengan pemilih item
  /// langsung di atasnya (Batal = album kosong tetap ada).
  Future<void> _createAlbum(BuildContext context, AlbumEntries make) async {
    final store = make.virtualAlbums!;
    final name = await showAlbumNameDialog(context, store: store);
    if (name == null || !context.mounted) return;
    final album = store.create(name);
    final navigator = Navigator.of(context);
    unawaited(
      navigator
          .push(
            MaterialPageRoute(
              builder: (_) => make.virtualAlbumPage(store, album),
            ),
          )
          .then((_) => make.refreshCovers()),
    );
    unawaited(
      navigator.push(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => ItemPickerPage(
            controller: controller,
            albumName: album.name,
            onSubmit: (ids) => store.addMany(album.id, ids),
          ),
        ),
      ),
    );
  }

  static AlbumEntry? _keepIf(AlbumEntry? e, bool Function(AlbumEntry?) test) =>
      test(e) ? e : null;

  @override
  Widget build(BuildContext context) {
    final virtualAlbums = VirtualAlbumScope.of(context);
    final make = AlbumEntries(controller, favorites, virtualAlbums);
    return ListenableBuilder(
      listenable: Listenable.merge([controller, favorites, virtualAlbums]),
      builder: (context, _) {
        if (controller.status == GalleryStatus.denied) {
          return PermissionView(onRequest: controller.bootstrap);
        }
        if (controller.status == GalleryStatus.loading &&
            controller.albums.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }

        final theme = Theme.of(context);
        final important = _important(make);
        // Album virtual (terbaru dibuat dulu) di depan folder perangkat,
        // sampai urutan drag (3d) ada.
        final mine = [
          for (final a in virtualAlbums.albums)
            make.virtualAlbum(virtualAlbums, a),
          for (final a in controller.otherAlbums) make.folder(a),
        ];

        return CustomScrollView(
          // Bangun kartu ±1 layar di luar viewport agar cover sudah termuat
          // sebelum terlihat (album jumlahnya sedikit, murah).
          cacheExtent: 1000,
          slivers: [
            SliverAppBar(
              pinned: true,
              title: const Text('Album'),
              actions: [
                IconButton(
                  tooltip: 'Buat album',
                  icon: const Icon(Symbols.add_rounded),
                  onPressed: () => _createAlbum(context, make),
                ),
              ],
            ),
            _SectionHeader(
              title: 'Album penting',
              trailing: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => AllAlbumsPage(
                      controller: controller,
                      favorites: favorites,
                    ),
                  ),
                ),
                child: const Text('Lihat semua'),
              ),
            ),
            _padded(AlbumGrid(entries: important, onOpen: make.open)),
            if (mine.isNotEmpty) ...[
              _SectionHeader(
                title: 'Album saya',
                trailing: Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.xs),
                  child: Text(
                    '${formatCount(mine.length)} album',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              _padded(AlbumGrid(entries: mine, onOpen: make.open)),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xl)),
          ],
        );
      },
    );
  }

  static Widget _padded(Widget sliver) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
    sliver: sliver,
  );
}

/// Judul section (titleMedium) + aksi di kanan. Tinggi minimal 48 agar
/// tombol teks tetap target sentuh penuh.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.xs,
      ),
      sliver: SliverToBoxAdapter(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}
