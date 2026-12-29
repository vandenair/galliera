import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../editor/photo_advanced_models.dart';
import '../../../editor/photo_pixel_ops.dart';

/// Mode interaksi gestur aktif di atas kanvas foto (`F13c-tsf`).
enum AdvancedCanvasMode { none, mosaic, doodle, text }

/// Lapisan pratinjau komposit di atas foto yang sudah dipotong & diputar:
/// `Mosaik / Buramkan → Coretan → Teks / Label`, seluruhnya dalam koordinat
/// normalisasi `[0..1]` sehingga presisi 1:1 dengan hasil ekspor native.
class PhotoAdvancedOverlay extends StatefulWidget {
  const PhotoAdvancedOverlay({
    super.key,
    required this.mode,
    required this.photoChild,
    required this.mosaicStrokes,
    required this.doodleStrokes,
    required this.textLayers,
    required this.frame,
    required this.photoAspectRatio,
    required this.mosaicStyle,
    required this.mosaicShape,
    required this.mosaicRadiusNorm,
    required this.mosaicStrength,
    required this.doodleColorValue,
    required this.doodleWidthNorm,
    this.selectedTextId,
    required this.onMosaicCommit,
    required this.onDoodleCommit,
    required this.onSelectText,
    required this.onEditText,
    required this.onUpdateText,
    required this.onDeleteText,
  });

  final AdvancedCanvasMode mode;
  final Widget photoChild;
  final List<MosaicStroke> mosaicStrokes;
  final List<DoodleStroke> doodleStrokes;
  final List<PhotoTextLayer> textLayers;
  final PhotoFrameConfig frame;
  final double photoAspectRatio;

  final MosaicStyle mosaicStyle;
  final MosaicShape mosaicShape;
  final double mosaicRadiusNorm;
  final double mosaicStrength;

  final int doodleColorValue;
  final double doodleWidthNorm;

  final String? selectedTextId;
  final ValueChanged<MosaicStroke> onMosaicCommit;
  final ValueChanged<DoodleStroke> onDoodleCommit;
  final ValueChanged<String?> onSelectText;
  final ValueChanged<PhotoTextLayer> onEditText;
  final ValueChanged<PhotoTextLayer> onUpdateText;
  final ValueChanged<String> onDeleteText;

  @override
  State<PhotoAdvancedOverlay> createState() => _PhotoAdvancedOverlayState();
}

class _PhotoAdvancedOverlayState extends State<PhotoAdvancedOverlay> {
  List<Offset> _activePoints = const [];

  void _startStroke(Offset local, Size size) {
    final rect = Offset.zero & size;
    final norm = normalizeCanvasPoint(local, rect);
    setState(() => _activePoints = [norm]);
  }

  void _updateStroke(Offset local, Size size) {
    if (_activePoints.isEmpty) return;
    final rect = Offset.zero & size;
    final norm = normalizeCanvasPoint(local, rect);
    if (widget.mode == AdvancedCanvasMode.mosaic &&
        widget.mosaicShape == MosaicShape.rect) {
      setState(() => _activePoints = [_activePoints.first, norm]);
      return;
    }
    final last = _activePoints.last;
    if ((norm - last).distance < 0.004) return;
    setState(() => _activePoints = [..._activePoints, norm]);
  }

