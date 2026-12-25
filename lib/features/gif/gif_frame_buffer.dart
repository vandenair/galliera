import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../data/media_tools.dart';

/// Fungsi decode gambar yang dapat di-inject pada unit test.
typedef GifImageDecoder =
    Future<ui.Image> Function(
      Uint8List bytes, {
      int? targetWidth,
      int? targetHeight,
    });

Future<ui.Image> _defaultGifImageDecoder(
  Uint8List bytes, {
  int? targetWidth,
  int? targetHeight,
}) async {
  final codec = await ui.instantiateImageCodec(
    bytes,
    targetWidth: targetWidth,
    targetHeight: targetHeight,
  );
  try {
    final frame = await codec.getNextFrame();
    return frame.image;
  } finally {
    codec.dispose();
  }
}

/// Pilih maks [maxSamples] indeks unik merata sepanjang `[0, totalFrames)`
/// untuk thumbnail strip trimmer GIF.
List<int> computeStripSampleIndices(int totalFrames, {int maxSamples = 12}) {
  if (totalFrames <= 0 || maxSamples <= 0) return const [];
  if (totalFrames <= maxSamples) {
    return [for (var i = 0; i < totalFrames; i++) i];
  }
  if (maxSamples == 1) return const [0];
  return [
    for (var k = 0; k < maxSamples; k++)
      ((k * (totalFrames - 1)) / (maxSamples - 1)).round(),
  ];
}

/// Buffer frame hemat RAM untuk Editor GIF (`ISU-012`):
/// - Menyimpan bytes JPEG terkompresi di memori (~2–3 MB untuk 90 frame).
/// - Hanya menahan maks [maxPreviewFrames] `ui.Image` terdekode (sliding LRU).
/// - Menahan sampel strip trimmer kecil secara terpisah (<= 12 `ui.Image`
///   resolusi kecil, total < 0,5 MB).
class GifSlidingFrameBuffer {
  GifSlidingFrameBuffer({this.maxPreviewFrames = 4, GifImageDecoder? decoder})
    : assert(maxPreviewFrames >= 2),
      _decoder = decoder ?? _defaultGifImageDecoder;

  final int maxPreviewFrames;
  final GifImageDecoder _decoder;

  final Map<int, Uint8List> _compressedJpegs = {};
  final LinkedHashMap<int, ui.Image> _previewImages =
      LinkedHashMap<int, ui.Image>();
  final Map<int, ui.Image> _stripImages = {};
  final Map<int, Future<ui.Image?>> _inFlightPreview = {};
  final Map<int, Future<void>> _inFlightStrip = {};

  bool _disposed = false;

  bool get isDisposed => _disposed;
  int get compressedCount => _compressedJpegs.length;
  int get decodedPreviewCount => _previewImages.length;
  int get decodedStripCount => _stripImages.length;

  bool hasCompressed(int index) => _compressedJpegs.containsKey(index);
  Uint8List? compressedAt(int index) => _compressedJpegs[index];
  ui.Image? previewAt(int index) => _previewImages[index];
  ui.Image? stripAt(int index) => _stripImages[index];

  void putCompressed(int index, Uint8List bytes) {
    if (_disposed) return;
    _compressedJpegs[index] = bytes;
  }

  /// Pastikan frame [index] terdekode di buffer preview sliding.
  ///
  /// [pinnedIndex] (mis. frame yang sedang tampil di layar) tidak akan
  /// dieviksi saat slot penuh. Decode paralel pada indeks yang sama
  /// dideduplikasi lewat [_inFlightPreview].
  Future<ui.Image?> ensurePreviewDecoded(
    int index, {
    int? pinnedIndex,
    int? targetMaxSide,
  }) {
    if (_disposed) return Future.value();
    final cached = _previewImages.remove(index);
    if (cached != null) {
      // Promosikan ke posisi terbaru (MRU).
      _previewImages[index] = cached;
      return Future.value(cached);
    }

    final existing = _inFlightPreview[index];
    if (existing != null) return existing;

    final bytes = _compressedJpegs[index];
    if (bytes == null) return Future.value();

    final effectiveTarget =
        (targetMaxSide != null &&
            targetMaxSide > 0 &&
            targetMaxSide < GifRenderer.longSide)
        ? targetMaxSide
        : null;

    final future = () async {
      ui.Image? image;
      try {
        image = await _decoder(bytes, targetWidth: effectiveTarget);
        if (_disposed) {
          image.dispose();
          return null;
        }
        _previewImages.remove(index)?.dispose();
        _previewImages[index] = image;
        _evictPreviewIfNeeded(keepIndex: index, pinnedIndex: pinnedIndex);
        return image;
      } catch (_) {
        image?.dispose();
        return null;
      } finally {
        _inFlightPreview.remove(index);
      }
    }();

    _inFlightPreview[index] = future;
    return future;
  }

  void _evictPreviewIfNeeded({required int keepIndex, int? pinnedIndex}) {
    if (_previewImages.length <= maxPreviewFrames) return;
    final keysToEvict = <int>[];
    var projectedLength = _previewImages.length;
    for (final key in _previewImages.keys) {
      if (projectedLength <= maxPreviewFrames) break;
      if (key == keepIndex || key == pinnedIndex) continue;
      keysToEvict.add(key);
      projectedLength--;
    }
    for (final key in keysToEvict) {
      _previewImages.remove(key)?.dispose();
    }
  }

  /// Pastikan sampel thumbnail strip trimmer untuk [index] terdekode pada
  /// tinggi kecil [targetHeight].
  Future<void> ensureStripDecoded(int index, {int targetHeight = 112}) {
    if (_disposed || _stripImages.containsKey(index)) return Future.value();
    final existing = _inFlightStrip[index];
    if (existing != null) return existing;
    final bytes = _compressedJpegs[index];
    if (bytes == null) return Future.value();

    final future = () async {
      ui.Image? image;
      try {
        image = await _decoder(bytes, targetHeight: targetHeight);
        if (_disposed) {
          image.dispose();
          return;
        }
        _stripImages.remove(index)?.dispose();
        _stripImages[index] = image;
      } catch (_) {
        image?.dispose();
      } finally {
        _inFlightStrip.remove(index);
      }
    }();

    _inFlightStrip[index] = future;
    return future;
  }

  /// Lepas seluruh `ui.Image` terdekode & cache bytes JPEG.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final image in _previewImages.values) {
      image.dispose();
    }
    _previewImages.clear();
    for (final image in _stripImages.values) {
      image.dispose();
    }
    _stripImages.clear();
    _compressedJpegs.clear();
    _inFlightPreview.clear();
    _inFlightStrip.clear();
  }
}
