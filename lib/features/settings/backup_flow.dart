import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/backup_service.dart';

/// Alur pemulihan cadangan JSON lewat SAF, dipakai bersama oleh halaman
/// Pengaturan dan kartu instal baru di tab Gambar.
Future<void> runBackupRestoreFlow(BuildContext context) async {
  final service = BackupScope.of(context);
  if (service.isRestoring) return;

  final messenger = ScaffoldMessenger.of(context);
  try {
    final summary = await service.restoreFromPicker();
    if (summary == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _RestoreSummaryDialog(summary: summary),
    );
  } on FormatException catch (e) {
    messenger.showSnackBar(
      SnackBar(content: Text('File cadangan tidak valid: ${e.message}')),
    );
  } catch (e) {
    messenger.showSnackBar(SnackBar(content: Text('Pemulihan gagal: $e')));
  }
}

class _RestoreSummaryDialog extends StatelessWidget {
  const _RestoreSummaryDialog({required this.summary});

  final BackupRestoreSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = <String>[
      if (summary.favoritesRestored > 0) '${summary.favoritesRestored} favorit',
      if (summary.tagsRestored > 0) '${summary.tagsRestored} tag',
      if (summary.virtualAlbumsRestored > 0)
        '${summary.virtualAlbumsRestored} album virtual',
      if (summary.albumGroupsRestored > 0)
        '${summary.albumGroupsRestored} grup album',
      if (summary.cinematicSegmentsRestored > 0)
        '${summary.cinematicSegmentsRestored} segmen sinematik',
      if (summary.colorPresetsRestored > 0)
        '${summary.colorPresetsRestored} preset warna',
      if (summary.albumCoversRestored > 0)
        '${summary.albumCoversRestored} sampul album',
      if (summary.marathonPrefsRestored > 0)
        '${summary.marathonPrefsRestored} pengaturan maraton',
      if (summary.episodeIntrosRestored > 0)
        '${summary.episodeIntrosRestored} intro episode',
      if (summary.assetNotesRestored > 0)
        '${summary.assetNotesRestored} catatan',
    ];

    return AlertDialog(
      icon: const Icon(Symbols.restore_rounded),
      title: const Text('Pemulihan selesai'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            summary.summaryLine,
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurface,
            ),
          ),
          if (details.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Dipulihkan: ${details.join(' · ')}.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (summary.totalItems > summary.matchedItems) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Item yang tidak ditemukan di perangkat dilewati.',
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
          child: const Text('Selesai'),
        ),
      ],
    );
  }
}
