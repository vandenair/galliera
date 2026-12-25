import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

typedef _AbiVersionNative = ffi.Uint32 Function();
typedef _AbiVersionDart = int Function();

typedef _AddSmokeNative = ffi.Int32 Function(ffi.Int32, ffi.Int32);
typedef _AddSmokeDart = int Function(int, int);

typedef _GenerateThumbsBatchNative =
    ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Uint32, ffi.Uint8, ffi.Uint32);
typedef _GenerateThumbsBatchDart =
    int Function(ffi.Pointer<Utf8>, int, int, int);

typedef _ProcessImageFileNative =
    ffi.Int32 Function(
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
      ffi.Uint32,
      ffi.Uint8,
      ffi.Pointer<ffi.Float>,
    );
typedef _ProcessImageFileDart =
    int Function(
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
      int,
      int,
      ffi.Pointer<ffi.Float>,
    );

typedef _GifEncodeFramesNative =
    ffi.Int32 Function(
      ffi.Uint32,
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
      ffi.Uint32,
      ffi.Uint32,
      ffi.Pointer<ffi.Float>,
    );
typedef _GifEncodeFramesDart =
    int Function(
      int,
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
      int,
      int,
      ffi.Pointer<ffi.Float>,
    );

typedef _GifGetProgressNative = ffi.Int32 Function();
typedef _GifGetProgressDart = int Function();

typedef _GifCancelNative = ffi.Void Function(ffi.Uint32);
typedef _GifCancelDart = void Function(int);

final class _NativeFrameMetrics extends ffi.Struct {
  @ffi.Int32()
  external int ok;

  @ffi.Double()
  external double lumaMean;

  @ffi.Double()
  external double lumaStd;

  @ffi.Double()
  external double topBarPct;

  @ffi.Double()
  external double bottomBarPct;
}

typedef _AnalyzeFrameNative =
    _NativeFrameMetrics Function(ffi.Pointer<ffi.Uint8>, ffi.Size);
typedef _AnalyzeFrameDart =
    _NativeFrameMetrics Function(ffi.Pointer<ffi.Uint8>, int);

/// Pasangan path input media dan output thumbnail cache.
typedef ThumbBatchPair = ({String inputPath, String outputPath});

/// Spesifikasi satu frame untuk encoder GIF Rust (`barPct`: tinggi bar hitam
/// sinematik atas/bawah dalam rasio `0.0..0.45`).
typedef GifFrameSpec = ({String path, double barPct});

/// Statistik kecerahan (BT.709) dan persentase bar hitam letterbox satu frame.
class FrameMetrics {
  const FrameMetrics({
    required this.lumaMean,
    required this.lumaStd,
    required this.topBarPct,
    required this.bottomBarPct,
  });

  final double lumaMean;
  final double lumaStd;
  final double topBarPct;
  final double bottomBarPct;

  double get symmetricBarPct => (topBarPct + bottomBarPct) / 2;

  bool get hasLetterbox =>
      topBarPct >= 0.04 &&
      bottomBarPct >= 0.04 &&
      (topBarPct - bottomBarPct).abs() <= 0.04 &&
      lumaMean >= 0.08;
}

int _runBatchInIsolate(String payload, int size, int quality, int maxThreads) {
  final lib = ffi.DynamicLibrary.open(RustBridge.libraryName);
  final fn = lib
      .lookupFunction<_GenerateThumbsBatchNative, _GenerateThumbsBatchDart>(
        'galliera_core_generate_thumbs_batch',
      );
  final ptr = payload.toNativeUtf8();
  try {
    return fn(ptr, size, quality, maxThreads);
  } finally {
    calloc.free(ptr);
  }
}

FrameMetrics? _runAnalyzeInIsolate(Uint8List bytes) {
  final lib = ffi.DynamicLibrary.open(RustBridge.libraryName);
  final fn = lib.lookupFunction<_AnalyzeFrameNative, _AnalyzeFrameDart>(
    'galliera_core_analyze_frame_bytes',
  );
  final ptr = calloc<ffi.Uint8>(bytes.length);
  try {
    ptr.asTypedList(bytes.length).setAll(0, bytes);
    final res = fn(ptr, bytes.length);
    if (res.ok != 1) return null;
    return FrameMetrics(
      lumaMean: res.lumaMean,
      lumaStd: res.lumaStd,
      topBarPct: res.topBarPct,
      bottomBarPct: res.bottomBarPct,
    );
  } finally {
    calloc.free(ptr);
  }
}

