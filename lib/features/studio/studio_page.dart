import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/clip_basket_store.dart';
import '../../data/clip_cutter.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../data/gallery_repository.dart';
import '../../data/media_trash.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../../widgets/pinch_grid_columns.dart';
import '../albums/album_detail_page.dart';
import '../clip/clip_checkout_page.dart';
import '../clip/zoomable_timeline.dart' show formatRulerTime;
import '../collage/collage_page.dart';
import '../selection/drag_select_region.dart';
import '../selection/selection_controller.dart';
import '../viewer/media_viewer_page.dart';
import 'studio_multi_clip_page.dart';
import 'studio_project_models.dart';
import 'studio_project_store.dart';

/// Tab Studio (pusat kerja kreator): Keranjang Klip aktif, buat Kolase cepat,
/// dan riwayat Klip / GIF terbaru.
class StudioPage extends StatefulWidget {
  const StudioPage({
    super.key,
    required this.controller,
    required this.favorites,
  });

  final GalleryController controller;
  final FavoritesStore favorites;

  @override
  State<StudioPage> createState() => _StudioPageState();
}

class _StudioPageState extends State<StudioPage> {
  static const _clipNames = {'klip', 'clip', 'clips'};
  static const _gifNames = {'gif', 'gifs'};

  AssetPathEntity? _clipAlbum;
  AssetPathEntity? _gifAlbum;
  List<AssetEntity> _recentClips = const [];
  List<AssetEntity> _recentGifs = const [];
  final Map<String, Uint8List?> _draftThumbs = {};
  final Set<String> _loadingDraftThumbs = {};
  bool _creatingProject = false;
  int _generation = 0;
  String? _lastSignature;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onGalleryChanged);
    widget.controller.libraryChanges.addListener(_forceReload);
    unawaited(_loadCreations());
    unawaited(StudioProjectStore.instance.loadAll());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onGalleryChanged);
    widget.controller.libraryChanges.removeListener(_forceReload);
    super.dispose();
  }

  void _forceReload() => unawaited(_loadCreations(force: true));

  void _onGalleryChanged() => unawaited(_loadCreations());

  AssetPathEntity? _findFolder(Set<String> names) {
    AssetPathEntity? best;
    var bestCount = -1;
    for (final album in widget.controller.albums) {
      if (album.isAll) continue;
      if (!names.contains(album.name.trim().toLowerCase())) continue;
      final count = widget.controller.albumSummaries[album.id]?.count ?? 0;
      if (best == null || count > bestCount) {
        best = album;
        bestCount = count;
      }
    }
    return best;
  }

  Future<void> _loadCreations({bool force = false}) async {
    final status = widget.controller.status;
    if (status != GalleryStatus.ready && status != GalleryStatus.empty) return;
    final clipAlbum = _findFolder(_clipNames);
    final gifAlbum = _findFolder(_gifNames);
    final clipCount = clipAlbum == null
        ? -1
        : (widget.controller.albumSummaries[clipAlbum.id]?.count ?? 0);
    final gifCount = gifAlbum == null
        ? -1
        : (widget.controller.albumSummaries[gifAlbum.id]?.count ?? 0);
    final signature = '${clipAlbum?.id}:$clipCount|${gifAlbum?.id}:$gifCount';
    if (!force && signature == _lastSignature) return;
    _lastSignature = signature;

    final gen = ++_generation;
    List<AssetEntity> clips = const [];
    List<AssetEntity> gifs = const [];
    try {
      if (clipAlbum != null) {
        clips = await clipAlbum.getAssetListRange(start: 0, end: 8);
      }
      if (gifAlbum != null) {
        gifs = await gifAlbum.getAssetListRange(start: 0, end: 8);
      }
    } catch (e) {
      debugPrint('Muat riwayat Studio gagal: $e');
    }
    if (!mounted || gen != _generation) return;
    setState(() {
      _clipAlbum = clipAlbum;
      _gifAlbum = gifAlbum;
      _recentClips = clips;
      _recentGifs = gifs;
    });
  }

  void _ensureDraftThumb(StudioClipItem? firstClip) {
    if (firstClip == null) return;
    final key = '${firstClip.assetId}:${firstClip.trimStartMs}';
    if (_draftThumbs.containsKey(key) || _loadingDraftThumbs.contains(key)) {
      return;
    }
    _loadingDraftThumbs.add(key);
    unawaited(_loadDraftThumb(firstClip, key));
  }

  Future<void> _loadDraftThumb(StudioClipItem clip, String key) async {
    Uint8List? bytes;
    try {
      bytes = await ClipCutter.frameAt(
        clip.assetId,
        clip.trimStartMs,
        size: 160,
      );
    } catch (_) {}
    _loadingDraftThumbs.remove(key);
    if (!mounted) return;
    setState(() => _draftThumbs[key] = bytes);
  }

  String _defaultProjectName() {
    final now = DateTime.now();
    final dd = now.day.toString().padLeft(2, '0');
    final mm = now.month.toString().padLeft(2, '0');
    final hh = now.hour.toString().padLeft(2, '0');
    final min = now.minute.toString().padLeft(2, '0');
    return 'Proyek $dd-$mm $hh.$min';
  }

  Future<void> _createNewStudioProject() async {
    if (_creatingProject) return;
    final picked = await showStudioVideoPicker(
      context,
      controller: widget.controller,
      minCount: 1,
    );
    if (picked == null || picked.isEmpty || !mounted) return;

    setState(() => _creatingProject = true);
    try {
      final clips = <StudioClipItem>[];
      for (final asset in picked) {
        final clip = await buildStudioClipFromAsset(asset);
        if (clip != null) clips.add(clip);
      }
      if (!mounted) return;
      if (clips.isEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text('Video yang dipilih tidak dapat dimuat.'),
            ),
          );
        return;
      }
      final project = StudioProject(
        id: nextStudioId('proj'),
        name: _defaultProjectName(),
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        clips: List.unmodifiable(clips),
      );
      await StudioProjectStore.instance.saveProject(project);
      if (!mounted) return;
      await _openStudioProject(project);
    } finally {
      if (mounted) setState(() => _creatingProject = false);
    }
  }

  Future<void> _openStudioProject(StudioProject project) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => StudioMultiClipPage(
          initialProject: project,
          controller: widget.controller,
          favorites: widget.favorites,
        ),
      ),
    );
  }

  Future<void> _renameStudioProject(StudioProject project) async {
    final textCtrl = TextEditingController(text: project.name);
    final nextName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Ganti nama proyek'),
        content: TextField(
          controller: textCtrl,
          autofocus: true,
          maxLength: 60,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Nama proyek'),
          onSubmitted: (v) => Navigator.of(dialogContext).pop(v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(textCtrl.text),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    textCtrl.dispose();
    if (nextName == null || nextName.trim().isEmpty) return;
    await StudioProjectStore.instance.renameProject(project.id, nextName);
  }

  Future<void> _deleteStudioProject(StudioProject project) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus draf proyek?'),
        content: Text(
          'Draf "${project.name}" akan dihapus. Video asli di galeri tidak ikut terhapus.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await StudioProjectStore.instance.deleteProject(project.id);
    }
  }

  Future<void> _openCollagePicker() async {
    final picked = await Navigator.of(context).push<List<AssetEntity>>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _CollagePhotoPickerPage(controller: widget.controller),
      ),
    );
    if (picked == null || picked.length < CollagePage.minPhotos || !mounted) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            CollagePage(photos: picked, favorites: widget.favorites),
      ),
    );
  }

  void _openAlbum(AssetPathEntity album) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => AlbumDetailPage(
          title: album.name,
          albumKey: 'folder:${album.id}',
          controller: widget.controller,
          favorites: widget.favorites,
          reloadOn: widget.controller.libraryChanges,
          loadAssets: (_) => widget.controller.assetsForAlbum(album, page: 0),
          loadPage: (page) =>
              widget.controller.assetsForAlbum(album, page: page),
          loadCount: (count) =>
              widget.controller.assetsForAlbumCount(album, count),
        ),
      ),
    );
  }

  void _openViewer(List<AssetEntity> list, int index) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaViewerPage(
          assets: list,
          initialIndex: index,
          favorites: widget.favorites,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final basket = ClipBasketScope.maybeOf(context);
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

        return CustomScrollView(
          slivers: [
            const SliverAppBar(pinned: true, title: Text('Studio')),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                0,
              ),
              sliver: SliverList.list(
                children: [
                  _StudioMultiClipCard(
                    busy: _creatingProject,
                    onNewProject: _createNewStudioProject,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  if (basket != null)
                    ListenableBuilder(
                      listenable: basket,
                      builder: (context, _) => _ClipBasketCard(
                        count: basket.count,
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => ClipCheckoutPage(
                              controller: widget.controller,
                              favorites: widget.favorites,
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (basket != null) const SizedBox(height: AppSpacing.md),
                  Card(
                    color: scheme.surfaceContainerLow,
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _openCollagePicker,
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        child: Row(
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                color: scheme.secondaryContainer,
                                borderRadius: BorderRadius.circular(
                                  AppRadius.md,
                                ),
                              ),
                              child: Icon(
                                Symbols.dashboard_rounded,
                                color: scheme.onSecondaryContainer,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Kolase Foto',
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(color: scheme.onSurface),
                                  ),
                                  const SizedBox(height: AppSpacing.xs),
                                  Text(
                                    'Pilih 2–12 foto untuk disusun dengan bingkai & rasio instan.',
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            Icon(
                              Symbols.chevron_right_rounded,
                              color: scheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ListenableBuilder(
              listenable: StudioProjectStore.instance,
              builder: (context, _) {
                final drafts = StudioProjectStore.instance.projects;
                if (drafts.isEmpty) {
                  return const SliverToBoxAdapter(child: SizedBox.shrink());
                }
                for (final d in drafts) {
                  _ensureDraftThumb(d.clips.firstOrNull);
                }
                return SliverMainAxisGroup(
                  slivers: [
                    const _StudioSectionHeader(title: 'Draf proyek'),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.lg,
                      ),
                      sliver: SliverList.separated(
                        itemCount: drafts.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: AppSpacing.sm),
                        itemBuilder: (context, index) {
                          final project = drafts[index];
                          final first = project.clips.firstOrNull;
                          final thumbKey = first == null
                              ? null
                              : '${first.assetId}:${first.trimStartMs}';
                          final missing = findMissingClipIds(
                            project,
                            trashedIds: MediaTrash.trashedIds,
                          );
                          return _StudioDraftCard(
                            key: ValueKey(project.id),
                            project: project,
                            thumb: thumbKey == null
                                ? null
                                : _draftThumbs[thumbKey],
                            missingCount: missing.length,
                            onOpen: () => _openStudioProject(project),
                            onRename: () => _renameStudioProject(project),
                            onDelete: () => _deleteStudioProject(project),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
            if (_recentClips.isNotEmpty) ...[
              _StudioSectionHeader(
                title: 'Klip terbaru',
                onSeeAll: _clipAlbum == null
                    ? null
                    : () => _openAlbum(_clipAlbum!),
              ),
              _CreationStrip(
                assets: _recentClips,
                favorites: widget.favorites,
                onTap: (index) => _openViewer(_recentClips, index),
              ),
            ],
            if (_recentGifs.isNotEmpty) ...[
              _StudioSectionHeader(
                title: 'GIF terbaru',
                onSeeAll: _gifAlbum == null
                    ? null
                    : () => _openAlbum(_gifAlbum!),
              ),
              _CreationStrip(
                assets: _recentGifs,
                favorites: widget.favorites,
                onTap: (index) => _openViewer(_recentGifs, index),
              ),
            ],
            if (_recentClips.isEmpty && _recentGifs.isEmpty)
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
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Row(
                        children: [
                          Icon(
                            Symbols.movie_edit_rounded,
                            size: 28,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: AppSpacing.md),
                          Expanded(
                            child: Text(
                              'Klip dan GIF yang kamu buat akan tampil di sini.',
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

class _StudioMultiClipCard extends StatelessWidget {
  const _StudioMultiClipCard({required this.busy, required this.onNewProject});

  final bool busy;
  final VoidCallback onNewProject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Card(
      color: scheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy ? null : onNewProject,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Icon(
                      Symbols.movie_edit_rounded,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Studio Multi-Klip',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Gabung beberapa video, potong, bagi segmen, dan ekspor MP4.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: busy ? null : onNewProject,
                icon: busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Symbols.add_rounded),
                label: Text(busy ? 'Menyiapkan klip…' : 'Proyek baru'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StudioDraftCard extends StatelessWidget {
  const _StudioDraftCard({
    super.key,
    required this.project,
    required this.thumb,
    required this.missingCount,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
  });

  final StudioProject project;
  final Uint8List? thumb;
  final int missingCount;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final durLabel = formatRulerTime(project.totalDurationMs);
    final subtitle = missingCount > 0
        ? '${project.clips.length} klip · $durLabel · $missingCount hilang'
        : '${project.clips.length} klip · $durLabel';

    return Card(
      color: scheme.surfaceContainerLow,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.sm,
            AppSpacing.sm,
            AppSpacing.xs,
            AppSpacing.sm,
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: Container(
                  width: 56,
                  height: 56,
                  color: scheme.surfaceContainerHighest,
                  child: thumb != null
                      ? Image.memory(
                          thumb!,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          cacheWidth: 160,
                          filterQuality: FilterQuality.low,
                        )
                      : Icon(
                          Symbols.movie_rounded,
                          color: scheme.onSurfaceVariant,
                        ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      project.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: missingCount > 0
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Opsi draf',
                icon: Icon(
                  Symbols.more_vert_rounded,
                  color: scheme.onSurfaceVariant,
                ),
                onSelected: (value) {
                  switch (value) {
                    case 'rename':
                      onRename();
                    case 'delete':
                      onDelete();
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'rename',
                    child: Row(
                      children: [
                        Icon(Symbols.edit_rounded),
                        SizedBox(width: AppSpacing.md),
                        Text('Ganti nama'),
                      ],
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(Symbols.delete_rounded, color: scheme.error),
                        const SizedBox(width: AppSpacing.md),
                        Text(
                          'Hapus draf',
                          style: TextStyle(color: scheme.error),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClipBasketCard extends StatelessWidget {
  const _ClipBasketCard({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasItems = count > 0;

    return Card(
      color: hasItems ? scheme.secondaryContainer : scheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: hasItems
                      ? scheme.primary
                      : scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Icon(
                  Symbols.content_cut_rounded,
                  color: hasItems ? scheme.onPrimary : scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Keranjang Klip',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: hasItems
                                ? scheme.onSecondaryContainer
                                : scheme.onSurface,
                          ),
                        ),
                        if (hasItems) ...[
                          const SizedBox(width: AppSpacing.sm),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm,
                              vertical: 2,
                            ),
                            decoration: ShapeDecoration(
                              color: scheme.primary,
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              '$count klip',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: scheme.onPrimary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      hasItems
                          ? 'Atur urutan, rapikan rentang, lalu render & kirim ke editor.'
                          : 'Tandai In/Out di pemutar video untuk mengumpulkan potongan.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: hasItems
                            ? scheme.onSecondaryContainer.withValues(alpha: 0.8)
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Icon(
                Symbols.chevron_right_rounded,
                color: hasItems
                    ? scheme.onSecondaryContainer
                    : scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StudioSectionHeader extends StatelessWidget {
  const _StudioSectionHeader({required this.title, this.onSeeAll});

  final String title;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SliverPadding(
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
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
              if (onSeeAll != null)
                TextButton(
                  onPressed: onSeeAll,
                  child: const Text('Lihat semua'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CreationStrip extends StatelessWidget {
  const _CreationStrip({
    required this.assets,
    required this.favorites,
    required this.onTap,
  });

  final List<AssetEntity> assets;
  final FavoritesStore favorites;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: SizedBox(
        height: 112,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          itemCount: assets.length,
          separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
          itemBuilder: (context, index) {
            final asset = assets[index];
            return SizedBox(
              width: 112,
              height: 112,
              child: AssetTile(
                key: ValueKey(asset.id),
                asset: asset,
                favorites: favorites,
                radius: AppRadius.md,
                onTap: () => onTap(index),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Pemilih 2–12 foto khusus pembuatan kolase dari tab Studio.
class _CollagePhotoPickerPage extends StatefulWidget {
  const _CollagePhotoPickerPage({required this.controller});

  final GalleryController controller;

  @override
  State<_CollagePhotoPickerPage> createState() =>
      _CollagePhotoPickerPageState();
}

class _CollagePhotoPickerPageState extends State<_CollagePhotoPickerPage> {
  final SelectionController _selection = SelectionController(numbered: true);
  final ScrollController _scroll = ScrollController();

  List<AssetEntity>? _photos;
  int _page = 0;
  bool _hasMore = false;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _selection.start();
    _load();
  }

  @override
  void dispose() {
    _selection.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await widget.controller.loadPhotoPage(0);
      if (!mounted) return;
      setState(() {
        _photos = list;
        _hasMore = list.length >= GalleryRepository.pageSize;
      });
      _selection.universe = [for (final a in list) a.id];
    } catch (e) {
      debugPrint('Muat foto kolase gagal: $e');
      if (mounted) setState(() => _photos = const []);
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _photos == null) return;
    setState(() => _loadingMore = true);
    try {
      final next = _page + 1;
      final extra = await widget.controller.loadPhotoPage(next);
      if (!mounted) return;
      setState(() {
        _photos = [..._photos!, ...extra];
        _page = next;
        _hasMore = extra.length >= GalleryRepository.pageSize;
      });
      _selection.universe = [for (final a in _photos!) a.id];
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _submit() {
    final photos = _photos;
    if (photos == null) return;
    final byId = {for (final a in photos) a.id: a};
    final picked = [
      for (final id in _selection.selectedInPickOrder)
        if (byId.containsKey(id)) byId[id]!,
    ];
    Navigator.of(context).pop(picked);
  }

  @override
  Widget build(BuildContext context) {
    final photos = _photos;
    final indexOf = photos == null
        ? const <String, int>{}
        : {for (var i = 0; i < photos.length; i++) photos[i].id: i};

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Tutup',
          icon: const Icon(Symbols.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: ListenableBuilder(
          listenable: _selection,
          builder: (context, _) {
            final count = _selection.count;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Pilih foto kolase'),
                Text(
                  count == 0
                      ? 'Pilih 2–${CollagePage.maxPhotos} foto'
                      : '$count/${CollagePage.maxPhotos} dipilih',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            );
          },
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          child: ListenableBuilder(
            listenable: _selection,
            builder: (context, _) {
              final n = _selection.count;
              final valid =
                  n >= CollagePage.minPhotos && n <= CollagePage.maxPhotos;
              return FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: valid ? _submit : null,
                child: Text(
                  n == 0
                      ? 'Buat Kolase'
                      : n > CollagePage.maxPhotos
                      ? 'Maks ${CollagePage.maxPhotos} foto ($n dipilih)'
                      : 'Buat Kolase ($n)',
                ),
              );
            },
          ),
        ),
      ),
      body: photos == null
          ? const Center(child: CircularProgressIndicator())
          : photos.isEmpty
          ? const EmptyGalleryView(message: 'Belum ada foto')
          : ListenableBuilder(
              listenable: widget.controller,
              builder: (context, _) => PinchGridColumns(
                columns: widget.controller.gridColumns,
                min: GalleryController.minGridColumns,
                max: GalleryController.maxGridColumns,
                onChanged: widget.controller.setGridColumns,
                builder: (context, physics) => DragSelectRegion(
                  selection: _selection,
                  scroll: _scroll,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification.metrics.axis == Axis.vertical &&
                          notification.metrics.pixels >
                              notification.metrics.maxScrollExtent - 800) {
                        _loadMore();
                      }
                      return false;
                    },
                    child: GridView.builder(
                      controller: _scroll,
                      physics: physics,
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.sm,
                        AppSpacing.lg,
                        AppSpacing.xl,
                      ),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: widget.controller.gridColumns,
                        mainAxisSpacing: AppSpacing.grid,
                        crossAxisSpacing: AppSpacing.grid,
                      ),
                      itemCount: photos.length,
                      findChildIndexCallback: (key) =>
                          indexOf[(key as ValueKey<String>).value],
                      itemBuilder: (context, index) {
                        final asset = photos[index];
                        return AssetTile(
                          key: ValueKey(asset.id),
                          asset: asset,
                          selection: _selection,
                          onTap: () => _selection.toggle(asset.id),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
