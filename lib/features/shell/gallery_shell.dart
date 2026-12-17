import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../albums/albums_page.dart';
import '../explore/explore_page.dart';
import '../pictures/pictures_page.dart';
import '../selection/selection_bars.dart';
import '../selection/selection_controller.dart';
import '../studio/studio_page.dart';
import '../virtual_albums/virtual_album_scope.dart';

class GalleryShell extends StatefulWidget {
  const GalleryShell({
    super.key,
    required this.controller,
    required this.favorites,
  });

  final GalleryController controller;
  final FavoritesStore favorites;

  @override
  State<GalleryShell> createState() => _GalleryShellState();
}

class _GalleryShellState extends State<GalleryShell> {
  int _index = 0;

  /// Mode pilih banyak tab Gambar. Milik shell karena toolbar aksi
  /// menggantikan nav bar selama mode pilih.
  final SelectionController _selection = SelectionController(numbered: true);

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  void _selectTagFromExplore(String tag) {
    widget.controller.setFilter(GalleryFilter.tag, tag: tag);
    setState(() => _index = 0);
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      PicturesPage(
        controller: widget.controller,
        favorites: widget.favorites,
        selection: _selection,
      ),
      AlbumsPage(controller: widget.controller, favorites: widget.favorites),
      StudioPage(controller: widget.controller, favorites: widget.favorites),
      ExplorePage(
        controller: widget.controller,
        favorites: widget.favorites,
        onSelectTag: _selectTagFromExplore,
      ),
    ];

    return Scaffold(
      // Konten mengalir di belakang nav bar mengambang (DESIGN.md →
      // Navigasi). Tiap tab menambah ruang setinggi bar di akhir scroll
      // (`MediaQuery.paddingOf(context).bottom`) agar item terakhir bisa
      // digulir sampai di atas bar.
      extendBody: true,
      body: IndexedStack(index: _index, children: pages),
      // Hanya bagian bawah yang mendengarkan seleksi; halaman tidak
      // dibangun ulang saat masuk/keluar mode pilih.
      bottomNavigationBar: SelectionBackGuard(
        selection: _selection,
        child: ListenableBuilder(
          listenable: _selection,
          builder: (context, _) => _selection.active
              ? SelectionToolbar(
                  selection: _selection,
                  favorites: widget.favorites,
                )
              : _FloatingNavBar(
                  currentIndex: _index,
                  onTap: (value) {
                    setState(() => _index = value);
                    // Cover kartu Favorit dimuat saat tab Album dilihat
                    // (lihat FavoritesStore.refreshCoverIfStale).
                    if (value == 1) {
                      widget.favorites.refreshCoverIfStale();
                      VirtualAlbumScope.of(context).refreshCoversIfStale();
                    }
                  },
                ),
        ),
      ),
    );
  }
}

/// Navigation bar MD3 versi mengambang (DESIGN.md → Navigasi).
///
/// `NavigationBar` bawaan (indikator 64×32) dibungkus wadah mengambang:
/// margin samping 40, bawah 16, tinggi 68, radius 28,
/// `surfaceContainerHigh` + elevation-3. Warna/label dari `navigationBarTheme`.
class _FloatingNavBar extends StatelessWidget {
  const _FloatingNavBar({required this.currentIndex, required this.onTap});

  final int currentIndex;
  final ValueChanged<int> onTap;

  static const _radius = BorderRadius.all(Radius.circular(AppRadius.xl));

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSizes.navBarSideMargin,
          0,
          AppSizes.navBarSideMargin,
          AppSizes.navBarBottomMargin,
        ),
        child: DecoratedBox(
          decoration: const BoxDecoration(
            borderRadius: _radius,
            boxShadow: AppShadows.elevation3,
          ),
          child: ClipRRect(
            borderRadius: _radius,
            child: NavigationBar(
              selectedIndex: currentIndex,
              onDestinationSelected: onTap,
              destinations: const [
                _Destination(
                  icon: Symbols.photo_library_rounded,
                  label: 'Gambar',
                ),
                _Destination(icon: Symbols.photo_album_rounded, label: 'Album'),
                _Destination(
                  icon: Symbols.movie_edit_rounded,
                  label: 'Studio',
                ),
                _Destination(icon: Symbols.explore_rounded, label: 'Jelajah'),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Destinasi dengan ikon Material Symbols Rounded:
/// tidak aktif = outlined (fill 0, weight 500), aktif = filled (fill 1, weight 600).
class _Destination extends StatelessWidget {
  const _Destination({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return NavigationDestination(
      icon: Icon(icon, fill: 0, weight: 500, opticalSize: 24),
      selectedIcon: Icon(icon, fill: 1, weight: 600, opticalSize: 24),
      label: label,
      tooltip: label,
    );
  }
}