int _runProcessImageInIsolate(
  String inputPath,
  String outputPath,
  int maxLongSide,
  int quality,
  List<double>? colorMatrix,
) {
  final lib = ffi.DynamicLibrary.open(RustBridge.libraryName);
  final fn = lib.lookupFunction<_ProcessImageFileNative, _ProcessImageFileDart>(
    'galliera_core_process_image_file',
  );
  final inPtr = inputPath.toNativeUtf8();
  final outPtr = outputPath.toNativeUtf8();
  ffi.Pointer<ffi.Float> matPtr = ffi.nullptr;
  try {
    if (colorMatrix != null && colorMatrix.length == 20) {
      matPtr = calloc<ffi.Float>(20);
      final view = matPtr.asTypedList(20);
      for (var i = 0; i < 20; i++) {
        view[i] = colorMatrix[i];
      }
    }
    return fn(inPtr, outPtr, maxLongSide, quality, matPtr);
  } finally {
    calloc.free(inPtr);
    calloc.free(outPtr);
    if (matPtr != ffi.nullptr) calloc.free(matPtr);
  }
}

int _runGifEncodeInIsolate(
  int jobId,
  String framesSpec,
  String outputPath,
  int fps,
  int maxLongSide,
  List<double>? colorMatrix,
) {
  final lib = ffi.DynamicLibrary.open(RustBridge.libraryName);
  final fn = lib.lookupFunction<_GifEncodeFramesNative, _GifEncodeFramesDart>(
    'galliera_core_gif_encode_frames',
  );
  final specPtr = framesSpec.toNativeUtf8();
  final outPtr = outputPath.toNativeUtf8();
  ffi.Pointer<ffi.Float> matPtr = ffi.nullptr;
  try {
    if (colorMatrix != null && colorMatrix.length == 20) {
      matPtr = calloc<ffi.Float>(20);
      final view = matPtr.asTypedList(20);
      for (var i = 0; i < 20; i++) {
        view[i] = colorMatrix[i];
      }
    }
    return fn(jobId, specPtr, outPtr, fps, maxLongSide, matPtr);
  } finally {
    calloc.free(specPtr);
    calloc.free(outPtr);
    if (matPtr != ffi.nullptr) calloc.free(matPtr);
  }
}

/// Bridge FFI tipis ke library native Rust `libgalliera_core.so`.
///
/// Library dibuka secara lazy hanya saat pertama kali diakses di Android,
/// sehingga tidak menambah beban pada cold start aplikasi dan tetap aman
/// dipakai saat unit test di host Windows/macOS/Linux.
class RustBridge {
  RustBridge._();

  static final RustBridge instance = RustBridge._();

  static const String libraryName = 'libgalliera_core.so';

  ffi.DynamicLibrary? _lib;
  bool _attemptedLoad = false;
  int _gifJobCounter = 0;

  _AbiVersionDart? _abiVersionFn;
  _AddSmokeDart? _addSmokeFn;
  _GifGetProgressDart? _gifProgressFn;
  _GifCancelDart? _gifCancelFn;

  void _ensureLoaded() {
    if (_attemptedLoad) return;
    _attemptedLoad = true;
    if (!Platform.isAndroid) return;
    try {
      final lib = ffi.DynamicLibrary.open(libraryName);
      _abiVersionFn = lib.lookupFunction<_AbiVersionNative, _AbiVersionDart>(
        'galliera_core_abi_version',
      );
      _addSmokeFn = lib.lookupFunction<_AddSmokeNative, _AddSmokeDart>(
        'galliera_core_add_smoke',
      );
      try {
        _gifProgressFn = lib
            .lookupFunction<_GifGetProgressNative, _GifGetProgressDart>(
              'galliera_core_gif_get_progress',
            );
        _gifCancelFn = lib.lookupFunction<_GifCancelNative, _GifCancelDart>(
          'galliera_core_gif_cancel',
        );
      } catch (_) {
        // Tetap kompatibel bila .so versi ABI 1 masih terpasang.
        _gifProgressFn = null;
        _gifCancelFn = null;
      }
      _lib = lib;
    } catch (_) {
      _lib = null;
      _abiVersionFn = null;
      _addSmokeFn = null;
      _gifProgressFn = null;
      _gifCancelFn = null;
    }
  }

  /// True jika `libgalliera_core.so` berhasil dimuat di Android.
  bool get isAvailable {
    _ensureLoaded();
    return _lib != null;
  }

  /// True jika engine GIF & olah gambar Rust (ABI >= 2) tersedia.
  bool get supportsGifEngine {
    final ver = abiVersion();
    return ver != null && ver >= 2 && _gifCancelFn != null;
  }

  /// Versi ABI `galliera_core`, atau `null` bila library native tidak tersedia.
  int? abiVersion() {
    _ensureLoaded();
    return _abiVersionFn?.call();
  }

  /// Uji panggilan FFI sederhana (`a + b`), atau `null` bila tidak tersedia.
  int? addSmoke(int a, int b) {
    _ensureLoaded();
    return _addSmokeFn?.call(a, b);
  }

  /// ID job GIF monotonik (mulai dari 1).
  int nextGifJobId() => ++_gifJobCounter;

  /// Progres encode GIF aktif (`0..1000`), atau `0` bila Rust tidak tersedia.
  int getGifProgress() {
    _ensureLoaded();
    return _gifProgressFn?.call() ?? 0;
  }

