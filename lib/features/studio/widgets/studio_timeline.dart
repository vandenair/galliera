import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../data/clip_cutter.dart';
import '../../../data/thumb_disk_cache.dart';
import '../../clip/zoomable_timeline.dart' show formatRulerTime;
import 'studio_transition_sheet.dart';
import '../studio_project_models.dart';

/// Timeline horizontal multi-klip untuk **Studio Multi-Klip (`F13e-1-tsf`)**.
///
/// - Tiap blok klip proporsional terhadap `trimmedDurationMs × zoom`.
/// - Ketuk blok klip untuk memilih (sorot border MD3 `primary`).
/// - Klip terpilih menampilkan handle **In / Out** (`48 dp` area sentuh) yang
///   bisa diseret langsung untuk *trim*.
/// - Penggaris atas bisa diketuk/diseret untuk memindahkan *playhead* global.
class StudioTimeline extends StatefulWidget {
  const StudioTimeline({
    super.key,
    required this.project,
    required this.selectedClipIndex,
    required this.missingClipIds,
    required this.playheadMs,
    this.zoom = 1.0,
    required this.onSelectClip,
    required this.onSeekGlobal,
    required this.onTrimPreview,
    required this.onTrimCommit,
    required this.onTrimCancel,
    this.onTapTransition,
    this.onTapCaption,
    this.onTapAudioTrack,
    this.missingAudioIds = const {},
    this.selectedCaptionId,
  });

  final StudioProject project;
  final int selectedClipIndex;
  final Set<String> missingClipIds;
  final int playheadMs;
  final double zoom;
  final ValueChanged<int> onSelectClip;
  final ValueChanged<int> onSeekGlobal;
  final void Function(int clipIndex, {int? startMs, int? endMs}) onTrimPreview;
  final void Function(int clipIndex, {int? startMs, int? endMs}) onTrimCommit;
  final VoidCallback onTrimCancel;
  final ValueChanged<int>? onTapTransition;
  final ValueChanged<StudioCaptionItem>? onTapCaption;
  final ValueChanged<StudioAudioTrack>? onTapAudioTrack;
  final Set<String> missingAudioIds;
  final String? selectedCaptionId;

  @override
  State<StudioTimeline> createState() => _StudioTimelineState();
}

class _StudioTimelineState extends State<StudioTimeline> {
  static const double _kBasePxPerSec = 44.0;
  static const double _kMinClipWidth = 60.0;
  static const double _kRulerHeight = 24.0;
  static const double _kTrackHeight = 64.0;
  static const double _kLaneHeight = 28.0;
  static const double _kLaneGap = 6.0;
  static const double _kSidePad = 24.0;
  static const double _kHandleVis = 14.0;
  static const double _kHandleHit = 48.0;
  static const int _kMaxCachedThumbs = 48;

  final ScrollController _scroll = ScrollController();
  final Map<String, Uint8List?> _thumbs = {};
  final Set<String> _loadingThumbs = {};

  bool _draggingTrim = false;
  double _dragAccumDx = 0;
  int _dragOrigStartMs = 0;
  int _dragOrigEndMs = 0;

  double get _pxPerMs =>
      (_kBasePxPerSec * widget.zoom.clamp(1.0, 4.0)) / 1000.0;

  double _clipWidth(StudioClipItem clip) =>
      math.max(_kMinClipWidth, clip.effectiveDurationMs * _pxPerMs);

  double _globalMsToX(int globalMs) {
    final clips = widget.project.clips;
    if (clips.isEmpty) return 0;
    final total = widget.project.totalDurationMs;
    final clamped = globalMs.clamp(0, total);
    var x = 0.0;
    for (var i = 0; i < clips.length; i++) {
      final w = _clipWidth(clips[i]);
      final startMs = widget.project.clipStartGlobalMs(i);
      final isLast = i == clips.length - 1;
      final endMs = isLast ? total : widget.project.clipStartGlobalMs(i + 1);
      final spanMs = endMs - startMs;
      if (clamped <= endMs || isLast) {
        final frac = spanMs <= 0
            ? 0.0
            : ((clamped - startMs) / spanMs).clamp(0.0, 1.0);
        return x + frac * w;
      }
      x += w;
    }
    return x;
  }

