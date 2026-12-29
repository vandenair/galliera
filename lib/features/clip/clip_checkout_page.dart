import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/clip_basket_store.dart';
import '../../data/clip_cutter.dart';
import '../../data/clip_origin_store.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../data/gallery_controller_scope.dart';
import '../../data/media_saver.dart';
import '../../data/media_share.dart';
import '../../data/media_trash.dart';
import '../../widgets/permission_view.dart';
import '../gif/gif_trimmer.dart';
import '../studio/studio_multi_clip_page.dart';
import '../studio/studio_project_models.dart';
import '../studio/studio_project_store.dart';
import '../virtual_albums/virtual_album_scope.dart';
import 'clip_editor_page.dart';

/// Layar Checkout Klip (Fase 7): kelola urutan potongan lintas video di
/// keranjang, ubah rentang tiap potongan, lalu batch-render dan kirim
/// berurutan via share sheet sistem.
class ClipCheckoutPage extends StatefulWidget {
  const ClipCheckoutPage({super.key, this.controller, this.favorites});

  /// Diperlukan untuk aksi sekunder **Buka di Studio** (`F13e-1-tsf`).
  final GalleryController? controller;
  final FavoritesStore? favorites;

  @override
  State<ClipCheckoutPage> createState() => _ClipCheckoutPageState();
}

class _ClipCheckoutPageState extends State<ClipCheckoutPage> {
  final Map<String, AssetEntity?> _assets = {};
  final Set<String> _loadingAssets = {};
  final Map<String, Uint8List?> _thumbs = {};
  final Set<String> _loadingThumbs = {};

  ClipMode _mode = ClipMode.precise;
  bool _rendering = false;
  bool _openingStudio = false;

  void _ensureAsset(String assetId) {
    if (_assets.containsKey(assetId) || _loadingAssets.contains(assetId)) {
      return;
    }
    _loadingAssets.add(assetId);
    unawaited(
      _loadAsset(assetId).whenComplete(() {
        _loadingAssets.remove(assetId);
      }),
    );
  }

  Future<void> _loadAsset(String assetId) async {
    AssetEntity? asset;
    try {
      asset = await AssetEntity.fromId(assetId);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _assets[assetId] = asset);
  }

  void _ensureThumb(ClipBasketItem item) {
    final key = '${item.sourceAssetId}:${item.startMs}';
    if (_thumbs.containsKey(key) || _loadingThumbs.contains(key)) return;
    _loadingThumbs.add(key);
    unawaited(
      _loadThumb(item, key).whenComplete(() {
        _loadingThumbs.remove(key);
      }),
    );
  }

  Future<void> _loadThumb(ClipBasketItem item, String key) async {
    Uint8List? bytes = await ClipCutter.frameAt(
      item.sourceAssetId,
      item.startMs,
      size: 200,
    );
    if (bytes == null) {
      final asset =
          _assets[item.sourceAssetId] ??
          await AssetEntity.fromId(item.sourceAssetId);
      bytes = await asset?.thumbnailDataWithSize(
        const ThumbnailSize.square(200),
        quality: 80,
      );
    }
    if (!mounted) return;
    setState(() => _thumbs[key] = bytes);
  }

  Future<void> _editItem(ClipBasketStore basket, ClipBasketItem item) async {
    var asset = _assets[item.sourceAssetId];
    if (asset == null) {
      try {
        asset = await AssetEntity.fromId(item.sourceAssetId);
      } catch (_) {}
      if (asset != null && mounted) {
        setState(() => _assets[item.sourceAssetId] = asset);
      }
    }
    if (!mounted) return;
    if (asset == null) {
      _showSnack('Video sumber tidak ditemukan di perangkat');
      return;
    }

    final result = await Navigator.of(context).push<(Duration, Duration)>(
      MaterialPageRoute(
        builder: (_) => ClipEditorPage(
          asset: asset!,
          initialStart: item.start,
          initialEnd: item.end,
          pickRangeOnly: true,
        ),
      ),
    );
    if (result == null || !mounted) return;
    final ok = basket.updateRange(
      item.id,
      startMs: result.$1.inMilliseconds,
      endMs: result.$2.inMilliseconds,
    );
    if (!ok) {
      _showSnack('Rentang klip terlalu pendek (min 0,5 detik)');
    }
  }

