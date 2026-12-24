import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _AbiVersionNative = ffi.Uint32 Function();
typedef _AbiVersionDart = int Function();

typedef _AddSmokeNative = ffi.Int32 Function(ffi.Int32, ffi.Int32);
typedef _AddSmokeDart = int Function(int, int);

typedef _GenerateThumbsBatchNative =
    ffi.Int32 Function(ffi.Pointer<Utf8>, ffi.Uint32, ffi.Uint8, ffi.Uint32);
typedef _GenerateThumbsBatchDart =
    int Function(ffi.Pointer<Utf8>, int, int, int);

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

int _runBatchInIsolate(
  String payload,
  int size,
  int quality,
  int maxThreads,
) {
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

  _AbiVersionDart? _abiVersionFn;
  _AddSmokeDart? _addSmokeFn;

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
      _lib = lib;
    } catch (_) {
      _lib = null;
      _abiVersionFn = null;
      _addSmokeFn = null;
    }
  }

  /// True jika `libgalliera_core.so` berhasil dimuat di Android.
  bool get isAvailable {
    _ensureLoaded();
    return _lib != null;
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
