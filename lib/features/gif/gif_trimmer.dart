import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Format waktu GIF: `mm:ss.d` (presisi 0,1 detik).
String formatGifTime(Duration d) {
  final tenths = (d.inMilliseconds / 100).round();
  final minutes = tenths ~/ 600;
  final seconds = (tenths % 600) ~/ 10;
  final fraction = tenths % 10;
  return '${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}.$fraction';
}

/// Format durasi pendek gaya Indonesia: `5,5 dtk`.
String formatGifLength(Duration d) =>
    '${(d.inMilliseconds / 1000).toStringAsFixed(1).replaceAll('.', ',')} dtk';

/// Trimmer rentang GIF.
///
/// Trek mewakili jendela `[windowStart, windowEnd]` (maks 6 detik di
/// sekitar posisi video), berisi strip frame ([strip]); bagian di luar
/// rentang diredupkan.
///
/// Geser handle kiri/kanan untuk mengubah batas; geser bagian tengah untuk
/// memindahkan seluruh rentang. [playhead] = posisi frame preview.
class GifTrimmer extends StatefulWidget {
  const GifTrimmer({
    super.key,
    required this.windowStart,
    required this.windowEnd,
    required this.start,
    required this.end,
    required this.minLength,
    required this.maxLength,
    required this.onChanged,
    this.onChangeEnd,
    this.enabled = true,
    this.strip,
    this.playhead,
  });

  /// Isi trek (strip frame video), memenuhi lebar jendela.
  final Widget? strip;

  /// Waktu frame preview yang sedang tampil (garis tipis di trek).
  final ValueListenable<Duration?>? playhead;

  final Duration windowStart;
  final Duration windowEnd;
  final Duration start;
  final Duration end;
  final Duration minLength;
  final Duration maxLength;
  final void Function(Duration start, Duration end) onChanged;
  final VoidCallback? onChangeEnd;
  final bool enabled;

  @override
  State<GifTrimmer> createState() => _GifTrimmerState();
}

enum _DragTarget { left, right, body }

class _GifTrimmerState extends State<GifTrimmer> {
  static const _height = 60.0;

  /// Jarak strip frame dari tepi atas/bawah (bingkai rentang).
  static const _inset = 3.0;
  static const _handleWidth = 18.0;

  /// Setengah target sentuh minimum 48dp di sekitar handle.
  static const _touchSlop = 24.0;

  static const _semanticStep = Duration(milliseconds: 100);

  _DragTarget? _target;

  // Posisi (ms) saat drag dimulai + akumulasi geseran, agar tidak ada
  // galat pembulatan dari delta per event.
  double _dragStartMs = 0;
  double _dragEndMs = 0;
  double _dragDx = 0;

  double get _windowMs =>
      (widget.windowEnd - widget.windowStart).inMilliseconds.toDouble();

  double _toX(Duration t, double trackWidth) {
    if (_windowMs <= 0) return 0;
    return (t - widget.windowStart).inMilliseconds / _windowMs * trackWidth;
  }

  void _onDragStart(DragStartDetails details, double trackWidth) {
    final dx = details.localPosition.dx - _handleWidth;
    final left = _toX(widget.start, trackWidth);
    final right = _toX(widget.end, trackWidth);

    final dLeft = (dx - left).abs();
    final dRight = (dx - right).abs();
    if (dLeft <= _touchSlop || dRight <= _touchSlop) {
      _target = dLeft <= dRight ? _DragTarget.left : _DragTarget.right;
    } else if (dx > left && dx < right) {
      _target = _DragTarget.body;
    } else {
      _target = dLeft < dRight ? _DragTarget.left : _DragTarget.right;
    }

    _dragStartMs = widget.start.inMilliseconds.toDouble();
    _dragEndMs = widget.end.inMilliseconds.toDouble();
    _dragDx = 0;
  }

  void _onDragUpdate(DragUpdateDetails details, double trackWidth) {
    if (_target == null || trackWidth <= 0) return;
    _dragDx += details.delta.dx;
    final deltaMs = _dragDx / trackWidth * _windowMs;
    _apply(_target!, _dragStartMs, _dragEndMs, deltaMs);
  }

  void _onDragEnd() {
    if (_target == null) return;
    _target = null;
    widget.onChangeEnd?.call();
  }

