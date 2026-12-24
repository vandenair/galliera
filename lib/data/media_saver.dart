import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

/// Menyimpan hasil aplikasi (screenshot frame, GIF, kolase, klip) ke folder
/// yang tepat.
///
/// Folder dipilih dengan urutan:
/// 1. Folder album yang sudah ada di HP dengan nama yang cocok (mis.
///    `DCIM/Screenshots/` buatan sistem Samsung), agar tidak muncul dua album
///    bernama sama.
/// 2. Folder standar Android (`Pictures/Screenshots/`, `Pictures/GIF/`).
///
/// Catatan: `relativePath` hanya dipakai MediaStore di Android 10+; di
/// Android 7–9 file masuk ke folder default (Pictures).
abstract final class MediaSaver {
  static const _screenshotNames = {'screenshots', 'screenshot'};
  static const _screenshotFallback = 'Pictures/Screenshots/';

  static const _gifNames = {'gif', 'gifs'};
  static const _gifFallback = 'Pictures/GIF/';

  static const _collageNames = {'collage', 'collages', 'kolase'};
  static const _collageFallback = 'Pictures/Collage/';

  static const _clipNames = {'klip', 'clip', 'clips'};
  static const _clipFallback = 'Movies/Klip/';

  static const _folderChannel = MethodChannel('galliera/media_folder');

  // Hasil pencarian folder di-cache selama aplikasi berjalan.
  static Future<String>? _screenshotFolder;
  static Future<String>? _gifFolder;
  static Future<String>? _collageFolder;
  static Future<String>? _clipFolder;

  /// Simpan klip (hasil [ClipCutter]) ke folder Klip. Nama:
  /// `<nama video asal>_klip.mp4` (MediaStore menambah nomor bila sudah
  /// ada).
  static Future<AssetEntity> saveClip(
    String filePath, {
    String? sourceTitle,
  }) async {
    final folder = await (_clipFolder ??= _resolveFolder(
      _clipNames,
      _clipFallback,
      type: RequestType.video,
      allowed: isVideoSavePath,
    ));
    var base = sourceTitle ?? 'VID_${DateTime.now().millisecondsSinceEpoch}';
    final dot = base.lastIndexOf('.');
    if (dot > 0) base = base.substring(0, dot);
    return PhotoManager.editor.saveVideo(
      File(filePath),
      title: '${base}_klip.mp4',
      relativePath: folder,
    );
  }

  /// Simpan kolase dari file JPEG (hasil [CollageRenderer]).
  static Future<AssetEntity> saveCollage(String filePath) async {
    final folder = await (_collageFolder ??= _resolveFolder(
      _collageNames,
      _collageFallback,
    ));
    return PhotoManager.editor.saveImageWithPath(
      filePath,
      title: 'Collage_${DateTime.now().millisecondsSinceEpoch}.jpg',
      relativePath: folder,
    );
  }

  static Future<AssetEntity> saveScreenshot(Uint8List jpegBytes) async {
    final folder = await (_screenshotFolder ??= _resolveFolder(
      _screenshotNames,
      _screenshotFallback,
    ));
    return PhotoManager.editor.saveImage(
      jpegBytes,
      filename: 'Screenshot_${DateTime.now().millisecondsSinceEpoch}.jpg',
      relativePath: folder,
    );
  }

  /// Cari folder Screenshots/GIF lebih awal (di latar belakang) agar simpan
  /// pertama tidak menunggu pembacaan daftar album.
  static void warmUp() {
    _screenshotFolder ??= _resolveFolder(_screenshotNames, _screenshotFallback);
    _gifFolder ??= _resolveFolder(_gifNames, _gifFallback);
  }

  /// Simpan screenshot dari file JPEG (hasil [FrameExtractor]).
  static Future<AssetEntity> saveScreenshotFile(String filePath) async {
    final folder = await (_screenshotFolder ??= _resolveFolder(
      _screenshotNames,
      _screenshotFallback,
    ));
    return PhotoManager.editor.saveImageWithPath(
      filePath,
      title: 'Screenshot_${DateTime.now().millisecondsSinceEpoch}.jpg',
      relativePath: folder,
    );
  }

