import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/editor/color_matrix.dart';
import 'package:galliera/editor/photo_edit_state.dart';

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
}
