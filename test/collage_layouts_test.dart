import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/features/collage/collage_layouts.dart';

void main() {
  test('setiap jumlah 2–12 punya template dengan jumlah sel yang pas', () {
    for (var n = 2; n <= 12; n++) {
      final templates = CollageLayout.templatesFor(n);
      expect(templates, isNotEmpty, reason: '$n foto');
      for (final t in templates) {
        expect(t.cells(const Size(100, 100), 2).length, n);
      }
    }
  });

  test('sel tidak keluar kanvas dan celah dihormati', () {
    const size = Size(1000, 800);
    for (final t in CollageLayout.templatesFor(5)) {
      for (final r in t.cells(size, 10)) {
        expect(r.left, greaterThanOrEqualTo(10 - 1e-9));
        expect(r.top, greaterThanOrEqualTo(10 - 1e-9));
        expect(r.right, lessThanOrEqualTo(990 + 1e-9));
        expect(r.bottom, lessThanOrEqualTo(790 + 1e-9));
      }
    }
  });

  test('cropFor menutupi sel dan tidak keluar dari foto', () {
    // Foto 4:3 di sel persegi: lebar terpotong 3/4.
    final c = cropFor(4 / 3, 1, const CellTransform());
    expect(c.width, closeTo(0.75, 1e-9));
    expect(c.height, 1);
    expect(c.center.dx, closeTo(0.5, 1e-9));
    // Zoom 2× digeser jauh ke kiri atas → dibatasi di tepi foto.
    final z = cropFor(
      4 / 3,
      1,
      const CellTransform(scale: 2, center: Offset(-5, -5)),
    );
    expect(z.left, closeTo(0, 1e-9));
    expect(z.top, closeTo(0, 1e-9));
    expect(z.width, closeTo(0.375, 1e-9));
  });

  test('ukuran hasil sisi panjang 2160', () {
    expect(CollageRatio.square.outputSize(), const Size(2160, 2160));
    expect(CollageRatio.story.outputSize(), const Size(1215, 2160));
    expect(CollageRatio.landscape.outputSize(), const Size(2160, 1215));
  });
}
