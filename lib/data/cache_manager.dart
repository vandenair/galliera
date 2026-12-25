import 'dart:io';
import 'dart:isolate';

import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

import '../widgets/asset_tile.dart' show ThumbnailCache;
import 'thumb_disk_cache.dart';
import 'video_thumbs.dart';

/// Ringkasan ukuran & jumlah file cache thumbnail lokal Galliera.
class CacheStats {
  const CacheStats({
    required this.gridThumbBytes,
    required this.gridThumbFiles,
    required this.videoThumbBytes,
    required this.videoThumbFiles,
  });

  static const empty = CacheStats(
    gridThumbBytes: 0,
    gridThumbFiles: 0,
    videoThumbBytes: 0,
    videoThumbFiles: 0,
  );

  final int gridThumbBytes;
  final int gridThumbFiles;
  final int videoThumbBytes;
  final int videoThumbFiles;

  int get totalBytes => gridThumbBytes + videoThumbBytes;
  int get totalFiles => gridThumbFiles + videoThumbFiles;
  bool get isEmpty => totalBytes == 0 && totalFiles == 0;
}

/// Format ukuran byte ramah baca bahasa Indonesia (`0 B`, `12,4 KB`, `3,2 MB`).
String formatCacheSize(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${_fmtOneDecimal(kb)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${_fmtOneDecimal(mb)} MB';
  final gb = mb / 1024;
  return '${gb.toStringAsFixed(2).replaceAll('.', ',')} GB';
}

String _fmtOneDecimal(double value) {
  final text = value >= 100
      ? value.round().toString()
      : value.toStringAsFixed(1);
  return text.replaceAll('.', ',');
}

/// Hitung ukuran aktual folder `grid_thumbs_v1` dan `video_thumbs_v2` secara
/// asinkron di isolate terpisah agar UI thread tidak tersendat.
Future<CacheStats> computeCacheStats({
  Directory? gridDir,
  Directory? videoDir,
}) async {
  final String gridPath;
  final String videoPath;
  if (gridDir != null && videoDir != null) {
    gridPath = gridDir.path;
    videoPath = videoDir.path;
  } else {
    final base = await getApplicationCacheDirectory();
    final sep = Platform.pathSeparator;
    gridPath = gridDir?.path ?? '${base.path}$sep${ThumbDiskCache.folderName}';
    videoPath =
        videoDir?.path ?? '${base.path}$sep${VideoThumbs.cacheFolderName}';
  }

  final raw = await Isolate.run(() => _measureBothDirs(gridPath, videoPath));
  return CacheStats(
    gridThumbBytes: raw.$1,
    gridThumbFiles: raw.$2,
    videoThumbBytes: raw.$3,
    videoThumbFiles: raw.$4,
  );
}

(int, int, int, int) _measureBothDirs(String gridPath, String videoPath) {
  final grid = _measureDirSync(gridPath);
  final video = _measureDirSync(videoPath);
  return (grid.$1, grid.$2, video.$1, video.$2);
}

(int, int) _measureDirSync(String path) {
  final dir = Directory(path);
  if (!dir.existsSync()) return (0, 0);
  var bytes = 0;
  var files = 0;
  try {
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      try {
        bytes += entity.lengthSync();
        files++;
      } catch (_) {}
    }
  } catch (_) {}
  return (bytes, files);
}

/// Bersihkan cache thumbnail disk (`grid_thumbs_v1` & `video_thumbs_v2`) dan
/// cache memori terkait tanpa menyentuh `galliera.db`, file media asli, maupun
/// cadangan foto asli (`files/originals/`).
Future<CacheStats> clearThumbnailCaches({
  Directory? gridDir,
  Directory? videoDir,
  bool clearInMemory = true,
}) async {
  if (gridDir == null && videoDir == null) {
    await ThumbDiskCache.instance.clear();
    await VideoThumbs.instance.clearCache();
    if (clearInMemory) {
      ThumbnailCache.clear();
      final imageCache = PaintingBinding.instance.imageCache;
      imageCache.clear();
      imageCache.clearLiveImages();
    }
  } else {
    if (gridDir != null) await _clearDirContents(gridDir);
    if (videoDir != null) await _clearDirContents(videoDir);
  }
  return computeCacheStats(gridDir: gridDir, videoDir: videoDir);
}

Future<void> _clearDirContents(Directory dir) async {
  if (!await dir.exists()) return;
  try {
    await for (final entity in dir.list(followLinks: false)) {
      try {
        await entity.delete(recursive: true);
      } catch (_) {}
    }
  } catch (_) {}
}
