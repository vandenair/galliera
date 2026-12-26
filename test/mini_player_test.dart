import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/player/mini_player_controller.dart';

void main() {
  group('computeMiniPlayerSize', () {
    test('video landscape 16:9 mempertahankan rasio di batas lebar', () {
      final size = computeMiniPlayerSize(const Size(1920, 1080));
      expect(size.width, closeTo(216.0, 0.1));
      expect(size.height, closeTo(121.5, 0.2));
    });

    test('video portrait 9:16 mempertahankan rasio di batas tinggi', () {
      final size = computeMiniPlayerSize(const Size(1080, 1920));
      expect(size.height, closeTo(168.0, 0.1));
      expect(size.width, closeTo(94.5, 0.5));
    });

    test('ukuran tidak valid (0x0) fallback ke 16:9', () {
      final size = computeMiniPlayerSize(Size.zero);
      expect(size.width / size.height, closeTo(16.0 / 9.0, 0.02));
    });

    test('rasio ekstrem di-clamp agar kartu tetap proporsional', () {
      final ultraWide = computeMiniPlayerSize(const Size(5000, 500));
      expect(ultraWide.width / ultraWide.height, closeTo(2.2, 0.05));

      final ultraTall = computeMiniPlayerSize(const Size(300, 2000));
      expect(ultraTall.width / ultraTall.height, closeTo(0.56, 0.05));
    });
  });

  group('clampMiniPlayerOffset & snapMiniPlayerOffset', () {
    const viewport = Size(400, 800);
    const card = Size(200, 112);
    const safe = EdgeInsets.only(top: 24, bottom: 20, left: 4, right: 4);

    test('clamp menjaga kartu di dalam batas aman', () {
      final topLeft = clampMiniPlayerOffset(
        const Offset(-50, -20),
        viewport: viewport,
        cardSize: card,
        safePadding: safe,
      );
      expect(topLeft, const Offset(16, 36));

      final bottomRight = clampMiniPlayerOffset(
        const Offset(500, 1000),
        viewport: viewport,
        cardSize: card,
        safePadding: safe,
      );
      expect(bottomRight, const Offset(184, 656));
    });

    test('snap menempel ke tepi kiri atau kanan terdekat', () {
      final snappedLeft = snapMiniPlayerOffset(
        const Offset(30, 300),
        viewport: viewport,
        cardSize: card,
        safePadding: safe,
      );
      expect(snappedLeft.dx, 16);
      expect(snappedLeft.dy, 300);

      final snappedRight = snapMiniPlayerOffset(
        const Offset(160, 300),
        viewport: viewport,
        cardSize: card,
        safePadding: safe,
      );
      expect(snappedRight.dx, 184);
      expect(snappedRight.dy, 300);
    });
  });

  group('MiniPlayerController lifecycle', () {
    test('default tidak aktif dan handleAppLifecycleState aman', () {
      final controller = MiniPlayerController();
      expect(controller.isActive, isFalse);
      expect(controller.session, isNull);
      expect(controller.inSystemPip.value, isFalse);
      expect(controller.isPlaying.value, isFalse);

      // Tidak melempar saat dipanggil tanpa sesi aktif.
      controller.handleAppLifecycleState(AppLifecycleState.paused);
      controller.handleAppLifecycleState(AppLifecycleState.resumed);
      controller.togglePlayPause();
      expect(controller.takeForExpand(), isNull);
      controller.close();
      controller.dispose();
    });
  });
}