  static Future<AssetEntity> saveGif(String filePath) async {
    final folder = await (_gifFolder ??= _resolveFolder(
      _gifNames,
      _gifFallback,
    ));
    return PhotoManager.editor.saveImageWithPath(
      filePath,
      title: 'GIF_${DateTime.now().millisecondsSinceEpoch}.gif',
      relativePath: folder,
    );
  }

  /// Susun nama file audio `.m4a` dari nama video asal.
  @visibleForTesting
  static String buildAudioFileName(String? sourceTitle) {
    var base = (sourceTitle ?? '').trim();
    if (base.isEmpty) {
      base = 'Audio_${DateTime.now().millisecondsSinceEpoch}';
    } else {
      final dot = base.lastIndexOf('.');
      if (dot > 0) base = base.substring(0, dot);
      base = base.trim();
      if (base.isEmpty) {
        base = 'Audio_${DateTime.now().millisecondsSinceEpoch}';
      }
    }
    return '$base.m4a';
  }

  /// Simpan file audio `.m4a` (hasil [AudioExtractor]) ke `Music/Galliera/`.
  /// Mengembalikan lokasi simpan relatif (mis. `Music/Galliera/video.m4a`).
  static Future<String> saveAudio(
    String filePath, {
    String? sourceTitle,
  }) async {
    final displayName = buildAudioFileName(sourceTitle);
    final saved = await _folderChannel.invokeMethod<String>('saveAudio', {
      'filePath': filePath,
      'displayName': displayName,
    });
    if (saved == null || saved.isEmpty) {
      throw StateError('Gagal menyimpan file audio');
    }
    return saved;
  }

  /// Salinan hasil editor foto (5a): folder & tanggal sama dengan [source]
  /// (salinan berada di samping aslinya), nama `<nama asli>_edit.jpg`
  /// (MediaStore menambah nomor bila sudah ada).
  static Future<AssetEntity> saveEditedCopy(
    String filePath,
    AssetEntity source,
  ) async {
    var base = source.title ?? 'IMG_${DateTime.now().millisecondsSinceEpoch}';
    final dot = base.lastIndexOf('.');
    if (dot > 0) base = base.substring(0, dot);
    final relative = source.relativePath;
    return PhotoManager.editor.saveImageWithPath(
      filePath,
      title: '${base}_edit.jpg',
      relativePath: relative != null && isImageSavePath(relative)
          ? (relative.endsWith('/') ? relative : '$relative/')
          : 'Pictures/',
      creationDate: source.createDateTime,
    );
  }

  /// Android 10+ hanya mengizinkan gambar baru di bawah `DCIM/` atau
  /// `Pictures/` (folder utama lain → IllegalArgumentException).
  @visibleForTesting
  static bool isImageSavePath(String relativePath) {
    final lower = relativePath.trim().toLowerCase();
    return lower.startsWith('dcim/') || lower.startsWith('pictures/');
  }

  /// Android 10+ hanya mengizinkan video baru di bawah `DCIM/` atau
  /// `Movies/`.
  @visibleForTesting
  static bool isVideoSavePath(String relativePath) {
    final lower = relativePath.trim().toLowerCase();
    return lower.startsWith('dcim/') || lower.startsWith('movies/');
  }

  /// Cari folder album yang sudah ada dengan nama di [names]; bila tidak ada
  /// (atau gagal dibaca) pakai [fallback].
  static Future<String> _resolveFolder(
    Set<String> names,
    String fallback, {
    RequestType type = RequestType.image,
    bool Function(String relativePath) allowed = isImageSavePath,
  }) async {
    try {
      final paths = await PhotoManager.getAssetPathList(
        type: type,
        hasAll: false,
      );
      for (final path in paths) {
        if (!names.contains(path.name.trim().toLowerCase())) continue;
        final assets = await path.getAssetListRange(start: 0, end: 1);
        final relative = assets.isEmpty ? null : assets.first.relativePath;
        // Folder aplikasi lain di luar DCIM/Pictures (mis. `SHAREit/…/GIF`)
        // ditolak MediaStore untuk gambar → lewati.
        if (relative != null && allowed(relative)) {
          return relative.endsWith('/') ? relative : '$relative/';
        }
      }
    } catch (e) {
      debugPrint('Cari folder ${names.first} gagal: $e');
    }
    return fallback;
  }
}
