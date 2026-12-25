import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/app_info.dart';
import '../../core/theme/app_theme.dart';
import '../../data/backup_codec.dart';
import '../../data/backup_service.dart';
import '../../data/cache_manager.dart';
import '../../data/gallery_controller_scope.dart';
import '../../data/local_db.dart';
import '../../data/media_trash.dart';
import '../../models/date_section.dart';
import '../../player/player_prefs.dart';
import '../../player/widgets/ambient_backdrop.dart';
import '../cleaner/smart_cleaner_page.dart';
import '../tags/tag_sheet.dart';
import '../trash/trash_flow.dart';
import 'backup_flow.dart';
import 'manage_tags_page.dart';

/// Halaman Pengaturan Galliera (kerangka MD3 tonal `R7a-core`, pref `R7b-lib`,
/// Cadangan `I1`).
///
/// Seksi aktif: Tampilan, Pemutar & Viewer, Organisasi & Sampah, Penyimpanan
/// & Cache, Cadangan Kurasi Lokal, Tentang.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with WidgetsBindingObserver {
  CacheStats? _cacheStats;
  bool _loadingCache = true;
  bool _clearingCache = false;
  bool _awaitingManageMedia = false;

  bool _autoPlayNext = true;
  bool _loopDefault = false;
  bool _ambientDefault = false;
  bool _loadingPlayerPrefs = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refreshCacheStats());
    unawaited(_loadPlayerPrefs());
  }

  Future<void> _loadPlayerPrefs() async {
    final results = await Future.wait([
      PlayerPrefs.loadAutoPlayNext(),
      PlayerPrefs.loadLoopDefault(),
      AmbientPrefs.load(),
    ]);
    if (!mounted) return;
    setState(() {
      _autoPlayNext = results[0];
      _loopDefault = results[1];
      _ambientDefault = results[2];
      _loadingPlayerPrefs = false;
    });
  }

  Future<void> _resetPlayerHints() async {
    await PlayerPrefs.resetHints();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('Panduan gestur akan tampil saat memutar video'),
        ),
      );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _awaitingManageMedia) {
      _awaitingManageMedia = false;
      final trash = TrashScope.maybeOf(context);
      if (trash != null) unawaited(trash.loadSupport(refresh: true));
    }
  }

  Future<void> _openManageMedia(TrashStore trash) async {
    _awaitingManageMedia = true;
    await TrashPrefs.markOffered();
    final opened = await MediaTrash.openManageMediaSettings();
    if (!opened && mounted) {
      _awaitingManageMedia = false;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Tidak dapat membuka pengaturan Pengelola Media'),
          ),
        );
    }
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
    final controller = GalleryControllerScope.maybeOf(context);
    final tags = TagScope.maybeOf(context);
    final trash = TrashScope.maybeOf(context);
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
              if (controller != null) ...[
                _SettingsSection(
                  title: 'Tampilan',
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.md,
                        AppSpacing.lg,
                        AppSpacing.md,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Symbols.grid_view_rounded),
                              const SizedBox(width: AppSpacing.md),
                              Expanded(
                                child: Text(
                                  'Jumlah kolom grid',
                                  style: theme.textTheme.bodyLarge,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          ValueListenableBuilder<int>(
                            valueListenable: controller.gridColumnsNotifier,
                            builder: (context, cols, _) => SizedBox(
                              width: double.infinity,
                              child: SegmentedButton<int>(
                                showSelectedIcon: false,
                                segments: const [
                                  ButtonSegment(
                                    value: 3,
                                    label: Text('3 kolom'),
                                  ),
                                  ButtonSegment(
                                    value: 4,
                                    label: Text('4 kolom'),
                                  ),
                                  ButtonSegment(
                                    value: 5,
                                    label: Text('5 kolom'),
                                  ),
                                ],
                                selected: {cols.clamp(3, 5)},
                                onSelectionChanged: (s) =>
                                    controller.setGridColumns(s.first),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const _SettingsDivider(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.md,
                        AppSpacing.lg,
                        AppSpacing.lg,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Symbols.calendar_month_rounded),
                              const SizedBox(width: AppSpacing.md),
                              Expanded(
                                child: Text(
                                  'Pengelompokan tanggal album',
                                  style: theme.textTheme.bodyLarge,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          ValueListenableBuilder<DateGrouping>(
                            valueListenable: controller.albumGroupingNotifier,
                            builder: (context, grouping, _) => SizedBox(
                              width: double.infinity,
                              child: SegmentedButton<DateGrouping>(
                                showSelectedIcon: false,
                                segments: [
                                  for (final g in DateGrouping.values)
                                    ButtonSegment(
                                      value: g,
                                      label: Text(g.label),
                                    ),
                                ],
                                selected: {grouping},
                                onSelectionChanged: (s) =>
                                    controller.setAlbumGrouping(s.first),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
              ],
              _SettingsSection(
                title: 'Pemutar & Viewer',
                children: [
                  SwitchListTile(
                    secondary: const Icon(Symbols.skip_next_rounded),
                    title: const Text('Putar otomatis berikutnya'),
                    subtitle: const Text(
                      'Lanjut ke video berikutnya dalam album setelah 5 detik',
                    ),
                    value: _autoPlayNext,
                    onChanged: _loadingPlayerPrefs
                        ? null
                        : (value) {
                            setState(() => _autoPlayNext = value);
                            unawaited(PlayerPrefs.saveAutoPlayNext(value));
                          },
                  ),
                  const _SettingsDivider(),
                  SwitchListTile(
                    secondary: const Icon(Symbols.repeat_one_rounded),
                    title: const Text('Putar ulang video (Loop)'),
                    subtitle: const Text(
                      'Ulangi video secara otomatis saat selesai diputar',
                    ),
                    value: _loopDefault,
                    onChanged: _loadingPlayerPrefs
                        ? null
                        : (value) {
                            setState(() => _loopDefault = value);
                            unawaited(PlayerPrefs.saveLoopDefault(value));
                          },
                  ),
                  const _SettingsDivider(),
                  SwitchListTile(
                    secondary: const Icon(Symbols.blur_on_rounded),
                    title: const Text('Mode Ambient bawaan'),
                    subtitle: const Text(
                      'Cahaya lembut di belakang bar hitam saat ukuran Pas',
                    ),
                    value: _ambientDefault,
                    onChanged: _loadingPlayerPrefs
                        ? null
                        : (value) {
                            setState(() => _ambientDefault = value);
                            AmbientPrefs.save(value);
                          },
                  ),
                  const _SettingsDivider(),
                  ListTile(
                    leading: const Icon(Symbols.gesture_rounded),
                    title: const Text('Tampilkan ulang panduan gestur'),
                    subtitle: const Text(
                      'Reset panduan kecerahan, volume, scrub, & rotasi sinematik',
                    ),
                    minTileHeight: 64,
                    onTap: _resetPlayerHints,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.xl),
              if (tags != null || trash != null) ...[
                _SettingsSection(
                  title: 'Organisasi & Sampah',
                  children: [
                    if (tags != null)
                      ListenableBuilder(
                        listenable: tags,
                        builder: (context, _) {
                          final count = tags.byUsage.length;
                          return ListTile(
                            leading: const Icon(Symbols.sell_rounded),
                            title: const Text('Kelola #Tag'),
                            subtitle: Text(
                              count == 0
                                  ? 'Belum ada tag'
                                  : '$count tag aktif · ganti nama atau hapus',
                            ),
                            trailing: const Icon(Symbols.chevron_right_rounded),
                            minTileHeight: 64,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const ManageTagsPage(),
                              ),
                            ),
                          );
                        },
                      ),
                    if (tags != null && trash != null)
                      ListenableBuilder(
                        listenable: trash,
                        builder: (context, _) =>
                            trash.support.manageMediaSupported
                            ? const _SettingsDivider()
                            : const SizedBox.shrink(),
                      ),
                    if (trash != null)
                      ListenableBuilder(
                        listenable: trash,
                        builder: (context, _) {
                          final support = trash.support;
                          if (!support.manageMediaSupported) {
                            return const SizedBox.shrink();
                          }
                          final granted = support.canManageMedia;
                          return ListTile(
                            leading: Icon(
                              granted
                                  ? Symbols.verified_user_rounded
                                  : Symbols.delete_sweep_rounded,
                            ),
                            title: const Text('Izin Pengelola Media'),
                            subtitle: Text(
                              granted
                                  ? 'Aktif · hapus ke Sampah tanpa dialog konfirmasi sistem'
                                  : 'Belum aktif · ketuk untuk mempercepat hapus & pulihkan',
                            ),
                            trailing: const Icon(Symbols.chevron_right_rounded),
                            minTileHeight: 64,
                            onTap: () => _openManageMedia(trash),
                          );
                        },
                      ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xl),
              ],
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
                  const _SettingsDivider(),
                  ListTile(
                    leading: const Icon(Symbols.swipe_rounded),
                    title: const Text('Pembersih Pintar (Swipe-to-Clean)'),
                    subtitle: const Text(
                      'Rapikan video besar, screenshot lama, serta foto mirip & buram',
                    ),
                    trailing: const Icon(Symbols.chevron_right_rounded),
                    minTileHeight: 64,
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const SmartCleanerPage(),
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
