import 'dart:typed_data';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/color_preset_store.dart';
import 'package:galliera/editor/color_matrix.dart';
import 'package:galliera/editor/photo_advanced_models.dart';
import 'package:galliera/editor/photo_edit_state.dart';
import 'package:galliera/editor/photo_pixel_ops.dart';

void main() {
  group('Kompatibilitas Preset Lama F9d-xmf (F13c-tsf)', () {
    test(
      'ColorPreset.toPhotoEdit menyetel 4 slider baru ke 0 & overlay kosong',
      () {
        const preset = ColorPreset(
          id: 1,
          name: 'Hangat Sore',
          filterId: 'hangat',
          filterIntensity: 0.8,
          brightness: 12,
          contrast: 8,
          saturation: 15,
          warmth: 20,
          createdAt: 1000,
          updatedAt: 1000,
        );

        final edit = preset.toPhotoEdit();
        expect(edit.valueOf(AdjustTool.brightness), 12);
        expect(edit.valueOf(AdjustTool.contrast), 8);
        expect(edit.valueOf(AdjustTool.saturation), 15);
        expect(edit.valueOf(AdjustTool.warmth), 20);
        expect(edit.valueOf(AdjustTool.highlights), 0);
        expect(edit.valueOf(AdjustTool.shadows), 0);
        expect(edit.valueOf(AdjustTool.sharpen), 0);
        expect(edit.valueOf(AdjustTool.tint), 0);
        expect(edit.mosaicStrokes, isEmpty);
        expect(edit.doodleStrokes, isEmpty);
        expect(edit.textLayers, isEmpty);
        expect(edit.frame.enabled, isFalse);
        expect(edit.advancedRenderArgs(), isNull);
        expect(preset.matches(edit), isTrue);
      },
    );
  });

  group('Koordinat Normalisasi & Tata Letak Bingkai (F13c-tsf)', () {
    test(
      'normalizeCanvasPoint & denormalizeCanvasPoint presisi lintas resolusi',
      () {
        const previewRect = Rect.fromLTWH(20, 40, 360, 480);
        const exportRect = Rect.fromLTWH(0, 0, 3000, 4000);

        final norm = normalizeCanvasPoint(const Offset(200, 280), previewRect);
        expect(norm.dx, closeTo(0.5, 1e-6));
        expect(norm.dy, closeTo(0.5, 1e-6));

        final exportPt = denormalizeCanvasPoint(norm, exportRect);
        expect(exportPt.dx, closeTo(1500, 1e-4));
        expect(exportPt.dy, closeTo(2000, 1e-4));

        // Clamp titik di luar batas foto.
        final clamped = normalizeCanvasPoint(
          const Offset(-50, 999),
          previewRect,
        );
        expect(clamped, const Offset(0.0, 1.0));
      },
    );

    test('computeFramedLayout konsisten untuk semua rasio bingkai', () {
      const photo = Size(1000, 500);

      final none = computeFramedLayout(
        photoSize: photo,
        frame: PhotoFrameConfig.none,
      );
      expect(none.canvasSize, photo);
      expect(none.photoRect, const Rect.fromLTWH(0, 0, 1000, 500));

      final sq = computeFramedLayout(
        photoSize: photo,
        frame: const PhotoFrameConfig(
          enabled: true,
          thickness: 0.1,
          aspect: FrameAspect.square,
        ),
      );
      expect(sq.canvasSize.width, closeTo(sq.canvasSize.height, 1e-4));
      expect(sq.photoRect.width, 1000);
      expect(sq.photoRect.height, 500);
      expect(sq.photoRect.center.dx, closeTo(sq.canvasSize.width / 2, 1e-4));
      expect(sq.photoRect.center.dy, closeTo(sq.canvasSize.height / 2, 1e-4));

      final r45 = computeFramedLayout(
        photoSize: photo,
        frame: const PhotoFrameConfig(
          enabled: true,
          thickness: 0.05,
          aspect: FrameAspect.r4x5,
        ),
      );
      expect(
        r45.canvasSize.width / r45.canvasSize.height,
        closeTo(4 / 5, 1e-4),
      );

      final r916 = computeFramedLayout(
        photoSize: photo,
        frame: const PhotoFrameConfig(
          enabled: true,
          thickness: 0.05,
          aspect: FrameAspect.r9x16,
        ),
      );
      expect(
        r916.canvasSize.width / r916.canvasSize.height,
        closeTo(9 / 16, 1e-4),
      );
    });
  });

  group('Undo / Redo 50 Langkah untuk Alat Baru (F13c-tsf)', () {
    test(
      'mendukung slider baru, mosaik, coretan, teks, bingkai & batas 50 langkah',
      () {
        final history = PhotoEditHistory();
        addTearDown(history.dispose);

        var e = history.current.withAdjust(AdjustTool.highlights, -40);
        history.commit(e);
        e = e.withAdjust(AdjustTool.shadows, 55);
        history.commit(e);
        e = e.withMosaicAdded(
          const MosaicStroke(
            style: MosaicStyle.pixelate,
            shape: MosaicShape.rect,
            points: [Offset(0.1, 0.2), Offset(0.5, 0.4)],
          ),
        );
        history.commit(e);
        e = e.withDoodleAdded(
          const DoodleStroke(
            points: [Offset(0.2, 0.2), Offset(0.8, 0.7)],
            colorValue: 0xFFFF4D4F,
          ),
        );
        history.commit(e);
        e = e.withTextAdded(
          const PhotoTextLayer(
            id: 't1',
            text: 'Halo',
            position: Offset(0.5, 0.3),
          ),
        );
        history.commit(e);
        e = e.withFrame(
          const PhotoFrameConfig(
            enabled: true,
            colorValue: 0xFFFFFFFF,
            thickness: 0.08,
            aspect: FrameAspect.square,
          ),
        );
        history.commit(e);

        expect(history.current.frame.enabled, isTrue);
        expect(history.current.advancedRenderArgs(), isNotNull);

        history.undo();
        expect(history.current.frame.enabled, isFalse);
        expect(history.current.textLayers.length, 1);

        history.undo();
        expect(history.current.textLayers, isEmpty);
        expect(history.current.doodleStrokes.length, 1);

        history.redo();
        expect(history.current.textLayers.length, 1);

        // Pastikan batas riwayat 50 langkah tetap terjaga.
        for (var i = 1; i <= 60; i++) {
          history.commit(
            history.current.withAdjust(AdjustTool.tint, i.toDouble()),
          );
        }
        var undoSteps = 0;
        while (history.canUndo) {
          history.undo();
          undoSteps++;
        }
        expect(undoSteps, PhotoEditHistory.maxHistory - 1);
      },
    );
  });

  group('Helper Piksel Sorotan / Bayangan / Ketajaman / Rona (F13c-tsf)', () {
    test('adjustHighlightsShadowsPixel selalu clamp 0..255 dan selektif', () {
      // Bayangan positif mengangkat piksel gelap lebih kuat dibanding terang.
      final darkOrig = adjustHighlightsShadowsPixel(
        20,
        20,
        20,
        highlights: 0,
        shadows: 100,
      );
      final brightOrig = adjustHighlightsShadowsPixel(
        235,
        235,
        235,
        highlights: 0,
        shadows: 100,
      );
      expect(darkOrig.r - 20, greaterThan(brightOrig.r - 235));

      // Sorotan negatif menurunkan piksel terang lebih kuat dibanding gelap.
      final darkH = adjustHighlightsShadowsPixel(
        20,
        20,
        20,
        highlights: -100,
        shadows: 0,
      );
      final brightH = adjustHighlightsShadowsPixel(
        235,
        235,
        235,
        highlights: -100,
        shadows: 0,
      );
      expect(235 - brightH.r, greaterThan(20 - darkH.r));

      // Ekstrem tidak pernah overflow.
      final maxOut = adjustHighlightsShadowsPixel(
        255,
        255,
        255,
        highlights: 100,
        shadows: 100,
      );
      final minOut = adjustHighlightsShadowsPixel(
        0,
        0,
        0,
        highlights: -100,
        shadows: -100,
      );
      expect(maxOut.r, inInclusiveRange(0, 255));
      expect(minOut.r, inInclusiveRange(0, 255));
    });

    test(
      'applyAdvancedPixelsRgba sharpen menaikkan kontras tepi tanpa overflow',
      () {
        // Gambar 3x3 dengan piksel tengah lebih terang dari tetangga.
        final input = Uint8List.fromList([
          for (var i = 0; i < 9; i++) ...[
            i == 4 ? 180 : 100,
            i == 4 ? 180 : 100,
            i == 4 ? 180 : 100,
            255,
          ],
        ]);
        final sharpened = applyAdvancedPixelsRgba(input, 3, 3, sharpen: 80);
        final centerR = sharpened[4 * 4];
        expect(centerR, greaterThan(180));
        expect(centerR, lessThanOrEqualTo(255));
        expect(sharpened.every((b) => b >= 0 && b <= 255), isTrue);
      },
    );

    test(
      'ColorMatrixMath.tint identitas saat 0 & mengubah kanal G saat ≠ 0',
      () {
        expect(ColorMatrixMath.isIdentity(ColorMatrixMath.tint(0)), isTrue);
        final magenta = ColorMatrixMath.tint(1.0);
        final green = ColorMatrixMath.tint(-1.0);
        expect(magenta[6], lessThan(1.0)); // kanal G turun -> magenta
        expect(green[6], greaterThan(1.0)); // kanal G naik -> hijau
      },
    );
  });
}