  void _removeItem(ClipBasketStore basket, ClipBasketItem item) {
    final removed = basket.remove(item.id);
    if (removed == null || !mounted) return;
    HapticFeedback.selectionClick();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: const Text('Klip dihapus dari keranjang'),
          action: SnackBarAction(
            label: 'Urungkan',
            onPressed: () => basket.restoreItem(removed),
          ),
        ),
      );
  }

  Future<void> _confirmClear(ClipBasketStore basket) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Kosongkan keranjang?'),
        content: Text(
          'Semua ${basket.count} potongan di keranjang akan dihapus. '
          'Video asli tidak ikut dihapus.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Kosongkan'),
          ),
        ],
      ),
    );
    if (confirmed == true) basket.clear();
  }

  Future<void> _startBatchRender(
    ClipBasketStore basket, {
    required bool shareAfter,
  }) async {
    final items = List.of(basket.items);
    if (items.isEmpty || _rendering) return;
    setState(() => _rendering = true);

    final clips = ClipOriginScope.maybeOf(context);
    final albums = VirtualAlbumScope.of(context);
    final statusNotifier = ValueNotifier<_BatchProgressState>(
      _BatchProgressState(currentIndex: 1, total: items.length, progress: null),
    );

    var cancelled = false;
    ClipJob? activeJob;
    VoidCallback? progressListener;

    void detachProgress() {
      final job = activeJob;
      final listener = progressListener;
      if (job != null && listener != null) {
        job.progress.removeListener(listener);
      }
      progressListener = null;
    }

    final sheetFuture = showModalBottomSheet<void>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      builder: (sheetContext) => PopScope(
        canPop: false,
        child: _BatchRenderSheet(
          progress: statusNotifier,
          onCancel: () {
            cancelled = true;
            unawaited(activeJob?.cancel());
          },
        ),
      ),
    );

    final savedIds = <String>[];
    String? errorMessage;

    try {
      for (var i = 0; i < items.length; i++) {
        if (cancelled) break;
        final item = items[i];
        statusNotifier.value = _BatchProgressState(
          currentIndex: i + 1,
          total: items.length,
          progress: null,
        );

        final asset =
            _assets[item.sourceAssetId] ??
            await AssetEntity.fromId(item.sourceAssetId);
        if (asset == null) {
          throw Exception('Video sumber #${i + 1} tidak ditemukan');
        }
        final File? file = await asset.file;
        if (file == null || !file.existsSync()) {
          throw Exception('File video "${asset.title ?? ''}" tidak tersedia');
        }
        if (cancelled) break;

        final job = ClipCutter.cut(
          assetId: item.sourceAssetId,
          path: file.path,
          start: item.start,
          end: item.end,
          mode: _mode,
        );
        activeJob = job;
        progressListener = () {
          statusNotifier.value = _BatchProgressState(
            currentIndex: i + 1,
            total: items.length,
            progress: job.progress.value,
          );
        };
        job.progress.addListener(progressListener!);

        String? tempPath;
        try {
          tempPath = await job.result;
          if (cancelled) {
            await ClipCutter.deleteTemp(tempPath);
            break;
          }
          final saved = await MediaSaver.saveClip(
            tempPath,
            sourceTitle: asset.title,
          );
          clips?.record(saved.id, asset);
          for (final albumId in albums.albumsContaining(asset.id)) {
            albums.addMany(albumId, [saved.id]);
          }
          savedIds.add(saved.id);
        } finally {
          detachProgress();
          activeJob = null;
          if (tempPath != null) await ClipCutter.deleteTemp(tempPath);
        }
      }
    } on ClipCancelled {
      cancelled = true;
    } catch (e) {
      debugPrint('[CheckoutKlip] render batch gagal: $e');
      errorMessage = e.toString().replaceFirst('Exception: ', '');
    }

    if (mounted) {
      Navigator.of(context, rootNavigator: false).pop();
    }
    await sheetFuture;
    statusNotifier.dispose();

    if (!mounted) return;
    setState(() => _rendering = false);

    if (cancelled) {
      _showSnack(
        savedIds.isEmpty
            ? 'Render dibatalkan'
            : '${savedIds.length} klip sudah tersimpan sebelum dibatalkan',
      );
      return;
    }

    if (errorMessage != null) {
      _showSnack(
        savedIds.isEmpty
            ? 'Render gagal: $errorMessage'
            : '${savedIds.length} klip tersimpan; gagal di klip berikutnya: $errorMessage',
      );
      return;
    }

    if (shareAfter && savedIds.isNotEmpty) {
      final shareError = await MediaShare.share(savedIds);
      if (shareError != null && mounted) {
        _showSnack(shareError);
      }
    }

    if (!mounted || savedIds.isEmpty) return;
    final shouldClear = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Symbols.check_circle_rounded),
        title: const Text('Kosongkan keranjang?'),
        content: Text(
          '${savedIds.length} klip berhasil dirender ke folder Klip. '
          'Kosongkan daftar keranjang klip sekarang?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Biarkan'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Kosongkan'),
          ),
        ],
      ),
    );
    if (shouldClear == true && mounted) {
      basket.clear();
    }
  }

  Future<void> _openInStudio(List<ClipBasketItem> items) async {
    final ctrl = widget.controller ?? GalleryControllerScope.maybeOf(context);
    final favs = widget.favorites;
    if (ctrl == null || favs == null || items.isEmpty || _openingStudio) return;

    setState(() => _openingStudio = true);
    try {
      final clips = <StudioClipItem>[];
      for (final item in items) {
        if (MediaTrash.trashedIds.contains(item.sourceAssetId)) continue;
        var asset = _assets[item.sourceAssetId];
        if (asset == null) {
          try {
            asset = await AssetEntity.fromId(item.sourceAssetId);
          } catch (_) {}
          if (asset != null && mounted) {
            _assets[item.sourceAssetId] = asset;
          }
        }
        if (asset == null) continue;
        final clip = await buildStudioClipFromAsset(
          asset,
          trimStartMs: item.startMs,
          trimEndMs: item.endMs,
        );
        if (clip != null) clips.add(clip);
      }
      if (!mounted) return;
      if (clips.isEmpty) {
        _showSnack(
          'Tidak ada klip video yang tersedia untuk dibuka di Studio.',
        );
        return;
      }
      final project = StudioProject(
        id: nextStudioId('proj'),
        name: 'Dari Keranjang (${clips.length})',
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        clips: List.unmodifiable(clips),
      );
      await StudioProjectStore.instance.saveProject(project);
      if (!mounted) return;
      // Sengaja tidak mengosongkan keranjang klip (`F13e-1-tsf`).
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => StudioMultiClipPage(
            initialProject: project,
            controller: ctrl,
            favorites: favs,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _openingStudio = false);
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final basket = ClipBasketScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ListenableBuilder(
      listenable: basket,
      builder: (context, _) {
        final items = basket.items;
        for (final item in items) {
          _ensureAsset(item.sourceAssetId);
          _ensureThumb(item);
        }

        return Scaffold(
          appBar: AppBar(
            title: Text(
              items.isEmpty
                  ? 'Checkout Klip'
                  : 'Checkout Klip (${items.length})',
            ),
            actions: [
              if (items.isNotEmpty)
                IconButton(
                  tooltip: 'Kosongkan keranjang',
                  icon: const Icon(Symbols.delete_sweep_rounded),
                  onPressed: _rendering ? null : () => _confirmClear(basket),
                ),
            ],
          ),
          body: items.isEmpty
              ? EmptyGalleryView(
                  icon: Symbols.content_cut_rounded,
                  message:
                      'Keranjang klip masih kosong.\nTandai In/Out langsung saat menonton video.',
                  actionLabel: 'Kembali',
                  onAction: () => Navigator.of(context).maybePop(),
                )
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.sm,
                        AppSpacing.lg,
                        AppSpacing.xs,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Symbols.drag_indicator_rounded,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          Expanded(
                            child: Text(
                              'Seret kartu untuk mengatur urutan kirim ke editor.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ReorderableListView.builder(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          AppSpacing.xs,
                          AppSpacing.lg,
                          AppSpacing.lg,
                        ),
                        buildDefaultDragHandles: false,
                        itemCount: items.length,
                        onReorder: (oldIndex, newIndex) {
                          if (_rendering) return;
                          HapticFeedback.selectionClick();
                          basket.reorder(oldIndex, newIndex);
                        },
                        itemBuilder: (context, index) {
                          final item = items[index];
                          final asset = _assets[item.sourceAssetId];
                          final thumb =
                              _thumbs['${item.sourceAssetId}:${item.startMs}'];
                          return Padding(
                            key: ValueKey(item.id),
                            padding: const EdgeInsets.only(
                              bottom: AppSpacing.sm,
                            ),
                            child: _BasketClipCard(
                              index: index,
                              item: item,
                              asset: asset,
                              thumb: thumb,
                              enabled: !_rendering,
                              onEdit: () => _editItem(basket, item),
                              onRemove: () => _removeItem(basket, item),
                            ),
                          );
                        },
                      ),
                    ),
                    _CheckoutBottomPanel(
                      count: items.length,
                      mode: _mode,
                      rendering: _rendering || _openingStudio,
                      onModeChanged: (mode) {
                        HapticFeedback.selectionClick();
                        setState(() => _mode = mode);
                      },
                      onRenderAndShare: () =>
                          _startBatchRender(basket, shareAfter: true),
                      onRenderOnly: () =>
                          _startBatchRender(basket, shareAfter: false),
                      onOpenInStudio:
                          (widget.controller ??
                                      GalleryControllerScope.maybeOf(
                                        context,
                                      )) !=
                                  null &&
                              widget.favorites != null
                          ? () => _openInStudio(List.of(items))
                          : null,
                    ),
                  ],
                ),
        );
      },
    );
  }
}

