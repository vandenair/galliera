import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../editor/color_matrix.dart';
import '../../editor/photo_edit_state.dart';

/// Foto setelah putar 90° → flip → luruskan (diperbesar menutup bingkai),
/// seukuran bingkai × [scale] piksel layar. Urutan sama dengan render
/// native (`PhotoRenderHandler.transform`). [matrix] = filter warna (hanya
/// foto, bukan overlay).
class GeometryFrame extends StatelessWidget {
  const GeometryFrame({
    super.key,
    required this.image,
    required this.base,
    required this.geometry,
    required this.scale,
    this.matrix,
    this.imageOverride,
  });

  final ImageProvider image;

  /// Ukuran foto tegak (piksel).
  final Size base;
  final PhotoGeometry geometry;
  final double scale;
  final List<double>? matrix;
  final Widget? imageOverride;

  @override
  Widget build(BuildContext context) {
    final frame = geometry.frameOf(base);
    final cover = PhotoGeometry.coverScale(frame, geometry.angle);
    Widget photo =
        imageOverride ??
        Image(
          image: image,
          fit: BoxFit.fill,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
        );
    final m = matrix;
    if (m != null && !ColorMatrixMath.isIdentity(m)) {
      photo = ColorFiltered(colorFilter: ColorFilter.matrix(m), child: photo);
    }
    return SizedBox(
      width: frame.width * scale,
      height: frame.height * scale,
      child: ClipRect(
        child: OverflowBox(
          maxWidth: double.infinity,
          maxHeight: double.infinity,
          child: Transform(
            alignment: Alignment.center,
            transform: Matrix4.rotationZ(geometry.angle * math.pi / 180)
              ..scaleByDouble(cover, cover, 1, 1),
            child: Transform.flip(
              flipX: geometry.flipH,
              child: RotatedBox(
                quarterTurns: geometry.quarterTurns,
                child: SizedBox(
                  width: base.width * scale,
                  height: base.height * scale,
                  child: photo,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hasil akhir (bagian yang dipotong) sebesar mungkin di dalam kotak.
class CroppedPhoto extends StatelessWidget {
  const CroppedPhoto({
    super.key,
    required this.image,
    required this.base,
    required this.geometry,
    this.matrix,
    this.imageOverride,
  });

  final ImageProvider image;
  final Size base;
  final PhotoGeometry geometry;
  final List<double>? matrix;
  final Widget? imageOverride;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final frame = geometry.frameOf(base);
        final c = geometry.crop;
        final cropW = c.width * frame.width;
        final cropH = c.height * frame.height;
        final k = math.min(box.maxWidth / cropW, box.maxHeight / cropH);
        return Center(
          child: SizedBox(
            width: cropW * k,
            height: cropH * k,
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned(
                  left: -c.left * frame.width * k,
                  top: -c.top * frame.height * k,
                  width: frame.width * k,
                  height: frame.height * k,
                  child: GeometryFrame(
                    image: image,
                    base: base,
                    geometry: geometry,
                    scale: k,
                    matrix: matrix,
                    imageOverride: imageOverride,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

enum _Drag {
  move,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
  left,
  top,
  right,
  bottom,
}

/// Tab Potong & Putar: seluruh bingkai + kotak potong (geser isi = pindah,
/// geser sudut = ubah ukuran, sisi hanya saat rasio bebas). Rasio terkunci
/// dijaga saat sudut digeser.
class CropEditor extends StatefulWidget {
  const CropEditor({
    super.key,
    required this.image,
    required this.base,
    required this.geometry,
    required this.onChanged,
    required this.onChangeEnd,
    this.matrix,
  });

  final ImageProvider image;
  final Size base;
  final PhotoGeometry geometry;
  final List<double>? matrix;
  final ValueChanged<PhotoGeometry> onChanged;
  final ValueChanged<PhotoGeometry> onChangeEnd;

  @override
  State<CropEditor> createState() => _CropEditorState();
}

class _CropEditorState extends State<CropEditor> {
  /// Jarak sentuh sudut/sisi (dp).
  static const _slop = 28.0;

  /// Ukuran minimum kotak (bagian bingkai).
  static const _minSize = 0.08;

  _Drag? _drag;
  Rect _start = Rect.zero;
  Offset _delta = Offset.zero;
  Size _display = Size.zero;

  PhotoGeometry get _g => widget.geometry;

  /// Rasio kotak dalam satuan 0..1 bingkai; null = bebas.
  double? get _normRatio {
    final frame = _g.frameOf(widget.base);
    final px = _g.ratio.pixelRatio(frame);
    return px == null ? null : px * frame.height / frame.width;
  }

  _Drag? _hit(Offset p) {
    final c = _g.crop;
    final r = Rect.fromLTRB(
      c.left * _display.width,
      c.top * _display.height,
      c.right * _display.width,
      c.bottom * _display.height,
    );
    bool near(Offset a) => (a - p).distance <= _slop;
    if (near(r.topLeft)) return _Drag.topLeft;
    if (near(r.topRight)) return _Drag.topRight;
    if (near(r.bottomLeft)) return _Drag.bottomLeft;
    if (near(r.bottomRight)) return _Drag.bottomRight;
    if (_normRatio == null) {
      final inX = p.dx > r.left && p.dx < r.right;
      final inY = p.dy > r.top && p.dy < r.bottom;
      if (inY && (p.dx - r.left).abs() <= _slop) return _Drag.left;
      if (inY && (p.dx - r.right).abs() <= _slop) return _Drag.right;
      if (inX && (p.dy - r.top).abs() <= _slop) return _Drag.top;
      if (inX && (p.dy - r.bottom).abs() <= _slop) return _Drag.bottom;
    }
    if (r.contains(p)) return _Drag.move;
    return null;
  }

  void _onStart(DragStartDetails d) {
    _drag = _hit(d.localPosition);
    _start = _g.crop;
    _delta = Offset.zero;
  }

  void _onUpdate(DragUpdateDetails d) {
    final drag = _drag;
    if (drag == null || _display.isEmpty) return;
    _delta += Offset(d.delta.dx / _display.width, d.delta.dy / _display.height);
    final next = _apply(drag, _start, _delta);
    if (next != _g.crop) widget.onChanged(_g.copyWith(crop: next));
  }

  void _onEnd() {
    if (_drag == null) return;
    _drag = null;
    widget.onChangeEnd(_g);
  }

  Rect _apply(_Drag drag, Rect s, Offset d) {
    double clamp(double v, double lo, double hi) => v.clamp(lo, hi).toDouble();
    switch (drag) {
      case _Drag.move:
        final dx = clamp(d.dx, -s.left, 1 - s.right);
        final dy = clamp(d.dy, -s.top, 1 - s.bottom);
        return s.shift(Offset(dx, dy));
      case _Drag.left:
        return Rect.fromLTRB(
          clamp(s.left + d.dx, 0, s.right - _minSize),
          s.top,
          s.right,
          s.bottom,
        );
      case _Drag.right:
        return Rect.fromLTRB(
          s.left,
          s.top,
          clamp(s.right + d.dx, s.left + _minSize, 1),
          s.bottom,
        );
      case _Drag.top:
        return Rect.fromLTRB(
          s.left,
          clamp(s.top + d.dy, 0, s.bottom - _minSize),
          s.right,
          s.bottom,
        );
      case _Drag.bottom:
        return Rect.fromLTRB(
          s.left,
          s.top,
          s.right,
          clamp(s.bottom + d.dy, s.top + _minSize, 1),
        );
      case _Drag.topLeft:
      case _Drag.topRight:
      case _Drag.bottomLeft:
      case _Drag.bottomRight:
        return _corner(drag, s, d);
    }
  }

  /// Sudut digeser; sudut seberang jadi jangkar. Rasio terkunci dijaga.
  Rect _corner(_Drag drag, Rect s, Offset d) {
    final right = drag == _Drag.topRight || drag == _Drag.bottomRight;
    final down = drag == _Drag.bottomLeft || drag == _Drag.bottomRight;
    final ax = right ? s.left : s.right;
    final ay = down ? s.top : s.bottom;
    final px = (right ? s.right : s.left) + d.dx;
    final py = (down ? s.bottom : s.top) + d.dy;
    // Ruang tersedia dari jangkar ke tepi bingkai.
    final maxW = right ? 1 - ax : ax;
    final maxH = down ? 1 - ay : ay;
    var w = ((right ? px - ax : ax - px)).clamp(_minSize, maxW).toDouble();
    var h = ((down ? py - ay : ay - py)).clamp(_minSize, maxH).toDouble();
    final ratio = _normRatio;
    if (ratio != null) {
      // Ukuran mengikuti sumbu yang digeser lebih jauh, dibatasi bingkai.
      w = math.max(w, h * ratio);
      w = math.min(w, math.min(maxW, maxH * ratio));
      w = math.max(w, _minSize * math.max(1, ratio));
      h = w / ratio;
    }
    final left = right ? ax : ax - w;
    final top = down ? ay : ay - h;
    return Rect.fromLTWH(left, top, w, h);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final frame = _g.frameOf(widget.base);
        // Ruang untuk sudut kotak di tepi bingkai.
        const pad = 16.0;
        final k = math.min(
          (box.maxWidth - pad * 2) / frame.width,
          (box.maxHeight - pad * 2) / frame.height,
        );
        _display = Size(frame.width * k, frame.height * k);
        return Center(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: _onStart,
            onPanUpdate: _onUpdate,
            onPanEnd: (_) => _onEnd(),
            onPanCancel: _onEnd,
            child: SizedBox(
              width: _display.width,
              height: _display.height,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  GeometryFrame(
                    image: widget.image,
                    base: widget.base,
                    geometry: _g,
                    scale: k,
                    matrix: widget.matrix,
                  ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _CropOverlayPainter(
                          crop: _g.crop,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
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

/// Area di luar kotak diredupkan, garis bantu sepertiga, sudut tebal.
class _CropOverlayPainter extends CustomPainter {
  _CropOverlayPainter({required this.crop, required this.color});

  final Rect crop;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTRB(
      crop.left * size.width,
      crop.top * size.height,
      crop.right * size.width,
      crop.bottom * size.height,
    );
    final full = Offset.zero & size;
    final scrimPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(full)
      ..addRect(r);
    canvas.drawPath(scrimPath, Paint()..color = const Color(0x99000000));
    final thin = Paint()
      ..color = const Color(0x80FFFFFF)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = r.left + r.width * i / 3;
      final y = r.top + r.height * i / 3;
      canvas.drawLine(Offset(x, r.top), Offset(x, r.bottom), thin);
      canvas.drawLine(Offset(r.left, y), Offset(r.right, y), thin);
    }
    canvas.drawRect(
      r,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    final corner = Paint()
      ..color = Colors.white
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const len = 18.0;
    for (final (p, dx, dy) in [
      (r.topLeft, 1.0, 1.0),
      (r.topRight, -1.0, 1.0),
      (r.bottomLeft, 1.0, -1.0),
      (r.bottomRight, -1.0, -1.0),
    ]) {
      canvas.drawLine(p, p + Offset(len * dx, 0), corner);
      canvas.drawLine(p, p + Offset(0, len * dy), corner);
    }
  }

  @override
  bool shouldRepaint(_CropOverlayPainter old) =>
      old.crop != crop || old.color != color;
}

/// Haptic saat slider luruskan melewati / berhenti di 0°.
void straightenHaptic(double previous, double next) {
  if (next == 0 && previous != 0 || previous.sign * next.sign < 0) {
    HapticFeedback.selectionClick();
  }
}
