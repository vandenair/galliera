import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/media_share.dart';
import '../../data/favorites_store.dart';
import '../albums/add_to_album_flow.dart';
import '../collage/collage_page.dart';
import '../tags/tag_sheet.dart';
import '../trash/trash_flow.dart';
import '../virtual_albums/virtual_album_scope.dart';
import 'selection_controller.dart';

// -----------------------------------------------------------------------------
// Bilah atas kontekstual (dipakai SliverAppBar Gambar dan AppBar isi album)
// -----------------------------------------------------------------------------

/// Tombol Tutup: keluar dari mode pilih.
class SelectionCloseButton extends StatelessWidget {
  const SelectionCloseButton({super.key, required this.selection});

  final SelectionController selection;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Keluar dari mode pilih',
      icon: const Icon(Symbols.close_rounded),
      onPressed: selection.exit,
    );
  }
}

/// Judul "N dipilih" (atau "Pilih item" saat belum ada yang dipilih).
class SelectionTitle extends StatelessWidget {
  const SelectionTitle({super.key, required this.selection});

  final SelectionController selection;

  @override
  Widget build(BuildContext context) {
    final count = selection.count;
    return Text(count == 0 ? 'Pilih item' : '$count dipilih');
  }
}

/// Pilih semua / batalkan semua (kotak centang).
class SelectAllButton extends StatelessWidget {
  const SelectAllButton({super.key, required this.selection});

  final SelectionController selection;

  @override
  Widget build(BuildContext context) {
    final all = selection.allSelected;
    return IconButton(
      tooltip: all ? 'Batalkan pilih semua' : 'Pilih semua',
      isSelected: all,
      icon: Icon(
        all
            ? Symbols.check_box_rounded
            : Symbols.check_box_outline_blank_rounded,
        fill: all ? 1 : 0,
        color: all ? Theme.of(context).colorScheme.primary : null,
      ),
      onPressed: all ? selection.deselectAll : selection.selectAll,
    );
  }
}

/// Tombol Pilih di bilah atas biasa: masuk mode pilih tanpa item terpilih.
class StartSelectionButton extends StatelessWidget {
  const StartSelectionButton({super.key, required this.selection});

  final SelectionController selection;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Pilih',
      icon: const Icon(Symbols.check_circle_rounded),
      onPressed: () => selection.start(),
    );
  }
}

/// Tombol kembali Android keluar dari mode pilih (bukan menutup halaman).
/// Boleh diletakkan di mana saja di dalam route.
class SelectionBackGuard extends StatelessWidget {
  const SelectionBackGuard({
    super.key,
    required this.selection,
    required this.child,
  });

  final SelectionController selection;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: selection,
      builder: (context, child) => PopScope(
        canPop: !selection.active,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) selection.exit();
        },
        child: child!,
      ),
      child: child,
    );
  }
}

// -----------------------------------------------------------------------------
// Toolbar bawah
// -----------------------------------------------------------------------------

/// Toolbar aksi mode pilih; bentuk sama dengan nav bar mengambang
/// (DESIGN.md → Navigasi) dan menggantikannya selama mode pilih.
///
/// Bagikan, Favorit, Buat (kolase), Tambah ke album, Hapus. Aksi
/// sekunder (Tag, Keluarkan) ada di [SelectionMoreMenu] bilah atas.
class SelectionToolbar extends StatelessWidget {
  const SelectionToolbar({
    super.key,
    required this.selection,
    required this.favorites,
  });

  final SelectionController selection;
  final FavoritesStore favorites;