class _BasketClipCard extends StatelessWidget {
  const _BasketClipCard({
    required this.index,
    required this.item,
    required this.asset,
    required this.thumb,
    required this.enabled,
    required this.onEdit,
    required this.onRemove,
  });

  final int index;
  final ClipBasketItem item;
  final AssetEntity? asset;
  final Uint8List? thumb;
  final bool enabled;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = asset?.title ?? 'Video #${item.sourceAssetId}';
    final rangeLabel =
        '${formatClipTime(item.start)} – ${formatClipTime(item.end)}';
    final lengthLabel = formatGifLength(item.duration);

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              enabled: enabled,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.sm,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 24,
                      height: 24,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        shape: BoxShape.circle,
                      ),
                      child: Text(
                        '${index + 1}',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.onPrimaryContainer,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Icon(
                      Symbols.drag_indicator_rounded,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Container(
                width: 68,
                height: 68,
                color: scheme.surfaceContainerHighest,
                child: thumb != null
                    ? Image.memory(
                        thumb!,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        cacheWidth: 200,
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
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    rangeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Durasi $lengthLabel',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Edit rentang',
              icon: const Icon(Symbols.tune_rounded),
              onPressed: enabled ? onEdit : null,
            ),
            IconButton(
              tooltip: 'Hapus dari keranjang',
              icon: const Icon(Symbols.delete_rounded),
              onPressed: enabled ? onRemove : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _CheckoutBottomPanel extends StatelessWidget {
  const _CheckoutBottomPanel({
    required this.count,
    required this.mode,
    required this.rendering,
    required this.onModeChanged,
    required this.onRenderAndShare,
    required this.onRenderOnly,
    this.onOpenInStudio,
  });

  final int count;
  final ClipMode mode;
  final bool rendering;
  final ValueChanged<ClipMode> onModeChanged;
  final VoidCallback onRenderAndShare;
  final VoidCallback onRenderOnly;
  final VoidCallback? onOpenInStudio;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Material(
      color: scheme.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<ClipMode>(
                segments: const [
                  ButtonSegment(
                    value: ClipMode.precise,
                    label: Text('Presisi (Media3)'),
                  ),
                  ButtonSegment(
                    value: ClipMode.fast,
                    label: Text('Cepat (FFmpeg)'),
                  ),
                ],
                selected: {mode},
                showSelectedIcon: false,
                onSelectionChanged: rendering
                    ? null
                    : (value) => onModeChanged(value.first),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                mode == ClipMode.precise
                    ? 'Potong tepat di frame terpilih · kualitas terjaga'
                    : 'Tanpa render ulang · cepat, bisa meleset ±1–2 detik',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: rendering ? null : onRenderAndShare,
                icon: const Icon(Symbols.send_rounded),
                label: Text('Render & Kirim ($count Klip)'),
              ),
              const SizedBox(height: AppSpacing.sm),
              if (onOpenInStudio == null)
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: rendering ? null : onRenderOnly,
                  child: const Text('Render Saja'),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: rendering ? null : onRenderOnly,
                        child: const Text(
                          'Render Saja',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: rendering ? null : onOpenInStudio,
                        icon: const Icon(Symbols.movie_edit_rounded, size: 18),
                        label: const Text(
                          'Buka di Studio',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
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

@immutable
class _BatchProgressState {
  const _BatchProgressState({
    required this.currentIndex,
    required this.total,
    required this.progress,
  });

  final int currentIndex;
  final int total;
  final double? progress;
}

class _BatchRenderSheet extends StatelessWidget {
  const _BatchRenderSheet({required this.progress, required this.onCancel});

  final ValueNotifier<_BatchProgressState> progress;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.sm,
          AppSpacing.lg,
          AppSpacing.xl,
        ),
        child: ValueListenableBuilder<_BatchProgressState>(
          valueListenable: progress,
          builder: (context, state, _) {
            final pct = state.progress != null
                ? ' (${(state.progress! * 100).round()}%)'
                : '';
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Merender klip ${state.currentIndex} dari ${state.total}$pct...',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: scheme.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                LinearProgressIndicator(
                  value: state.progress,
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                ),
                const SizedBox(height: AppSpacing.md),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton(
                    onPressed: onCancel,
                    child: const Text('Batal'),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
