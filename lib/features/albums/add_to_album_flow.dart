import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/gallery_controller.dart';
import '../../data/gallery_controller_scope.dart';
import '../../data/media_folder.dart';
import '../../data/virtual_album_store.dart';
import '../../widgets/asset_tile.dart';
import '../virtual_albums/add_to_album_sheet.dart';
import '../virtual_albums/album_name_dialog.dart';
import '../virtual_albums/virtual_album_scope.dart';
import 'album_card.dart';

/// Hasil alur "Tambahkan ke" (R3): bisa menuju album virtual atau album asli
/// (folder perangkat).
sealed class AddToAlbumOutcome {
  const AddToAlbumOutcome();
}

class VirtualAlbumOutcome extends AddToAlbumOutcome {
  const VirtualAlbumOutcome(this.result);

  final AddToAlbumResult result;
}

class RealAlbumOutcome extends AddToAlbumOutcome {
  const RealAlbumOutcome({
    required this.folderName,
    required this.mode,
    required this.result,
  });

  final String folderName;
  final FolderTransferMode mode;
  final FolderTransferResult result;
}

enum _AddChoice { existingReal, existingVirtual, newReal, newVirtual }

/// Alur "Tambahkan ke ›" (R3): memunculkan 4 pilihan — Album yang sudah ada
/// (folder perangkat), Album virtual, Album baru (folder perangkat), dan
/// Album virtual baru. Mengembalikan null bila dibatalkan.
Future<AddToAlbumOutcome?> showAddToAlbumFlow(
  BuildContext context, {
  required List<String> assetIds,
  EdgeInsets? snackBarMargin,
}) async {
  if (assetIds.isEmpty) return null;
  final controller = GalleryControllerScope.of(context);
  final virtualStore = VirtualAlbumScope.of(context);
  virtualStore.refreshCoversIfStale();

  final choice = await showModalBottomSheet<_AddChoice>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => const _AddToMenuSheet(),
  );
  if (choice == null || !context.mounted) return null;

  return switch (choice) {
    _AddChoice.existingReal => _pickAndTransferExistingReal(
      context,
      controller: controller,
      assetIds: assetIds,
      snackBarMargin: snackBarMargin,
    ),
    _AddChoice.existingVirtual => _pickExistingVirtual(
      context,
      store: virtualStore,
      assetIds: assetIds,
    ),
    _AddChoice.newReal => _createAndTransferNewReal(
      context,
      controller: controller,
      assetIds: assetIds,
      snackBarMargin: snackBarMargin,
    ),
    _AddChoice.newVirtual => _createAndAddNewVirtual(
      context,
      store: virtualStore,
      assetIds: assetIds,
    ),
  };
}

/// Dialog tanya Salin atau Pindah sebelum memasukkan item ke album asli
/// (folder perangkat). null bila dibatalkan.
Future<FolderTransferMode?> askFolderTransferMode(
  BuildContext context, {
  required String folderName,
  required int count,
}) {
  final itemText = count == 1 ? '1 item' : '$count item';
  return showDialog<FolderTransferMode>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Tambahkan ke "$folderName"'),
      content: Text(
        'Pilih cara memasukkan $itemText ke folder ini. Salin tetap menyimpan '
        'file di folder lama; Pindah memindahkan file aslinya.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, FolderTransferMode.copy),
          child: const Text('Salin'),
        ),
        FilledButton.tonal(
          onPressed: () => Navigator.pop(context, FolderTransferMode.move),
          child: const Text('Pindah'),
        ),
      ],
    ),
  );
}

