import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/cinematic_store.dart';
import '../../data/rust_bridge.dart';
import 'clip_moment_helper.dart';

/// Level zoom timeline yang didukung Editor Video (Tahap 6D).
const List<double> kTimelineZoomLevels = [1.0, 2.0, 4.0, 8.0, 16.0];

/// Jarak tepi horizontal (dp) agar handle kiri/kanan tidak terpotong.
const double _kHandleWidth = 18.0;

/// Lebar area sentuh handle kiri/kanan (target sentuh ramah jari).
const double _kHandleHitWidth = 44.0;

/// Tinggi area penggaris waktu di atas filmstrip.
const double _kRulerHeight = 26.0;

/// Tinggi jalur filmstrip thumbnail.
const double _kStripHeight = 60.0;

/// Tinggi jalur grafik waveform amplitudo mini (`F12b-tsf`).
const double _kWaveformHeight = 26.0;

/// Jarak tepi vertikal kecil antara filmstrip dan waveform mini.
const double _kWaveformGap = 4.0;

/// Warna penanda momen (konsisten dengan `F12a-gvf`).
Color _momentMarkerColor(MomentKind kind) => switch (kind) {
  MomentKind.beat => const Color(0xFFFFCA28),
  MomentKind.scene => const Color(0xFF4DD0E1),
  MomentKind.manual => const Color(0xFFB388FF),
};

/// Batasi titik awal trim agar tetap berada di `[0, end - minLength]`.
Duration clampTrimStart(Duration candidate, Duration end, Duration minLength) {
  final maxStart = end > minLength ? end - minLength : Duration.zero;
  if (candidate < Duration.zero) return Duration.zero;
  if (candidate > maxStart) return maxStart;
  return candidate;
}

/// Batasi titik akhir trim agar tetap berada di `[start + minLength, total]`.
Duration clampTrimEnd(
  Duration candidate,
  Duration start,
  Duration total,
  Duration minLength,
) {
  final minEnd = start + minLength <= total ? start + minLength : total;
  if (candidate < minEnd) return minEnd;
  if (candidate > total) return total;
  return candidate;
}

/// Perhitungan koordinat & skala penggaris untuk [ZoomableTimeline].
class TimelineViewport {
  const TimelineViewport({
    required this.totalMs,
    required this.zoom,
    required this.viewportWidth,
  });

  final int totalMs;
  final double zoom;
  final double viewportWidth;

  double get clampedZoom => zoom.clamp(1.0, 16.0);

  double get contentWidth => viewportWidth * clampedZoom;

  double get visibleWindowMs => totalMs <= 0 ? 0 : totalMs / clampedZoom;

  /// Konversi posisi waktu (ms) ke koordinat horizontal (dp) di dalam track.
  double msToX(int ms) {
    if (totalMs <= 0 || contentWidth <= 0) return 0;
    return (ms.clamp(0, totalMs) / totalMs) * contentWidth;
  }

  /// Konversi koordinat horizontal (dp) di dalam track ke waktu (ms).
  int xToMs(double x) {
    if (totalMs <= 0 || contentWidth <= 0) return 0;
    return ((x / contentWidth).clamp(0.0, 1.0) * totalMs).round();
  }

  /// Interval tick penggaris yang rapi (~60–110 dp antar label waktu).
  int tickIntervalMs() {
    if (totalMs <= 0 || contentWidth <= 0) return 5000;
    const candidates = [
      1000,
      2000,
      5000,
      10000,
      15000,
      30000,
      60000,
      120000,
      300000,
      600000,
    ];
    final targetMs = (75.0 / contentWidth) * totalMs;
    for (final c in candidates) {
      if (c >= targetMs) return c;
    }
    return candidates.last;
  }
}

/// Format label waktu penggaris (`mm:ss` atau `h:mm:ss`).
String formatRulerTime(int ms) {
  final totalSec = (ms < 0 ? 0 : ms) ~/ 1000;
  final h = totalSec ~/ 3600;
  final m = (totalSec ~/ 60) % 60;
  final s = totalSec % 60;
  final core =
      '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  return h > 0 ? '$h:$core' : core;
}

