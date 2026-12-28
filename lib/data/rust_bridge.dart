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

typedef _AnalyzePhotosBatchNative =
    ffi.Pointer<Utf8> Function(ffi.Uint32, ffi.Pointer<Utf8>, ffi.Uint32);
typedef _AnalyzePhotosBatchDart =
    ffi.Pointer<Utf8> Function(int, ffi.Pointer<Utf8>, int);

typedef _FreeStringNative = ffi.Void Function(ffi.Pointer<Utf8>);
typedef _FreeStringDart = void Function(ffi.Pointer<Utf8>);

typedef _AnalysisGetProgressNative = ffi.Int32 Function();
typedef _AnalysisGetProgressDart = int Function();

typedef _AnalysisCancelNative = ffi.Void Function(ffi.Uint32);
typedef _AnalysisCancelDart = void Function(int);

typedef _VaultEncryptFileNative =
    ffi.Int32 Function(
      ffi.Uint32,
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
      ffi.Uint32,
    );
typedef _VaultEncryptFileDart =
    int Function(
      int,
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
      ffi.Pointer<ffi.Uint8>,
      int,
      int,
    );

typedef _VaultDecryptFileNative =
    ffi.Int32 Function(
      ffi.Uint32,
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
    );
typedef _VaultDecryptFileDart =
    int Function(
      int,
      ffi.Pointer<Utf8>,
      ffi.Pointer<Utf8>,
      ffi.Pointer<ffi.Uint8>,
      int,
    );

typedef _VaultGetProgressNative = ffi.Int32 Function(ffi.Uint32);
typedef _VaultGetProgressDart = int Function(int);

typedef _VaultCancelNative = ffi.Void Function(ffi.Uint32);
typedef _VaultCancelDart = void Function(int);

typedef _VaultDerivePinKeyNative =
    ffi.Int32 Function(
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
      ffi.Pointer<ffi.Uint8>,
      ffi.Size,
      ffi.Uint32,
      ffi.Pointer<ffi.Uint8>,
    );
typedef _VaultDerivePinKeyDart =
    int Function(
      ffi.Pointer<ffi.Uint8>,
      int,
      ffi.Pointer<ffi.Uint8>,
      int,
      int,
      ffi.Pointer<ffi.Uint8>,
    );

typedef _VaultRandomBytesNative =
    ffi.Int32 Function(ffi.Pointer<ffi.Uint8>, ffi.Size);
typedef _VaultRandomBytesDart = int Function(ffi.Pointer<ffi.Uint8>, int);

typedef _DetectIntrosBatchNative =
    ffi.Pointer<Utf8> Function(
      ffi.Uint32,
      ffi.Pointer<Utf8>,
      ffi.Uint32,
      ffi.Uint32,
    );
typedef _DetectIntrosBatchDart =
    ffi.Pointer<Utf8> Function(int, ffi.Pointer<Utf8>, int, int);

typedef _IntroGetProgressNative = ffi.Int32 Function();
typedef _IntroGetProgressDart = int Function();

typedef _IntroCancelNative = ffi.Void Function(ffi.Uint32);
typedef _IntroCancelDart = void Function(int);

typedef _DetectMomentsNative =
    ffi.Pointer<Utf8> Function(
      ffi.Uint32,
      ffi.Pointer<Utf8>,
      ffi.Uint32,
      ffi.Pointer<Utf8>,
      ffi.Uint32,
      ffi.Uint32,
      ffi.Float,
      ffi.Uint32,
      ffi.Uint32,
      ffi.Float,
    );
typedef _DetectMomentsDart =
    ffi.Pointer<Utf8> Function(
      int,
      ffi.Pointer<Utf8>,
      int,
      ffi.Pointer<Utf8>,
      int,
      int,
      double,
      int,
      int,
      double,
    );

typedef _DetectMomentsV2Native =
    ffi.Pointer<Utf8> Function(
      ffi.Uint32,
      ffi.Pointer<Utf8>,
      ffi.Uint32,
      ffi.Pointer<Utf8>,
      ffi.Uint32,
      ffi.Uint32,
      ffi.Uint32,
      ffi.Float,
      ffi.Uint32,
      ffi.Uint32,
      ffi.Float,
    );
typedef _DetectMomentsV2Dart =
    ffi.Pointer<Utf8> Function(
      int,
      ffi.Pointer<Utf8>,
      int,
      ffi.Pointer<Utf8>,
      int,
      int,
      int,
      double,
      int,
      int,
      double,
    );

typedef _MomentGetProgressNative = ffi.Int32 Function(ffi.Uint32);
typedef _MomentGetProgressDart = int Function(int);

typedef _MomentCancelNative = ffi.Void Function(ffi.Uint32);
typedef _MomentCancelDart = void Function(int);

/// Status operasi enkripsi/dekripsi streaming Private Vault (`GLV1`, ABI >= 4).
enum VaultCryptoStatus {
  ok,
  cancelled,
  invalidArgs,
  ioError,
  invalidFormat,
  authFailed,
  unsupported;

