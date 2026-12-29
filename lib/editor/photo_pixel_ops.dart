import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'photo_advanced_models.dart';

int _clampByte(double v) => v <= 0 ? 0 : (v >= 255 ? 255 : (v + 0.5).toInt());

/// Penyesuaian **Sorotan (*Highlights*)** & **Bayangan (*Shadows*)** per piksel
/// memakai mask kuadratik Rec. 709 sehingga midtone & hitam pekat tetap natural.
///
/// Nilai [highlights] & [shadows] dalam rentang `-100..100`.
/// Hasil kanal selalu di-clamp aman ke `0..255`.
({int r, int g, int b}) adjustHighlightsShadowsPixel(
  int r,
  int g,
  int b, {
  required double highlights,
  required double shadows,
}) {
  if (highlights == 0 && shadows == 0) {
    return (r: r.clamp(0, 255), g: g.clamp(0, 255), b: b.clamp(0, 255));
  }
  final luma = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
  final shadowMask = (1.0 - luma) * (1.0 - luma);
  final highlightMask = luma * luma;

  final sDelta = (shadows / 100.0) * 90.0 * shadowMask;
  final hDelta = (highlights / 100.0) * 90.0 * highlightMask;
  final delta = sDelta + hDelta;

  return (
    r: _clampByte(r + delta),
    g: _clampByte(g + delta),
    b: _clampByte(b + delta),
  );
}

/// Terapkan **Sorotan**, **Bayangan**, dan **Ketajaman (*Unsharp Mask 3×3*)**
/// pada buffer RGBA8888 tanpa mengubah array input. Seluruh kanal di-clamp
/// aman ke `0..255`.
Uint8List applyAdvancedPixelsRgba(
  Uint8List rgba,
  int width,
  int height, {
  double highlights = 0,
  double shadows = 0,
  double sharpen = 0,
}) {
  final expected = width * height * 4;
  if (width <= 0 || height <= 0 || rgba.length < expected) {
    return Uint8List.fromList(rgba);
  }

  final work = Uint8List.fromList(rgba.sublist(0, expected));
  if (highlights != 0 || shadows != 0) {
    for (var i = 0; i < expected; i += 4) {
      final adjusted = adjustHighlightsShadowsPixel(
        work[i],
        work[i + 1],
        work[i + 2],
        highlights: highlights,
        shadows: shadows,
      );
      work[i] = adjusted.r;
      work[i + 1] = adjusted.g;
      work[i + 2] = adjusted.b;
    }
  }

  if (sharpen <= 0 || width < 3 || height < 3) {
    return work;
  }

  final amount = (sharpen.clamp(0, 100) / 100.0) * 1.4;
  final out = Uint8List.fromList(work);
  final rowStride = width * 4;

  for (var y = 1; y < height - 1; y++) {
    final rowOff = y * rowStride;
    for (var x = 1; x < width - 1; x++) {
      final idx = rowOff + x * 4;
      final up = idx - rowStride;
      final down = idx + rowStride;
      final left = idx - 4;
      final right = idx + 4;

      for (var c = 0; c < 3; c++) {
        final center = work[idx + c].toDouble();
        final neighbors =
            (work[up + c] + work[down + c] + work[left + c] + work[right + c]) *
            0.25;
        final sharpened = center + (center - neighbors) * amount;
        out[idx + c] = _clampByte(sharpened);
      }
    }
  }
  return out;
}

/// Konversi titik layar/kanvas ke koordinat normalisasi `[0..1]` terhadap
/// [imageRect] sehingga goresan & teks akurat lintas resolusi (12–48 MP).
Offset normalizeCanvasPoint(Offset localPoint, Rect imageRect) {
  if (imageRect.width <= 0 || imageRect.height <= 0) {
    return const Offset(0.5, 0.5);
  }
  final nx = ((localPoint.dx - imageRect.left) / imageRect.width).clamp(
    0.0,
    1.0,
  );
  final ny = ((localPoint.dy - imageRect.top) / imageRect.height).clamp(
    0.0,
    1.0,
  );
  return Offset(nx, ny);
}

/// Konversi koordinat normalisasi `[0..1]` kembali ke ruang [imageRect].
Offset denormalizeCanvasPoint(Offset normPoint, Rect imageRect) {
  return Offset(
    imageRect.left + normPoint.dx.clamp(0.0, 1.0) * imageRect.width,
    imageRect.top + normPoint.dy.clamp(0.0, 1.0) * imageRect.height,
  );
}

/// Hitung ukuran kanvas luar & `Rect` posisi foto di dalam **Bingkai** agar
/// pratinjau Flutter dan hasil ekspor native `PhotoRenderHandler.kt` identik 1:1.
({Size canvasSize, Rect photoRect}) computeFramedLayout({
  required Size photoSize,
  required PhotoFrameConfig frame,
}) {
  final pw = math.max(1.0, photoSize.width);
  final ph = math.max(1.0, photoSize.height);
  if (!frame.enabled) {
    final size = Size(pw, ph);
    return (canvasSize: size, photoRect: Offset.zero & size);
  }

  final pad = math.min(pw, ph) * frame.thickness.clamp(0.0, 0.22);
  var cw = pw + pad * 2;
  var ch = ph + pad * 2;

  final targetRatio = frame.aspect.ratio;
  if (targetRatio != null && targetRatio > 0) {
    final currentRatio = cw / ch;
    if (currentRatio < targetRatio) {
      cw = ch * targetRatio;
    } else if (currentRatio > targetRatio) {
      ch = cw / targetRatio;
    }
  }

  final left = (cw - pw) / 2.0;
  final top = (ch - ph) / 2.0;
  return (
    canvasSize: Size(cw, ch),
    photoRect: Rect.fromLTWH(left, top, pw, ph),
  );
}