/// Timeline video zoomable ala CapCut lite (Tahap 6D).
///
/// - Penggaris atas (26 dp): tap / drag untuk scrub playhead.
/// - Handle kiri & kanan: drag untuk mengubah rentang potong (44 dp area sentuh).
/// - Strip tengah: tap untuk loncat playhead; saat zoom > 1×, drag horizontal
///   menggeser tampilan timeline (scroll); saat zoom == 1×, drag scrub playhead.
class ZoomableTimeline extends StatefulWidget {
  const ZoomableTimeline({
    super.key,
    required this.total,
    required this.start,
    required this.end,
    required this.minLength,
    this.zoom = 1.0,
    required this.frames,
    required this.playhead,
    this.cinematicSegments = const [],
    this.waveform = const [],
    this.momentMarkers = const [],
    this.selectedMarkerIndex,
    this.snapToMarkers = false,
    this.onSelectMarker,
    this.onMoveMarker,
    this.onMoveMarkerEnd,
    this.enabled = true,
    required this.onTrimChanged,
    required this.onTrimEnd,
    required this.onPlayheadChanged,
    required this.onPlayheadEnd,
  });

  final Duration total;
  final Duration start;
  final Duration end;
  final Duration minLength;
  final double zoom;
  final List<Uint8List> frames;
  final ValueListenable<Duration?> playhead;
  final List<CinematicSegment> cinematicSegments;
  final List<double> waveform;
  final List<MomentMarker> momentMarkers;
  final int? selectedMarkerIndex;
  final bool snapToMarkers;
  final ValueChanged<int?>? onSelectMarker;
  final void Function(int index, int newTimestampMs)? onMoveMarker;
  final void Function(int index, int newTimestampMs)? onMoveMarkerEnd;
  final bool enabled;
  final void Function(Duration start, Duration end) onTrimChanged;
  final VoidCallback onTrimEnd;
  final ValueChanged<Duration> onPlayheadChanged;
  final VoidCallback onPlayheadEnd;

  @override
  State<ZoomableTimeline> createState() => _ZoomableTimelineState();
}

class _ZoomableTimelineState extends State<ZoomableTimeline> {
  static const _inset = 3.0;
  static const _semanticStep = Duration(milliseconds: 100);

  final ScrollController _scroll = ScrollController();

  double _lastViewportWidth = 0;
  double _dragStartMs = 0;
  double _dragEndMs = 0;
  double _dragDx = 0;
  double _markerDragStartMs = 0;
  double _markerDragDx = 0;
  int? _lastSnappedStartMs;
  int? _lastSnappedEndMs;
  bool _rulerDragging = false;

