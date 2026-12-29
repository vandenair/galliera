import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/cache_manager.dart';
import '../../data/gallery_controller.dart';
import '../../data/media_share.dart';
import '../../data/favorites_store.dart';
import '../../data/media_trash.dart';
import '../albums/add_to_album_flow.dart';
import '../collage/collage_page.dart';
import '../studio/studio_multi_clip_page.dart';
import '../studio/studio_project_models.dart';
import '../studio/studio_project_store.dart';
import '../tags/tag_sheet.dart';
import '../trash/trash_flow.dart';
import '../vault/move_to_vault_flow.dart';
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
    this.controller,
    this.favorites,
  });

  final SelectionController selection;

  /// Isi album virtual yang sedang dibuka: aksi Keluarkan tampil.
  final int? virtualAlbumId;

  /// Diperlukan untuk aksi sekunder **Gabung di Studio** (`F13e-1-tsf`).
  final GalleryController? controller;
  final FavoritesStore? favorites;

  Future<void> _openInStudio(BuildContext context) async {
    final ctrl = controller;
    final favs = favorites;
    if (ctrl == null || favs == null) return;
    final ids = selection.selectedInPickOrder;
    if (ids.length < 2) return;

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final rootNavigator = Navigator.of(context, rootNavigator: true);
    void showError(String msg) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));

    var dialogOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
              SizedBox(width: AppSpacing.lg),
              Expanded(child: Text('Menyiapkan klip…')),
            ],
          ),
        ),
      ),
    ).whenComplete(() => dialogOpen = false);

    void closeLoading() {
      if (dialogOpen) {
        dialogOpen = false;
        if (rootNavigator.canPop()) rootNavigator.pop();
      }
    }

    StudioProject? project;
    try {
      final entities = await Future.wait(ids.map(AssetEntity.fromId));
      final videos = [
        for (final a in entities)
          if (a != null &&
              a.type == AssetType.video &&
              !MediaTrash.trashedIds.contains(a.id))
            a,
      ];
      if (videos.length < 2) {
        closeLoading();
        showError('Pilih minimal 2 video untuk digabung di Studio.');
        return;
      }

      final clips = <StudioClipItem>[];
      for (final video in videos) {
        final clip = await buildStudioClipFromAsset(video);
        if (clip != null) clips.add(clip);
      }
      if (clips.length < 2) {
        closeLoading();
        showError('Minimal 2 file video harus tersedia di perangkat.');
        return;
      }

      final now = DateTime.now();
      final hh = now.hour.toString().padLeft(2, '0');
      final min = now.minute.toString().padLeft(2, '0');
      project = StudioProject(
        id: nextStudioId('proj'),
        name: 'Gabungan ${clips.length} video $hh.$min',
        updatedAtMs: now.millisecondsSinceEpoch,
        clips: List.unmodifiable(clips),
      );
      await StudioProjectStore.instance.saveProject(project);
    } catch (_) {
      closeLoading();
      showError('Gagal menyiapkan video untuk Studio.');
      return;
    }

    closeLoading();
    selection.exit();
    await navigator.push(
      MaterialPageRoute(
        builder: (_) => StudioMultiClipPage(
          initialProject: project!,
          controller: ctrl,
          favorites: favs,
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
        item('detail', Symbols.info_rounded, 'Detail'),
        if (selection.count >= 2 && controller != null && favorites != null)
          item('studio', Symbols.movie_edit_rounded, 'Gabung di Studio'),
        item('tag', Symbols.sell_rounded, 'Tag'),
        item(
          'vault',
          Symbols.enhanced_encryption_rounded,
          'Pindahkan ke Brankas',
        ),
        if (albumId != null)
          item('remove', Symbols.remove_circle_rounded, 'Keluarkan dari album'),
      ],
      onSelected: (value) {
        switch (value) {
          case 'detail':
            final ids = selection.selectedInOrder;
            if (ids.isNotEmpty) {
              showDialog<void>(
                context: context,
                builder: (_) => _SelectionDetailDialog(ids: ids),
              );
            }
          case 'studio':
            _openInStudio(context);
          case 'tag':
            _openTags(context);
          case 'vault':
            final ids = selection.selectedInOrder;
            if (ids.isNotEmpty) {
              moveAssetsToVaultFlow(context, assetIds: ids).then((moved) {
                if (moved) selection.exit();
              });
            }
          case 'remove':
            if (albumId != null) _removeFromAlbum(context, albumId);
        }
      },
    );
  }
}

class _SelectionDetailDialog extends StatefulWidget {
  const _SelectionDetailDialog({required this.ids});

  final List<String> ids;

  @override
  State<_SelectionDetailDialog> createState() => _SelectionDetailDialogState();
}

class _SelectionDetailDialogState extends State<_SelectionDetailDialog> {
  int _photos = 0;
  int _videos = 0;
  int _totalBytes = 0;
  int _totalDurationSec = 0;
  int _unknownSize = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _compute();
  }

  Future<void> _compute() async {
    const batchSize = 8;
    var photos = 0;
    var videos = 0;
    var totalBytes = 0;
    var totalDurationSec = 0;
    var unknownSize = 0;

    final ids = widget.ids;
    for (var i = 0; i < ids.length; i += batchSize) {
      if (!mounted) return;
      final end = (i + batchSize).clamp(0, ids.length);
      final slice = ids.sublist(i, end);
      await Future.wait(
        slice.map((id) async {
          try {
            final entity = await AssetEntity.fromId(id);
            if (entity == null) {
              unknownSize++;
              return;
            }
            if (entity.type == AssetType.video) {
              videos++;
              totalDurationSec += entity.duration;
            } else {
              photos++;
            }
            final file = await entity.originFile ?? await entity.file;
            if (file != null) {
              totalBytes += await file.length();
            } else {
              unknownSize++;
            }
          } catch (_) {
            unknownSize++;
          }
        }),
      );
    }

    if (!mounted) return;
    setState(() {
      _photos = photos;
      _videos = videos;
      _totalBytes = totalBytes;
      _totalDurationSec = totalDurationSec;
      _unknownSize = unknownSize;
      _loading = false;
    });
  }

  String _formatDuration(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    if (h > 0) return '$h jam $m mnt';
    if (m > 0) return '$m mnt $s dtk';
    return '$s dtk';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final breakdown = [
      if (_photos > 0) '$_photos foto',
      if (_videos > 0) '$_videos video',
    ].join(' · ');

    return AlertDialog(
      icon: const Icon(Symbols.info_rounded),
      title: const Text('Detail pilihan'),
      content: _loading
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: AppSpacing.md),
                Text('Menghitung ${widget.ids.length} item…'),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _DetailRow(
                  label: 'Jumlah item',
                  value: breakdown.isEmpty
                      ? '${widget.ids.length} item'
                      : '${widget.ids.length} item ($breakdown)',
                ),
                const SizedBox(height: AppSpacing.sm),
                _DetailRow(
                  label: 'Total ukuran',
                  value: formatCacheSize(_totalBytes),
                ),
                if (_totalDurationSec > 0) ...[
                  const SizedBox(height: AppSpacing.sm),
                  _DetailRow(
                    label: 'Total durasi video',
                    value: _formatDuration(_totalDurationSec),
                  ),
                ],
                if (_unknownSize > 0) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    '$_unknownSize file tidak dapat dibaca ukurannya.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Tutup'),
        ),
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 120,
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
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