  /// Bagikan item terpilih, urut sesuai urutan pilih
  /// (nomor badge). Mode pilih tetap aktif (tidak destruktif, dan share
  /// sheet yang dibatalkan tidak bisa dideteksi).
  Future<void> _share(BuildContext context) async {
    final ids = selection.selectedInPickOrder;
    if (ids.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final error = await MediaShare.share(ids);
    if (error == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error)));
  }

  /// Buka editor kolase untuk 2–12 foto terpilih (urutan pilih = urutan
  /// sel). Tersimpan → editor diganti viewer kolase baru, mode pilih selesai.
  Future<void> _collage(BuildContext context) async {
    final ids = selection.selectedInPickOrder;
    if (ids.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    void error(String message) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));

    if (ids.length < CollagePage.minPhotos ||
        ids.length > CollagePage.maxPhotos) {
      error(
        'Kolase butuh ${CollagePage.minPhotos}–${CollagePage.maxPhotos} foto',
      );
      return;
    }
    final assets = await Future.wait(ids.map(AssetEntity.fromId));
    final photos = [
      for (final a in assets)
        if (a != null && a.type == AssetType.image) a,
    ];
    if (photos.length != ids.length) {
      error('Kolase hanya untuk foto');
      return;
    }
    final saved = await navigator.push<bool>(
      MaterialPageRoute(
        builder: (_) => CollagePage(photos: photos, favorites: favorites),
      ),
    );
    if (saved == true) selection.exit();
  }

  void _applyFavorite(BuildContext context, bool remove) {
    final ids = selection.selectedInOrder;
    if (ids.isEmpty) return;
    HapticFeedback.lightImpact();
    // Ambil sebelum keluar mode pilih (toolbar ini lalu dilepas).
    final messenger = ScaffoldMessenger.of(context);
    final previous = favorites.setMany(ids, !remove);
    selection.exit();

    final n = previous.length;
    if (n == 0) return;
    // Aksi massal bisa diurungkan → snackbar "Urungkan" (aturan UX).
    _showUndo(
      messenger,
      remove
          ? '$n item dihapus dari Favorit'
          : '$n item ditambahkan ke Favorit',
      () => favorites.restore(previous),
    );
  }

  Future<void> _addToAlbum(BuildContext context) async {
    final ids = selection.selectedInOrder;
    if (ids.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final store = VirtualAlbumScope.of(context);
    final outcome = await showAddToAlbumFlow(context, assetIds: ids);
    // Dibatalkan: tetap di mode pilih.
    if (outcome == null) return;
    switch (outcome) {
      case VirtualAlbumOutcome(:final result):
        selection.exit();
        final album = result.album;
        if (result.added == 0) {
          _showUndo(messenger, 'Semua item sudah ada di "${album.name}"', null);
          return;
        }
        _showUndo(
          messenger,
          '${result.added} item ditambahkan ke "${album.name}"',
          () => store.restoreItems(album.id, result.previous),
        );
      case RealAlbumOutcome(:final result):
        if (result.ok) selection.exit();
    }
  }

  /// Hapus (ke Sampah). Dibatalkan / ditolak: tetap di mode pilih.
  Future<void> _delete(BuildContext context) async {
    final ids = selection.selectedInOrder;
    if (ids.isEmpty) return;
    final deleted = await deleteAssets(context, ids);
    if (deleted) selection.exit();
  }

  @override
  Widget build(BuildContext context) {
    return FloatingActionBar(
      child: ListenableBuilder(
        listenable: Listenable.merge([selection, favorites]),
        builder: (context, _) {
          final ids = selection.selectedInOrder;
          final enabled = ids.isNotEmpty;
          final allFavorite = enabled && ids.every(favorites.isFavorite);
          return Row(
            children: [
              ToolbarAction(
                icon: Symbols.share_rounded,
                label: 'Bagikan',
                tooltip: 'Bagikan item terpilih',
                onPressed: enabled ? () => _share(context) : null,
              ),
              ToolbarAction(
                icon: Symbols.favorite_rounded,
                filled: allFavorite,
                label: allFavorite ? 'Hapus Favorit' : 'Favorit',
                tooltip: allFavorite
                    ? 'Hapus dari Favorit'
                    : 'Tambah ke Favorit',
                onPressed: enabled
                    ? () => _applyFavorite(context, allFavorite)
                    : null,
              ),
              ToolbarAction(
                icon: Symbols.dashboard_rounded,
                label: 'Buat',
                tooltip: 'Buat kolase',
                onPressed: enabled ? () => _collage(context) : null,
              ),
              ToolbarAction(
                icon: Symbols.library_add_rounded,
                label: 'Tambah ke',
                tooltip: 'Tambahkan ke album',
                onPressed: enabled ? () => _addToAlbum(context) : null,
              ),
              ToolbarAction(
                icon: Symbols.delete_rounded,
                label: 'Hapus',
                tooltip: 'Hapus item terpilih',
                onPressed: enabled ? () => _delete(context) : null,
              ),
            ],
          );
        },
      ),
    );
  }
}

