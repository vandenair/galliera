import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/backup_codec.dart';
import '../../data/backup_service.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../data/watch_progress_store.dart';
import '../../models/date_section.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../albums/album_card.dart';
import '../cleaner/smart_cleaner_page.dart';
import '../settings/settings_page.dart';
import '../vault/vault_page.dart';
import '../stories/stories_page.dart';
import '../tags/tag_sheet.dart';
import '../trash/trash_flow.dart';
import '../trash/trash_page.dart';
import '../viewer/media_viewer_page.dart';

/// Tab Jelajah (eksplorasi & utilitas): Lanjut Tonton, carousel Cerita,
/// daftar cepat `#Tag`, Sampah, dan Pengaturan.
class ExplorePage extends StatelessWidget {
  const ExplorePage({
    super.key,
    required this.controller,
    required this.favorites,
    required this.onSelectTag,
  });

  final GalleryController controller;
  final FavoritesStore favorites;
  final ValueChanged<String> onSelectTag;

  @override
  Widget build(BuildContext context) {
    final tags = TagScope.of(context);
    final trash = TrashScope.maybeOf(context);
    final backup = BackupScope.maybeOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (controller.status == GalleryStatus.denied) {
          return PermissionView(
            onRequest: controller.bootstrap,
            onOpenSettings: controller.openSettings,
          );
        }

        final stories = GalleryGrouping.stories(controller.recents);

        return CustomScrollView(
          slivers: [
            const SliverAppBar(pinned: true, title: Text('Jelajah')),

            // 1. Lanjut Tonton (Fase 8)
            _ContinueWatchingSection(
              controller: controller,
              favorites: favorites,
            ),

            // 2. Cerita (carousel horizontal)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.xs,
              ),
              sliver: SliverToBoxAdapter(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Cerita',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                      if (stories.isNotEmpty)
                        TextButton(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => Scaffold(
                                body: StoriesPage(
                                  controller: controller,
                                  favorites: favorites,
                                ),
                              ),
                            ),
                          ),
                          child: const Text('Lihat semua'),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (stories.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                sliver: SliverToBoxAdapter(
                  child: Card(
                    color: scheme.surfaceContainerLow,
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Row(
                        children: [
                          Icon(
                            Symbols.auto_awesome_rounded,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Text(
                              'Cerita otomatis muncul dari hari dengan 4+ foto.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            else
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 196,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                    ),
                    itemCount: stories.length.clamp(0, 12),
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: AppSpacing.md),
                    itemBuilder: (context, index) {
                      final story = stories[index];
                      final covers = story.assets.take(3).toList();
                      return SizedBox(
                        width: 224,
                        child: Card(
                          color: scheme.surfaceContainerLow,
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => MediaViewerPage(
                                  assets: story.assets,
                                  favorites: favorites,
                                  initialIndex: 0,
                                ),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      for (var i = 0; i < covers.length; i++)
                                        Expanded(
                                          child: Padding(
                                            padding: EdgeInsets.only(
                                              left: i == 0 ? 0 : 2,
                                            ),
                                            child: AssetTile(
                                              asset: covers[i],
                                              radius: 0,
                                              showDuration: false,
                                              onTap: () =>
                                                  Navigator.of(context).push(
                                                    MaterialPageRoute(
                                                      builder: (_) =>
                                                          MediaViewerPage(
                                                            assets:
                                                                story.assets,
                                                            favorites:
                                                                favorites,
                                                            initialIndex: i,
                                                          ),
                                                    ),
                                                  ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(AppSpacing.md),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        story.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(color: scheme.onSurface),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        story.subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),

            // 3. Daftar cepat #Tag
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.lg,
                AppSpacing.xs,
              ),
              sliver: SliverToBoxAdapter(
                child: Text(
                  'Tag cepat',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              sliver: SliverToBoxAdapter(
                child: ListenableBuilder(
                  listenable: tags,
                  builder: (context, _) {
                    final allTags = tags.byUsage;
                    if (allTags.isEmpty) {
                      return Card(
                        color: scheme.surfaceContainerLow,
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.lg),
                          child: Row(
                            children: [
                              Icon(
                                Symbols.sell_rounded,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: AppSpacing.md),
                              Expanded(
                                child: Text(
                                  'Belum ada tag. Tambahkan #tag dari preview atau mode pilih.',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }
                    return Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.sm,
                      children: [
                        for (final tag in allTags.take(18))
                          ActionChip(
                            label: Text('#$tag · ${tags.countOf(tag)}'),
                            onPressed: () => onSelectTag(tag),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),

            // 4. Utilitas: Sampah & Pengaturan
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xl,
                AppSpacing.lg,
                0,
              ),
              sliver: SliverToBoxAdapter(
                child: Card(
                  color: scheme.surfaceContainerLow,
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Symbols.cleaning_services_rounded),
                        title: const Text('Pembersih Pintar'),
                        subtitle: const Text(
                          'Swipe-to-Clean · video besar, screenshot lama, foto mirip',
                        ),
                        trailing: const Icon(Symbols.chevron_right_rounded),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const SmartCleanerPage(),
                          ),
                        ),
                      ),
                      const Divider(indent: 56),
                      ListTile(
                        leading: const Icon(Symbols.lock_rounded),
                        title: const Text('Brankas Pribadi'),
                        subtitle: const Text(
                          'Lindungi foto & video dengan enkripsi dan biometrik',
                        ),
                        trailing: const Icon(Symbols.chevron_right_rounded),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const VaultPage()),
                        ),
                      ),
                      const Divider(indent: 56),
                      if (trash != null)
                        ListenableBuilder(
                          listenable: trash,
                          builder: (context, _) {
                            if (!trash.support.trash) {
                              return const SizedBox.shrink();
                            }
                            final count = trash.items?.length;
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ListTile(
                                  leading: const Icon(Symbols.delete_rounded),
                                  title: const Text('Sampah'),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (count != null)
                                        Text(
                                          count == 0
                                              ? 'Kosong'
                                              : '${formatCount(count)} item',
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                                color: scheme.onSurfaceVariant,
                                              ),
                                        ),
                                      const SizedBox(width: AppSpacing.xs),
                                      const Icon(Symbols.chevron_right_rounded),
                                    ],
                                  ),
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => const TrashPage(),
                                    ),
                                  ),
                                ),
                                const Divider(indent: 56),
                              ],
                            );
                          },
                        ),
                      if (backup != null)
                        ListenableBuilder(
                          listenable: backup,
                          builder: (context, _) => ListTile(
                            leading: const Icon(Symbols.settings_rounded),
                            title: const Text('Pengaturan'),
                            subtitle: Text(
                              'Cadangan terakhir: ${formatBackupRelativeTime(backup.lastBackupAt)}',
                            ),
                            trailing: const Icon(Symbols.chevron_right_rounded),
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const SettingsPage(),
                              ),
                            ),
                          ),
                        )
                      else
                        ListTile(
                          leading: const Icon(Symbols.settings_rounded),
                          title: const Text('Pengaturan'),
                          trailing: const Icon(Symbols.chevron_right_rounded),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const SettingsPage(),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),

            // Ruang nav bar mengambang (Scaffold shell extendBody).
            SliverToBoxAdapter(
              child: SizedBox(
                height: AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Seksi Lanjut Tonton di tab Jelajah: daftar horizontal video >= 3 menit
/// yang memiliki progres tonton parsial (Fase 8).
class _ContinueWatchingSection extends StatefulWidget {
  const _ContinueWatchingSection({
    required this.controller,
    required this.favorites,
  });

  final GalleryController controller;
  final FavoritesStore favorites;

  @override
  State<_ContinueWatchingSection> createState() =>
      _ContinueWatchingSectionState();
}

class _ContinueWatchingSectionState extends State<_ContinueWatchingSection> {
  final Map<String, AssetEntity?> _resolved = {};
  final Set<String> _loading = {};

  void _ensureAsset(String id) {
    if (_resolved.containsKey(id) || _loading.contains(id)) return;
    _loading.add(id);
    unawaited(
      AssetEntity.fromId(id)
          .then((asset) {
            if (mounted) setState(() => _resolved[id] = asset);
          })
          .catchError((_) {
            if (mounted) setState(() => _resolved[id] = null);
          })
          .whenComplete(() => _loading.remove(id)),
    );
  }

  static String _formatTime(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final store = WatchProgressScope.maybeOf(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (store == null) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final entries = store.recentEntries;
        if (entries.isEmpty) {
          return SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              0,
            ),
            sliver: SliverToBoxAdapter(
              child: Card(
                color: scheme.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                        child: Icon(
                          Symbols.history_rounded,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Lanjut Tonton',
                              style: theme.textTheme.titleMedium?.copyWith(
                                color: scheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              'Video ≥ 3 menit yang ditonton sebagian akan tampil di sini.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        for (final entry in entries) {
          _ensureAsset(entry.assetId);
        }
        final active = [
          for (final entry in entries)
            if (_resolved[entry.assetId] != null)
              (entry, _resolved[entry.assetId]!),
        ];

        return SliverMainAxisGroup(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                AppSpacing.xs,
              ),
              sliver: SliverToBoxAdapter(
                child: Text(
                  'Lanjut Tonton',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ),
            if (active.isEmpty)
              const SliverToBoxAdapter(child: SizedBox(height: 8))
            else
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 172,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                    ),
                    itemCount: active.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(width: AppSpacing.md),
                    itemBuilder: (context, index) {
                      final (progress, asset) = active[index];
                      void openVideo() {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => MediaViewerPage(
                              assets: [for (final a in active) a.$2],
                              initialIndex: index,
                              favorites: widget.favorites,
                              autoPlay: true,
                            ),
                          ),
                        );
                      }

                      return SizedBox(
                        width: 196,
                        child: Card(
                          color: scheme.surfaceContainerLow,
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: openVideo,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: AssetTile(
                                    key: ValueKey(asset.id),
                                    asset: asset,
                                    radius: 0,
                                    onTap: openVideo,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(AppSpacing.sm),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        asset.title ?? 'Video',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(color: scheme.onSurface),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${_formatTime(progress.position)} · sisa ${_formatTime(progress.remaining)}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
