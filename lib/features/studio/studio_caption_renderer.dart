import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'studio_project_models.dart';

/// Ukuran font proporsional terhadap sisi pendek kanvas (`Presentation.createForShortSide`),
/// dipakai bersama oleh pratinjau Flutter & rasterisasi ekspor PNG.
double studioCaptionFontSize(double shortSide, double sizeScale) => math.max(
  14.0,
  shortSide *
      0.048 *
      sizeScale.clamp(kStudioMinCaptionScale, kStudioMaxCaptionScale),
);

/// Gaya teks bersama agar tampilan pratinjau & ekspor konsisten.
TextStyle studioCaptionTextStyle({
  required double shortSide,
  required StudioCaptionItem caption,
}) {
  final fontSize = studioCaptionFontSize(shortSide, caption.sizeScale);
  return TextStyle(
    fontFamily: 'PlusJakartaSans',
    fontSize: fontSize,
    fontWeight: FontWeight.w700,
    color: Color(caption.colorValue),
    height: 1.22,
    shadows: caption.bgStyle == StudioCaptionBgStyle.none
        ? [
            Shadow(
              offset: Offset(0, fontSize * 0.05),
              blurRadius: fontSize * 0.16,
              color: const Color(0xBB000000),
            ),
          ]
        : null,
  );
}

/// Warna latar pill untuk gaya caption tertentu (`null` jika tanpa latar).
Color? studioCaptionBgColor(StudioCaptionBgStyle style) => switch (style) {
  StudioCaptionBgStyle.none => null,
  StudioCaptionBgStyle.darkPill => const Color(0xD2121212),
  StudioCaptionBgStyle.lightPill => const Color(0xE8F8F8F8),
};

/// Hasil rasterisasi satu item caption menjadi PNG transparan siap *overlay*
/// di FFmpegKit (`F13e-3-tsf`).
@immutable
class StudioRenderedCaption {
  const StudioRenderedCaption({
    required this.path,
    required this.startMs,
    required this.endMs,
    required this.xPx,
    required this.yPx,
  });

  final String path;
  final int startMs;
  final int endMs;
  final int xPx;
  final int yPx;
}

/// Render [caption] menjadi PNG transparan pada ukuran kanvas ekspor
/// `[canvasWidth × canvasHeight]` memakai koordinat normalisasi `[0..1]`.
Future<StudioRenderedCaption?> renderStudioCaptionPng({
  required StudioCaptionItem caption,
  required int canvasWidth,
  required int canvasHeight,
  required int projectDurationMs,
  required String outputPath,
}) async {
  final trimmed = caption.text.trim();
  if (trimmed.isEmpty ||
      canvasWidth <= 0 ||
      canvasHeight <= 0 ||
      projectDurationMs <= 0) {
    return null;
  }

  final safe = caption.clampedToProject(projectDurationMs);
  if (safe.durationMs <= 0) return null;

  final shortSide = math.min(canvasWidth, canvasHeight).toDouble();
  final fontSize = studioCaptionFontSize(shortSide, safe.sizeScale);
  final style = studioCaptionTextStyle(shortSide: shortSide, caption: safe);
  final bgColor = studioCaptionBgColor(safe.bgStyle);

  final padX = bgColor == null ? fontSize * 0.25 : fontSize * 0.52;
  final padY = bgColor == null ? fontSize * 0.22 : fontSize * 0.28;
  final maxTextWidth = math.max(40.0, canvasWidth * 0.88 - padX * 2);

  final painter = TextPainter(
    text: TextSpan(text: trimmed, style: style),
    textAlign: TextAlign.center,
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: maxTextWidth);

  final boxW = math.min(
    canvasWidth,
    math.max(2, (painter.width + padX * 2).ceil()),
  );
  final boxH = math.min(
    canvasHeight,
    math.max(2, (painter.height + padY * 2).ceil()),
  );

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  if (bgColor != null) {
    final pillPaint = Paint()
      ..color = bgColor
      ..style = PaintingStyle.fill;
    final radius = Radius.circular(fontSize * 0.42);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, 0, boxW.toDouble(), boxH.toDouble()),
        radius,
      ),
      pillPaint,
    );
  }
  final textOffset = Offset(
    (boxW - painter.width) / 2.0,
    (boxH - painter.height) / 2.0,
  );
  painter.paint(canvas, textOffset);

  ui.Image? image;
  try {
    final picture = recorder.endRecording();
    image = await picture.toImage(boxW, boxH);
    picture.dispose();
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return null;
    final bytes = byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
    await File(outputPath).writeAsBytes(bytes, flush: true);
  } finally {
    image?.dispose();
  }

  final xPx = (safe.x * canvasWidth - boxW / 2.0)
      .round()
      .clamp(0, math.max(0, canvasWidth - boxW))
      .toInt();
  final yPx = (safe.y * canvasHeight - boxH / 2.0)
      .round()
      .clamp(0, math.max(0, canvasHeight - boxH))
      .toInt();

  return StudioRenderedCaption(
    path: outputPath,
    startMs: safe.startMs,
    endMs: safe.endMs,
    xPx: xPx,
    yPx: yPx,
  );
}