void _showUndo(
  ScaffoldMessengerState messenger,
  String message,
  VoidCallback? undo,
) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 5),
        // Snackbar beraksi defaultnya menetap (persist = action != null);
        // "Urungkan" cukup tersedia 5 detik.
        persist: false,
        action: undo == null
            ? null
            : SnackBarAction(label: 'Urungkan', onPressed: undo),
      ),
    );
}

/// Menu ⋮ bilah atas mode pilih: aksi sekunder (Tag; Keluarkan di isi
/// album virtual).
class SelectionMoreMenu extends StatelessWidget {
  const SelectionMoreMenu({
    super.key,
    required this.selection,
    this.virtualAlbumId,
  });

  final SelectionController selection;

  /// Isi album virtual yang sedang dibuka: aksi Keluarkan tampil.
  final int? virtualAlbumId;

  Future<void> _openTags(BuildContext context) async {
    final ids = selection.selectedInOrder;
    if (ids.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final tags = TagScope.of(context);
    final previous = await showTagSheet(context, assetIds: ids);
    // Tanpa perubahan: tetap di mode pilih (mis. sheet dibuka tak sengaja).
    if (previous.isEmpty) return;
    selection.exit();
    _showUndo(
      messenger,
      'Tag ${previous.length} item diperbarui',
      () => tags.restore(previous),
    );
  }

  void _removeFromAlbum(BuildContext context, int albumId) {
    final ids = selection.selectedInOrder;
    if (ids.isEmpty) return;
    HapticFeedback.lightImpact();
    final messenger = ScaffoldMessenger.of(context);
    final store = VirtualAlbumScope.of(context);
    final previous = store.removeMany(albumId, ids);
    selection.exit();
    if (previous.isEmpty) return;
    _showUndo(
      messenger,
      '${previous.length} item dikeluarkan dari album',
      () => store.restoreItems(albumId, previous),
    );
  }

  @override
  Widget build(BuildContext context) {
    final albumId = virtualAlbumId;
    final enabled = selection.count > 0;
    final iconColor = Theme.of(context).colorScheme.onSurfaceVariant;
    PopupMenuItem<String> item(String value, IconData icon, String label) =>
        PopupMenuItem(
          value: value,
          enabled: enabled,
          child: Row(
            children: [
              Icon(icon, color: enabled ? iconColor : null),
              const SizedBox(width: AppSpacing.md),
              Text(label),
            ],
          ),
        );

    return PopupMenuButton<String>(
      tooltip: 'Lainnya',
      icon: const Icon(Symbols.more_vert_rounded),
      itemBuilder: (context) => [
        item('tag', Symbols.sell_rounded, 'Tag'),
        if (albumId != null)
          item('remove', Symbols.remove_circle_rounded, 'Keluarkan dari album'),
      ],
      onSelected: (value) {
        switch (value) {
          case 'tag':
            _openTags(context);
          case 'remove':
            if (albumId != null) _removeFromAlbum(context, albumId);
        }
      },
    );
  }
}

/// Bingkai toolbar mengambang (bentuk nav bar, DESIGN.md → Navigasi).
class FloatingActionBar extends StatelessWidget {
  const FloatingActionBar({super.key, required this.child});

  final Widget child;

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
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            borderRadius: _radius,
            boxShadow: AppShadows.elevation3,
          ),
          child: SizedBox(height: AppSizes.navBarHeight, child: child),
        ),
      ),
    );
  }
}

/// Satu aksi toolbar mengambang: ikon + label kecil.
class ToolbarAction extends StatelessWidget {
  const ToolbarAction({
    super.key,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onPressed,
    this.filled = false,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onPressed != null;
    final color = !enabled
        ? theme.colorScheme.onSurface.withValues(alpha: 0.38)
        : filled
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurface;

    // Expanded: 5 aksi tetap muat di toolbar selebar layar − 80 dp (label
    // panjang dipotong "…").
    return Expanded(
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, fill: filled ? 1 : 0, color: color),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(color: color),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