  int _xToGlobalMs(double x) {
    final clips = widget.project.clips;
    if (clips.isEmpty) return 0;
    final total = widget.project.totalDurationMs;
    final targetX = math.max(0.0, x);
    var curX = 0.0;
    for (var i = 0; i < clips.length; i++) {
      final w = _clipWidth(clips[i]);
      final startMs = widget.project.clipStartGlobalMs(i);
      final isLast = i == clips.length - 1;
      final endMs = isLast ? total : widget.project.clipStartGlobalMs(i + 1);
      final spanMs = endMs - startMs;
      if (targetX <= curX + w || isLast) {
        final frac = w <= 0 ? 0.0 : ((targetX - curX) / w).clamp(0.0, 1.0);
        return (startMs + (frac * spanMs).round()).clamp(0, total);
      }
      curX += w;
    }
    return total;
  }

  String _thumbKey(StudioClipItem clip) =>
      '${clip.assetId}:${(clip.trimStartMs ~/ 500) * 500}';

  void _ensureThumb(StudioClipItem clip) {
    if (_draggingTrim) return;
    final key = _thumbKey(clip);
    if (_thumbs.containsKey(key) || _loadingThumbs.contains(key)) return;
    _loadingThumbs.add(key);
    unawaited(_loadThumb(clip, key));
  }

