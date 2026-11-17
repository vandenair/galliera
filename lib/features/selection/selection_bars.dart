import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/favorites_store.dart';
import '../tags/tag_sheet.dart';
import '../trash/trash_flow.dart';
import '../virtual_albums/add_to_album_sheet.dart';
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
/// Favorit, Tag, Tambah ke album, dan Hapus massal; Keluarkan di isi album
/// virtual. Bagikan menyusul di fasenya.
class SelectionToolbar extends StatelessWidget {
  const SelectionToolbar({
    super.key,
    required this.selection,
    required this.favorites,
    this.virtualAlbumId,
  });

  final SelectionController selection;
  final FavoritesStore favorites;

  /// Isi album virtual yang sedang dibuka: aksi Keluarkan tampil.
  final int? virtualAlbumId;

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
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            remove
                ? '$n item dihapus dari Favorit'
                : '$n item ditambahkan ke Favorit',
          ),
          duration: const Duration(seconds: 5),
          // Snackbar beraksi defaultnya menetap (persist = action != null);
          // "Urungkan" cukup tersedia 5 detik.
          persist: false,
          action: SnackBarAction(
            label: 'Urungkan',
            onPressed: () => favorites.restore(previous),
          ),
        ),
      );
  }

  Future<void> _openTags(BuildContext context) async {
    final ids = selection.selectedInOrder;
    if (ids.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final tags = TagScope.of(context);
    final previous = await showTagSheet(context, assetIds: ids);
    // Tanpa perubahan: tetap di mode pilih (mis. sheet dibuka tak sengaja).
    if (previous.isEmpty) return;
    selection.exit();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Tag ${previous.length} item diperbarui'),
          duration: const Duration(seconds: 5),
          persist: false,
          action: SnackBarAction(
            label: 'Urungkan',
            onPressed: () => tags.restore(previous),
          ),
        ),
      );
  }

  static void _showUndo(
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
          persist: false,
          action: undo == null
              ? null
              : SnackBarAction(label: 'Urungkan', onPressed: undo),
        ),
      );
  }

  Future<void> _addToAlbum(BuildContext context) async {
    final ids = selection.selectedInOrder;
    if (ids.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final store = VirtualAlbumScope.of(context);
    final result = await addToVirtualAlbum(context, assetIds: ids);
    // Dibatalkan: tetap di mode pilih.
    if (result == null) return;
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

  /// Hapus (ke Sampah). Dibatalkan / ditolak: tetap di mode pilih.
  Future<void> _delete(BuildContext context) async {
    final ids = selection.selectedInOrder;
    if (ids.isEmpty) return;
    final deleted = await deleteAssets(context, ids);
    if (deleted) selection.exit();
  }

  @override
  Widget build(BuildContext context) {
    final albumId = virtualAlbumId;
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
                icon: Symbols.sell_rounded,
                label: 'Tag',
                tooltip: 'Tag item terpilih',
                onPressed: enabled ? () => _openTags(context) : null,
              ),
              ToolbarAction(
                icon: Symbols.library_add_rounded,
                label: 'Ke album',
                tooltip: 'Tambah ke album',
                onPressed: enabled ? () => _addToAlbum(context) : null,
              ),
              if (albumId != null)
                ToolbarAction(
                  icon: Symbols.remove_circle_rounded,
                  label: 'Keluarkan',
                  tooltip: 'Keluarkan dari album',
                  onPressed: enabled
                      ? () => _removeFromAlbum(context, albumId)
                      : null,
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
