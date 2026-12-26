import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/video_thumbs.dart';
import '../../widgets/asset_tile.dart' show ThumbnailCache;

/// Membuka lembar pemilih sampul video manual (`F10c-gvf`).
///
/// Mengembalikan `true` bila sampul berhasil diubah atau dikembalikan ke
/// bawaan.
Future<bool?> showVideoCoverPickerSheet(
  BuildContext context, {
  required AssetEntity asset,
  required String videoPath,
  required Duration currentPosition,
  required Duration totalDuration,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (ctx) => _VideoCoverPickerSheet(
      asset: asset,
      videoPath: videoPath,
      currentPosition: currentPosition,
      totalDuration: totalDuration,
    ),
  );
}

class _VideoCoverPickerSheet extends StatefulWidget {
  const _VideoCoverPickerSheet({
    required this.asset,
    required this.videoPath,
    required this.currentPosition,
    required this.totalDuration,
  });

  final AssetEntity asset;
  final String videoPath;
  final Duration currentPosition;
  final Duration totalDuration;

  @override
  State<_VideoCoverPickerSheet> createState() => _VideoCoverPickerSheetState();
}

class _VideoCoverPickerSheetState extends State<_VideoCoverPickerSheet> {
  late final int _maxMs = _resolveMaxMs();
  late double _selectedMs = widget.currentPosition.inMilliseconds
      .clamp(0, _maxMs)
      .toDouble();

  Uint8List? _previewBytes;
  bool _loadingPreview = true;
  bool _saving = false;
  int _previewRequestId = 0;
  Timer? _scrubDebounce;

  bool get _hasCustom => VideoThumbs.instance.hasCustomCover(widget.asset.id);

  int _resolveMaxMs() {
    final fromPlayer = widget.totalDuration.inMilliseconds;
    if (fromPlayer > 0) return fromPlayer;
    final fromAsset = widget.asset.duration * 1000;
    if (fromAsset > 0) return fromAsset;
    return 1;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadPreview(Duration(milliseconds: _selectedMs.round())));
  }

  @override
  void dispose() {
    _scrubDebounce?.cancel();
    super.dispose();
  }

  Future<void> _loadPreview(Duration pos) async {
    final reqId = ++_previewRequestId;
    if (mounted) setState(() => _loadingPreview = true);
    final bytes = await VideoThumbs.instance.extractFramePreview(
      widget.videoPath,
      pos,
    );
    if (!mounted || reqId != _previewRequestId) return;
    setState(() {
      _previewBytes = bytes ?? _previewBytes;
      _loadingPreview = false;
    });
  }

  void _onSliderChanged(double value) {
    setState(() => _selectedMs = value);
    _scrubDebounce?.cancel();
    _scrubDebounce = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      unawaited(_loadPreview(Duration(milliseconds: value.round())));
    });
  }

  void _onSliderChangeEnd(double value) {
    _scrubDebounce?.cancel();
    unawaited(_loadPreview(Duration(milliseconds: value.round())));
  }

  void _jumpToCurrentPosition() {
    final target = widget.currentPosition.inMilliseconds
        .clamp(0, _maxMs)
        .toDouble();
    setState(() => _selectedMs = target);
    unawaited(_loadPreview(Duration(milliseconds: target.round())));
  }

  Future<void> _saveCover() async {
    if (_saving) return;
    setState(() => _saving = true);
    final key = ThumbnailCache.keyOf(widget.asset);
    final oldCustomFile = VideoThumbs.instance.cachedCustomSmallFileSync(
      widget.asset.id,
    );
    final smallBytes = await VideoThumbs.instance.setCustomCover(
      asset: widget.asset,
      videoPath: widget.videoPath,
      position: Duration(milliseconds: _selectedMs.round()),
    );
    if (!mounted) return;
    if (smallBytes == null) {
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Gagal menetapkan sampul video. Coba frame lain.'),
        ),
      );
      return;
    }
    if (oldCustomFile != null) {
      PaintingBinding.instance.imageCache.evict(FileImage(oldCustomFile));
    }
    ThumbnailCache.put(key, smallBytes);
    Navigator.of(context).pop(true);
  }

  Future<void> _resetCover() async {
    if (_saving) return;
    setState(() => _saving = true);
    final key = ThumbnailCache.keyOf(widget.asset);
    final oldCustomFile = VideoThumbs.instance.cachedCustomSmallFileSync(
      widget.asset.id,
    );
    await VideoThumbs.instance.resetCustomCover(widget.asset.id);
    if (oldCustomFile != null) {
      PaintingBinding.instance.imageCache.evict(FileImage(oldCustomFile));
    }
    ThumbnailCache.remove(key);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  String _formatDuration(int ms) {
    final totalSec = (ms / 1000).floor().clamp(0, 86400 * 10);
    final h = totalSec ~/ 3600;
    final m = (totalSec % 3600) ~/ 60;
    final s = totalSec % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final currentMs = widget.currentPosition.inMilliseconds.clamp(0, _maxMs);
    final awayFromCurrent = (_selectedMs.round() - currentMs).abs() > 500;

    return Padding(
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
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Pilih sampul video',
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (awayFromCurrent)
                TextButton.icon(
                  onPressed: _saving ? null : _jumpToCurrentPosition,
                  icon: const Icon(Symbols.my_location_rounded, size: 18),
                  label: const Text('Posisi pemutar'),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLowest,
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_previewBytes != null)
                    Image.memory(
                      _previewBytes!,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                    )
                  else
                    Center(
                      child: Icon(
                        Symbols.movie_rounded,
                        size: 40,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  if (_loadingPreview)
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(minHeight: 3),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Text(
                _formatDuration(_selectedMs.round()),
                style: textTheme.labelLarge?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Expanded(
                child: Slider(
                  value: _selectedMs,
                  min: 0,
                  max: _maxMs.toDouble(),
                  semanticFormatterCallback: (v) => _formatDuration(v.round()),
                  onChanged: _saving ? null : _onSliderChanged,
                  onChangeEnd: _saving ? null : _onSliderChangeEnd,
                ),
              ),
              Text(
                _formatDuration(_maxMs),
                style: textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (_hasCustom) ...[
            OutlinedButton.icon(
              onPressed: _saving ? null : _resetCover,
              icon: const Icon(Symbols.restart_alt_rounded),
              label: const Text('Kembalikan bawaan'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          FilledButton.icon(
            onPressed: _saving ? null : _saveCover,
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Symbols.check_rounded),
            label: Text(_saving ? 'Menyimpan...' : 'Tetapkan sampul'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          ),
        ],
      ),
    );
  }
}