  static VaultCryptoStatus fromCode(int code) => switch (code) {
    1 => VaultCryptoStatus.ok,
    0 => VaultCryptoStatus.cancelled,
    -1 => VaultCryptoStatus.invalidArgs,
    -2 => VaultCryptoStatus.ioError,
    -3 => VaultCryptoStatus.invalidFormat,
    -4 => VaultCryptoStatus.authFailed,
    _ => VaultCryptoStatus.unsupported,
  };
}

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

/// Jenis penanda momen (`beat`/`scene` otomatis dari Rust ABI >= 6, atau
/// `manual` buatan pengguna di Editor Klip `F12b-tsf`).
enum MomentKind {
  beat,
  scene,
  manual;

  static MomentKind? fromWire(String raw) => switch (raw.trim().toLowerCase()) {
    'beat' => MomentKind.beat,
    'scene' => MomentKind.scene,
    'manual' => MomentKind.manual,
    _ => null,
  };

  String get wire => name;
}

/// Mode deteksi momen otomatis (`I3d-core`, ABI >= 6).
enum MomentDetectionMode {
  all(0),
  beatOnly(1),
  sceneOnly(2);

  const MomentDetectionMode(this.nativeCode);
  final int nativeCode;
}

/// Satu penanda puncak audio (`beat`) atau perpindahan adegan (`scene`).
@immutable
class MomentMarker {
  const MomentMarker({
    required this.timestampMs,
    required this.kind,
    required this.strength,
  });

  final int timestampMs;
  final MomentKind kind;

  /// Kekuatan relatif ternormalisasi (`0.0..1.0`).
  final double strength;

  Map<String, Object> toJson() => {
    't': timestampMs,
    'k': kind.wire,
    's': strength,
  };

  static MomentMarker? fromJson(Map<Object?, Object?> map) {
    final t = (map['t'] as num?)?.toInt();
    final kindRaw = map['k'] as String?;
    final s = (map['s'] as num?)?.toDouble();
    if (t == null || t < 0 || kindRaw == null || s == null || s.isNaN) {
      return null;
    }
    final kind = MomentKind.fromWire(kindRaw);
    if (kind == null) return null;
    return MomentMarker(
      timestampMs: t,
      kind: kind,
      strength: s.clamp(0.0, 1.0),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MomentMarker &&
      other.timestampMs == timestampMs &&
      other.kind == kind &&
      (other.strength - strength).abs() < 1e-6;

  @override
  int get hashCode => Object.hash(timestampMs, kind, strength);

  @override
  String toString() =>
      'MomentMarker(${timestampMs}ms, ${kind.wire}, ${strength.toStringAsFixed(3)})';
}

/// Parse TSV `<timestamp_ms>\t<kind>\t<strength>\n` dari `galliera_core_detect_moments`.
List<MomentMarker> parseMomentsTsv(String raw) {
  final markers = <MomentMarker>[];
  for (final line in raw.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) continue;
    final parts = trimmed.split('\t');
    if (parts.length != 3) continue;
    final ts = int.tryParse(parts[0]);
    final kind = MomentKind.fromWire(parts[1]);
    final strength = double.tryParse(parts[2]);
    if (ts == null ||
        ts < 0 ||
        kind == null ||
        strength == null ||
        strength.isNaN) {
      continue;
    }
    markers.add(
      MomentMarker(
        timestampMs: ts,
        kind: kind,
        strength: strength.clamp(0.0, 1.0),
      ),
    );
  }
  return markers;
}

/// Hasil deteksi segmen intro lintas episode dari engine Rust `galliera_core`
/// (ABI >= 5).
@immutable
class DetectedIntroSegment {
  const DetectedIntroSegment({
    required this.index,
    required this.path,
    required this.startMs,
    required this.endMs,
    required this.confidence,
  });

  final int index;
  final String path;
  final int startMs;
  final int endMs;
  final double confidence;
}

/// Hasil analisis visual satu foto dari engine Rust `galliera_core` (ABI >= 3).
///
/// Nilai [dHash] dan [pHash] di-*parse* sekali ke integer 64-bit agar
/// perhitungan jarak Hamming saat klastering menggunakan operasi bitwise `^`
/// tanpa *parse* hex berulang.
@immutable
class PhotoVisualHash {
  const PhotoVisualHash({
    required this.index,
    required this.path,
    required this.dHash,
    required this.pHash,
    required this.blurScore,
  });

  final int index;
  final String path;
  final int dHash;
  final int pHash;
  final double blurScore;

  String get dHashHex => formatHash64Hex(dHash);
  String get pHashHex => formatHash64Hex(pHash);

  /// Parse string hex 64-bit (hingga 16 karakter) secara aman termasuk bit-63
  /// (`0x8000000000000000`–`0xffffffffffffffff`) tanpa `FormatException`.
  static int parseHash64Hex(String hex) {
    var clean = hex.trim().toLowerCase();
    if (clean.startsWith('0x')) clean = clean.substring(2);
    if (clean.isEmpty) return 0;
    final padded = clean.length >= 16
        ? clean.substring(clean.length - 16)
        : clean.padLeft(16, '0');
    final hi = int.parse(padded.substring(0, 8), radix: 16);
    final lo = int.parse(padded.substring(8, 16), radix: 16);
    return (hi << 32) | lo;
  }