  /// Batalkan job encode GIF Rust yang sedang berjalan di Isolate lain.
  void cancelGifEncode(int jobId) {
    _ensureLoaded();
    if (jobId > 0) _gifCancelFn?.call(jobId);
  }

  /// Analisis luma & deteksi bar hitam letterbox pada bytes gambar di Isolate
  /// terpisah. Mengembalikan `null` bila Rust tidak tersedia atau decode gagal.
  Future<FrameMetrics?> analyzeFrameBytes(Uint8List bytes) async {
    if (bytes.isEmpty || !isAvailable) return null;
    try {
      return await Isolate.run(() => _runAnalyzeInIsolate(bytes));
    } catch (_) {
      return null;
    }
  }

  /// Olah satu file gambar di Rust (orientasi EXIF, resize SIMD proporsional,
  /// matriks warna 4x5 opsional, simpan atomik).
  Future<bool> processImageFile({
    required String inputPath,
    required String outputPath,
    int maxLongSide = 0,
    int quality = 90,
    List<double>? colorMatrix,
  }) async {
    if (inputPath.isEmpty || outputPath.isEmpty || !supportsGifEngine) {
      return false;
    }
    if (colorMatrix != null && colorMatrix.length != 20) {
      return false;
    }
    final matrixCopy = colorMatrix == null
        ? null
        : List<double>.unmodifiable(colorMatrix);
    try {
      final rc = await Isolate.run(
        () => _runProcessImageInIsolate(
          inputPath,
          outputPath,
          maxLongSide,
          quality,
          matrixCopy,
        ),
      );
      return rc == 1;
    } catch (_) {
      return false;
    }
  }

  /// Encode rangkaian frame menjadi GIF 2-pass streaming di Rust (berjalan di
  /// Isolate terpisah dengan polling progres atomik).
  ///
  /// Mengembalikan `1` = sukses, `0` = dibatalkan, `-1` = gagal / tak tersedia.
  Future<int> encodeGifFrames({
    required int jobId,
    required List<GifFrameSpec> frames,
    required String outputPath,
    int fps = 15,
    int maxLongSide = 654,
    List<double>? colorMatrix,
    ValueChanged<double>? onProgress,
  }) async {
    if (frames.isEmpty || outputPath.isEmpty || !supportsGifEngine) {
      return -1;
    }
    if (colorMatrix != null && colorMatrix.length != 20) {
      return -1;
    }
    final buffer = StringBuffer();
    for (final frame in frames) {
      final path = frame.path;
      if (path.isEmpty || path.contains('\n') || path.contains('\t')) continue;
      if (frame.barPct > 0.001) {
        buffer
          ..write(path)
          ..write('\t')
          ..write(frame.barPct.clamp(0.0, 0.45).toStringAsFixed(4))
          ..write('\n');
      } else {
        buffer
          ..write(path)
          ..write('\n');
      }
    }
    final spec = buffer.toString();
    if (spec.isEmpty) return -1;

    final matrixCopy = colorMatrix == null
        ? null
        : List<double>.unmodifiable(colorMatrix);

    Timer? progressTimer;
    if (onProgress != null) {
      progressTimer = Timer.periodic(const Duration(milliseconds: 60), (_) {
        onProgress((getGifProgress() / 1000.0).clamp(0.0, 1.0));
      });
    }
    try {
      final rc = await Isolate.run(
        () => _runGifEncodeInIsolate(
          jobId,
          spec,
          outputPath,
          fps,
          maxLongSide,
          matrixCopy,
        ),
      );
      if (rc == 1) onProgress?.call(1.0);
      return rc;
    } catch (_) {
      return -1;
    } finally {
      progressTimer?.cancel();
    }
  }

  /// Buat thumbnail persegi JPEG secara paralel di Rust (berjalan di Isolate
  /// terpisah agar UI thread tetap mulus). Mengembalikan jumlah thumbnail baru.
  Future<int> generateThumbsBatch(
    List<ThumbBatchPair> pairs, {
    int size = 256,
    int quality = 78,
    int maxThreads = 2,
  }) async {
    if (pairs.isEmpty || !isAvailable) return 0;
    final buffer = StringBuffer();
    for (final pair in pairs) {
      final input = pair.inputPath;
      final output = pair.outputPath;
      if (input.isEmpty ||
          output.isEmpty ||
          input.contains('\n') ||
          input.contains('\t') ||
          output.contains('\n') ||
          output.contains('\t')) {
        continue;
      }
      buffer
        ..write(input)
        ..write('\t')
        ..write(output)
        ..write('\n');
    }
    final payload = buffer.toString();
    if (payload.isEmpty) return 0;
    try {
      final result = await Isolate.run(
        () => _runBatchInIsolate(payload, size, quality, maxThreads),
      );
      return result > 0 ? result : 0;
    } catch (_) {
      return 0;
    }
  }
}
