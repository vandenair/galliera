import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../player/video_tracks_helper.dart';

/// File subtitle eksternal (hasil pemilih SAF atau deteksi sidecar lokal).
@immutable
class ExternalSubtitleFile {
  const ExternalSubtitleFile({
    required this.path,
    required this.name,
    this.isSidecar = false,
    this.isTemp = false,
  });

  final String path;
  final String name;
  final bool isSidecar;
  final bool isTemp;

  String get extension => subtitleExtensionOf(name).toUpperCase();

  @override
  bool operator ==(Object other) =>
      other is ExternalSubtitleFile &&
      other.path == path &&
      other.isSidecar == isSidecar;

  @override
  int get hashCode => Object.hash(path, isSidecar);
}

/// Hasil pemilih file subtitle eksternal via SAF.
sealed class SubtitlePickResult {
  const SubtitlePickResult();
}

final class PickedSubtitle extends SubtitlePickResult {
  const PickedSubtitle(this.file);
  final ExternalSubtitleFile file;
}

final class UnsupportedSubtitleFormat extends SubtitlePickResult {
  const UnsupportedSubtitleFormat(this.name);
  final String name;
}

final class SubtitleFileTooLarge extends SubtitlePickResult {
  const SubtitleFileTooLarge(this.name);
  final String name;
}

final class CancelledSubtitlePick extends SubtitlePickResult {
  const CancelledSubtitlePick();
}

/// Layanan pemilih file subtitle eksternal (`galliera/subtitle_picker`),
/// deteksi sidecar non-blocking, dan pembersihan cache `<cache>/subtitles/`.
abstract final class SubtitlePickerService {
  static const _channel = MethodChannel('galliera/subtitle_picker');
  static const String cacheFolderName = 'subtitles';
  static bool _staleCleaned = false;

  /// Buka pemilih file Android (SAF) untuk `.srt`, `.ass`, `.ssa`, `.vtt`.
  static Future<SubtitlePickResult> pickExternalSubtitle() async {
    final map = await _channel.invokeMapMethod<String, Object?>('pickSubtitle');
    if (map == null) return const CancelledSubtitlePick();

    final error = map['error'] as String?;
    final name = (map['name'] as String?) ?? 'subtitle';
    if (error == 'unsupported_format') {
      return UnsupportedSubtitleFormat(name);
    }
    if (error == 'file_too_large') {
      return SubtitleFileTooLarge(name);
    }

    final path = map['path'] as String?;
    if (path == null || path.isEmpty) return const CancelledSubtitlePick();
    return PickedSubtitle(ExternalSubtitleFile(path: path, name: name));
  }

  /// Deteksi ringan sidecar subtitle di folder yang sama dengan [videoPath]
  /// yang memiliki nama dasar persis sama (tanpa memblokir *first frame*).
  /// Menggabungkan pengecekan `File` Dart dan channel Android
  /// (`File` + `MediaStore.Files`). Fail-safe terhadap Scoped Storage Android.
  static Future<List<ExternalSubtitleFile>> detectSidecarSubtitles(
    String videoPath, {
    String? relativePath,
    String? title,
  }) async {
    if (videoPath.isEmpty && (title == null || title.isEmpty)) return const [];
    final found = <ExternalSubtitleFile>[];
    final seenNames = <String>{};

    // 1. Cek langsung via Dart File API (bekerja cepat & di unit test).
    if (videoPath.isNotEmpty) {
      try {
        final videoFile = File(videoPath);
        final dir = videoFile.parent;
        if (await dir.exists()) {
          final baseName = baseNameWithoutExtension(videoPath).toLowerCase();
          if (baseName.isNotEmpty) {
            await for (final entity in dir.list(followLinks: false)) {
              if (entity is! File) continue;
              final name = entity.uri.pathSegments.isEmpty
                  ? ''
                  : entity.uri.pathSegments.last;
              if (!isSupportedSubtitleFile(name)) continue;
              if (baseNameWithoutExtension(name).toLowerCase() != baseName) {
                continue;
              }
              try {
                if (await entity.exists() && await entity.length() > 0) {
                  if (seenNames.add(name.toLowerCase())) {
                    found.add(
                      ExternalSubtitleFile(
                        path: entity.path,
                        name: name,
                        isSidecar: true,
                      ),
                    );
                  }
                }
              } catch (_) {}
            }
          }
        }
      } catch (_) {}
    }

    // 2. Cek via native Android (direct File + relativePath + MediaStore.Files).
    if (Platform.isAndroid) {
      try {
        final raw = await _channel.invokeListMethod<Object?>(
          'findSidecarSubtitles',
          {
            'videoPath': videoPath,
            'relativePath': relativePath ?? '',
            'title': title ?? '',
          },
        );
        if (raw != null) {
          for (final item in raw) {
            if (item is! Map) continue;
            final path = item['path'] as String?;
            final name = item['name'] as String?;
            final isTemp = item['isTemp'] as bool? ?? false;
            if (path == null || path.isEmpty || name == null || name.isEmpty) {
              continue;
            }
            if (seenNames.add(name.toLowerCase())) {
              found.add(
                ExternalSubtitleFile(
                  path: path,
                  name: name,
                  isSidecar: true,
                  isTemp: isTemp,
                ),
              );
            }
          }
        }
      } catch (_) {
        // Dilewati bila channel tidak tersedia (mis. lingkungan test).
      }
    }

    found.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return found;
  }

  /// Hapus file cache subtitle sementara yang dibuat selama sesi pemutar.
  /// Hanya menghapus file yang berada di dalam `<cache>/subtitles/`.
  static Future<void> deleteTempFiles(Iterable<String> paths) async {
    if (paths.isEmpty) return;
    try {
      final base = await getApplicationCacheDirectory();
      final subDirPath =
          '${base.path}${Platform.pathSeparator}$cacheFolderName';
      final normalizedRoot = _normalizeDirPrefix(subDirPath);

      for (final p in paths) {
        final normalized = p.replaceAll('\\', '/');
        if (!normalized.startsWith(normalizedRoot)) continue;
        try {
          final file = File(p);
          if (await file.exists()) await file.delete();
        } catch (e) {
          debugPrint('[Subtitle] hapus temp gagal: $e');
        }
      }
    } catch (e) {
      debugPrint('[Subtitle] akses cache gagal: $e');
    }
  }

  /// Bersihkan sisa cache subtitle lama (sekali per proses aplikasi) agar
  /// file sisa crash sebelumnya tidak menumpuk di penyimpanan perangkat.
  static Future<void> cleanupStaleCache({
    Duration maxAge = const Duration(hours: 24),
  }) async {
    if (_staleCleaned) return;
    _staleCleaned = true;
    try {
      final base = await getApplicationCacheDirectory();
      final dir = Directory(
        '${base.path}${Platform.pathSeparator}$cacheFolderName',
      );
      if (!await dir.exists()) return;
      final cutoff = DateTime.now().subtract(maxAge);
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        try {
          final stat = await entity.stat();
          if (stat.modified.isBefore(cutoff)) {
            await entity.delete();
          }
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[Subtitle] bersihkan cache lama gagal: $e');
    }
  }

  static String _normalizeDirPrefix(String path) {
    final clean = path.replaceAll('\\', '/');
    return clean.endsWith('/') ? clean : '$clean/';
  }
}
