import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/backup_codec.dart';
import '../../data/backup_service.dart';
import 'backup_flow.dart';

/// Halaman Pengaturan Galliera (I1: Cadangan kurasi lokal).
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  Future<void> _backupNow(BuildContext context, BackupService service) async {
    if (!service.hasFolder) {
      final picked = await service.pickFolder();
      if (!picked || !context.mounted) return;
    }
    final res = await service.backupNow();
    if (!context.mounted) return;
    if (!res.ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.error ?? 'Cadangan gagal disimpan')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = BackupScope.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Pengaturan')),
      body: ListenableBuilder(
        listenable: service,
        builder: (context, _) {
          final busy = service.isBackingUp || service.isRestoring;
          final relativeTime = formatBackupRelativeTime(service.lastBackupAt);
          final folderSubtitle = service.hasFolder
              ? '${service.folderName ?? 'Folder terpilih'}\n'
                    'Ekspor otomatis 10 detik setelah perubahan (maks ${BackupService.maxVersions} versi).'
              : service.folderAccessLost
              ? 'Izin folder hilang. Ketuk untuk memilih folder lagi.'
              : 'Belum dipilih. Pilih folder untuk ekspor otomatis JSON.';

          return ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              Text(
                'Cadangan kurasi lokal',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.onSurface,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Cadangan terakhir: $relativeTime',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Card(
                margin: EdgeInsets.zero,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListTile(
                      leading: const Icon(Symbols.folder_rounded),
                      title: const Text('Folder cadangan'),
                      subtitle: Text(folderSubtitle),
                      trailing: const Icon(Symbols.chevron_right_rounded),
                      enabled: !busy,
                      onTap: () => service.pickFolder(),
                    ),
                    if (service.lastError != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          0,
                          AppSpacing.lg,
                          AppSpacing.sm,
                        ),
                        child: Text(
                          service.lastError!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.xs,
                        AppSpacing.lg,
                        AppSpacing.lg,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: busy
                                  ? null
                                  : () => _backupNow(context, service),
                              icon: service.isBackingUp
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(Symbols.backup_rounded),
                              label: const Text('Cadangkan sekarang'),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          OutlinedButton.icon(
                            onPressed: busy
                                ? null
                                : () => runBackupRestoreFlow(context),
                            icon: service.isRestoring
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Symbols.restore_rounded),
                            label: const Text('Pulihkan'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Card(
                margin: EdgeInsets.zero,
                child: const ListTile(
                  leading: Icon(Symbols.cloud_done_rounded),
                  title: Text('Cadangan Otomatis Android'),
                  subtitle: Text(
                    'Aktif untuk database kurasi (album virtual, grup, urutan, '
                    'tag, favorit, segmen sinematik) dan preferensi aplikasi. '
                    'Cache dan cadangan foto asli tidak ikut dicadangkan.',
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
