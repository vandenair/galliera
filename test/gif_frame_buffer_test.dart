import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/media_tools.dart';
import 'package:galliera/features/gif/gif_frame_buffer.dart';

Future<ui.Image> _makeTinyImage() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, 2, 2),
    ui.Paint()..color = const ui.Color(0xFF2B5FD9),
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(2, 2);
  } finally {
    picture.dispose();
  }
}

void main() {
  group('GifRenderer.buildFrameSequence', () {
    test('maju, mundur, dan ping-pong tanpa duplikasi titik balik', () {
      expect(
        GifRenderer.buildFrameSequence(
          firstIndex: 2,
          count: 4,
          mode: GifPlayMode.forward,
        ),
        equals([2, 3, 4, 5]),
      );
      expect(
        GifRenderer.buildFrameSequence(
          firstIndex: 2,
          count: 4,
          mode: GifPlayMode.reverse,
        ),
        equals([5, 4, 3, 2]),
      );
      expect(
        GifRenderer.buildFrameSequence(
          firstIndex: 2,
          count: 4,
          mode: GifPlayMode.pingPong,
        ),
        equals([2, 3, 4, 5, 4, 3, 2]),
      );
    });

    test('mengembalikan list kosong untuk count <= 0', () {
      expect(
        GifRenderer.buildFrameSequence(
          firstIndex: 0,
          count: 0,
          mode: GifPlayMode.forward,
        ),
        isEmpty,
      );
    });
  });

  group('computeStripSampleIndices', () {
    test('menangani jumlah frame kosong, kecil, pas, dan besar', () {
      expect(computeStripSampleIndices(0), isEmpty);
      expect(computeStripSampleIndices(5, maxSamples: 12), [0, 1, 2, 3, 4]);
      expect(computeStripSampleIndices(12, maxSamples: 12).length, 12);

      final samples = computeStripSampleIndices(90, maxSamples: 12);
      expect(samples.length, 12);
      expect(samples.first, 0);
      expect(samples.last, 89);
      expect(samples.toSet().length, 12);
      for (var i = 1; i < samples.length; i++) {
        expect(samples[i], greaterThan(samples[i - 1]));
      }
    });
  });

  group('GifSlidingFrameBuffer', () {
    test('membatasi jumlah ui.Image aktif dan menjaga pinnedIndex', () async {
      final created = <ui.Image>[];
      final buffer = GifSlidingFrameBuffer(
        maxPreviewFrames: 4,
        decoder: (_, {targetWidth, targetHeight}) async {
          final img = await _makeTinyImage();
          created.add(img);
          return img;
        },
      );
      addTearDown(buffer.dispose);

      for (var i = 0; i < 8; i++) {
        buffer.putCompressed(i, Uint8List.fromList([i]));
      }

      // Pin frame 0 sambil decode frame 1..5.
      final frame0 = await buffer.ensurePreviewDecoded(0);
      expect(frame0, isNotNull);
      for (var i = 1; i <= 5; i++) {
        await buffer.ensurePreviewDecoded(i, pinnedIndex: 0);
      }

      expect(buffer.decodedPreviewCount, 4);
      expect(buffer.previewAt(0), isNotNull);
      expect(buffer.previewAt(0)!.debugDisposed, isFalse);
      // Frame lama non-pinned (1 & 2) harus sudah dieviksi dan di-dispose.
      expect(buffer.previewAt(1), isNull);
      expect(buffer.previewAt(2), isNull);
      expect(created[1].debugDisposed, isTrue);
      expect(created[2].debugDisposed, isTrue);
    });

    test('menduplikasi decode in-flight untuk indeks yang sama', () async {
      var decodeCalls = 0;
      final gate = Completer<void>();
      final buffer = GifSlidingFrameBuffer(
        maxPreviewFrames: 4,
        decoder: (_, {targetWidth, targetHeight}) async {
          decodeCalls++;
          await gate.future;
          return _makeTinyImage();
        },
      );
      addTearDown(buffer.dispose);

      buffer.putCompressed(0, Uint8List.fromList([1, 2, 3]));
      final f1 = buffer.ensurePreviewDecoded(0);
      final f2 = buffer.ensurePreviewDecoded(0);
      gate.complete();

      final results = await Future.wait([f1, f2]);
      expect(decodeCalls, 1);
      expect(identical(results[0], results[1]), isTrue);
    });

    test(
      'dispose() membersihkan gambar aktif, strip, dan decode terlambat',
      () async {
        final gate = Completer<void>();
        ui.Image? lateImage;
        ui.Image? stripImage;

        final buffer = GifSlidingFrameBuffer(
          maxPreviewFrames: 4,
          decoder: (bytes, {targetWidth, targetHeight}) async {
            if (targetHeight != null) {
              stripImage = await _makeTinyImage();
              return stripImage!;
            }
            if (bytes.first == 9) {
              await gate.future;
              lateImage = await _makeTinyImage();
              return lateImage!;
            }
            return _makeTinyImage();
          },
        );

        buffer.putCompressed(0, Uint8List.fromList([1]));
        buffer.putCompressed(9, Uint8List.fromList([9]));

        final active = await buffer.ensurePreviewDecoded(0);
        await buffer.ensureStripDecoded(0);
        final lateFuture = buffer.ensurePreviewDecoded(9);

        buffer.dispose();
        gate.complete();
        final lateResult = await lateFuture;

        expect(active!.debugDisposed, isTrue);
        expect(stripImage!.debugDisposed, isTrue);
        expect(lateResult, isNull);
        expect(lateImage!.debugDisposed, isTrue);
        expect(buffer.decodedPreviewCount, 0);
        expect(buffer.decodedStripCount, 0);
      },
    );
  });
}
