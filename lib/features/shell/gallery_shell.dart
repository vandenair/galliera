import 'package:flutter/material.dart';

import '../../data/gallery_controller.dart';
import '../albums/albums_page.dart';
import '../pictures/pictures_page.dart';
import '../stories/stories_page.dart';

class GalleryShell extends StatefulWidget {
  const GalleryShell({super.key, required this.controller});

  final GalleryController controller;

  @override
  State<GalleryShell> createState() => _GalleryShellState();
}

class _GalleryShellState extends State<GalleryShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      PicturesPage(controller: widget.controller),
      AlbumsPage(controller: widget.controller),
      StoriesPage(controller: widget.controller),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: _FloatingNavBar(
        currentIndex: _index,
        onTap: (value) => setState(() => _index = value),
      ),
    );
  }
}

/// Bottom navigation mengambang (pill) bergaya One UI.
class _FloatingNavBar extends StatelessWidget {
  const _FloatingNavBar({required this.currentIndex, required this.onTap});

  final int currentIndex;
  final ValueChanged<int> onTap;

  static const _items = <_NavItem>[
    _NavItem(icon: Icons.photo_outlined, selectedIcon: Icons.photo),
    _NavItem(icon: Icons.photo_album_outlined, selectedIcon: Icons.photo_album),
    _NavItem(icon: Icons.auto_awesome_outlined, selectedIcon: Icons.auto_awesome),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(44, 0, 44, 14),
        height: 62,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1C1C1E) : Colors.white,
          borderRadius: BorderRadius.circular(32),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.4 : 0.14),
              blurRadius: 22,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            for (var i = 0; i < _items.length; i++)
              _buildItem(i, _items[i], scheme),
          ],
        ),
      ),
    );
  }

  Widget _buildItem(int index, _NavItem item, ColorScheme scheme) {
    final selected = index == currentIndex;
    return Expanded(
      child: InkWell(
        onTap: () => onTap(index),
        borderRadius: BorderRadius.circular(24),
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
            decoration: BoxDecoration(
              color: selected ? scheme.secondaryContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Icon(
              selected ? item.selectedIcon : item.icon,
              color: selected
                  ? scheme.onSecondaryContainer
                  : scheme.onSurfaceVariant,
              size: 26,
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem {
  const _NavItem({required this.icon, required this.selectedIcon});

  final IconData icon;
  final IconData selectedIcon;
}