  @override
  void didUpdateWidget(covariant ZoomableTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.zoom != widget.zoom && _lastViewportWidth > 0) {
      final anchor =
          widget.playhead.value?.inMilliseconds ?? widget.start.inMilliseconds;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        final vp = TimelineViewport(
          totalMs: widget.total.inMilliseconds,
          zoom: widget.zoom,
          viewportWidth: _lastViewportWidth,
        );
        final targetX = vp.msToX(anchor) - _lastViewportWidth / 2;
        final clamped = targetX.clamp(0.0, _scroll.position.maxScrollExtent);
        _scroll.jumpTo(clamped);
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scrubAt(double localTrackX, TimelineViewport vp) {
    if (!widget.enabled) return;
    final ms = vp.xToMs(localTrackX);
    widget.onPlayheadChanged(Duration(milliseconds: ms));
  }

  int? _findNearestMarkerIndex(double localTrackX, TimelineViewport vp) {
    if (widget.momentMarkers.isEmpty || vp.totalMs <= 0) return null;
    const tapToleranceDp = 14.0;
    int? bestIdx;
    var bestDist = tapToleranceDp + 1;
    for (var i = 0; i < widget.momentMarkers.length; i++) {
      final mx = vp.msToX(widget.momentMarkers[i].timestampMs);
      final dist = (mx - localTrackX).abs();
      if (dist <= tapToleranceDp && dist < bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  void _onLeftHandleStart(DragStartDetails _) {
    _dragStartMs = widget.start.inMilliseconds.toDouble();
    _dragEndMs = widget.end.inMilliseconds.toDouble();
    _dragDx = 0;
    _lastSnappedStartMs = null;
  }

  void _onLeftHandleUpdate(DragUpdateDetails d, TimelineViewport vp) {
    if (!widget.enabled || vp.contentWidth <= 0) return;
    _dragDx += d.delta.dx;
    final deltaMs = _dragDx / vp.contentWidth * vp.totalMs;
    final rawMs = (_dragStartMs + deltaMs).round();
    final snap = snapTimestampToMarkers(
      candidateMs: rawMs,
      markers: widget.momentMarkers,
      viewport: vp,
      snapEnabled: widget.snapToMarkers,
    );
    if (snap.snapped != null) {
      if (_lastSnappedStartMs != snap.timestampMs) {
        _lastSnappedStartMs = snap.timestampMs;
        HapticFeedback.selectionClick();
      }
    } else {
      _lastSnappedStartMs = null;
    }
    final nextStart = clampTrimStart(
      Duration(milliseconds: snap.timestampMs),
      Duration(milliseconds: _dragEndMs.round()),
      widget.minLength,
    );
    widget.onTrimChanged(nextStart, widget.end);
  }

  void _onRightHandleStart(DragStartDetails _) {
    _dragStartMs = widget.start.inMilliseconds.toDouble();
    _dragEndMs = widget.end.inMilliseconds.toDouble();
    _dragDx = 0;
    _lastSnappedEndMs = null;
  }

  void _onRightHandleUpdate(DragUpdateDetails d, TimelineViewport vp) {
    if (!widget.enabled || vp.contentWidth <= 0) return;
    _dragDx += d.delta.dx;
    final deltaMs = _dragDx / vp.contentWidth * vp.totalMs;
    final rawMs = (_dragEndMs + deltaMs).round();
    final snap = snapTimestampToMarkers(
      candidateMs: rawMs,
      markers: widget.momentMarkers,
      viewport: vp,
      snapEnabled: widget.snapToMarkers,
    );
    if (snap.snapped != null) {
      if (_lastSnappedEndMs != snap.timestampMs) {
        _lastSnappedEndMs = snap.timestampMs;
        HapticFeedback.selectionClick();
      }
    } else {
      _lastSnappedEndMs = null;
    }
    final nextEnd = clampTrimEnd(
      Duration(milliseconds: snap.timestampMs),
      Duration(milliseconds: _dragStartMs.round()),
      widget.total,
      widget.minLength,
    );
    widget.onTrimChanged(widget.start, nextEnd);
  }

  void _onSelectedMarkerDragStart(int index) {
    if (index < 0 || index >= widget.momentMarkers.length) return;
    _markerDragStartMs = widget.momentMarkers[index].timestampMs.toDouble();
    _markerDragDx = 0;
    HapticFeedback.selectionClick();
  }

  void _onSelectedMarkerDragUpdate(
    int index,
    DragUpdateDetails d,
    TimelineViewport vp,
  ) {
    if (!widget.enabled || vp.contentWidth <= 0 || vp.totalMs <= 0) return;
    _markerDragDx += d.delta.dx;
    final deltaMs = _markerDragDx / vp.contentWidth * vp.totalMs;
    final nextMs = (_markerDragStartMs + deltaMs).round().clamp(0, vp.totalMs);
    widget.onMoveMarker?.call(index, nextMs);
  }

  void _onSelectedMarkerDragEnd(int index, TimelineViewport vp) {
    if (!widget.enabled || vp.contentWidth <= 0 || vp.totalMs <= 0) return;
    final deltaMs = _markerDragDx / vp.contentWidth * vp.totalMs;
    final nextMs = (_markerDragStartMs + deltaMs).round().clamp(0, vp.totalMs);
    widget.onMoveMarkerEnd?.call(index, nextMs);
  }

  void _nudgeStart(Duration step) {
    final next = clampTrimStart(
      widget.start + step,
      widget.end,
      widget.minLength,
    );
    widget.onTrimChanged(next, widget.end);
    widget.onTrimEnd();
  }

  void _nudgeEnd(Duration step) {
    final next = clampTrimEnd(
      widget.end + step,
      widget.start,
      widget.total,
      widget.minLength,
    );
    widget.onTrimChanged(widget.start, next);
    widget.onTrimEnd();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final totalMs = widget.total.inMilliseconds;

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth = (constraints.maxWidth - _kHandleWidth * 2).clamp(
          1.0,
          double.infinity,
        );
        _lastViewportWidth = viewportWidth;

        final vp = TimelineViewport(
          totalMs: totalMs,
          zoom: widget.zoom,
          viewportWidth: viewportWidth,
        );
        final innerWidth = vp.contentWidth + _kHandleWidth * 2;
        final leftX = vp.msToX(widget.start.inMilliseconds);
        final rightX = vp.msToX(widget.end.inMilliseconds);
        final isZoomed = vp.clampedZoom > 1.01;
        final hasWaveform = widget.waveform.isNotEmpty;
        final waveformLaneHeight = hasWaveform
            ? _kWaveformGap + _kWaveformHeight
            : 0.0;
        final totalHeight = _kRulerHeight + _kStripHeight + waveformLaneHeight;
        final selectedIdx =
            (widget.selectedMarkerIndex != null &&
                widget.selectedMarkerIndex! >= 0 &&
                widget.selectedMarkerIndex! < widget.momentMarkers.length)
            ? widget.selectedMarkerIndex!
            : null;

        return SizedBox(
          width: constraints.maxWidth,
          height: totalHeight,
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            physics: isZoomed
                ? const ClampingScrollPhysics()
                : const NeverScrollableScrollPhysics(),
            child: SizedBox(
              width: innerWidth,
              height: totalHeight,
              child: Stack(
                children: [
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Penggaris waktu: tap/drag selalu menggeser playhead.
                      GestureDetector(
                        key: const ValueKey('timeline_ruler'),
                        behavior: HitTestBehavior.opaque,
                        onTapDown: widget.enabled
                            ? (d) => _scrubAt(
                                d.localPosition.dx - _kHandleWidth,
                                vp,
                              )
                            : null,
                        onTapUp: widget.enabled
                            ? (_) => widget.onPlayheadEnd()
                            : null,
                        onHorizontalDragStart: widget.enabled
                            ? (d) {
                                _rulerDragging = true;
                                _scrubAt(
                                  d.localPosition.dx - _kHandleWidth,
                                  vp,
                                );
                              }
                            : null,
                        onHorizontalDragUpdate: widget.enabled
                            ? (d) => _scrubAt(
                                d.localPosition.dx - _kHandleWidth,
                                vp,
                              )
                            : null,
                        onHorizontalDragEnd: widget.enabled
                            ? (_) {
                                _rulerDragging = false;
                                widget.onPlayheadEnd();
                              }
                            : null,
                        onHorizontalDragCancel: widget.enabled
                            ? () {
                                if (!_rulerDragging) return;
                                _rulerDragging = false;
                                widget.onPlayheadEnd();
                              }
                            : null,
                        child: SizedBox(
                          width: innerWidth,
                          height: _kRulerHeight,
                          child: CustomPaint(
                            painter: _RulerPainter(
                              viewport: vp,
                              handlePadding: _kHandleWidth,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),

                      // Jalur filmstrip + trim handle + segmen sinematik + playhead.
                      SizedBox(
                        width: innerWidth,
                        height: _kStripHeight,
                        child: Stack(
                          fit: StackFit.expand,
                          clipBehavior: Clip.none,
                          children: [
                            // Area filmstrip.
                            Positioned(
                              left: _kHandleWidth,
                              width: vp.contentWidth,
                              top: _inset,
                              bottom: _inset,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTapUp: widget.enabled
                                    ? (d) {
                                        final hitIdx = _findNearestMarkerIndex(
                                          d.localPosition.dx,
                                          vp,
                                        );
                                        if (hitIdx != null &&
                                            widget.onSelectMarker != null) {
                                          final marker =
                                              widget.momentMarkers[hitIdx];
                                          widget.onSelectMarker!(hitIdx);
                                          widget.onPlayheadChanged(
                                            Duration(
                                              milliseconds: marker.timestampMs,
                                            ),
                                          );
                                          widget.onPlayheadEnd();
                                          return;
                                        }
                                        if (widget.selectedMarkerIndex !=
                                            null) {
                                          widget.onSelectMarker?.call(null);
                                        }
                                        _scrubAt(d.localPosition.dx, vp);
                                        widget.onPlayheadEnd();
                                      }
                                    : null,
                                onHorizontalDragStart:
                                    widget.enabled && !isZoomed
                                    ? (d) => _scrubAt(d.localPosition.dx, vp)
                                    : null,
                                onHorizontalDragUpdate:
                                    widget.enabled && !isZoomed
                                    ? (d) => _scrubAt(d.localPosition.dx, vp)
                                    : null,
                                onHorizontalDragEnd: widget.enabled && !isZoomed
                                    ? (_) => widget.onPlayheadEnd()
                                    : null,
                                onHorizontalDragCancel:
                                    widget.enabled && !isZoomed
                                    ? widget.onPlayheadEnd
                                    : null,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      ColoredBox(
                                        color: Colors.white.withValues(
                                          alpha: 0.12,
                                        ),
                                      ),
                                      _FilmstripRow(frames: widget.frames),
                                      // Penanda tipis segmen sinematik (Fase 6A).
                                      for (final seg
                                          in widget.cinematicSegments)
                                        if (seg.endMs > seg.startMs &&
                                            totalMs > 0)
                                          Positioned(
                                            left: vp.msToX(seg.startMs),
                                            width:
                                                (vp.msToX(seg.endMs) -
                                                        vp.msToX(seg.startMs))
                                                    .clamp(
                                                      2.0,
                                                      vp.contentWidth,
                                                    ),
                                            top: 0,
                                            height: 4,
                                            child: DecoratedBox(
                                              decoration: BoxDecoration(
                                                color: scheme.tertiary,
                                              ),
                                            ),
                                          ),
                                      // Redupkan bagian di luar rentang.
                                      Positioned(
                                        left: 0,
                                        width: leftX.clamp(
                                          0.0,
                                          vp.contentWidth,
                                        ),
                                        top: 0,
                                        bottom: 0,
                                        child: const ColoredBox(
                                          color: Color(0xA6000000),
                                        ),
                                      ),
                                      Positioned(
                                        left: rightX.clamp(
                                          0.0,
                                          vp.contentWidth,
                                        ),
                                        right: 0,
                                        top: 0,
                                        bottom: 0,
                                        child: const ColoredBox(
                                          color: Color(0xA6000000),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),

                            // Bingkai atas/bawah rentang terpilih.
                            Positioned(
                              left: _kHandleWidth + leftX,
                              width: (rightX - leftX).clamp(
                                0.0,
                                vp.contentWidth,
                              ),
                              top: 0,
                              bottom: 0,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    border: Border.symmetric(
                                      horizontal: BorderSide(
                                        color: widget.enabled
                                            ? scheme.primary
                                            : scheme.outline,
                                        width: _inset,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // Penanda momen (Beat amber / Scene cyan / Manual violet).
                            if (widget.momentMarkers.isNotEmpty)
                              Positioned(
                                left: _kHandleWidth,
                                width: vp.contentWidth,
                                top: 0,
                                bottom: 0,
                                child: IgnorePointer(
                                  child: CustomPaint(
                                    painter: _TimelineMarkersPainter(
                                      markers: widget.momentMarkers,
                                      selectedIndex: selectedIdx,
                                      viewport: vp,
                                      drawCap: true,
                                    ),
                                  ),
                                ),
                              ),

                            // Garis playhead putih.
                            ValueListenableBuilder<Duration?>(
                              valueListenable: widget.playhead,
                              builder: (context, at, _) {
                                if (at == null || totalMs <= 0) {
                                  return const Positioned(
                                    left: 0,
                                    top: 0,
                                    width: 0,
                                    height: 0,
                                    child: SizedBox.shrink(),
                                  );
                                }
                                final x =
                                    _kHandleWidth + vp.msToX(at.inMilliseconds);
                                return Positioned(
                                  left: x - 1.5,
                                  width: 3,
                                  top: -4,
                                  bottom: 0,
                                  child: IgnorePointer(
                                    child: Column(
                                      children: [
                                        Container(
                                          width: 8,
                                          height: 6,
                                          decoration: const BoxDecoration(
                                            color: Colors.white,
                                            borderRadius: BorderRadius.vertical(
                                              bottom: Radius.circular(3),
                                            ),
                                          ),
                                        ),
                                        Expanded(
                                          child: Container(
                                            width: 2,
                                            decoration: const BoxDecoration(
                                              color: Colors.white,
                                              boxShadow: [
                                                BoxShadow(
                                                  color: Color(0x99000000),
                                                  blurRadius: 2,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),

                            // Handle kiri (Awal) dengan area sentuh luas.
                            Positioned(
                              left:
                                  (leftX -
                                          (_kHandleHitWidth - _kHandleWidth) /
                                              2)
                                      .clamp(
                                        -(_kHandleHitWidth - _kHandleWidth) / 2,
                                        innerWidth - _kHandleHitWidth / 2,
                                      ),
                              width: _kHandleHitWidth,
                              top: 0,
                              bottom: 0,
                              child: GestureDetector(
                                key: const ValueKey('timeline_handle_start'),
                                behavior: HitTestBehavior.translucent,
                                onHorizontalDragStart: widget.enabled
                                    ? _onLeftHandleStart
                                    : null,
                                onHorizontalDragUpdate: widget.enabled
                                    ? (d) => _onLeftHandleUpdate(d, vp)
                                    : null,
                                onHorizontalDragEnd: widget.enabled
                                    ? (_) => widget.onTrimEnd()
                                    : null,
                                onHorizontalDragCancel: widget.enabled
                                    ? widget.onTrimEnd
                                    : null,
                                child: Center(
                                  child: SizedBox(
                                    width: _kHandleWidth,
                                    height: _kStripHeight,
                                    child: _HandleVisual(
                                      isLeft: true,
                                      enabled: widget.enabled,
                                      label: 'Awal klip',
                                      valueMs: widget.start.inMilliseconds,
                                      onIncrease: widget.enabled
                                          ? () => _nudgeStart(_semanticStep)
                                          : null,
                                      onDecrease: widget.enabled
                                          ? () => _nudgeStart(-_semanticStep)
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // Handle kanan (Akhir) dengan area sentuh luas.
                            Positioned(
                              left:
                                  (_kHandleWidth +
                                          rightX -
                                          (_kHandleHitWidth - _kHandleWidth) /
                                              2)
                                      .clamp(0.0, innerWidth - _kHandleWidth),
                              width: _kHandleHitWidth,
                              top: 0,
                              bottom: 0,
                              child: GestureDetector(
                                key: const ValueKey('timeline_handle_end'),
                                behavior: HitTestBehavior.translucent,
                                onHorizontalDragStart: widget.enabled
                                    ? _onRightHandleStart
                                    : null,
                                onHorizontalDragUpdate: widget.enabled
                                    ? (d) => _onRightHandleUpdate(d, vp)
                                    : null,
                                onHorizontalDragEnd: widget.enabled
                                    ? (_) => widget.onTrimEnd()
                                    : null,
                                onHorizontalDragCancel: widget.enabled
                                    ? widget.onTrimEnd
                                    : null,
                                child: Center(
                                  child: SizedBox(
                                    width: _kHandleWidth,
                                    height: _kStripHeight,
                                    child: _HandleVisual(
                                      isLeft: false,
                                      enabled: widget.enabled,
                                      label: 'Akhir klip',
                                      valueMs: widget.end.inMilliseconds,
                                      onIncrease: widget.enabled
                                          ? () => _nudgeEnd(_semanticStep)
                                          : null,
                                      onDecrease: widget.enabled
                                          ? () => _nudgeEnd(-_semanticStep)
                                          : null,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Jalur waveform amplitudo mini (terkunci 1:1 dengan filmstrip).
                      if (hasWaveform) ...[
                        const SizedBox(height: _kWaveformGap),
                        SizedBox(
                          width: innerWidth,
                          height: _kWaveformHeight,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Positioned(
                                left: _kHandleWidth,
                                width: vp.contentWidth,
                                top: 0,
                                bottom: 0,
                                child: IgnorePointer(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: ColoredBox(
                                      color: scheme.surfaceContainerHighest
                                          .withValues(alpha: 0.45),
                                      child: CustomPaint(
                                        painter: _WaveformPainter(
                                          waveform: widget.waveform,
                                          totalMs: totalMs,
                                          startMs: widget.start.inMilliseconds,
                                          endMs: widget.end.inMilliseconds,
                                          activeColor: scheme.primary
                                              .withValues(alpha: 0.88),
                                          inactiveColor: scheme.onSurfaceVariant
                                              .withValues(alpha: 0.30),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (widget.momentMarkers.isNotEmpty)
                                Positioned(
                                  left: _kHandleWidth,
                                  width: vp.contentWidth,
                                  top: 0,
                                  bottom: 0,
                                  child: IgnorePointer(
                                    child: CustomPaint(
                                      painter: _TimelineMarkersPainter(
                                        markers: widget.momentMarkers,
                                        selectedIndex: selectedIdx,
                                        viewport: vp,
                                        drawCap: false,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                  // Pin geser untuk marker terpilih (100% di dalam batas render box).
                  if (selectedIdx != null && widget.onMoveMarker != null)
                    Builder(
                      builder: (context) {
                        final marker = widget.momentMarkers[selectedIdx];
                        final mx = vp.msToX(marker.timestampMs);
                        final markerColor = _momentMarkerColor(marker.kind);
                        return Positioned(
                          left: (_kHandleWidth + mx - 20).clamp(
                            0.0,
                            (innerWidth - 40).clamp(0.0, innerWidth),
                          ),
                          width: 40,
                          top: (_kRulerHeight - 16).clamp(0.0, totalHeight),
                          height: 40,
                          child: GestureDetector(
                            key: const ValueKey('timeline_selected_marker_pin'),
                            behavior: HitTestBehavior.opaque,
                            onHorizontalDragStart: widget.enabled
                                ? (_) => _onSelectedMarkerDragStart(selectedIdx)
                                : null,
                            onHorizontalDragUpdate: widget.enabled
                                ? (d) => _onSelectedMarkerDragUpdate(
                                    selectedIdx,
                                    d,
                                    vp,
                                  )
                                : null,
                            onHorizontalDragEnd: widget.enabled
                                ? (_) =>
                                      _onSelectedMarkerDragEnd(selectedIdx, vp)
                                : null,
                            child: Semantics(
                              label:
                                  'Geser penanda ${formatMarkerKindLabel(marker.kind)} ${formatMarkerTimestamp(marker.timestampMs)}',
                              child: Center(
                                child: Container(
                                  width: 14,
                                  height: 14,
                                  decoration: BoxDecoration(
                                    color: markerColor,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white,
                                      width: 2,
                                    ),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x99000000),
                                        blurRadius: 3,
                                      ),
                                    ],
                                  ),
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
          ),
        );
      },
    );
  }
}

class _FilmstripRow extends StatelessWidget {
  const _FilmstripRow({required this.frames});

  final List<Uint8List> frames;

  @override
  Widget build(BuildContext context) {
    if (frames.isEmpty) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final bytes in frames)
          Expanded(
            child: Image.memory(
              bytes,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
      ],
    );
  }
}

class _HandleVisual extends StatelessWidget {
  const _HandleVisual({
    required this.isLeft,
    required this.enabled,
    required this.label,
    required this.valueMs,
    this.onIncrease,
    this.onDecrease,
  });

  final bool isLeft;
  final bool enabled;
  final String label;
  final int valueMs;
  final VoidCallback? onIncrease;
  final VoidCallback? onDecrease;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: label,
      value: formatRulerTime(valueMs),
      increasedValue: formatRulerTime(valueMs + 100),
      decreasedValue: formatRulerTime((valueMs - 100).clamp(0, valueMs)),
      onIncrease: onIncrease,
      onDecrease: onDecrease,
      textDirection: TextDirection.ltr,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: enabled ? scheme.primary : scheme.outline,
          borderRadius: BorderRadius.horizontal(
            left: isLeft ? const Radius.circular(8) : Radius.zero,
            right: isLeft ? Radius.zero : const Radius.circular(8),
          ),
        ),
        child: Center(
          child: Container(
            width: 3,
            height: 20,
            decoration: BoxDecoration(
              color: scheme.onPrimary,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  const _RulerPainter({
    required this.viewport,
    required this.handlePadding,
    required this.color,
  });

  final TimelineViewport viewport;
  final double handlePadding;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (viewport.totalMs <= 0 || viewport.contentWidth <= 0) return;

    final interval = viewport.tickIntervalMs();
    final tickPaint = Paint()
      ..color = color.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    final subTickPaint = Paint()
      ..color = color.withValues(alpha: 0.25)
      ..strokeWidth = 1;

    final style = TextStyle(
      color: color.withValues(alpha: 0.85),
      fontSize: 10,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    for (var ms = 0; ms <= viewport.totalMs; ms += interval) {
      final x = handlePadding + viewport.msToX(ms);
      canvas.drawLine(
        Offset(x, size.height - 8),
        Offset(x, size.height - 2),
        tickPaint,
      );

      final tp = TextPainter(
        text: TextSpan(text: formatRulerTime(ms), style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      final tx = (x - tp.width / 2).clamp(0.0, size.width - tp.width);
      tp.paint(canvas, Offset(tx, 2));

      final halfMs = ms + interval ~/ 2;
      if (halfMs < viewport.totalMs) {
        final hx = handlePadding + viewport.msToX(halfMs);
        canvas.drawLine(
          Offset(hx, size.height - 5),
          Offset(hx, size.height - 2),
          subTickPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RulerPainter oldDelegate) =>
      viewport.totalMs != oldDelegate.viewport.totalMs ||
      viewport.zoom != oldDelegate.viewport.zoom ||
      viewport.viewportWidth != oldDelegate.viewport.viewportWidth ||
      color != oldDelegate.color;
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter({
    required this.waveform,
    required this.totalMs,
    required this.startMs,
    required this.endMs,
    required this.activeColor,
    required this.inactiveColor,
  });

  final List<double> waveform;
  final int totalMs;
  final int startMs;
  final int endMs;
  final Color activeColor;
  final Color inactiveColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (waveform.isEmpty || size.width <= 0 || size.height <= 0) return;

    final activePaint = Paint()..color = activeColor;
    final inactivePaint = Paint()..color = inactiveColor;
    final count = waveform.length;
    final slotWidth = size.width / count;
    final barWidth = (slotWidth * 0.62).clamp(1.0, 3.0);
    final midY = size.height / 2;
    final maxHalfH = (size.height / 2) - 2.0;

    final activeStartX = totalMs > 0
        ? (startMs / totalMs).clamp(0.0, 1.0) * size.width
        : 0.0;
    final activeEndX = totalMs > 0
        ? (endMs / totalMs).clamp(0.0, 1.0) * size.width
        : size.width;

    for (var i = 0; i < count; i++) {
      final amp = waveform[i].clamp(0.0, 1.0);
      final cx = (i + 0.5) * slotWidth;
      final halfH = (amp * maxHalfH).clamp(1.2, maxHalfH);
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(cx, midY),
          width: barWidth,
          height: halfH * 2,
        ),
        const Radius.circular(1.2),
      );
      final inRange = cx >= activeStartX && cx <= activeEndX;
      canvas.drawRRect(rect, inRange ? activePaint : inactivePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) =>
      waveform != oldDelegate.waveform ||
      totalMs != oldDelegate.totalMs ||
      startMs != oldDelegate.startMs ||
      endMs != oldDelegate.endMs ||
      activeColor != oldDelegate.activeColor ||
      inactiveColor != oldDelegate.inactiveColor;
}

class _TimelineMarkersPainter extends CustomPainter {
  const _TimelineMarkersPainter({
    required this.markers,
    required this.selectedIndex,
    required this.viewport,
    required this.drawCap,
  });

  final List<MomentMarker> markers;
  final int? selectedIndex;
  final TimelineViewport viewport;
  final bool drawCap;

  @override
  void paint(Canvas canvas, Size size) {
    if (markers.isEmpty || viewport.totalMs <= 0 || size.width <= 0) return;

    for (var i = 0; i < markers.length; i++) {
      final m = markers[i];
      final x = viewport.msToX(m.timestampMs);
      final isSelected = i == selectedIndex;
      final color = _momentMarkerColor(m.kind);
      final linePaint = Paint()
        ..color = color.withValues(alpha: isSelected ? 1.0 : 0.85)
        ..strokeWidth = isSelected ? 2.4 : 1.5;

      canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);

      if (drawCap) {
        final capPaint = Paint()..color = color;
        if (m.kind == MomentKind.manual) {
          final path = Path()
            ..moveTo(x, 0)
            ..lineTo(x + 4.5, 4.5)
            ..lineTo(x, 9)
            ..lineTo(x - 4.5, 4.5)
            ..close();
          canvas.drawPath(path, capPaint);
        } else {
          canvas.drawCircle(Offset(x, 4), isSelected ? 4.0 : 2.8, capPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TimelineMarkersPainter oldDelegate) =>
      markers != oldDelegate.markers ||
      selectedIndex != oldDelegate.selectedIndex ||
      viewport.totalMs != oldDelegate.viewport.totalMs ||
      viewport.zoom != oldDelegate.viewport.zoom ||
      viewport.viewportWidth != oldDelegate.viewport.viewportWidth ||
      drawCap != oldDelegate.drawCap;
}