/// Jalankan salin/pindah [assetIds] ke [targetRelativePath] dengan indikator
/// progres dan laporkan error lewat snackbar bila ada item gagal.
Future<FolderTransferResult?> transferIdsToFolder(
  BuildContext context, {
  required List<String> assetIds,
  required String folderName,
  required String targetRelativePath,
  required FolderTransferMode mode,
  EdgeInsets? snackBarMargin,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final messenger = ScaffoldMessenger.of(context);
  final label = mode == FolderTransferMode.move
      ? 'Memindahkan ke "$folderName"…'
      : 'Menyalin ke "$folderName"…';

  // Tampilkan dialog progres singkat selama proses I/O berjalan di native.
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: AppSpacing.lg),
            Expanded(child: Text(label)),
          ],
        ),
      ),
    ),
  );

  late final FolderTransferResult result;
  try {
    final resolved = await Future.wait(assetIds.map(AssetEntity.fromId));
    final assets = [for (final a in resolved) ?a];
    result = await MediaFolder.transfer(
      assets: assets,
      targetRelativePath: targetRelativePath,
      mode: mode,
    );
  } finally {
    if (navigator.canPop()) navigator.pop();
  }

  if (result.denied) return result;
  if (result.ok) HapticFeedback.lightImpact();

  final errorMessage = _errorMessage(result, mode);
  if (errorMessage != null) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(errorMessage),
          behavior: snackBarMargin == null
              ? SnackBarBehavior.fixed
              : SnackBarBehavior.floating,
          margin: snackBarMargin,
        ),
      );
  }
  return result;
}

String? _errorMessage(FolderTransferResult r, FolderTransferMode mode) {
  final verb = mode == FolderTransferMode.move ? 'memindahkan' : 'menyalin';
  if (r.succeeded == 0 && r.unsupported > 0 && r.failed == 0) {
    return 'Jenis file ini tidak didukung di folder tujuan';
  }
  if (r.succeeded == 0) {
    return 'Gagal $verb ke folder tujuan';
  }
  final skipped = r.failed + r.unsupported;
  if (skipped > 0) {
    return '$skipped item tidak bisa di$verb ke folder tujuan';
  }
  return null;
}

// -----------------------------------------------------------------------------
// Masing-masing cabang alur
// -----------------------------------------------------------------------------

Future<AddToAlbumOutcome?> _pickAndTransferExistingReal(
  BuildContext context, {
  required GalleryController controller,
  required List<String> assetIds,
  EdgeInsets? snackBarMargin,
}) async {
  final folder = await showModalBottomSheet<AssetPathEntity>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _RealAlbumListSheet(controller: controller),
  );
  if (folder == null || !context.mounted) return null;

  final mode = await askFolderTransferMode(
    context,
    folderName: folder.name,
    count: assetIds.length,
  );
  if (mode == null || !context.mounted) return null;

  final summary = controller.albumSummaries[folder.id];
  var target = summary?.cover?.relativePath;
  if (target == null || target.isEmpty) {
    target = await MediaFolder.relativePathOfBucket(folder.id);
  }
  if (!context.mounted) return null;
  if (target == null || target.isEmpty) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Lokasi folder tujuan tidak ditemukan'),
          behavior: snackBarMargin == null
              ? SnackBarBehavior.fixed
              : SnackBarBehavior.floating,
          margin: snackBarMargin,
        ),
      );
    return null;
  }

  final result = await transferIdsToFolder(
    context,
    assetIds: assetIds,
    folderName: folder.name,
    targetRelativePath: target,
    mode: mode,
    snackBarMargin: snackBarMargin,
  );
  if (result == null) return null;
  return RealAlbumOutcome(folderName: folder.name, mode: mode, result: result);
}

Future<AddToAlbumOutcome?> _createAndTransferNewReal(
  BuildContext context, {
  required GalleryController controller,
  required List<String> assetIds,
  EdgeInsets? snackBarMargin,
}) async {
  final existing = [
    for (final a in controller.albums)
      if (!a.isAll) a.name,
  ];
  final name = await showRealAlbumNameDialog(context, existingNames: existing);
  if (name == null || !context.mounted) return null;

  final mode = await askFolderTransferMode(
    context,
    folderName: name,
    count: assetIds.length,
  );
  if (mode == null || !context.mounted) return null;

  final result = await transferIdsToFolder(
    context,
    assetIds: assetIds,
    folderName: name,
    targetRelativePath: MediaFolder.newAlbumRelativePath(name),
    mode: mode,
    snackBarMargin: snackBarMargin,
  );
  if (result == null) return null;
  return RealAlbumOutcome(folderName: name, mode: mode, result: result);
}