  Future<void> _loadThumb(StudioClipItem clip, String key) async {
    Uint8List? bytes;
    try {
      bytes = await ClipCutter.frameAt(
        clip.assetId,
        clip.trimStartMs,
        size: 128,
      );
    } catch (_) {}
    _loadingThumbs.remove(key);
    if (!mounted) return;
    setState(() {
      _thumbs[key] = bytes;
      while (_thumbs.length > _kMaxCachedThumbs) {
        _thumbs.remove(_thumbs.keys.first);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final clips = widget.project.clips;

    if (clips.isEmpty) {
      return SizedBox(
        height: _kRulerHeight + _kTrackHeight + 12,
        child: Center(
          child: Text(
            'Belum ada klip — ketuk "Tambah klip"',
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      );
    }

    var totalW = 0.0;
    final clipOffsets = <double>[];
    final clipWidths = <double>[];
    for (final clip in clips) {
      _ensureThumb(clip);
      clipOffsets.add(totalW);
      final w = _clipWidth(clip);
      clipWidths.add(w);
      totalW += w;
    }
    final innerW = totalW + _kSidePad * 2;
    final playheadX = _kSidePad + _globalMsToX(widget.playheadMs);
    final hasCaptions = widget.project.captions.isNotEmpty;
    final hasAudioTracks = widget.project.audioTracks.isNotEmpty;
    final totalHeight =
        _kRulerHeight +
        _kTrackHeight +
        16 +
        (hasCaptions ? _kLaneHeight + _kLaneGap : 0) +
        (hasAudioTracks ? _kLaneHeight + _kLaneGap : 0);
    final totalProjectMs = widget.project.totalDurationMs;

    return SizedBox(
      height: totalHeight,
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: innerW,
          height: totalHeight,
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Penggaris waktu atas: ketuk/geser untuk scrub playhead global.
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) => widget.onSeekGlobal(
                      _xToGlobalMs(d.localPosition.dx - _kSidePad),
                    ),
                    onHorizontalDragUpdate: (d) => widget.onSeekGlobal(
                      _xToGlobalMs(d.localPosition.dx - _kSidePad),
                    ),
                    child: SizedBox(
                      width: innerW,
                      height: _kRulerHeight,
                      child: CustomPaint(
                        painter: _StudioRulerPainter(
                          totalMs: totalProjectMs,
                          msToX: _globalMsToX,
                          sidePad: _kSidePad,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  // Jalur blok klip berurutan.
                  SizedBox(
                    width: innerW,
                    height: _kTrackHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (var i = 0; i < clips.length; i++)
                          Positioned(
                            left: _kSidePad + clipOffsets[i],
                            width: clipWidths[i],
                            top: 0,
                            height: _kTrackHeight,
                            child: _ClipBlock(
                              key: ValueKey(clips[i].id),
                              clip: clips[i],
                              index: i,
                              selected: i == widget.selectedClipIndex,
                              missing: widget.missingClipIds.contains(
                                clips[i].id,
                              ),
                              thumb: _thumbs[_thumbKey(clips[i])],
                              onTap: () => widget.onSelectClip(i),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Jalur teks/caption (F13e-3-tsf).
                  if (hasCaptions) ...[
                    const SizedBox(height: _kLaneGap),
                    SizedBox(
                      width: innerW,
                      height: _kLaneHeight,
                      child: Stack(
                        children: [
                          for (final cap in widget.project.captions)
                            Builder(
                              builder: (context) {
                                final x0 =
                                    _kSidePad + _globalMsToX(cap.startMs);
                                final x1 = _kSidePad + _globalMsToX(cap.endMs);
                                final w = math.max(44.0, x1 - x0);
                                final isSelected =
                                    cap.id == widget.selectedCaptionId;
                                final labelText = cap.text.replaceAll(
                                  '\n',
                                  ' ',
                                );
                                return Positioned(
                                  left: x0.clamp(
                                    0.0,
                                    math.max(0.0, innerW - w),
                                  ),
                                  width: math.min(w, innerW),
                                  top: 0,
                                  height: _kLaneHeight,
                                  child: Semantics(
                                    button: true,
                                    selected: isSelected,
                                    label: 'Teks $labelText',
                                    excludeSemantics: true,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: widget.onTapCaption == null
                                          ? null
                                          : () => widget.onTapCaption!(cap),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? scheme.tertiaryContainer
                                              : scheme.surfaceContainerHighest,
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          border: Border.all(
                                            color: isSelected
                                                ? scheme.tertiary
                                                : scheme.outlineVariant,
                                            width: isSelected ? 1.8 : 1,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              Symbols.title_rounded,
                                              size: 13,
                                              color: isSelected
                                                  ? scheme.onTertiaryContainer
                                                  : scheme.onSurfaceVariant,
                                            ),
                                            const SizedBox(width: 3),
                                            Expanded(
                                              child: Text(
                                                labelText,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w600,
                                                  color: isSelected
                                                      ? scheme
                                                            .onTertiaryContainer
                                                      : scheme.onSurface,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ],
                  // Jalur track audio terpisah (F13e-3-tsf).
                  if (hasAudioTracks) ...[
                    const SizedBox(height: _kLaneGap),
                    SizedBox(
                      width: innerW,
                      height: _kLaneHeight,
                      child: Stack(
                        children: [
                          for (final track in widget.project.audioTracks)
                            Builder(
                              builder: (context) {
                                final startGlobal = track.offsetMs.clamp(
                                  0,
                                  totalProjectMs,
                                );
                                final endGlobal = track.effectiveEndGlobalMs(
                                  totalProjectMs,
                                );
                                final x0 =
                                    _kSidePad + _globalMsToX(startGlobal);
                                final x1 = _kSidePad + _globalMsToX(endGlobal);
                                final w = math.max(44.0, x1 - x0);
                                final missing = widget.missingAudioIds.contains(
                                  track.id,
                                );
                                return Positioned(
                                  left: x0.clamp(
                                    0.0,
                                    math.max(0.0, innerW - w),
                                  ),
                                  width: math.min(w, innerW),
                                  top: 0,
                                  height: _kLaneHeight,
                                  child: Semantics(
                                    button: true,
                                    label: missing
                                        ? 'Audio ${track.name} hilang'
                                        : 'Audio ${track.name}',
                                    excludeSemantics: true,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: widget.onTapAudioTrack == null
                                          ? null
                                          : () =>
                                                widget.onTapAudioTrack!(track),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: missing
                                              ? scheme.errorContainer
                                              : scheme.secondaryContainer,
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                          border: Border.all(
                                            color: missing
                                                ? scheme.error
                                                : scheme.secondary,
                                            width: 1,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              missing
                                                  ? Symbols.broken_image_rounded
                                                  : (track.muted
                                                        ? Symbols
                                                              .volume_off_rounded
                                                        : Symbols
                                                              .music_note_rounded),
                                              size: 13,
                                              color: missing
                                                  ? scheme.onErrorContainer
                                                  : scheme.onSecondaryContainer,
                                            ),
                                            const SizedBox(width: 3),
                                            Expanded(
                                              child: Text(
                                                track.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w600,
                                                  color: missing
                                                      ? scheme.onErrorContainer
                                                      : scheme
                                                            .onSecondaryContainer,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),

              // Handle In/Out pada klip terpilih (di dalam batas render box).
              if (widget.selectedClipIndex >= 0 &&
                  widget.selectedClipIndex < clips.length) ...[
                Builder(
                  builder: (context) {
                    final idx = widget.selectedClipIndex;
                    final clip = clips[idx];
                    final startX = _kSidePad + clipOffsets[idx];
                    final endX = startX + clipWidths[idx];
                    final top = _kRulerHeight + 6;
                    return Stack(
                      children: [
                        // Handle In (kiri)
                        Positioned(
                          left: (startX - (_kHandleHit - _kHandleVis) / 2)
                              .clamp(0.0, innerW - _kHandleHit),
                          width: _kHandleHit,
                          top: top,
                          height: _kTrackHeight,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragStart: (_) {
                              _draggingTrim = true;
                              _dragAccumDx = 0;
                              _dragOrigStartMs = clip.trimStartMs;
                              _dragOrigEndMs = clip.trimEndMs;
                              HapticFeedback.selectionClick();
                            },
                            onHorizontalDragUpdate: (d) {
                              _dragAccumDx += d.delta.dx;
                              final deltaMs = (_dragAccumDx / _pxPerMs).round();
                              widget.onTrimPreview(
                                idx,
                                startMs: _dragOrigStartMs + deltaMs,
                              );
                            },
                            onHorizontalDragEnd: (_) {
                              _draggingTrim = false;
                              final deltaMs = (_dragAccumDx / _pxPerMs).round();
                              widget.onTrimCommit(
                                idx,
                                startMs: _dragOrigStartMs + deltaMs,
                              );
                            },
                            onHorizontalDragCancel: () {
                              if (!_draggingTrim) return;
                              _draggingTrim = false;
                              widget.onTrimCancel();
                            },
                            child: Semantics(
                              label: 'Potong awal klip ${idx + 1}',
                              child: Align(
                                alignment: Alignment.center,
                                child: Container(
                                  width: _kHandleVis,
                                  height: _kTrackHeight,
                                  decoration: BoxDecoration(
                                    color: scheme.primary,
                                    borderRadius: const BorderRadius.horizontal(
                                      left: Radius.circular(8),
                                    ),
                                  ),
                                  child: Center(
                                    child: Container(
                                      width: 3,
                                      height: 22,
                                      decoration: BoxDecoration(
                                        color: scheme.onPrimary,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        // Handle Out (kanan)
                        Positioned(
                          left:
                              (endX -
                                      _kHandleVis -
                                      (_kHandleHit - _kHandleVis) / 2)
                                  .clamp(0.0, innerW - _kHandleHit),
                          width: _kHandleHit,
                          top: top,
                          height: _kTrackHeight,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragStart: (_) {
                              _draggingTrim = true;
                              _dragAccumDx = 0;
                              _dragOrigStartMs = clip.trimStartMs;
                              _dragOrigEndMs = clip.trimEndMs;
                              HapticFeedback.selectionClick();
                            },
                            onHorizontalDragUpdate: (d) {
                              _dragAccumDx += d.delta.dx;
                              final deltaMs = (_dragAccumDx / _pxPerMs).round();
                              widget.onTrimPreview(
                                idx,
                                endMs: _dragOrigEndMs + deltaMs,
                              );
                            },
                            onHorizontalDragEnd: (_) {
                              _draggingTrim = false;
                              final deltaMs = (_dragAccumDx / _pxPerMs).round();
                              widget.onTrimCommit(
                                idx,
                                endMs: _dragOrigEndMs + deltaMs,
                              );
                            },
                            onHorizontalDragCancel: () {
                              if (!_draggingTrim) return;
                              _draggingTrim = false;
                              widget.onTrimCancel();
                            },
                            child: Semantics(
                              label: 'Potong akhir klip ${idx + 1}',
                              child: Align(
                                alignment: Alignment.center,
                                child: Container(
                                  width: _kHandleVis,
                                  height: _kTrackHeight,
                                  decoration: BoxDecoration(
                                    color: scheme.primary,
                                    borderRadius: const BorderRadius.horizontal(
                                      right: Radius.circular(8),
                                    ),
                                  ),
                                  child: Center(
                                    child: Container(
                                      width: 3,
                                      height: 22,
                                      decoration: BoxDecoration(
                                        color: scheme.onPrimary,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ],

              // Penanda / tombol sambungan transisi antar blok klip.
              if (widget.onTapTransition != null)
                for (var i = 0; i < clips.length - 1; i++)
                  Builder(
                    builder: (context) {
                      final seamX = _kSidePad + clipOffsets[i] + clipWidths[i];
                      final effMs = widget.project.effectiveTransitionMs(i);
                      final active = effMs > 0;
                      final transType = clips[i].transition;
                      return Positioned(
                        left: seamX - 18,
                        width: 36,
                        top: _kRulerHeight + 6 + (_kTrackHeight - 36) / 2,
                        height: 36,
                        child: Semantics(
                          button: true,
                          label: active
                              ? 'Transisi ${transType.label} antara klip ${i + 1} dan ${i + 2}'
                              : 'Tambah transisi antara klip ${i + 1} dan ${i + 2}',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => widget.onTapTransition!(i),
                            child: Center(
                              child: Container(
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: active
                                      ? scheme.primary
                                      : scheme.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: active
                                        ? Colors.white
                                        : scheme.outline,
                                    width: 1.5,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x88000000),
                                      blurRadius: 3,
                                    ),
                                  ],
                                ),
                                child: Icon(
                                  active
                                      ? studioTransitionIcon(transType)
                                      : Symbols.add_rounded,
                                  size: 14,
                                  color: active
                                      ? scheme.onPrimary
                                      : scheme.onSurface,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),

              // Garis playhead global putih.
              Positioned(
                left: playheadX - 1.5,
                width: 3,
                top: 0,
                bottom: 0,
                child: IgnorePointer(
                  child: Column(
                    children: [
                      Container(
                        width: 10,
                        height: 8,
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.vertical(
                            bottom: Radius.circular(4),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Container(
                          width: 2.5,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            boxShadow: [
                              BoxShadow(
                                color: Color(0x99000000),
                                blurRadius: 3,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClipBlock extends StatelessWidget {
  const _ClipBlock({
    super.key,
    required this.clip,
    required this.index,
    required this.selected,
    required this.missing,
    required this.thumb,
    required this.onTap,
  });

  final StudioClipItem clip;
  final int index;
  final bool selected;
  final bool missing;
  final Uint8List? thumb;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final durSec = (clip.effectiveDurationMs / 1000.0).toStringAsFixed(1);
    final diskHit = ThumbDiskCache.instance.cachedFileSync('${clip.assetId}_0');

    Widget bg;
    if (thumb != null) {
      bg = Image.memory(
        thumb!,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.low,
      );
    } else if (diskHit != null) {
      bg = Image.file(
        diskHit,
        fit: BoxFit.cover,
        cacheWidth: 120,
        cacheHeight: 120,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
      );
    } else {
      bg = ColoredBox(color: scheme.surfaceContainerHighest);
    }

    return Semantics(
      button: true,
      selected: selected,
      label: missing
          ? 'Klip ${index + 1} hilang'
          : 'Klip ${index + 1}, durasi $durSec detik',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 1.5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: missing
                  ? scheme.error
                  : (selected ? scheme.primary : scheme.outlineVariant),
              width: selected || missing ? 2.5 : 1.0,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              bg,
              const DecoratedBox(
                decoration: BoxDecoration(color: Color(0x33000000)),
              ),
              if (missing)
                Center(
                  child: Icon(
                    Symbols.broken_image_rounded,
                    color: scheme.error,
                    size: 22,
                  ),
                ),
              Positioned(
                left: 6,
                bottom: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '${durSec}d',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              if (clip.hasCustomSpeed)
                Positioned(
                  left: 6,
                  top: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: clip.speedMode == StudioSpeedMode.curve
                        ? Icon(
                            Symbols.show_chart_rounded,
                            size: 12,
                            color: scheme.onPrimary,
                          )
                        : Text(
                            '${clip.speed.toStringAsFixed(clip.speed == clip.speed.roundToDouble() ? 0 : 1)}×',
                            style: TextStyle(
                              color: scheme.onPrimary,
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                  ),
                ),
              if (!clip.hasAudio)
                const Positioned(
                  right: 6,
                  top: 4,
                  child: Icon(
                    Symbols.volume_off_rounded,
                    size: 14,
                    color: Colors.white,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StudioRulerPainter extends CustomPainter {
  const _StudioRulerPainter({
    required this.totalMs,
    required this.msToX,
    required this.sidePad,
    required this.color,
  });

  final int totalMs;
  final double Function(int ms) msToX;
  final double sidePad;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (totalMs <= 0) return;
    final paint = Paint()
      ..color = color.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    final style = TextStyle(
      color: color.withValues(alpha: 0.85),
      fontSize: 10,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final stepMs = totalMs > 120000 ? 10000 : (totalMs > 30000 ? 5000 : 2000);
    for (var ms = 0; ms <= totalMs; ms += stepMs) {
      final x = sidePad + msToX(ms);
      canvas.drawLine(
        Offset(x, size.height - 6),
        Offset(x, size.height),
        paint,
      );
      final tp = TextPainter(
        text: TextSpan(text: formatRulerTime(ms), style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset((x - tp.width / 2).clamp(0.0, size.width - tp.width), 2),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StudioRulerPainter oldDelegate) =>
      oldDelegate.totalMs != totalMs || oldDelegate.color != color;
}