  /// Terapkan geseran [deltaMs] ke [target] dengan semua batasan.
  void _apply(
    _DragTarget target,
    double startMs,
    double endMs,
    double deltaMs,
  ) {
    final wStart = widget.windowStart.inMilliseconds.toDouble();
    final wEnd = widget.windowEnd.inMilliseconds.toDouble();
    final minLen = widget.minLength.inMilliseconds.toDouble();
    final maxLen = widget.maxLength.inMilliseconds.toDouble();

    var s = startMs;
    var e = endMs;
    switch (target) {
      case _DragTarget.left:
        final lower = (e - maxLen).clamp(wStart, wEnd);
        final upper = (e - minLen).clamp(wStart, wEnd);
        s = (startMs + deltaMs).clamp(lower, upper);
      case _DragTarget.right:
        final lower = (s + minLen).clamp(wStart, wEnd);
        final upper = (s + maxLen).clamp(wStart, wEnd);
        e = (endMs + deltaMs).clamp(lower, upper);
      case _DragTarget.body:
        final len = endMs - startMs;
        s = (startMs + deltaMs).clamp(wStart, wEnd - len);
        e = s + len;
    }

    widget.onChanged(
      Duration(milliseconds: s.round()),
      Duration(milliseconds: e.round()),
    );
  }

  void _nudge(_DragTarget target, Duration step) {
    _apply(
      target,
      widget.start.inMilliseconds.toDouble(),
      widget.end.inMilliseconds.toDouble(),
      step.inMilliseconds.toDouble(),
    );
    widget.onChangeEnd?.call();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        final trackWidth = constraints.maxWidth - _handleWidth * 2;
        final left = _toX(widget.start, trackWidth);
        final right = _toX(widget.end, trackWidth);

        // Lebar penuh eksplisit: Column induk memberi batas longgar.
        return SizedBox(
          width: constraints.maxWidth,
          height: _height,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: widget.enabled
                ? (d) => _onDragStart(d, trackWidth)
                : null,
            onHorizontalDragUpdate: widget.enabled
                ? (d) => _onDragUpdate(d, trackWidth)
                : null,
            onHorizontalDragEnd: widget.enabled ? (_) => _onDragEnd() : null,
            onHorizontalDragCancel: widget.enabled ? _onDragEnd : null,
            child: Stack(
              // Selalu selebar trimmer, apa pun anaknya.
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                // Trek jendela + strip frame.
                Positioned(
                  left: _handleWidth,
                  right: _handleWidth,
                  top: _inset,
                  bottom: _inset,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: Colors.white.withValues(alpha: 0.12)),
                        ?widget.strip,
                        // Redupkan bagian di luar rentang.
                        Positioned(
                          left: 0,
                          width: left.clamp(0.0, trackWidth),
                          top: 0,
                          bottom: 0,
                          child: const ColoredBox(color: Color(0xA6000000)),
                        ),
                        Positioned(
                          left: right.clamp(0.0, trackWidth),
                          right: 0,
                          top: 0,
                          bottom: 0,
                          child: const ColoredBox(color: Color(0xA6000000)),
                        ),
                      ],
                    ),
                  ),
                ),
                // Bingkai rentang terpilih.
                Positioned(
                  left: _handleWidth + left,
                  width: (right - left).clamp(0.0, trackWidth),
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
                // Posisi frame preview.
                if (widget.playhead != null)
                  ValueListenableBuilder<Duration?>(
                    valueListenable: widget.playhead!,
                    builder: (context, at, _) {
                      if (at == null || at < widget.start || at > widget.end) {
                        // Wajib tetap Positioned: anak non-Positioned
                        // berukuran 0 membuat Stack menyusut ke lebar 0
                        // (trimmer melompat ke tengah layar).
                        return const Positioned(
                          left: 0,
                          top: 0,
                          width: 0,
                          height: 0,
                          child: SizedBox.shrink(),
                        );
                      }
                      return Positioned(
                        left: _handleWidth + _toX(at, trackWidth) - 1,
                        width: 2,
                        top: _inset,
                        bottom: _inset,
                        child: const IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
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
                      );
                    },
                  ),
                Positioned(
                  left: left,
                  width: _handleWidth,
                  top: 0,
                  bottom: 0,
                  child: _handle(
                    context,
                    target: _DragTarget.left,
                    label: 'Awal GIF',
                    value: widget.start,
                  ),
                ),
                Positioned(
                  left: _handleWidth + right,
                  width: _handleWidth,
                  top: 0,
                  bottom: 0,
                  child: _handle(
                    context,
                    target: _DragTarget.right,
                    label: 'Akhir GIF',
                    value: widget.end,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _handle(
    BuildContext context, {
    required _DragTarget target,
    required String label,
    required Duration value,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isLeft = target == _DragTarget.left;

    return Semantics(
      label: label,
      value: formatGifTime(value),
      increasedValue: formatGifTime(value + _semanticStep),
      decreasedValue: formatGifTime(value - _semanticStep),
      onIncrease: widget.enabled ? () => _nudge(target, _semanticStep) : null,
      onDecrease: widget.enabled ? () => _nudge(target, -_semanticStep) : null,
      textDirection: TextDirection.ltr,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: widget.enabled ? scheme.primary : scheme.outline,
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