Future<AddToAlbumOutcome?> _pickExistingVirtual(
  BuildContext context, {
  required VirtualAlbumStore store,
  required List<String> assetIds,
}) async {
  final result = await addToVirtualAlbum(
    context,
    assetIds: assetIds,
    showCreateOption: false,
  );
  if (result == null) return null;
  return VirtualAlbumOutcome(result);
}

Future<AddToAlbumOutcome?> _createAndAddNewVirtual(
  BuildContext context, {
  required VirtualAlbumStore store,
  required List<String> assetIds,
}) async {
  final name = await showAlbumNameDialog(context, store: store);
  if (name == null) return null;
  final album = store.create(name);
  HapticFeedback.lightImpact();
  return VirtualAlbumOutcome(
    AddToAlbumResult(album, store.addMany(album.id, assetIds)),
  );
}

// -----------------------------------------------------------------------------
// Sheet menu 4 pilihan & daftar folder perangkat
// -----------------------------------------------------------------------------

class _AddToMenuSheet extends StatelessWidget {
  const _AddToMenuSheet();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget option({
      required _AddChoice value,
      required IconData icon,
      required String title,
      required String subtitle,
    }) {
      return ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        leading: Icon(icon, color: scheme.onSurfaceVariant),
        title: Text(title),
        subtitle: Text(
          subtitle,
          style: theme.textTheme.labelMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        trailing: Icon(
          Symbols.chevron_right_rounded,
          color: scheme.onSurfaceVariant,
        ),
        onTap: () => Navigator.pop(context, value),
      );
    }

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.xl,
              0,
              AppSpacing.xl,
              AppSpacing.sm,
            ),
            child: Text('Tambahkan ke', style: theme.textTheme.titleLarge),
          ),
          option(
            value: _AddChoice.existingReal,
            icon: Symbols.folder_rounded,
            title: 'Album yang sudah ada',
            subtitle: 'Salin atau pindah ke folder perangkat',
          ),
          option(
            value: _AddChoice.existingVirtual,
            icon: Symbols.collections_bookmark_rounded,
            title: 'Album virtual',
            subtitle: 'Kelompokkan tanpa menyalin file',
          ),
          option(
            value: _AddChoice.newReal,
            icon: Symbols.create_new_folder_rounded,
            title: 'Album baru',
            subtitle: 'Buat folder baru di perangkat',
          ),
          option(
            value: _AddChoice.newVirtual,
            icon: Symbols.add_rounded,
            title: 'Album virtual baru',
            subtitle: 'Buat album virtual baru',
          ),
          const SizedBox(height: AppSpacing.md),
        ],
      ),
    );
  }
}

class _RealAlbumListSheet extends StatelessWidget {
  const _RealAlbumListSheet({required this.controller});

  final GalleryController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final folders = [
          for (final a in controller.albums)
            if (!a.isAll) a,
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: folders.length > 4 ? 0.6 : 0.45,
          minChildSize: 0.3,
          maxChildSize: 0.95,
          builder: (context, scroll) => ListView(
            controller: scroll,
            padding: const EdgeInsets.only(bottom: AppSpacing.lg),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  0,
                  AppSpacing.xl,
                  AppSpacing.sm,
                ),
                child: Text(
                  'Pilih album perangkat',
                  style: theme.textTheme.titleLarge,
                ),
              ),
              if (folders.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xl,
                    vertical: AppSpacing.xl,
                  ),
                  child: Text(
                    'Belum ada album folder di perangkat',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              for (final folder in folders)
                _RealAlbumTile(
                  folder: folder,
                  summary: controller.albumSummaries[folder.id],
                  onPick: () => Navigator.pop(context, folder),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _RealAlbumTile extends StatelessWidget {
  const _RealAlbumTile({
    required this.folder,
    required this.summary,
    required this.onPick,
  });

  final AssetPathEntity folder;
  final AlbumSummary? summary;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cover = summary?.cover;
    final count = summary?.count;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      leading: SizedBox(
        width: 48,
        height: 48,
        child: cover == null
            ? Material(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              )
            : AssetTile(
                key: ValueKey(cover.id),
                asset: cover,
                radius: AppRadius.sm,
                showDuration: false,
                onTap: onPick,
              ),
      ),
      title: Text(folder.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: count == null ? null : Text('${formatCount(count)} item'),
      onTap: onPick,
    );
  }
}
