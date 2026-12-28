import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../../data/thumb_disk_cache.dart';
import '../../../widgets/asset_tile.dart' show ThumbLoadQueue, ThumbnailCache;

/// Strip thumbnail horizontal navigasi cepat (*filmstrip*) di bawah preview
/// foto (`F13b-gpf`).
///
/// - `ListView.builder` lazy dengan `cacheWidth`/`cacheHeight: 120` agar hemat
///   RAM dan mulus di album ribuan foto.
/// - Target ketuk efektif tiap slot `52 × 56 dp` (`≥ 48 dp`).
/// - Sinkron 2 arah: mengetuk thumbnail melompat ke halaman terkait, dan
///   perubahan [currentIndex] otomatis menggeser thumbnail aktif ke tengah.
class PhotoFilmstrip extends StatefulWidget {
  const PhotoFilmstrip({
    super.key,
    required this.assets,
    required this.currentIndex,
    required this.onSelect,
  });

  final List<AssetEntity> assets;
  final int currentIndex;
  final ValueChanged<int> onSelect;

  static const double slotWidth = 52.0;
  static const double height = 56.0;

  @override
  State<PhotoFilmstrip> createState() => _PhotoFilmstripState();
}

class _PhotoFilmstripState extends State<PhotoFilmstrip> {
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _centerActive(animate: false),
    );
  }

  @override
  void didUpdateWidget(covariant PhotoFilmstrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex ||
        oldWidget.assets.length != widget.assets.length) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _centerActive(animate: true),
      );
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _centerActive({required bool animate}) {
    if (!mounted || !_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.maxScrollExtent <= 0) return;
    final viewport = pos.viewportDimension;
    final target =
        widget.currentIndex * PhotoFilmstrip.slotWidth -
        (viewport - PhotoFilmstrip.slotWidth) / 2 +
        12.0;
    final clamped = target.clamp(0.0, pos.maxScrollExtent);
    if ((clamped - _scroll.offset).abs() < 1.0) return;
    if (animate) {
      unawaited(
        _scroll.animateTo(
          clamped,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        ),
      );
    } else {
      _scroll.jumpTo(clamped);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surface.withValues(alpha: 0.94),
      child: SizedBox(
        height: PhotoFilmstrip.height,
        child: ListView.builder(
          controller: _scroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          itemExtent: PhotoFilmstrip.slotWidth,
          itemCount: widget.assets.length,
          itemBuilder: (context, index) {
            final asset = widget.assets[index];
            final active = index == widget.currentIndex;
            return _FilmstripThumb(
              key: ValueKey(asset.id),
              asset: asset,
              index: index,
              active: active,
              onTap: () => widget.onSelect(index),
            );
          },
        ),
      ),
    );
  }
}

class _FilmstripThumb extends StatefulWidget {
  const _FilmstripThumb({
    super.key,
    required this.asset,
    required this.index,
    required this.active,
    required this.onTap,
  });

  final AssetEntity asset;
  final int index;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_FilmstripThumb> createState() => _FilmstripThumbState();
}

class _FilmstripThumbState extends State<_FilmstripThumb> {
  File? _file;
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _initThumb();
  }

  @override
  void didUpdateWidget(covariant _FilmstripThumb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.asset.id != widget.asset.id ||
        oldWidget.asset.modifiedDateSecond != widget.asset.modifiedDateSecond) {
      _file = null;
      _bytes = null;
      _initThumb();
    }
  }

  void _initThumb() {
    final asset = widget.asset;
    final key = ThumbnailCache.keyOf(asset);
    final disk = ThumbDiskCache.instance.cachedFileSync(key);
    if (disk != null) {
      _file = disk;
      return;
    }
    final mem = ThumbnailCache.get(key);
    if (mem != null) {
      _bytes = mem;
      return;
    }
    final id = asset.id;
    final modified = asset.modifiedDateSecond;
    unawaited(
      ThumbLoadQueue.instance
          .enqueue(
            isStillNeeded: () =>
                mounted &&
                widget.asset.id == id &&
                widget.asset.modifiedDateSecond == modified,
            isVideo: asset.type == AssetType.video,
            priority: 1,
            task: () => asset.thumbnailDataWithSize(
              const ThumbnailSize.square(128),
              quality: 72,
            ),
          )
          .then((data) {
            if (!mounted || data == null || data.isEmpty) return;
            if (widget.asset.id != id ||
                widget.asset.modifiedDateSecond != modified) {
              return;
            }
            setState(() => _bytes = data);
          }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isVideo = widget.asset.type == AssetType.video;
    final label = isVideo
        ? 'Video ${widget.index + 1}'
        : 'Foto ${widget.index + 1}';

    Widget media;
    if (_file != null) {
      media = Image.file(
        _file!,
        fit: BoxFit.cover,
        cacheWidth: 120,
        cacheHeight: 120,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else if (_bytes != null) {
      media = Image.memory(
        _bytes!,
        fit: BoxFit.cover,
        cacheWidth: 120,
        cacheHeight: 120,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else {
      media = ColoredBox(color: scheme.surfaceContainerHighest);
    }

    return Semantics(
      button: true,
      selected: widget.active,
      label: widget.active ? '$label, sedang dibuka' : 'Buka $label',
      excludeSemantics: true,
      child: InkWell(
        onTap: widget.onTap,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            width: widget.active ? 46 : 42,
            height: widget.active ? 46 : 42,
            padding: widget.active ? const EdgeInsets.all(2) : EdgeInsets.zero,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: widget.active
                  ? Border.all(color: scheme.primary, width: 2.5)
                  : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Opacity(opacity: widget.active ? 1.0 : 0.72, child: media),
                  if (isVideo)
                    const Align(
                      alignment: Alignment.bottomRight,
                      child: Padding(
                        padding: EdgeInsets.all(2),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color(0xAA000000),
                            shape: BoxShape.circle,
                          ),
                          child: Padding(
                            padding: EdgeInsets.all(1.5),
                            child: Icon(
                              Symbols.play_arrow_rounded,
                              fill: 1,
                              size: 11,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