  void _endStroke() {
    if (_activePoints.isEmpty) return;
    final pts = List<Offset>.unmodifiable(_activePoints);
    setState(() => _activePoints = const []);
    if (widget.mode == AdvancedCanvasMode.mosaic) {
      widget.onMosaicCommit(
        MosaicStroke(
          style: widget.mosaicStyle,
          shape: widget.mosaicShape,
          points: pts,
          radiusNorm: widget.mosaicRadiusNorm,
          strength: widget.mosaicStrength,
        ),
      );
    } else if (widget.mode == AdvancedCanvasMode.doodle) {
      widget.onDoodleCommit(
        DoodleStroke(
          points: pts,
          colorValue: widget.doodleColorValue,
          widthNorm: widget.doodleWidthNorm,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ratio = widget.photoAspectRatio > 0 ? widget.photoAspectRatio : 1.0;
    final virtualPhotoSize = Size(ratio * 1000.0, 1000.0);
    final framed = computeFramedLayout(
      photoSize: virtualPhotoSize,
      frame: widget.frame,
    );

    final allMosaics = [
      ...widget.mosaicStrokes,
      if (widget.mode == AdvancedCanvasMode.mosaic && _activePoints.isNotEmpty)
        MosaicStroke(
          style: widget.mosaicStyle,
          shape: widget.mosaicShape,
          points: _activePoints,
          radiusNorm: widget.mosaicRadiusNorm,
          strength: widget.mosaicStrength,
        ),
    ];

    final allDoodles = [
      ...widget.doodleStrokes,
      if (widget.mode == AdvancedCanvasMode.doodle && _activePoints.isNotEmpty)
        DoodleStroke(
          points: _activePoints,
          colorValue: widget.doodleColorValue,
          widthNorm: widget.doodleWidthNorm,
        ),
    ];

    return LayoutBuilder(
      builder: (context, outerConstraints) {
        final maxW = outerConstraints.maxWidth;
        final maxH = outerConstraints.maxHeight;
        final canvasRatio = framed.canvasSize.width / framed.canvasSize.height;
        double cw = maxW;
        double ch = cw / canvasRatio;
        if (ch > maxH) {
          ch = maxH;
          cw = ch * canvasRatio;
        }
        final scale = cw / framed.canvasSize.width;
        final photoW = framed.photoRect.width * scale;
        final photoH = framed.photoRect.height * scale;
        final photoLeft = framed.photoRect.left * scale;
        final photoTop = framed.photoRect.top * scale;
        final photoSize = Size(photoW, photoH);

        final drawingActive =
            widget.mode == AdvancedCanvasMode.mosaic ||
            widget.mode == AdvancedCanvasMode.doodle;

        Widget photoStack = Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(child: widget.photoChild),
            // Lapisan Mosaik / Buramkan (sensor privasi).
            for (final stroke in allMosaics)
              Positioned.fill(
                child: IgnorePointer(
                  child: _MosaicPreviewLayer(stroke: stroke),
                ),
              ),
            // Lapisan Coretan (Bezier halus).
            if (allDoodles.isNotEmpty)
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(painter: _DoodlePainter(allDoodles)),
                ),
              ),
            // Lapisan Teks / Label (geser, cubit/putar, ketuk edit, hapus ×).
            for (final layer in widget.textLayers)
              _InteractiveTextItem(
                key: ValueKey(layer.id),
                layer: layer,
                photoSize: photoSize,
                interactive: widget.mode == AdvancedCanvasMode.text,
                selected:
                    widget.mode == AdvancedCanvasMode.text &&
                    widget.selectedTextId == layer.id,
                onSelect: () => widget.onSelectText(layer.id),
                onEdit: () => widget.onEditText(layer),
                onUpdate: widget.onUpdateText,
                onDelete: () => widget.onDeleteText(layer.id),
              ),
            if (drawingActive)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (d) => _startStroke(d.localPosition, photoSize),
                  onPanUpdate: (d) => _updateStroke(d.localPosition, photoSize),
                  onPanEnd: (_) => _endStroke(),
                  onPanCancel: _endStroke,
                  child: const SizedBox.expand(),
                ),
              )
            else if (widget.mode == AdvancedCanvasMode.text &&
                widget.selectedTextId != null)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => widget.onSelectText(null),
                  child: const SizedBox.expand(),
                ),
              ),
          ],
        );

        return Center(
          child: SizedBox(
            width: cw,
            height: ch,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: widget.frame.enabled
                    ? Color(widget.frame.colorValue)
                    : Colors.transparent,
              ),
              child: Stack(
                children: [
                  Positioned(
                    left: photoLeft,
                    top: photoTop,
                    width: photoW,
                    height: photoH,
                    child: ClipRect(child: photoStack),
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

class _MosaicPreviewLayer extends StatelessWidget {
  const _MosaicPreviewLayer({required this.stroke});

  final MosaicStroke stroke;

  @override
  Widget build(BuildContext context) {
    final sigma = 3.0 + stroke.strength * 14.0;
    return ClipPath(
      clipper: _MosaicClipper(stroke),
      child: Stack(
        fit: StackFit.expand,
        children: [
          BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: const SizedBox.expand(),
          ),
          if (stroke.style == MosaicStyle.pixelate)
            CustomPaint(painter: _PixelGridOverlayPainter(stroke)),
        ],
      ),
    );
  }
}

class _MosaicClipper extends CustomClipper<Path> {
  const _MosaicClipper(this.stroke);

  final MosaicStroke stroke;

  @override
  Path getClip(Size size) {
    final path = Path();
    if (stroke.points.isEmpty) return path;
    final rect = Offset.zero & size;
    if (stroke.shape == MosaicShape.rect && stroke.points.length >= 2) {
      final p0 = denormalizeCanvasPoint(stroke.points.first, rect);
      final p1 = denormalizeCanvasPoint(stroke.points.last, rect);
      path.addRect(
        Rect.fromLTRB(
          math.min(p0.dx, p1.dx),
          math.min(p0.dy, p1.dy),
          math.max(p0.dx, p1.dx),
          math.max(p0.dy, p1.dy),
        ),
      );
      return path;
    }
    final r = math.max(
      6.0,
      stroke.radiusNorm * math.min(size.width, size.height),
    );
    for (final np in stroke.points) {
      final p = denormalizeCanvasPoint(np, rect);
      path.addOval(Rect.fromCircle(center: p, radius: r));
    }
    return path;
  }

  @override
  bool shouldReclip(covariant _MosaicClipper oldClipper) =>
      oldClipper.stroke != stroke;
}

class _PixelGridOverlayPainter extends CustomPainter {
  const _PixelGridOverlayPainter(this.stroke);

  final MosaicStroke stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = math.max(
      6.0,
      math.min(size.width, size.height) * (0.012 + stroke.strength * 0.032),
    );
    final lightPaint = Paint()..color = Colors.white.withValues(alpha: 0.14);
    final darkPaint = Paint()..color = Colors.black.withValues(alpha: 0.14);
    final cols = (size.width / cell).ceil();
    final rows = (size.height / cell).ceil();
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < cols; x++) {
        canvas.drawRect(
          Rect.fromLTWH(x * cell, y * cell, cell, cell),
          (x + y).isEven ? lightPaint : darkPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PixelGridOverlayPainter oldDelegate) =>
      oldDelegate.stroke.strength != stroke.strength;
}

class _DoodlePainter extends CustomPainter {
  const _DoodlePainter(this.strokes);

  final List<DoodleStroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final minDim = math.min(size.width, size.height);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      paint
        ..color = Color(s.colorValue)
        ..strokeWidth = math.max(2.0, s.widthNorm * minDim);
      if (s.points.length == 1) {
        final p = denormalizeCanvasPoint(s.points.first, rect);
        canvas.drawCircle(
          p,
          paint.strokeWidth / 2,
          Paint()..color = Color(s.colorValue),
        );
        continue;
      }
      final path = Path();
      final p0 = denormalizeCanvasPoint(s.points.first, rect);
      path.moveTo(p0.dx, p0.dy);
      for (var i = 1; i < s.points.length - 1; i++) {
        final pi = denormalizeCanvasPoint(s.points[i], rect);
        final pNext = denormalizeCanvasPoint(s.points[i + 1], rect);
        final mid = Offset((pi.dx + pNext.dx) / 2, (pi.dy + pNext.dy) / 2);
        path.quadraticBezierTo(pi.dx, pi.dy, mid.dx, mid.dy);
      }
      final last = denormalizeCanvasPoint(s.points.last, rect);
      path.lineTo(last.dx, last.dy);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DoodlePainter oldDelegate) =>
      oldDelegate.strokes != strokes;
}

class _InteractiveTextItem extends StatefulWidget {
  const _InteractiveTextItem({
    super.key,
    required this.layer,
    required this.photoSize,
    required this.interactive,
    required this.selected,
    required this.onSelect,
    required this.onEdit,
    required this.onUpdate,
    required this.onDelete,
  });

  final PhotoTextLayer layer;
  final Size photoSize;
  final bool interactive;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onEdit;
  final ValueChanged<PhotoTextLayer> onUpdate;
  final VoidCallback onDelete;

  @override
  State<_InteractiveTextItem> createState() => _InteractiveTextItemState();
}

class _InteractiveTextItemState extends State<_InteractiveTextItem> {
  double _startScale = 1.0;
  double _startRotation = 0.0;
  Offset _startPosition = const Offset(0.5, 0.5);
  Offset _startFocal = Offset.zero;

  @override
  Widget build(BuildContext context) {
    final l = widget.layer;
    final minDim = math.min(widget.photoSize.width, widget.photoSize.height);
    final fontSize = (minDim * 0.055 * l.scale).clamp(11.0, 96.0);
    final cx = l.position.dx * widget.photoSize.width;
    final cy = l.position.dy * widget.photoSize.height;

    final badgeBg = switch (l.badgeStyle) {
      TextBadgeStyle.none => null,
      TextBadgeStyle.darkPill => const Color(0xD2121212),
      TextBadgeStyle.lightPill => const Color(0xE8F8F8F8),
    };

    Widget label = Container(
      padding: badgeBg == null
          ? const EdgeInsets.all(4)
          : EdgeInsets.symmetric(
              horizontal: fontSize * 0.52,
              vertical: fontSize * 0.28,
            ),
      decoration: BoxDecoration(
        color: badgeBg,
        borderRadius: BorderRadius.circular(fontSize * 0.45),
        border: widget.selected
            ? Border.all(color: Colors.white, width: 1.5)
            : null,
      ),
      child: Text(
        l.text,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: Color(l.colorValue),
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          shadows: badgeBg == null
              ? const [Shadow(color: Color(0xAA000000), blurRadius: 4)]
              : null,
        ),
      ),
    );

    if (widget.selected) {
      label = Stack(
        clipBehavior: Clip.none,
        children: [
          label,
          Positioned(
            right: -14,
            top: -14,
            child: GestureDetector(
              onTap: widget.onDelete,
              child: Semantics(
                button: true,
                label: 'Hapus teks ${l.text}',
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: const BoxDecoration(
                    color: Colors.black87,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Symbols.close_rounded,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    final positioned = Positioned(
      left: cx,
      top: cy,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: Transform.rotate(
          angle: l.rotation,
          child: widget.interactive
              ? GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (widget.selected) {
                      widget.onEdit();
                    } else {
                      widget.onSelect();
                    }
                  },
                  onScaleStart: (d) {
                    widget.onSelect();
                    _startScale = l.scale;
                    _startRotation = l.rotation;
                    _startPosition = l.position;
                    _startFocal = d.focalPoint;
                  },
                  onScaleUpdate: (d) {
                    final delta = d.focalPoint - _startFocal;
                    final nx =
                        (_startPosition.dx +
                                delta.dx /
                                    math.max(1.0, widget.photoSize.width))
                            .clamp(0.0, 1.0);
                    final ny =
                        (_startPosition.dy +
                                delta.dy /
                                    math.max(1.0, widget.photoSize.height))
                            .clamp(0.0, 1.0);
                    widget.onUpdate(
                      l.copyWith(
                        position: Offset(nx, ny),
                        scale: _startScale * d.scale,
                        rotation: _startRotation + d.rotation,
                      ),
                    );
                  },
                  child: label,
                )
              : IgnorePointer(child: label),
        ),
      ),
    );
    return positioned;
  }
}
