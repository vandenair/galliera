import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'studio_project_models.dart';

/// Cek apakah [path] mengarah ke area atau file terenkripsi Private Vault
/// (`F10a-lib`) agar tidak pernah dipakai oleh Studio Multi-Klip.
bool isVaultProtectedPath(String path) {
  final normalized = path.replaceAll('\\', '/').toLowerCase().trim();
  if (normalized.isEmpty) return false;
  if (normalized.endsWith('.glv')) return true;
  final segments = normalized.split('/');
  return segments.contains('vault') || segments.contains('vault_tmp');
}

/// Cek track audio mana saja dalam [project] yang filenya hilang atau berasal
/// dari area Private Vault. Tidak melempar error agar layar tetap aman.
Set<String> findMissingAudioIds(StudioProject project) {
  final missing = <String>{};
  for (final track in project.audioTracks) {
    if (track.path.trim().isEmpty || isVaultProtectedPath(track.path)) {
      missing.add(track.id);
      continue;
    }
    try {
      if (!File(track.path).existsSync()) {
        missing.add(track.id);
      }
    } catch (_) {
      missing.add(track.id);
    }
  }
  return missing;
}

/// Cek klip mana saja dalam [project] yang file sumbernya hilang atau sedang
/// berada di Sampah (`trashedIds`). Tidak melempar error agar layar tetap aman.
Set<String> findMissingClipIds(
  StudioProject project, {
  Set<String> trashedIds = const {},
}) {
  final missing = <String>{};
  for (final clip in project.clips) {
    if (trashedIds.contains(clip.assetId)) {
      missing.add(clip.id);
      continue;
    }
    if (clip.path.trim().isEmpty) {
      missing.add(clip.id);
      continue;
    }
    try {
      if (!File(clip.path).existsSync()) {
        missing.add(clip.id);
      }
    } catch (_) {
      missing.add(clip.id);
    }
  }
  return missing;
}

/// Penyimpanan draf proyek **Studio Multi-Klip** sebagai file JSON lokal di
/// `<appSupportDir>/studio_projects/` (`F13e-1-tsf`, tanpa mengubah
/// `galliera.db` maupun Backup JSON `I1`).
class StudioProjectStore extends ChangeNotifier {
  StudioProjectStore({Directory? directoryOverride})
    : _directoryOverride = directoryOverride;

  static final StudioProjectStore instance = StudioProjectStore();

  static const String folderName = 'studio_projects';

  final Directory? _directoryOverride;
  final Map<String, StudioProject> _projects = {};
  Timer? _autosaveTimer;
  StudioProject? _pendingAutosave;
  bool _loaded = false;
  bool _disposed = false;

  List<StudioProject> get projects {
    final list = _projects.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return List.unmodifiable(list);
  }

  StudioProject? byId(String id) => _projects[id];

  bool get isLoaded => _loaded;

  Future<Directory> _resolveDir() async {
    final override = _directoryOverride;
    if (override != null) return override;
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}${Platform.pathSeparator}$folderName');
  }

  String _safeFileName(String id) {
    final cleaned = id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return '$cleaned.json';
  }

  Future<void> loadAll() async {
    try {
      final dir = await _resolveDir();
      if (!await dir.exists()) {
        _loaded = true;
        if (!_disposed) notifyListeners();
        return;
      }
      final next = <String, StudioProject>{};
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        try {
          final raw = await entity.readAsString();
          final parsed = StudioProject.decodeJson(raw);
          if (parsed != null) next[parsed.id] = parsed;
        } catch (e) {
          debugPrint('[StudioStore] lewati draf rusak ${entity.path}: $e');
        }
      }
      _projects
        ..clear()
        ..addAll(next);
      _loaded = true;
    } catch (e) {
      debugPrint('[StudioStore] gagal memuat draf proyek: $e');
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> saveProject(StudioProject project) async {
    if (project.id.trim().isEmpty) return;
    if (_pendingAutosave?.id == project.id) {
      _autosaveTimer?.cancel();
      _pendingAutosave = null;
    }
    final stamped = StudioProject(
      id: project.id,
      name: project.name,
      aspectRatio: project.aspectRatio,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      clips: project.clips,
      captions: project.captions,
      audioTracks: project.audioTracks,
    );
    _projects[stamped.id] = stamped;
    if (!_disposed) notifyListeners();
    try {
      final dir = await _resolveDir();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final target = File(
        '${dir.path}${Platform.pathSeparator}${_safeFileName(stamped.id)}',
      );
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsString(stamped.encodeJson());
      await tmp.rename(target.path);
    } catch (e) {
      debugPrint('[StudioStore] gagal simpan proyek: $e');
    }
  }

  /// Jadwalkan *autosave* dengan *debounce* 800 ms agar drag slider/trim
  /// tidak menulis disk di setiap frame.
  void scheduleAutosave(
    StudioProject project, {
    Duration delay = const Duration(milliseconds: 800),
  }) {
    _pendingAutosave = project;
    _autosaveTimer?.cancel();
    _autosaveTimer = Timer(delay, () {
      final pending = _pendingAutosave;
      _pendingAutosave = null;
      if (pending != null) unawaited(saveProject(pending));
    });
  }

  Future<void> flushAutosave() async {
    _autosaveTimer?.cancel();
    final pending = _pendingAutosave;
    _pendingAutosave = null;
    if (pending != null) {
      await saveProject(pending);
    }
  }

  Future<void> renameProject(String id, String newName) async {
    final existing = _projects[id];
    if (existing == null) return;
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    await saveProject(existing.withName(trimmed));
  }

  Future<void> deleteProject(String id) async {
    if (_pendingAutosave?.id == id) {
      _autosaveTimer?.cancel();
      _pendingAutosave = null;
    }
    _projects.remove(id);
    if (!_disposed) notifyListeners();
    try {
      final dir = await _resolveDir();
      final target = File(
        '${dir.path}${Platform.pathSeparator}${_safeFileName(id)}',
      );
      if (await target.exists()) await target.delete();
    } catch (e) {
      debugPrint('[StudioStore] gagal hapus proyek: $e');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _autosaveTimer?.cancel();
    super.dispose();
  }
}
