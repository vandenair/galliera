import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/editor/color_matrix.dart';
import 'package:galliera/editor/photo_edit_state.dart';
import 'package:galliera/editor/services/photo_renderer.dart';

/// Terapkan matriks ke satu warna (r, g, b 0–255), sama seperti native.
List<double> apply(List<double> m, double r, double g, double b) => [
  for (var row = 0; row < 3; row++)
    m[row * 5] * r +
        m[row * 5 + 1] * g +
        m[row * 5 + 2] * b +
        m[row * 5 + 3] * 255 +
        m[row * 5 + 4],
];

void main() {
  test('edit asli = matriks identitas', () {
    expect(ColorMatrixMath.isIdentity(PhotoEdit.original.matrix), isTrue);
  });

  test('intensitas 0 = identitas, 1 = filter penuh', () {
    final mono = ColorMatrixMath.saturation(0);
    expect(ColorMatrixMath.isIdentity(ColorMatrixMath.lerp(mono, 0)), isTrue);
    final full = ColorMatrixMath.lerp(mono, 1);
    for (var i = 0; i < 20; i++) {
      expect(full[i], closeTo(mono[i], 1e-9));
    }
  });

  test('then = terapkan berurutan', () {
    final a = ColorMatrixMath.brightness(20);
    final b = ColorMatrixMath.contrast(1.5);
    final combined = apply(ColorMatrixMath.then(a, b), 100, 50, 200);
    final stepA = apply(a, 100, 50, 200);
    final stepped = apply(b, stepA[0], stepA[1], stepA[2]);
    for (var i = 0; i < 3; i++) {
      expect(combined[i], closeTo(stepped[i], 1e-9));
    }
  });

  test('saturasi 0 = abu-abu', () {
    final out = apply(ColorMatrixMath.saturation(0), 200, 40, 90);
    expect(out[0], closeTo(out[1], 1e-9));
    expect(out[1], closeTo(out[2], 1e-9));
  });

  test('edit dengan nilai Atur kembali ke 0 sama dengan asli', () {
    final edit = PhotoEdit.original
        .withAdjust(AdjustTool.contrast, 30)
        .withAdjust(AdjustTool.contrast, 0);
    expect(edit, PhotoEdit.original);
    expect(edit.isOriginal, isTrue);
  });

  group('geometri', () {
    const base = Size(4000, 3000);
    const crop = Rect.fromLTRB(0.1, 0.2, 0.6, 0.9);

    test('putar 4× kembali ke awal (kotak potong ikut)', () {
      var g = const PhotoGeometry(crop: crop);
      for (var i = 0; i < 4; i++) {
        g = g.rotated();
      }
      expect(g.quarterTurns, 0);
      expect(g.crop.left, closeTo(crop.left, 1e-9));
      expect(g.crop.top, closeTo(crop.top, 1e-9));
      expect(g.crop.right, closeTo(crop.right, 1e-9));
      expect(g.crop.bottom, closeTo(crop.bottom, 1e-9));
    });

    test('flip 2× kembali ke awal', () {
      final g = const PhotoGeometry(crop: crop).flipped().flipped();
      expect(g, const PhotoGeometry(crop: crop));
    });

    test('putar 90° menukar bingkai', () {
      final g = PhotoGeometry.none.rotated();
      expect(g.frameOf(base), const Size(3000, 4000));
    });

    test('kunci rasio menghasilkan rasio piksel yang benar', () {
      for (final ratio in [
        CropRatio.square,
        CropRatio.r9x16,
        CropRatio.r16x9,
      ]) {
        final g = PhotoGeometry.none.withRatio(ratio, base);
        final px = g.crop.width * base.width / (g.crop.height * base.height);
        expect(px, closeTo(ratio.ratio!, 1e-9), reason: ratio.label);
        expect(g.crop.left >= 0 && g.crop.right <= 1, isTrue);
        expect(g.crop.top >= 0 && g.crop.bottom <= 1, isTrue);
      }
    });

    test('luruskan 0° tanpa perbesaran; sudut lain menutup bingkai', () {
      expect(PhotoGeometry.coverScale(base, 0), closeTo(1, 1e-12));
      expect(PhotoGeometry.coverScale(base, 10), greaterThan(1));
    });

    test('geometri saja sudah membuat edit tidak asli', () {
      final edit = PhotoEdit.original.withGeometry(
        PhotoGeometry.none.rotated(),
      );
      expect(edit.isOriginal, isFalse);
    });
  });

  test('Timpa asli hanya JPEG/PNG/WebP', () {
    expect(PhotoFormat.overwritable('image/jpeg', 'a.jpg'), PhotoFormat.jpeg);
    expect(PhotoFormat.overwritable(null, 'A.JPEG'), PhotoFormat.jpeg);
    expect(PhotoFormat.overwritable('image/png', 'a.png'), PhotoFormat.png);
    expect(PhotoFormat.overwritable('image/webp', 'a.webp'), PhotoFormat.webp);
    expect(PhotoFormat.overwritable('image/heic', 'a.heic'), isNull);
    expect(PhotoFormat.overwritable(null, 'a.heif'), isNull);
    expect(PhotoFormat.overwritable('image/gif', 'a.gif'), isNull);
  });
}