  /// Format integer 64-bit menjadi string hex 16 karakter *lowercase*.
  /// Dipisah 2×32-bit karena `toRadixString(16)` di Dart VM tetap menambahkan
  /// tanda `-` pada nilai dengan bit-63 menyala.
  static String formatHash64Hex(int hash) {
    final hi = ((hash >>> 32) & 0xffffffff).toRadixString(16).padLeft(8, '0');
    final lo = (hash & 0xffffffff).toRadixString(16).padLeft(8, '0');
    return '$hi$lo';
  }
}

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

String? _runAnalyzePhotosInIsolate(
  int jobId,
  String pathsPayload,
  int maxThreads,
) {
  final lib = ffi.DynamicLibrary.open(RustBridge.libraryName);
  final batchFn = lib
      .lookupFunction<_AnalyzePhotosBatchNative, _AnalyzePhotosBatchDart>(
        'galliera_core_analyze_photos_batch',
      );
  final freeFn = lib.lookupFunction<_FreeStringNative, _FreeStringDart>(
    'galliera_core_free_string',
  );
  final inPtr = pathsPayload.toNativeUtf8();
  try {
    final resPtr = batchFn(jobId, inPtr, maxThreads);
    if (resPtr == ffi.nullptr) return null;
    try {
      return resPtr.toDartString();
    } finally {
      freeFn(resPtr);
    }
  } finally {
    calloc.free(inPtr);
  }
}

// Top-level spawner agar closure yang dikirim ke `Isolate.run` tidak pernah
// berbagi lexical `Context` dengan `this` (`RustBridge` / `DynamicLibrary`)
// atau callback `onProgress` (`State` widget) yang tidak bisa dikirim lintas isolate.
Future<int> _spawnBatchIsolate(
  String payload,
  int size,
  int quality,
  int maxThreads,
) => Isolate.run(() => _runBatchInIsolate(payload, size, quality, maxThreads));

Future<FrameMetrics?> _spawnAnalyzeFrameIsolate(Uint8List bytes) =>
    Isolate.run(() => _runAnalyzeInIsolate(bytes));

Future<int> _spawnProcessImageIsolate(
  String inputPath,
  String outputPath,
  int maxLongSide,
  int quality,
  List<double>? colorMatrix,
) => Isolate.run(
  () => _runProcessImageInIsolate(
    inputPath,
    outputPath,
    maxLongSide,
    quality,
    colorMatrix,
  ),
);

Future<int> _spawnGifEncodeIsolate(
  int jobId,
  String spec,
  String outputPath,
  int fps,
  int maxLongSide,
  List<double>? colorMatrix,
) => Isolate.run(
  () => _runGifEncodeInIsolate(
    jobId,
    spec,
    outputPath,
    fps,
    maxLongSide,
    colorMatrix,
  ),
);

Future<String?> _spawnAnalyzePhotosIsolate(
  int jobId,
  String payload,
  int maxThreads,
) => Isolate.run(() => _runAnalyzePhotosInIsolate(jobId, payload, maxThreads));

int _runVaultEncryptInIsolate(
  int jobId,
  String inputPath,
  String outputPath,
  Uint8List keyCopy,
  int chunkSize,
) {
  final lib = ffi.DynamicLibrary.open(RustBridge.libraryName);
  final fn = lib.lookupFunction<_VaultEncryptFileNative, _VaultEncryptFileDart>(
    'galliera_core_vault_encrypt_file',
  );
  final inPtr = inputPath.toNativeUtf8();
  final outPtr = outputPath.toNativeUtf8();
  final keyPtr = calloc<ffi.Uint8>(keyCopy.length);
  try {
    keyPtr.asTypedList(keyCopy.length).setAll(0, keyCopy);
    return fn(jobId, inPtr, outPtr, keyPtr, keyCopy.length, chunkSize);
  } finally {
    keyPtr.asTypedList(keyCopy.length).fillRange(0, keyCopy.length, 0);
    keyCopy.fillRange(0, keyCopy.length, 0);
    calloc.free(keyPtr);
    calloc.free(inPtr);
    calloc.free(outPtr);
  }
}

int _runVaultDecryptInIsolate(
  int jobId,
  String inputPath,
  String outputPath,
  Uint8List keyCopy,
) {
  final lib = ffi.DynamicLibrary.open(RustBridge.libraryName);
  final fn = lib.lookupFunction<_VaultDecryptFileNative, _VaultDecryptFileDart>(
    'galliera_core_vault_decrypt_file',
  );
  final inPtr = inputPath.toNativeUtf8();
  final outPtr = outputPath.toNativeUtf8();
  final keyPtr = calloc<ffi.Uint8>(keyCopy.length);
  try {
    keyPtr.asTypedList(keyCopy.length).setAll(0, keyCopy);
    return fn(jobId, inPtr, outPtr, keyPtr, keyCopy.length);
  } finally {
    keyPtr.asTypedList(keyCopy.length).fillRange(0, keyCopy.length, 0);
    keyCopy.fillRange(0, keyCopy.length, 0);
    calloc.free(keyPtr);
    calloc.free(inPtr);
    calloc.free(outPtr);
  }
}

Uint8List? _runVaultDerivePinKeyInIsolate(
  Uint8List pinBytes,
  Uint8List saltCopy,
  int iterations,
) {
  final lib = ffi.DynamicLibrary.open(RustBridge.libraryName);
  final fn = lib
      .lookupFunction<_VaultDerivePinKeyNative, _VaultDerivePinKeyDart>(
        'galliera_core_vault_derive_pin_key',
      );
  final pinPtr = calloc<ffi.Uint8>(pinBytes.length);
  final saltPtr = calloc<ffi.Uint8>(saltCopy.length);
  final outPtr = calloc<ffi.Uint8>(32);
  try {
    pinPtr.asTypedList(pinBytes.length).setAll(0, pinBytes);
    saltPtr.asTypedList(saltCopy.length).setAll(0, saltCopy);
    final rc = fn(
      pinPtr,
      pinBytes.length,
      saltPtr,
      saltCopy.length,
      iterations,
      outPtr,
    );
    if (rc != 1) return null;
    return Uint8List.fromList(outPtr.asTypedList(32));
  } finally {
    pinPtr.asTypedList(pinBytes.length).fillRange(0, pinBytes.length, 0);
    pinBytes.fillRange(0, pinBytes.length, 0);
    outPtr.asTypedList(32).fillRange(0, 32, 0);
    calloc.free(pinPtr);
    calloc.free(saltPtr);
    calloc.free(outPtr);
  }
}

Uint8List? _runVaultRandomBytesInIsolate(int length) {
  final lib = ffi.DynamicLibrary.open(RustBridge.libraryName);
  final fn = lib.lookupFunction<_VaultRandomBytesNative, _VaultRandomBytesDart>(
    'galliera_core_vault_random_bytes',
  );
  final outPtr = calloc<ffi.Uint8>(length);
  try {
    final rc = fn(outPtr, length);
    if (rc != 1) return null;
    return Uint8List.fromList(outPtr.asTypedList(length));
  } finally {
    outPtr.asTypedList(length).fillRange(0, length, 0);
    calloc.free(outPtr);
  }
}

Future<int> _spawnVaultEncryptIsolate(
  int jobId,
  String inputPath,
  String outputPath,
  Uint8List keyCopy,
  int chunkSize,
) => Isolate.run(
  () => _runVaultEncryptInIsolate(
    jobId,
    inputPath,
    outputPath,
    keyCopy,
    chunkSize,
  ),
);

Future<int> _spawnVaultDecryptIsolate(
  int jobId,
  String inputPath,
  String outputPath,
  Uint8List keyCopy,
) => Isolate.run(
  () => _runVaultDecryptInIsolate(jobId, inputPath, outputPath, keyCopy),
);

Future<Uint8List?> _spawnVaultDerivePinKeyIsolate(
  Uint8List pinBytes,
  Uint8List saltCopy,
  int iterations,
) => Isolate.run(
  () => _runVaultDerivePinKeyInIsolate(pinBytes, saltCopy, iterations),
);

Future<Uint8List?> _spawnVaultRandomBytesIsolate(int length) =>
    Isolate.run(() => _runVaultRandomBytesInIsolate(length));

String? _runDetectIntrosInIsolate(
  int jobId,
  String pathsPayload,
  int sampleRate,
  int maxThreads,
) {
  final lib = ffi.DynamicLibrary.open(RustBridge.libraryName);
  final fn = lib
      .lookupFunction<_DetectIntrosBatchNative, _DetectIntrosBatchDart>(
        'galliera_core_detect_intros_batch',
      );
  final freeFn = lib.lookupFunction<_FreeStringNative, _FreeStringDart>(
    'galliera_core_free_string',
  );
  final pathsPtr = pathsPayload.toNativeUtf8();
  ffi.Pointer<Utf8> outPtr = ffi.nullptr;
  try {
    outPtr = fn(jobId, pathsPtr, sampleRate, maxThreads);
    if (outPtr == ffi.nullptr) return null;
    return outPtr.toDartString();
  } finally {
    calloc.free(pathsPtr);
    if (outPtr != ffi.nullptr) freeFn(outPtr);
  }
}

Future<String?> _spawnDetectIntrosIsolate(
  int jobId,
  String payload,
  int sampleRate,
  int maxThreads,
) => Isolate.run(
  () => _runDetectIntrosInIsolate(jobId, payload, sampleRate, maxThreads),
);

String? _runDetectMomentsInIsolate(
  int jobId,
  String pcmPath,
  int sampleRate,
  String lumaPath,
  int frameW,
  int frameH,
  int frameChannels,
  double lumaFps,
  int mode,
  int minCooldownMs,
  double sensitivity,
  bool useV2,
) {
  final lib = ffi.DynamicLibrary.open(RustBridge.libraryName);
  final freeFn = lib.lookupFunction<_FreeStringNative, _FreeStringDart>(
    'galliera_core_free_string',
  );
  final pcmPtr = pcmPath.isEmpty ? ffi.nullptr : pcmPath.toNativeUtf8();
  final lumaPtr = lumaPath.isEmpty ? ffi.nullptr : lumaPath.toNativeUtf8();
  ffi.Pointer<Utf8> outPtr = ffi.nullptr;
  try {
    if (useV2) {
      final fnV2 = lib
          .lookupFunction<_DetectMomentsV2Native, _DetectMomentsV2Dart>(
            'galliera_core_detect_moments_v2',
          );
      outPtr = fnV2(
        jobId,
        pcmPtr,
        sampleRate,
        lumaPtr,
        frameW,
        frameH,
        frameChannels,
        lumaFps,
        mode,
        minCooldownMs,
        sensitivity,
      );
    } else {
      final fn = lib.lookupFunction<_DetectMomentsNative, _DetectMomentsDart>(
        'galliera_core_detect_moments',
      );
      outPtr = fn(
        jobId,
        pcmPtr,
        sampleRate,
        lumaPtr,
        frameW,
        frameH,
        lumaFps,
        mode,
        minCooldownMs,
        sensitivity,
      );
    }
    if (outPtr == ffi.nullptr) return null;
    return outPtr.toDartString();
  } finally {
    if (pcmPtr != ffi.nullptr) calloc.free(pcmPtr);
    if (lumaPtr != ffi.nullptr) calloc.free(lumaPtr);
    if (outPtr != ffi.nullptr) freeFn(outPtr);
  }
}

Future<String?> _spawnDetectMomentsIsolate(
  int jobId,
  String pcmPath,
  int sampleRate,
  String lumaPath,
  int frameW,
  int frameH,
  int frameChannels,
  double lumaFps,
  int mode,
  int minCooldownMs,
  double sensitivity,
  bool useV2,
) => Isolate.run(
  () => _runDetectMomentsInIsolate(
    jobId,
    pcmPath,
    sampleRate,
    lumaPath,
    frameW,
    frameH,
    frameChannels,
    lumaFps,
    mode,
    minCooldownMs,
    sensitivity,
    useV2,
  ),
);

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
  int _analysisJobCounter = 0;
  int _vaultJobCounter = 0;
  int _introJobCounter = 0;
  int _momentJobCounter = 0;
  String? _lastAnalysisError;

