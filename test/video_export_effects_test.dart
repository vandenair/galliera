import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/cinematic_store.dart';
import 'package:galliera/data/clip_cutter.dart';
import 'package:galliera/data/video_export_effects.dart';
import 'package:galliera/editor/color_filters.dart';
import 'package:galliera/editor/color_matrix.dart';
import 'package:galliera/editor/photo_edit_state.dart';

void main() {
  group('VideoExportEffects.resolveClipMode', () {
    test('ekspor polos mempertahankan mode Cepat maupun Presisi', () {
      final fastPlain = VideoExportEffects.resolveClipMode(
        currentMode: ClipMode.fast,
        burnColor: false,
        burnCinematic: false,
      );
      expect(fastPlain.mode, ClipMode.fast);
      expect(fastPlain.autoSwitched, isFalse);

      final precisePlain = VideoExportEffects.resolveClipMode(
        currentMode: ClipMode.precise,
        burnColor: false,
        burnCinematic: false,
      );
      expect(precisePlain.mode, ClipMode.precise);
      expect(precisePlain.autoSwitched, isFalse);
    });

    test('otomatis beralih Cepat -> Presisi bila filter warna atau sinematik dibakar', () {
      final colorOnly = VideoExportEffects.resolveClipMode(
        currentMode: ClipMode.fast,
        burnColor: true,
        burnCinematic: false,
      );
      expect(colorOnly.mode, ClipMode.precise);
      expect(colorOnly.autoSwitched, isTrue);

      final cinematicOnly = VideoExportEffects.resolveClipMode(
        currentMode: ClipMode.fast,
        burnColor: false,
        burnCinematic: true,
      );
      expect(cinematicOnly.mode, ClipMode.precise);
      expect(cinematicOnly.autoSwitched, isTrue);

      final bothFromPrecise = VideoExportEffects.resolveClipMode(
        currentMode: ClipMode.precise,
        burnColor: true,
        burnCinematic: true,
      );
      expect(bothFromPrecise.mode, ClipMode.precise);
      expect(bothFromPrecise.autoSwitched, isFalse);
    });
  });

  group('VideoExportEffects.buildCombinedVideoFilter', () {
    const segs = [
      CinematicSegment(
        assetId: 'v1',
        startMs: 2000,
        endMs: 6000,
        barPct: 0.12,
      ),
    ];

    test('kasus polos mengembalikan null', () {
      final filter = VideoExportEffects.buildCombinedVideoFilter(
        cubeLutPath: null,
        burnCinematic: false,
        segments: segs,
        clipStart: Duration.zero,
        clipEnd: const Duration(seconds: 5),
        manualCinematic: true,
      );
      expect(filter, isNull);
    });

    test('filter warna saja menghasilkan lut3d dengan escape path', () {
      final filter = VideoExportEffects.buildCombinedVideoFilter(
        cubeLutPath: r"C:\tmp\my'lut:1.cube",
        burnCinematic: false,
        clipStart: Duration.zero,
        clipEnd: const Duration(seconds: 5),
      );
      expect(
        filter,
        r"lut3d=file='C\:\\tmp\\my\'lut\:1.cube'",
      );
    });

    test('sinematik saja: manual konstan vs segmen dinamis', () {
      final manualOnly = VideoExportEffects.buildCombinedVideoFilter(
        cubeLutPath: null,
        burnCinematic: true,
        segments: const [],
        clipStart: Duration.zero,
        clipEnd: const Duration(seconds: 5),
        manualCinematic: true,
        manualBarPct: 0.10,
      );
      expect(
        manualOnly,
        'drawbox=x=0:y=0:w=iw:h=ih*0.100:color=black:t=fill,'
        'drawbox=x=0:y=ih*(1-0.100):w=iw:h=ih*0.100:color=black:t=fill',
      );

      final segmented = VideoExportEffects.buildCombinedVideoFilter(
        cubeLutPath: null,
        burnCinematic: true,
        segments: segs,
        clipStart: const Duration(seconds: 1),
        clipEnd: const Duration(seconds: 8),
        manualCinematic: true,
      );
      expect(segmented, contains("enable='between(t,1.000,5.000)'"));
      expect(segmented, contains('ih*0.120'));
    });

    test('gabungan menempatkan lut3d sebelum drawbox agar bar tetap hitam murni', () {
      final combined = VideoExportEffects.buildCombinedVideoFilter(
        cubeLutPath: '/data/cache/lut.cube',
        burnCinematic: true,
        segments: const [],
        clipStart: Duration.zero,
        clipEnd: const Duration(seconds: 4),
        manualCinematic: true,
      )!;
      final lutIdx = combined.indexOf('lut3d=');
      final drawIdx = combined.indexOf('drawbox=');
      expect(lutIdx, 0);
      expect(drawIdx, greaterThan(lutIdx));
    });
  });

  group('VideoExportEffects.buildCubeLutContent & status', () {
    test('buildCubeLutContent menghasilkan grid 17x17x17 akurat untuk identitas dan mono', () {
      final idCube = VideoExportEffects.buildCubeLutContent(
        ColorMatrixMath.identity,
      );
      final lines = idCube.trim().split('\n');
      expect(lines[0], 'TITLE "GallieraColor"');
      expect(lines[1], 'LUT_3D_SIZE 17');
      expect(lines.length, 4 + 17 * 17 * 17);
      // Titik (0,0,0) dan (1,1,1)
      expect(lines[4], '0.000000 0.000000 0.000000');
      expect(lines.last, '1.000000 1.000000 1.000000');

      final monoEdit = PhotoEdit.original.withFilter(
        PhotoFilter.byId('mono').id,
      );
      final monoCube = VideoExportEffects.buildCubeLutContent(monoEdit.matrix);
      final monoLines = monoCube.trim().split('\n');
      // Titik merah murni (index r=16, g=0, b=0) -> R=G=B=0.2126 (Rec.709)
      final pureRed = monoLines[4 + 16].split(' ');
      expect(double.parse(pureRed[0]), closeTo(0.2126, 0.001));
      expect(double.parse(pureRed[1]), closeTo(0.2126, 0.001));
      expect(double.parse(pureRed[2]), closeTo(0.2126, 0.001));
    });

    test('hasColor & hasCinematic mendeteksi ketersediaan opsi ekspor', () {
      expect(VideoExportEffects.empty.hasAny, isFalse);
      final withColor = VideoExportEffects(
        colorEdit: PhotoEdit.original.withAdjust(AdjustTool.brightness, 25),
      );
      expect(withColor.hasColor, isTrue);
      expect(withColor.hasCinematic, isFalse);
      expect(withColor.hasAny, isTrue);
    });
  });
}
