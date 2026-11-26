import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Info folder SAF yang dipilih pengguna untuk menyimpan cadangan JSON.
@immutable
class BackupFolderInfo {
  const BackupFolderInfo({required this.uri, required this.displayName});

  final String uri;
  final String displayName;
}

/// Isi file cadangan JSON yang dipilih & dibaca lewat SAF.
@immutable
class BackupReadFile {
  const BackupReadFile({required this.name, required this.content});

  final String name;
  final String content;
}

/// Hasil penulisan file cadangan JSON lewat SAF.
@immutable
class BackupWriteResult {
  const BackupWriteResult({
    required this.ok,
    this.fileName,
    this.kept = 0,
    this.error,
    this.permissionLost = false,
  });

  final bool ok;
  final String? fileName;
  final int kept;
  final String? error;
  final bool permissionLost;
}

/// Fingerprint satu item media di MediaStore untuk pencocokan saat restore.
@immutable
class MediaFingerprint {
  const MediaFingerprint({
    required this.id,
    required this.relPath,
    required this.name,
    required this.size,
    required this.dateTaken,
  });

  final String id;
  final String relPath;
  final String name;
  final int size;
  final int dateTaken;

  factory MediaFingerprint.fromMap(String id, Map<Object?, Object?> map) =>
      MediaFingerprint(
        id: id,
        relPath: (map['relPath'] as String?) ?? '',
        name: (map['name'] as String?) ?? '',
        size: (map['size'] as num?)?.toInt() ?? 0,
        dateTaken: (map['dateTaken'] as num?)?.toInt() ?? 0,
      );
}

/// Antarmuka backend SAF + MediaStore agar [BackupService] mudah diuji unit.
abstract interface class BackupSafBackend {
  Future<BackupFolderInfo?> pickFolder();
  Future<bool> hasFolderAccess(String treeUri);
  Future<BackupWriteResult> writeBackup({
    required String treeUri,
    required String fileName,
    required String content,
    int maxVersions = 3,
  });
  Future<BackupReadFile?> pickAndReadBackup();
  Future<Map<String, MediaFingerprint>> queryFingerprintsByIds(
    List<String> ids,
  );
  Future<List<MediaFingerprint>> queryAllFingerprints();
}

/// Implementasi native melalui channel `galliera/backup_saf`
/// (`BackupSafHandler.kt`, tanpa `MANAGE_EXTERNAL_STORAGE`).
class MethodChannelBackupSaf implements BackupSafBackend {
  const MethodChannelBackupSaf();

  static const _channel = MethodChannel('galliera/backup_saf');

  @override
  Future<BackupFolderInfo?> pickFolder() async {
    final map = await _channel.invokeMapMethod<String, dynamic>('pickFolder');
    if (map == null) return null;
    final uri = map['uri'] as String?;
    if (uri == null || uri.isEmpty) return null;
    return BackupFolderInfo(
      uri: uri,
      displayName: (map['displayName'] as String?) ?? 'Folder cadangan',
    );
  }

  @override
  Future<bool> hasFolderAccess(String treeUri) async {
    try {
      final ok = await _channel.invokeMethod<bool>('hasFolderAccess', {
        'uri': treeUri,
      });
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<BackupWriteResult> writeBackup({
    required String treeUri,
    required String fileName,
    required String content,
    int maxVersions = 3,
  }) async {
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>(
        'writeBackup',
        {
          'treeUri': treeUri,
          'fileName': fileName,
          'content': content,
          'maxVersions': maxVersions,
        },
      );
      if (map == null) {
        return const BackupWriteResult(ok: false, error: 'Respons kosong');
      }
      final ok = map['ok'] == true;
      final error = map['error'] as String?;
      return BackupWriteResult(
        ok: ok,
        fileName: map['fileName'] as String?,
        kept: (map['kept'] as num?)?.toInt() ?? 0,
        error: error,
        permissionLost: error == 'permission_lost',
      );
    } on PlatformException catch (e) {
      return BackupWriteResult(ok: false, error: e.message ?? e.code);
    }
  }

  @override
  Future<BackupReadFile?> pickAndReadBackup() async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'pickAndReadBackup',
    );
    if (map == null) return null;
    final content = map['content'] as String?;
    if (content == null) return null;
    return BackupReadFile(
      name: (map['name'] as String?) ?? 'cadangan.json',
      content: content,
    );
  }

  @override
  Future<Map<String, MediaFingerprint>> queryFingerprintsByIds(
    List<String> ids,
  ) async {
    if (ids.isEmpty) return const {};
    final raw = await _channel.invokeMapMethod<Object?, Object?>(
      'queryMediaFingerprints',
      {'ids': ids},
    );
    if (raw == null) return const {};
    final result = <String, MediaFingerprint>{};
    raw.forEach((key, value) {
      if (key is String && value is Map<Object?, Object?>) {
        result[key] = MediaFingerprint.fromMap(key, value);
      }
    });
    return result;
  }

  @override
  Future<List<MediaFingerprint>> queryAllFingerprints() async {
    final raw = await _channel.invokeListMethod<Object?>(
      'queryMediaFingerprints',
    );
    if (raw == null) return const [];
    final list = <MediaFingerprint>[];
    for (final entry in raw) {
      if (entry is Map<Object?, Object?>) {
        final id = entry['id'] as String?;
        if (id != null && id.isNotEmpty) {
          list.add(MediaFingerprint.fromMap(id, entry));
        }
      }
    }
    return list;
  }
}