  /// Ringkasan error terakhir dari `analyzePhotosBatch` (untuk diagnostik UI
  /// pada build release tanpa logcat).
  String? get lastAnalysisError => _lastAnalysisError;

  _AbiVersionDart? _abiVersionFn;
  _AddSmokeDart? _addSmokeFn;
  _GifGetProgressDart? _gifProgressFn;
  _GifCancelDart? _gifCancelFn;
  _AnalysisGetProgressDart? _analysisProgressFn;
  _AnalysisCancelDart? _analysisCancelFn;
  _VaultGetProgressDart? _vaultProgressFn;
  _VaultCancelDart? _vaultCancelFn;
  _IntroGetProgressDart? _introProgressFn;
  _IntroCancelDart? _introCancelFn;
  _MomentGetProgressDart? _momentProgressFn;
  _MomentCancelDart? _momentCancelFn;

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
      try {
        _analysisProgressFn = lib
            .lookupFunction<
              _AnalysisGetProgressNative,
              _AnalysisGetProgressDart
            >('galliera_core_analysis_get_progress');
        _analysisCancelFn = lib
            .lookupFunction<_AnalysisCancelNative, _AnalysisCancelDart>(
              'galliera_core_analysis_cancel',
            );
      } catch (_) {
        // Tetap kompatibel bila .so versi ABI < 3 masih terpasang.
        _analysisProgressFn = null;
        _analysisCancelFn = null;
      }
      try {
        _vaultProgressFn = lib
            .lookupFunction<_VaultGetProgressNative, _VaultGetProgressDart>(
              'galliera_core_vault_get_progress',
            );
        _vaultCancelFn = lib
            .lookupFunction<_VaultCancelNative, _VaultCancelDart>(
              'galliera_core_vault_cancel',
            );
      } catch (_) {
        // Tetap kompatibel bila .so versi ABI < 4 masih terpasang.
        _vaultProgressFn = null;
        _vaultCancelFn = null;
      }
      try {
        _introProgressFn = lib
            .lookupFunction<_IntroGetProgressNative, _IntroGetProgressDart>(
              'galliera_core_intro_get_progress',
            );
        _introCancelFn = lib
            .lookupFunction<_IntroCancelNative, _IntroCancelDart>(
              'galliera_core_intro_cancel',
            );
      } catch (_) {
        // Tetap kompatibel bila .so versi ABI < 5 masih terpasang.
        _introProgressFn = null;
        _introCancelFn = null;
      }
      try {
        _momentProgressFn = lib
            .lookupFunction<_MomentGetProgressNative, _MomentGetProgressDart>(
              'galliera_core_moment_get_progress',
            );
        _momentCancelFn = lib
            .lookupFunction<_MomentCancelNative, _MomentCancelDart>(
              'galliera_core_moment_cancel',
            );
      } catch (_) {
        // Tetap kompatibel bila .so versi ABI < 6 masih terpasang.
        _momentProgressFn = null;
        _momentCancelFn = null;
      }
      _lib = lib;
    } catch (_) {
      _lib = null;
      _abiVersionFn = null;
      _addSmokeFn = null;
      _gifProgressFn = null;
      _gifCancelFn = null;
      _analysisProgressFn = null;
      _analysisCancelFn = null;
      _vaultProgressFn = null;
      _vaultCancelFn = null;
      _introProgressFn = null;
      _introCancelFn = null;
      _momentProgressFn = null;
      _momentCancelFn = null;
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

  /// True jika engine analisis duplikat & buram Rust (ABI >= 3) tersedia.
  bool get supportsPhotoAnalysis {
    final ver = abiVersion();
    return ver != null && ver >= 3 && _analysisCancelFn != null;
  }

  /// True jika engine enkripsi streaming Private Vault Rust (ABI >= 4) tersedia.
  bool get supportsVaultCrypto {
    final ver = abiVersion();
    return ver != null && ver >= 4 && _vaultCancelFn != null;
  }

  /// True jika engine deteksi intro lintas episode Rust (ABI >= 5) tersedia.
  bool get supportsIntroDetection {
    final ver = abiVersion();
    return ver != null && ver >= 5 && _introCancelFn != null;
  }

  /// True jika engine deteksi beat & scene cut Rust (ABI >= 6) tersedia.
  bool get supportsMomentDetection {
    final ver = abiVersion();
    return ver != null && ver >= 6 && _momentCancelFn != null;
  }

  /// True jika engine deteksi momen **v2** (FFT `specflux+HFC` + `rgb24`
  /// HSV/Chroma & flash rejection, ABI >= 7) tersedia.
  bool get supportsMomentDetectionV2 {
    final ver = abiVersion();
    return ver != null && ver >= 7 && _momentCancelFn != null;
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

  /// ID job analisis foto monotonik (mulai dari 1).
  int nextAnalysisJobId() => ++_analysisJobCounter;

  /// Progres batch analisis foto aktif (`0..1000`), atau `0` bila tak tersedia.
  int getAnalysisProgress() {
    _ensureLoaded();
    return _analysisProgressFn?.call() ?? 0;
  }

  /// Batalkan job analisis foto Rust yang sedang berjalan di Isolate lain.
  void cancelPhotoAnalysis(int jobId) {
    _ensureLoaded();
    if (jobId > 0) _analysisCancelFn?.call(jobId);
  }

  /// ID job vault monotonik (mulai dari 1).
  int nextVaultJobId() => ++_vaultJobCounter;

  /// Progres job enkripsi/dekripsi vault (`0..1000`), atau `0` bila tak tersedia.
  int getVaultProgress(int jobId) {
    _ensureLoaded();
    if (jobId <= 0) return 0;
    return _vaultProgressFn?.call(jobId) ?? 0;
  }

  /// Batalkan job enkripsi/dekripsi vault yang sedang berjalan.
  void cancelVaultJob(int jobId) {
    _ensureLoaded();
    if (jobId > 0) _vaultCancelFn?.call(jobId);
  }

  /// ID job deteksi intro monotonik (mulai dari 1).
  int nextIntroJobId() => ++_introJobCounter;

  /// Progres deteksi intro aktif (`0..1000`), atau `0` bila tak tersedia.
  int getIntroProgress() {
    _ensureLoaded();
    return _introProgressFn?.call() ?? 0;
  }

  /// Batalkan job deteksi intro Rust yang sedang berjalan di Isolate lain.
  void cancelIntroDetection(int jobId) {
    _ensureLoaded();
    if (jobId > 0) _introCancelFn?.call(jobId);
  }

  /// ID job deteksi momen monotonik (mulai dari 1).
  int nextMomentJobId() => ++_momentJobCounter;

  /// Progres deteksi momen (`0..1000`), atau `0` bila tak tersedia.
  int getMomentProgress(int jobId) {
    _ensureLoaded();
    if (jobId <= 0) return 0;
    return _momentProgressFn?.call(jobId) ?? 0;
  }

  /// Batalkan job deteksi momen Rust yang sedang berjalan di Isolate lain.
  void cancelMomentJob(int jobId) {
    _ensureLoaded();
    if (jobId > 0) _momentCancelFn?.call(jobId);
  }

  /// Deteksi puncak audio (*beat*) dan/atau perubahan adegan (*scene cut*)
  /// dari file PCM mono `i16` dan/atau raw frame (`gray` / `rgb24`) di Isolate terpisah.
  Future<List<MomentMarker>?> detectMoments({
    required int jobId,
    String pcmPath = '',
    int sampleRate = 8000,
    String lumaPath = '',
    int frameW = 64,
    int frameH = 36,
    int frameChannels = 1,
    double lumaFps = 3.0,
    MomentDetectionMode mode = MomentDetectionMode.all,
    int minCooldownMs = 1500,
    double sensitivity = 1.0,
    ValueChanged<double>? onProgress,
  }) async {
    if (!supportsMomentDetection) return null;
    if (pcmPath.isEmpty && lumaPath.isEmpty) {
      onProgress?.call(1.0);
      return const [];
    }

    final useV2 = supportsMomentDetectionV2;
    Timer? progressTimer;
    if (onProgress != null) {
      progressTimer = Timer.periodic(const Duration(milliseconds: 60), (_) {
        onProgress((getMomentProgress(jobId) / 1000.0).clamp(0.0, 1.0));
      });
    }
    try {
      final raw = await _spawnDetectMomentsIsolate(
        jobId,
        pcmPath,
        sampleRate,
        lumaPath,
        frameW,
        frameH,
        frameChannels,
        lumaFps,
        mode.nativeCode,
        minCooldownMs,
        sensitivity,
        useV2,
      );
      if (raw == null) return null;
      onProgress?.call(1.0);
      return parseMomentsTsv(raw);
    } catch (e) {
      debugPrint('[RustBridge] detectMoments gagal: $e');
      return null;
    } finally {
      progressTimer?.cancel();
    }
  }

  /// Deteksi segmen intro lintas episode dari daftar path file PCM mono `i16`
  /// little-endian (berjalan di Isolate terpisah via fungsi top-level).
  Future<List<DetectedIntroSegment>?> detectIntrosBatch({
    required int jobId,
    required List<String> pcmPaths,
    int sampleRate = 8000,
    int maxThreads = 2,
    ValueChanged<double>? onProgress,
  }) async {
    if (!supportsIntroDetection) return null;
    if (pcmPaths.length < 2) {
      onProgress?.call(1.0);
      return const [];
    }

    final payload = pcmPaths.map((p) => p.replaceAll('\n', '')).join('\n');
    Timer? progressTimer;
    if (onProgress != null) {
      progressTimer = Timer.periodic(const Duration(milliseconds: 60), (_) {
        onProgress((getIntroProgress() / 1000.0).clamp(0.0, 1.0));
      });
    }
    try {
      final raw = await _spawnDetectIntrosIsolate(
        jobId,
        payload,
        sampleRate,
        maxThreads,
      );
      if (raw == null) return null;
      onProgress?.call(1.0);
      final results = <DetectedIntroSegment>[];
      for (final line in raw.split('\n')) {
        if (line.isEmpty) continue;
        final parts = line.split('\t');
        if (parts.length != 4) continue;
        final idx = int.tryParse(parts[0]);
        final startMs = int.tryParse(parts[1]);
        final endMs = int.tryParse(parts[2]);
        final confidence = double.tryParse(parts[3]);
        if (idx == null ||
            startMs == null ||
            endMs == null ||
            confidence == null ||
            idx < 0 ||
            idx >= pcmPaths.length ||
            endMs <= startMs) {
          continue;
        }
        results.add(
          DetectedIntroSegment(
            index: idx,
            path: pcmPaths[idx],
            startMs: startMs,
            endMs: endMs,
            confidence: confidence.clamp(0.0, 1.0),
          ),
        );
      }
      return results;
    } catch (e) {
      debugPrint('[RustBridge] detectIntrosBatch gagal: $e');
      return null;
    } finally {
      progressTimer?.cancel();
    }
  }

  /// Enkripsi file secara *chunked streaming* (`GLV1`, `ChaCha20-Poly1305`)
  /// di Isolate terpisah. Buffer kunci otomatis dinolkan setelah dipakai.
  Future<VaultCryptoStatus> vaultEncryptFile({
    required int jobId,
    required String inputPath,
    required String outputPath,
    required Uint8List key,
    int chunkSize = 256 * 1024,
    ValueChanged<double>? onProgress,
  }) async {
    if (inputPath.isEmpty || outputPath.isEmpty || key.length != 32) {
      return VaultCryptoStatus.invalidArgs;
    }
    if (!supportsVaultCrypto) return VaultCryptoStatus.unsupported;

    final keyCopy = Uint8List.fromList(key);
    Timer? progressTimer;
    if (onProgress != null) {
      progressTimer = Timer.periodic(const Duration(milliseconds: 60), (_) {
        onProgress((getVaultProgress(jobId) / 1000.0).clamp(0.0, 1.0));
      });
    }
    try {
      final rc = await _spawnVaultEncryptIsolate(
        jobId,
        inputPath,
        outputPath,
        keyCopy,
        chunkSize,
      );
      if (rc == 1) onProgress?.call(1.0);
      return VaultCryptoStatus.fromCode(rc);
    } catch (e) {
      debugPrint('[RustBridge] vaultEncryptFile gagal: $e');
      return VaultCryptoStatus.ioError;
    } finally {
      progressTimer?.cancel();
      keyCopy.fillRange(0, keyCopy.length, 0);
    }
  }

  /// Dekripsi file `GLV1` secara *chunked streaming* (`ChaCha20-Poly1305`)
  /// di Isolate terpisah. Buffer kunci otomatis dinolkan setelah dipakai.
  Future<VaultCryptoStatus> vaultDecryptFile({
    required int jobId,
    required String inputPath,
    required String outputPath,
    required Uint8List key,
    ValueChanged<double>? onProgress,
  }) async {
    if (inputPath.isEmpty || outputPath.isEmpty || key.length != 32) {
      return VaultCryptoStatus.invalidArgs;
    }
    if (!supportsVaultCrypto) return VaultCryptoStatus.unsupported;

    final keyCopy = Uint8List.fromList(key);
    Timer? progressTimer;
    if (onProgress != null) {
      progressTimer = Timer.periodic(const Duration(milliseconds: 60), (_) {
        onProgress((getVaultProgress(jobId) / 1000.0).clamp(0.0, 1.0));
      });
    }
    try {
      final rc = await _spawnVaultDecryptIsolate(
        jobId,
        inputPath,
        outputPath,
        keyCopy,
      );
      if (rc == 1) onProgress?.call(1.0);
      return VaultCryptoStatus.fromCode(rc);
    } catch (e) {
      debugPrint('[RustBridge] vaultDecryptFile gagal: $e');
      return VaultCryptoStatus.ioError;
    } finally {
      progressTimer?.cancel();
      keyCopy.fillRange(0, keyCopy.length, 0);
    }
  }

  /// Derivasi kunci 32 byte dari PIN memakai `PBKDF2-HMAC-SHA256` di Rust.
  Future<Uint8List?> vaultDerivePinKey({
    required String pin,
    required Uint8List salt,
    int iterations = 100000,
  }) async {
    if (pin.isEmpty || salt.length < 8 || !supportsVaultCrypto) return null;
    final pinBytes = Uint8List.fromList(pin.codeUnits);
    final saltCopy = Uint8List.fromList(salt);
    try {
      return await _spawnVaultDerivePinKeyIsolate(
        pinBytes,
        saltCopy,
        iterations,
      );
    } catch (e) {
      debugPrint('[RustBridge] vaultDerivePinKey gagal: $e');
      return null;
    } finally {
      pinBytes.fillRange(0, pinBytes.length, 0);
    }
  }

  /// Hasilkan byte acak kriptografis (`getrandom`) dari Rust.
  Future<Uint8List?> vaultRandomBytes(int length) async {
    if (length <= 0 || !supportsVaultCrypto) return null;
    try {
      return await _spawnVaultRandomBytesIsolate(length);
    } catch (e) {
      debugPrint('[RustBridge] vaultRandomBytes gagal: $e');
      return null;
    }
  }

  /// Hitung `dHash`, `pHash`, dan skor ketajaman (*Variance of Laplacian*)
  /// untuk daftar path foto secara paralel di Rust (`rayon`).
  ///
  /// Mengembalikan `null` bila dibatalkan, Rust ABI < 3, atau error fatal.
  /// File korup / tidak terbaca di dalam batch otomatis dilewati oleh Rust.
  Future<List<PhotoVisualHash>?> analyzePhotosBatch({
    required int jobId,
    required List<String> paths,
    int maxThreads = 2,
    ValueChanged<double>? onProgress,
  }) async {
    _lastAnalysisError = null;
    if (!supportsPhotoAnalysis) {
      _lastAnalysisError = 'ABI Rust < 3';
      return null;
    }
    if (paths.isEmpty) {
      onProgress?.call(1.0);
      return const [];
    }

    final payload = paths.map((p) => p.replaceAll('\n', '')).join('\n');
    Timer? progressTimer;
    if (onProgress != null) {
      progressTimer = Timer.periodic(const Duration(milliseconds: 60), (_) {
        onProgress((getAnalysisProgress() / 1000.0).clamp(0.0, 1.0));
      });
    }
    try {
      final raw = await _spawnAnalyzePhotosIsolate(jobId, payload, maxThreads);
      if (raw == null) {
        _lastAnalysisError = 'Engine mengembalikan hasil kosong';
        return null;
      }
      onProgress?.call(1.0);
      final results = <PhotoVisualHash>[];
      for (final line in raw.split('\n')) {
        if (line.isEmpty) continue;
        final parts = line.split('\t');
        if (parts.length != 4) continue;
        final idx = int.tryParse(parts[0]);
        final blur = double.tryParse(parts[3]);
        if (idx == null || blur == null || idx < 0 || idx >= paths.length) {
          continue;
        }
        try {
          results.add(
            PhotoVisualHash(
              index: idx,
              path: paths[idx],
              dHash: PhotoVisualHash.parseHash64Hex(parts[1]),
              pHash: PhotoVisualHash.parseHash64Hex(parts[2]),
              blurScore: blur,
            ),
          );
        } on FormatException {
          continue;
        }
      }
      return results;
    } catch (e) {
      _lastAnalysisError = e.toString();
      debugPrint('[RustBridge] analyzePhotosBatch gagal: $e');
      return null;
    } finally {
      progressTimer?.cancel();
    }
  }

  /// Analisis luma & deteksi bar hitam letterbox pada bytes gambar di Isolate
  /// terpisah. Mengembalikan `null` bila Rust tidak tersedia atau decode gagal.
  Future<FrameMetrics?> analyzeFrameBytes(Uint8List bytes) async {
    if (bytes.isEmpty || !isAvailable) return null;
    try {
      return await _spawnAnalyzeFrameIsolate(bytes);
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
      final rc = await _spawnProcessImageIsolate(
        inputPath,
        outputPath,
        maxLongSide,
        quality,
        matrixCopy,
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
      final rc = await _spawnGifEncodeIsolate(
        jobId,
        spec,
        outputPath,
        fps,
        maxLongSide,
        matrixCopy,
      );
      if (rc == 1) onProgress?.call(1.0);
      return rc;
    } catch (e) {
      debugPrint('[RustBridge] encodeGifFrames gagal: $e');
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
      final result = await _spawnBatchIsolate(
        payload,
        size,
        quality,
        maxThreads,
      );
      return result > 0 ? result : 0;
    } catch (_) {
      return 0;
    }
  }
}
