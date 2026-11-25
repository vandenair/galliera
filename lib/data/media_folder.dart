import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import 'media_edit.dart';

/// Mode penambahan item ke album asli (folder perangkat).
enum FolderTransferMode { copy, move }

/// Hasil salin / pindah item ke folder perangkat.
@immutable
class FolderTransferResult {
  const FolderTransferResult({
    required this.succeeded,
    required this.failed,
    required this.denied,
    this.unsupported = 0,
  });

  final int succeeded;
  final int failed;
  final int unsupported;
  final bool denied;

  bool get ok => !denied && succeeded > 0;
}

/// Servis channel `galliera/media_folder` (lihat `MediaFolderHandler.kt`):
/// salin / pindah foto & video ke folder perangkat (album asli).
abstract final class MediaFolder {
  static const _channel = MethodChannel('galliera/media_folder');

  static const maxNameLength = 50;
  static const _illegal = r'\/:*?"<>|';

  /// Folder dasar untuk album asli baru: `DCIM/` di Android 10+ mengizinkan
  /// foto dan video berada di folder yang sama (tidak seperti `Pictures/`
  /// yang hanya menerima foto atau `Movies/` yang hanya menerima video).
  static String newAlbumRelativePath(String name) => 'DCIM/${name.trim()}/';

  /// Validasi nama album asli (folder). Mengembalikan pesan error, atau null
  /// bila valid. [existingNames] = nama folder yang sudah ada (tanpa beda
  /// huruf besar/kecil).
  static String? validateName(
    String input, {
    Iterable<String> existingNames = const [],
  }) {
    final name = input.trim();
    if (name.isEmpty) return 'Nama album tidak boleh kosong';
    if (name.length > maxNameLength) return 'Maks $maxNameLength karakter';
    if (name.startsWith('.')) return 'Nama tidak boleh diawali titik';
    for (final c in name.split('')) {
      if (_illegal.contains(c) || c.codeUnitAt(0) < 0x20) {
        return 'Tidak boleh memakai karakter \\ / : * ? " < > |';
      }
    }
    if (utf8.encode(name).length > 200) return 'Nama terlalu panjang';
    final lower = name.toLowerCase();
    final taken = existingNames.any((n) => n.trim().toLowerCase() == lower);
    if (taken) return 'Nama album sudah dipakai';
    return null;
  }

  /// Cari `relativePath` (mis. `DCIM/Camera/`) dari [bucketId] folder
  /// perangkat yang sudah ada. null bila tidak ditemukan.
  static Future<String?> relativePathOfBucket(String bucketId) async {
    try {
      final path = await _channel.invokeMethod<String>('getBucketPath', {
        'bucketId': bucketId,
      });
      if (path == null || path.isEmpty) return null;
      return path.endsWith('/') ? path : '$path/';
    } catch (e) {
      debugPrint('[MediaFolder] getBucketPath gagal: $e');
      return null;
    }
  }

  /// Salin atau pindah [assets] ke [targetRelativePath] (mis. `DCIM/Liburan/`).
  /// Memicu [MediaEdit.changes] bila ada item yang berhasil agar galeri
  /// langsung diperbarui.
  static Future<FolderTransferResult> transfer({
    required List<AssetEntity> assets,
    required String targetRelativePath,
    required FolderTransferMode mode,
  }) async {
    if (assets.isEmpty) {
      return const FolderTransferResult(succeeded: 0, failed: 0, denied: false);
    }
    final normalized = targetRelativePath.endsWith('/')
        ? targetRelativePath
        : '$targetRelativePath/';
    final items = [
      for (final a in assets)
        {'id': a.id, 'video': a.type == AssetType.video},
    ];
    try {
      final map = await _channel.invokeMapMethod<String, Object?>(
        mode == FolderTransferMode.move ? 'moveToFolder' : 'copyToFolder',
        {'items': items, 'relativePath': normalized},
      );
      final result = FolderTransferResult(
        succeeded: (map?['succeeded'] as num?)?.toInt() ?? 0,
        failed: (map?['failed'] as num?)?.toInt() ?? 0,
        unsupported: (map?['unsupported'] as num?)?.toInt() ?? 0,
        denied: map?['denied'] as bool? ?? false,
      );
      if (result.succeeded > 0) {
        MediaEdit.changes.value++;
      }
      return result;
    } catch (e) {
      debugPrint('[MediaFolder] ${mode.name} gagal: $e');
      return FolderTransferResult(
        succeeded: 0,
        failed: assets.length,
        denied: false,
      );
    }
  }
}
