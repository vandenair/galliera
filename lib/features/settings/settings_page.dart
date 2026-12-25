import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_info.dart';
import '../../core/theme/app_theme.dart';
import '../../data/backup_codec.dart';
import '../../data/backup_service.dart';
import '../../data/cache_manager.dart';
import '../../data/local_db.dart';
import 'backup_flow.dart';

/// Halaman Pengaturan Galliera (kerangka MD3 tonal `R7a-core`, Cadangan `I1`).
///
/// Seksi aktif saat ini: Penyimpanan & Cache, Cadangan Kurasi Lokal, Tentang.
/// Seksi *Tampilan* (`R7b-lib`) dan *Pemutar & Viewer* (`R7c-gvf`) akan
/// ditambahkan pada tahap berikutnya tanpa menampilkan seksi kosong.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  CacheStats? _cacheStats;
  bool _loadingCache = true;
  bool _clearingCache = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshCacheStats());
  }

  Future<void> _refreshCacheStats() async {
    try {
      final stats = await computeCacheStats();
      if (!mounted) return;
      setState(() {
        _cacheStats = stats;
        _loadingCache = false;
      });
    } catch (e) {
      debugPrint('Hitung ukuran cache gagal: $e');
      if (!mounted) return;
      setState(() {
        _cacheStats = CacheStats.empty;
        _loadingCache = false;
      });
    }
  }

  Future<void> _confirmClearCache() async {
    if (_loadingCache || _clearingCache) return;
    final currentSize = formatCacheSize(_cacheStats?.totalBytes ?? 0);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Symbols.cleaning_services_rounded),
        title: const Text('Bersihkan cache thumbnail?'),
        content: Text(
          'Hapus sekitar $currentSize file cache thumbnail grid dan video. '
          'Foto/video asli, database lokal (galliera.db), dan cadangan foto asli '
          'tidak akan dihapus. Thumbnail dibuat ulang otomatis saat dibutuhkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Bersihkan'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _clearingCache = true);
    try {
      final updated = await clearThumbnailCaches();
      if (!mounted) return;
      setState(() {
        _cacheStats = updated;
        _clearingCache = false;
      });
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Cache thumbnail dibersihkan')),
        );
    } catch (e) {
      debugPrint('Bersihkan cache gagal: $e');
      if (!mounted) return;
      setState(() => _clearingCache = false);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Gagal membersihkan cache thumbnail')),
        );
    }
  }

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

  String _cacheSubtitle() {
    if (_clearingCache) return 'Membersihkan cache thumbnail…';
    if (_loadingCache || _cacheStats == null) return 'Menghitung ukuran cache…';
    final stats = _cacheStats!;
    if (stats.isEmpty) return '0 B · Cache bersih';
    final total = formatCacheSize(stats.totalBytes);
    final grid = formatCacheSize(stats.gridThumbBytes);
    final video = formatCacheSize(stats.videoThumbBytes);
    return '$total · Grid $grid · Video $video';
  }

  @override
  Widget build(BuildContext context) {
    final service = BackupScope.of(context);
    final theme = Theme.of(context);
    final canClearCache =
        !_loadingCache && !_clearingCache && (_cacheStats?.totalBytes ?? 0) > 0;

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
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.xl,
            ),
            children: [
              _SettingsSection(
                title: 'Penyimpanan & Cache',
                children: [
                  ListTile(
                    leading: const Icon(Symbols.cached_rounded),
                    title: const Text('Cache thumbnail'),
                    subtitle: Text(_cacheSubtitle()),
                    minTileHeight: 64,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      AppSpacing.lg,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.tonalIcon(
                        onPressed: canClearCache ? _confirmClearCache : null,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        icon: _clearingCache
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Symbols.cleaning_services_rounded),
                        label: const Text('Bersihkan cache thumbnail'),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xl),
              _SettingsSection(
                title: 'Cadangan Kurasi Lokal',
                footer: 'Cadangan terakhir: $relativeTime',
                children: [
                  ListTile(
                    leading: const Icon(Symbols.folder_rounded),
                    title: const Text('Folder cadangan'),
                    subtitle: Text(folderSubtitle),
                    trailing: const Icon(Symbols.chevron_right_rounded),
                    enabled: !busy,
                    minTileHeight: 64,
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
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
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
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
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
                  const _SettingsDivider(),
                  const ListTile(
                    leading: Icon(Symbols.cloud_done_rounded),
                    title: Text('Cadangan Otomatis Android'),
                    subtitle: Text(
                      'Aktif untuk database kurasi (album virtual, grup, urutan, '
                      'tag, favorit, segmen sinematik, preset warna) dan '
                      'preferensi aplikasi. Cache dan cadangan foto asli tidak '
                      'ikut dicadangkan.',
                    ),
                    minTileHeight: 64,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xl),
              const _SettingsSection(
                title: 'Tentang',
                children: [
                  ListTile(
                    leading: Icon(Symbols.photo_library_rounded),
                    title: Text(kAppName),
                    subtitle: Text('Galeri lokal untuk penonton & kreator'),
                    minTileHeight: 56,
                  ),
                  _SettingsDivider(),
                  ListTile(
                    leading: Icon(Symbols.info_rounded),
                    title: Text('Versi aplikasi'),
                    subtitle: Text(kAppVersionLabel),
                    minTileHeight: 56,
                  ),
                  _SettingsDivider(),
                  ListTile(
                    leading: Icon(Symbols.database_rounded),
                    title: Text('Database lokal'),
                    subtitle: Text('galliera.db v${LocalDb.version}'),
                    minTileHeight: 56,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({
    required this.title,
    required this.children,
    this.footer,
  });

  final String title;
  final List<Widget> children;
  final String? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(
            left: AppSpacing.sm,
            bottom: AppSpacing.sm,
          ),
          child: Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Material(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.only(
              left: AppSpacing.sm,
              top: AppSpacing.sm,
            ),
            child: Text(
              footer!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

class _SettingsDivider extends StatelessWidget {
  const _SettingsDivider();

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 1,
      indent: AppSpacing.lg,
      endIndent: AppSpacing.lg,
      color: Theme.of(context).colorScheme.outlineVariant,
    );
  }
}
