import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../widgets/asset_tile.dart';
import '../trash/trash_flow.dart';
import '../virtual_albums/add_to_album_sheet.dart';
import '../virtual_albums/virtual_album_scope.dart';
import 'cleaner_models.dart';

/// Bar ringkasan antrean hapus *staging* yang dapat diketuk untuk meninjau
/// thumbnail satu per satu lalu memindahkannya sekaligus ke Sampah (`F4a`).
class StagedTrashSummaryBar extends StatelessWidget {
  const StagedTrashSummaryBar({
    super.key,
    required this.session,
    required this.onMovedToTrash,
  });

  final SwipeCleanSession session;
  final void Function(Set<String> removedIds, int freedBytes) onMovedToTrash;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final count = session.stagedCount;
        if (count == 0) return const SizedBox.shrink();
        final sizeText = formatCleanBytes(session.stagedBytes);
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.md,
            ),
            child: Material(
              color: scheme.errorContainer,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => showStagedTrashReviewSheet(
                  context,
                  session: session,
                  onMovedToTrash: onMovedToTrash,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 56),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                      vertical: AppSpacing.sm,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Symbols.delete_sweep_rounded,
                          color: scheme.onErrorContainer,
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$count item akan dihapus ($sizeText)',
                                style: theme.textTheme.labelLarge?.copyWith(
                                  color: scheme.onErrorContainer,
                                ),
                              ),
                              Text(
                                'Ketuk untuk meninjau & pindah ke Sampah',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: scheme.onErrorContainer.withValues(
                                    alpha: 0.82,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Symbols.chevron_right_rounded,
                          color: scheme.onErrorContainer,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// *Bottom sheet* untuk meninjau antrean hapus *staging*, batal centang item
/// satu per satu, lalu memanggil alur Sampah 30 hari `F4a` ([deleteAssets]).
Future<void> showStagedTrashReviewSheet(
  BuildContext context, {
  required SwipeCleanSession session,
  required void Function(Set<String> removedIds, int freedBytes) onMovedToTrash,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _StagedTrashReviewSheet(
      session: session,
      onMovedToTrash: onMovedToTrash,
    ),
  );
}

class _StagedTrashReviewSheet extends StatefulWidget {
  const _StagedTrashReviewSheet({
    required this.session,
    required this.onMovedToTrash,
  });

  final SwipeCleanSession session;
  final void Function(Set<String> removedIds, int freedBytes) onMovedToTrash;

  @override
  State<_StagedTrashReviewSheet> createState() =>
      _StagedTrashReviewSheetState();
}

class _StagedTrashReviewSheetState extends State<_StagedTrashReviewSheet> {
  bool _busy = false;

  Future<void> _moveAll() async {
    final items = widget.session.stagedForTrash;
    if (items.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final ids = [for (final item in items) item.id];
      final ok = await deleteAssets(context, ids);
      if (!mounted) return;
      if (ok) {
        final idSet = ids.toSet();
        final freed = widget.session.clearStagedByIds(idSet);
        widget.onMovedToTrash(idSet, freed);
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: widget.session,
      builder: (context, _) {
        final items = widget.session.stagedForTrash;
        final sizeText = formatCleanBytes(widget.session.stagedBytes);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: items.length > 4 ? 0.65 : 0.48,
          minChildSize: 0.35,
          maxChildSize: 0.92,
          builder: (context, scrollController) => Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Tinjau antrean hapus',
                            style: theme.textTheme.titleLarge,
                          ),
                          Text(
                            items.isEmpty
                                ? 'Antrean kosong'
                                : '${items.length} item · $sizeText akan dipindah ke Sampah 30 hari',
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
              const Divider(height: 1),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Text(
                          'Tidak ada item di antrean hapus.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.separated(
                        controller: scrollController,
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.sm,
                        ),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const Divider(
                          height: 1,
                          indent: 84,
                          endIndent: AppSpacing.lg,
                        ),
                        itemBuilder: (context, index) {
                          final item = items[index];
                          return ListTile(
                            minTileHeight: 68,
                            leading: SizedBox(
                              width: 52,
                              height: 52,
                              child: item.asset != null
                                  ? IgnorePointer(
                                      child: AssetTile(
                                        asset: item.asset!,
                                        radius: AppRadius.sm,
                                        showDuration: item.isVideo,
                                        onTap: () {},
                                      ),
                                    )
                                  : DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: scheme.surfaceContainer,
                                        borderRadius: BorderRadius.circular(
                                          AppRadius.sm,
                                        ),
                                      ),
                                      child: const Icon(Symbols.image_rounded),
                                    ),
                            ),
                            title: Text(
                              item.title?.isNotEmpty == true
                                  ? item.title!
                                  : (item.isVideo ? 'Video' : 'Foto'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${formatCleanBytes(item.sizeBytes)} · ${_formatShortDate(item.createdAt)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            trailing: IconButton(
                              icon: const Icon(Symbols.remove_circle_rounded),
                              tooltip: 'Batal hapus item ini',
                              onPressed: _busy
                                  ? null
                                  : () => widget.session.removeFromStaged(
                                      item.id,
                                    ),
                            ),
                          );
                        },
                      ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: (items.isEmpty || _busy) ? null : _moveAll,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        backgroundColor: scheme.error,
                        foregroundColor: scheme.onError,
                      ),
                      icon: _busy
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: scheme.onError,
                              ),
                            )
                          : const Icon(Symbols.delete_rounded),
                      label: Text(
                        items.isEmpty
                            ? 'Pindah ke Sampah'
                            : 'Pindah ke Sampah (${items.length} · $sizeText)',
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Layar tumpukan kartu **Swipe-to-Clean** untuk satu kategori.
class SwipeCleanDeckPage extends StatefulWidget {
  const SwipeCleanDeckPage({
    super.key,
    required this.category,
    required this.candidates,
    required this.session,
    required this.keptStore,
    required this.onMovedToTrash,
  });

  final CleanCategory category;
  final List<CleanCandidate> candidates;
  final SwipeCleanSession session;
  final CleanerKeptStore keptStore;
  final void Function(Set<String> removedIds, int freedBytes) onMovedToTrash;

  @override
  State<SwipeCleanDeckPage> createState() => _SwipeCleanDeckPageState();
}

class _SwipeCleanDeckPageState extends State<SwipeCleanDeckPage> {
  static const double _swipeThreshold = 96.0;

  Offset _dragOffset = Offset.zero;
  bool _dragging = false;
  bool _handlingAction = false;

  @override
  void initState() {
    super.initState();
    widget.session.startDeck(widget.candidates);
  }

  Future<void> _stageTrash() async {
    if (_handlingAction || widget.session.current == null) return;
    HapticFeedback.lightImpact();
    setState(() {
      _dragOffset = Offset.zero;
      _dragging = false;
    });
    widget.session.stageCurrentForTrash();
  }

  Future<void> _keepCurrent() async {
    if (_handlingAction) return;
    final current = widget.session.current;
    if (current == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _dragOffset = Offset.zero;
      _dragging = false;
    });
    widget.session.keepCurrent();
    unawaited(widget.keptStore.add(current.id));
  }

  Future<void> _addToVirtualAlbum() async {
    if (_handlingAction) return;
    final current = widget.session.current;
    if (current == null) return;
    _handlingAction = true;
    setState(() {
      _dragOffset = Offset.zero;
      _dragging = false;
    });
    try {
      final result = await addToVirtualAlbum(context, assetIds: [current.id]);
      if (!mounted || result == null) return;
      widget.session.recordVirtualAlbumForCurrent(
        albumId: result.album.id,
        previous: result.previous,
      );
    } finally {
      _handlingAction = false;
    }
  }

  Future<void> _undoLast() async {
    final entry = widget.session.undoLast();
    if (entry == null) return;
    HapticFeedback.selectionClick();
    switch (entry.action) {
      case CleanAction.stageTrash:
        break;
      case CleanAction.keep:
        await widget.keptStore.remove(entry.candidate.id);
      case CleanAction.addVirtualAlbum:
        final albumId = entry.virtualAlbumId;
        final prev = entry.virtualAlbumPrevious;
        if (albumId != null && prev != null && mounted) {
          VirtualAlbumScope.of(context).restoreItems(albumId, prev);
        }
    }
  }

  void _onPanEnd() {
    final dx = _dragOffset.dx;
    final dy = _dragOffset.dy;
    setState(() => _dragging = false);
    if (dy < -_swipeThreshold && dy.abs() > dx.abs()) {
      unawaited(_addToVirtualAlbum());
    } else if (dx < -_swipeThreshold) {
      unawaited(_stageTrash());
    } else if (dx > _swipeThreshold) {
      unawaited(_keepCurrent());
    } else {
      setState(() => _dragOffset = Offset.zero);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: ListenableBuilder(
          listenable: widget.session,
          builder: (context, _) {
            final total = widget.session.totalCount;
            final shownIndex = math.min(widget.session.cursor + 1, total);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(widget.category.title),
                if (total > 0 && !widget.session.isDone)
                  Text(
                    'Kartu $shownIndex dari $total',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            );
          },
        ),
        actions: [
          ListenableBuilder(
            listenable: widget.session,
            builder: (context, _) => IconButton(
              icon: const Icon(Symbols.undo_rounded),
              tooltip: 'Urungkan aksi terakhir',
              onPressed: widget.session.canUndo ? _undoLast : null,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListenableBuilder(
              listenable: widget.session,
              builder: (context, _) {
                final current = widget.session.current;
                if (current == null) {
                  return _DoneState(
                    hasStaged: widget.session.stagedCount > 0,
                    onReviewStaged: () => showStagedTrashReviewSheet(
                      context,
                      session: widget.session,
                      onMovedToTrash: widget.onMovedToTrash,
                    ),
                    onClose: () => Navigator.of(context).pop(),
                  );
                }
                final next = widget.session.nextCard;
                return Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.sm,
                    AppSpacing.lg,
                    AppSpacing.md,
                  ),
                  child: Column(
                    children: [
                      Expanded(
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            if (next != null)
                              Positioned.fill(
                                child: Transform.scale(
                                  scale: 0.94,
                                  child: Opacity(
                                    opacity: 0.65,
                                    child: _CleanCard(candidate: next),
                                  ),
                                ),
                              ),
                            Positioned.fill(
                              child: GestureDetector(
                                onPanStart: (_) {
                                  if (_handlingAction) return;
                                  setState(() => _dragging = true);
                                },
                                onPanUpdate: (details) {
                                  if (_handlingAction) return;
                                  setState(() {
                                    _dragOffset += details.delta;
                                  });
                                },
                                onPanEnd: (_) => _onPanEnd(),
                                onPanCancel: () => setState(() {
                                  _dragging = false;
                                  _dragOffset = Offset.zero;
                                }),
                                child: AnimatedContainer(
                                  duration: _dragging
                                      ? Duration.zero
                                      : const Duration(milliseconds: 180),
                                  curve: Curves.easeOutCubic,
                                  transform: Matrix4.translationValues(
                                    _dragOffset.dx,
                                    _dragOffset.dy,
                                    0,
                                  )..rotateZ(_dragOffset.dx / 1600),
                                  child: _CleanCard(
                                    candidate: current,
                                    dragOffset: _dragOffset,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      _DeckActionRow(
                        onTrash: _stageTrash,
                        onVirtualAlbum: _addToVirtualAlbum,
                        onKeep: _keepCurrent,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          StagedTrashSummaryBar(
            session: widget.session,
            onMovedToTrash: widget.onMovedToTrash,
          ),
        ],
      ),
    );
  }
}

class _CleanCard extends StatelessWidget {
  const _CleanCard({required this.candidate, this.dragOffset = Offset.zero});

  final CleanCandidate candidate;
  final Offset dragOffset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = theme.extension<GallieraColors>();
    final scrim = colors?.mediaScrim ?? Colors.black.withValues(alpha: 0.55);
    final onMedia = colors?.onMedia ?? Colors.white;

    final dx = dragOffset.dx;
    final dy = dragOffset.dy;
    final isUp = dy < -40 && dy.abs() > dx.abs();
    final isLeft = !isUp && dx < -40;
    final isRight = !isUp && dx > 40;
    final intensity = (math.max(dx.abs(), dy.abs()) / 120).clamp(0.0, 1.0);

    Color? overlayColor;
    IconData? overlayIcon;
    String? overlayLabel;
    if (isLeft) {
      overlayColor = scheme.error.withValues(alpha: 0.35 * intensity);
      overlayIcon = Symbols.delete_rounded;
      overlayLabel = 'Antrean hapus';
    } else if (isRight) {
      overlayColor = Colors.green.shade700.withValues(alpha: 0.35 * intensity);
      overlayIcon = Symbols.check_circle_rounded;
      overlayLabel = 'Pertahankan';
    } else if (isUp) {
      overlayColor = scheme.primary.withValues(alpha: 0.35 * intensity);
      overlayIcon = Symbols.photo_album_rounded;
      overlayLabel = 'Album virtual';
    }

    final metaParts = <String>[
      formatCleanBytes(candidate.sizeBytes),
      _formatShortDate(candidate.createdAt),
      if (candidate.width > 0 && candidate.height > 0)
        '${candidate.width}×${candidate.height}',
      if (candidate.isVideo && candidate.durationSeconds > 0)
        _formatDuration(candidate.durationSeconds),
    ];

    return Card(
      key: ValueKey(candidate.id),
      color: scheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (candidate.asset != null)
            _BoundedAssetPreview(asset: candidate.asset!)
          else
            ColoredBox(
              color: scheme.surfaceContainer,
              child: Icon(
                candidate.isVideo
                    ? Symbols.movie_rounded
                    : Symbols.image_rounded,
                size: 64,
                color: scheme.onSurfaceVariant,
              ),
            ),

          // Lencana atas: klaster foto mirip / paling tajam / buram / video.
          Positioned(
            top: AppSpacing.md,
            left: AppSpacing.md,
            right: AppSpacing.md,
            child: Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                if (candidate.isPartOfCluster)
                  _MediaPill(
                    label:
                        'Mirip ${candidate.clusterIndex}/${candidate.clusterSize}',
                    background: scrim,
                    foreground: onMedia,
                    icon: Symbols.auto_awesome_motion_rounded,
                  ),
                if (candidate.isSharpestInCluster)
                  _MediaPill(
                    label: 'Paling tajam',
                    background: scheme.primaryContainer,
                    foreground: scheme.onPrimaryContainer,
                    icon: Symbols.verified_rounded,
                  ),
                if (candidate.isBlurry)
                  _MediaPill(
                    label: 'Buram',
                    background: scheme.tertiaryContainer,
                    foreground: scheme.onTertiaryContainer,
                    icon: Symbols.blur_on_rounded,
                  ),
                if (candidate.isVideo)
                  _MediaPill(
                    label: _formatDuration(candidate.durationSeconds),
                    background: scrim,
                    foreground: onMedia,
                    icon: Symbols.play_arrow_rounded,
                  ),
              ],
            ),
          ),

          // Info ringkas di bawah kartu dengan gradien gelap tipis untuk keterbacaan.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.78),
                  ],
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.xl,
                  AppSpacing.lg,
                  AppSpacing.lg,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      candidate.title?.isNotEmpty == true
                          ? candidate.title!
                          : (candidate.isVideo ? 'Video' : 'Foto'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: onMedia,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      metaParts.join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: onMedia.withValues(alpha: 0.9),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Overlay umpan balik arah geser.
          if (overlayColor != null && overlayIcon != null)
            ColoredBox(
              color: overlayColor,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                    vertical: AppSpacing.md,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(overlayIcon, color: Colors.white, size: 36),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        overlayLabel!,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Pratinjau media beresolusi terbatasi (maks 1080 px) agar tidak memboroskan
/// RAM saat menggeser ratusan kartu (*aturan performa #9*).
class _BoundedAssetPreview extends StatefulWidget {
  const _BoundedAssetPreview({required this.asset});

  final AssetEntity asset;

  @override
  State<_BoundedAssetPreview> createState() => _BoundedAssetPreviewState();
}

class _BoundedAssetPreviewState extends State<_BoundedAssetPreview> {
  Future<Uint8List?>? _bytesFuture;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _BoundedAssetPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset.id != widget.asset.id) {
      _load();
    }
  }

  void _load() {
    _bytesFuture = widget.asset.thumbnailDataWithSize(
      const ThumbnailSize(1080, 1080),
      quality: 82,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<Uint8List?>(
      future: _bytesFuture,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes != null && bytes.isNotEmpty) {
          return Image.memory(
            bytes,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return ColoredBox(
            color: scheme.surfaceContainer,
            child: const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            ),
          );
        }
        return ColoredBox(
          color: scheme.surfaceContainer,
          child: Icon(
            Symbols.broken_image_rounded,
            size: 48,
            color: scheme.onSurfaceVariant,
          ),
        );
      },
    );
  }
}

class _MediaPill extends StatelessWidget {
  const _MediaPill({
    required this.label,
    required this.background,
    required this.foreground,
    required this.icon,
  });

  final String label;
  final Color background;
  final Color foreground;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 5,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: foreground),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: foreground),
          ),
        ],
      ),
    );
  }
}

class _DeckActionRow extends StatelessWidget {
  const _DeckActionRow({
    required this.onTrash,
    required this.onVirtualAlbum,
    required this.onKeep,
  });

  final VoidCallback onTrash;
  final VoidCallback onVirtualAlbum;
  final VoidCallback onKeep;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _CircleActionButton(
          icon: Symbols.delete_rounded,
          label: 'Hapus',
          tooltip: 'Masukkan ke antrean hapus (geser kiri)',
          background: scheme.errorContainer,
          foreground: scheme.onErrorContainer,
          size: 60,
          onPressed: onTrash,
        ),
        _CircleActionButton(
          icon: Symbols.photo_album_rounded,
          label: 'Album',
          tooltip: 'Masukkan ke Album Virtual (geser atas)',
          background: scheme.secondaryContainer,
          foreground: scheme.onSecondaryContainer,
          size: 52,
          onPressed: onVirtualAlbum,
        ),
        _CircleActionButton(
          icon: Symbols.check_rounded,
          label: 'Simpan',
          tooltip: 'Pertahankan item ini (geser kanan)',
          background: scheme.primaryContainer,
          foreground: scheme.onPrimaryContainer,
          size: 60,
          onPressed: onKeep,
        ),
      ],
    );
  }
}

class _CircleActionButton extends StatelessWidget {
  const _CircleActionButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.background,
    required this.foreground,
    required this.size,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final Color background;
  final Color foreground;
  final double size;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton.filledTonal(
            tooltip: tooltip,
            onPressed: onPressed,
            style: IconButton.styleFrom(
              backgroundColor: background,
              foregroundColor: foreground,
              minimumSize: Size(size, size),
              fixedSize: Size(size, size),
            ),
            icon: Icon(icon, size: size * 0.44),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _DoneState extends StatelessWidget {
  const _DoneState({
    required this.hasStaged,
    required this.onReviewStaged,
    required this.onClose,
  });

  final bool hasStaged;
  final VoidCallback onReviewStaged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Symbols.verified_rounded, size: 56, color: scheme.primary),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Galeri sudah bersih di kategori ini',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              hasStaged
                  ? 'Tinjau item di antrean hapus untuk memindahkannya ke Sampah.'
                  : 'Semua kandidat telah diperiksa.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.tonal(
              onPressed: hasStaged ? onReviewStaged : onClose,
              style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              child: Text(hasStaged ? 'Tinjau antrean hapus' : 'Kembali'),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatShortDate(DateTime dt) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'Mei',
    'Jun',
    'Jul',
    'Agt',
    'Sep',
    'Okt',
    'Nov',
    'Des',
  ];
  return '${dt.day} ${months[dt.month - 1]} ${dt.year}';
}

String _formatDuration(int totalSeconds) {
  if (totalSeconds <= 0) return '0:00';
  final h = totalSeconds ~/ 3600;
  final m = (totalSeconds % 3600) ~/ 60;
  final s = totalSeconds % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}
