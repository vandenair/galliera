import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Durasi minimum setiap klip atau hasil *split* di Studio Multi-Klip (`F13e-1-tsf`).
const int kStudioMinClipDurationMs = 300;

/// Rasio kanvas proyek Studio Multi-Klip.
enum StudioAspectRatio {
  original('Asli', null),
  r9x16('9:16', 9 / 16),
  r16x9('16:9', 16 / 9),
  square('1:1', 1.0),
  r4x5('4:5', 4 / 5);

  const StudioAspectRatio(this.label, this.ratio);

  final String label;
  final double? ratio;

  static StudioAspectRatio fromName(String? raw) => values.firstWhere(
    (e) => e.name == raw,
    orElse: () => StudioAspectRatio.original,
  );
}

/// Satu segmen klip pada timeline Studio Multi-Klip.
///
/// Menyertakan field ekstensi netral (`speed`, `transitionType`,
/// `transitionDurationMs`, `volume`) agar mudah diperluas di `F13e-2`/`F13e-3`
/// tanpa memecahkan format draf JSON.
@immutable
class StudioClipItem {
  const StudioClipItem({
    required this.id,
    required this.assetId,
    required this.path,
    required this.sourceDurationMs,
    required this.trimStartMs,
    required this.trimEndMs,
    this.hasAudio = true,
    this.title,
    this.speed = 1.0,
    this.transitionType = 'none',
    this.transitionDurationMs = 0,
    this.volume = 1.0,
  });

  final String id;
  final String assetId;
  final String path;
  final int sourceDurationMs;
  final int trimStartMs;
  final int trimEndMs;
  final bool hasAudio;
  final String? title;

  // Slot ekstensi netral untuk F13e-2-tsf & F13e-3-tsf.
  final double speed;
  final String transitionType;
  final int transitionDurationMs;
  final double volume;

  int get trimmedDurationMs {
    final safeMax = sourceDurationMs < 0 ? 0 : sourceDurationMs;
    final start = trimStartMs.clamp(0, safeMax);
    final end = trimEndMs.clamp(start, safeMax);
    return end - start;
  }

  StudioClipItem copyWith({
    String? id,
    String? assetId,
    String? path,
    int? sourceDurationMs,
    int? trimStartMs,
    int? trimEndMs,
    bool? hasAudio,
    String? title,
    double? speed,
    String? transitionType,
    int? transitionDurationMs,
    double? volume,
  }) => StudioClipItem(
    id: id ?? this.id,
    assetId: assetId ?? this.assetId,
    path: path ?? this.path,
    sourceDurationMs: sourceDurationMs ?? this.sourceDurationMs,
    trimStartMs: trimStartMs ?? this.trimStartMs,
    trimEndMs: trimEndMs ?? this.trimEndMs,
    hasAudio: hasAudio ?? this.hasAudio,
    title: title ?? this.title,
    speed: speed ?? this.speed,
    transitionType: transitionType ?? this.transitionType,
    transitionDurationMs: transitionDurationMs ?? this.transitionDurationMs,
    volume: volume ?? this.volume,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'assetId': assetId,
    'path': path,
    'sourceDurationMs': sourceDurationMs,
    'trimStartMs': trimStartMs,
    'trimEndMs': trimEndMs,
    'hasAudio': hasAudio,
    if (title != null) 'title': title,
    'speed': speed,
    'transitionType': transitionType,
    'transitionDurationMs': transitionDurationMs,
    'volume': volume,
  };

  factory StudioClipItem.fromJson(Map<String, Object?> json) {
    final srcDur = ((json['sourceDurationMs'] as num?)?.toInt() ?? 0).clamp(
      0,
      1 << 30,
    );
    final start = ((json['trimStartMs'] as num?)?.toInt() ?? 0).clamp(
      0,
      srcDur,
    );
    final end = ((json['trimEndMs'] as num?)?.toInt() ?? srcDur).clamp(
      start,
      srcDur,
    );
    return StudioClipItem(
      id: (json['id'] as String?) ?? '',
      assetId: (json['assetId'] as String?) ?? '',
      path: (json['path'] as String?) ?? '',
      sourceDurationMs: srcDur,
      trimStartMs: start,
      trimEndMs: end,
      hasAudio: (json['hasAudio'] as bool?) ?? true,
      title: json['title'] as String?,
      speed: ((json['speed'] as num?)?.toDouble() ?? 1.0).clamp(0.25, 4.0),
      transitionType: (json['transitionType'] as String?) ?? 'none',
      transitionDurationMs:
          ((json['transitionDurationMs'] as num?)?.toInt() ?? 0).clamp(0, 5000),
      volume: ((json['volume'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 2.0),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is StudioClipItem &&
      other.id == id &&
      other.assetId == assetId &&
      other.path == path &&
      other.sourceDurationMs == sourceDurationMs &&
      other.trimStartMs == trimStartMs &&
      other.trimEndMs == trimEndMs &&
      other.hasAudio == hasAudio &&
      other.title == title &&
      (other.speed - speed).abs() < 1e-4 &&
      other.transitionType == transitionType &&
      other.transitionDurationMs == transitionDurationMs &&
      (other.volume - volume).abs() < 1e-4;

  @override
  int get hashCode => Object.hash(
    id,
    assetId,
    path,
    sourceDurationMs,
    trimStartMs,
    trimEndMs,
    hasAudio,
    title,
    speed.toStringAsFixed(3),
    transitionType,
    transitionDurationMs,
    volume.toStringAsFixed(3),
  );
}

/// Model draf proyek **Studio Multi-Klip** (`F13e-1-tsf`, JSON lokal v1).
@immutable
class StudioProject {
  const StudioProject({
    required this.id,
    required this.name,
    this.aspectRatio = StudioAspectRatio.original,
    required this.updatedAtMs,
    this.clips = const [],
  });

  static const int schemaVersion = 1;

  final String id;
  final String name;
  final StudioAspectRatio aspectRatio;
  final int updatedAtMs;
  final List<StudioClipItem> clips;

  int get totalDurationMs {
    var sum = 0;
    for (final c in clips) {
      sum += c.trimmedDurationMs;
    }
    return sum;
  }

  /// Pemetaan posisi global proyek (ms) ke `(clipIndex, localMs)` pada media
  /// sumber klip terkait. Mengembalikan `null` jika proyek kosong.
  ({int clipIndex, int localMs})? mapGlobalToClip(int globalMs) {
    if (clips.isEmpty) return null;
    final clamped = globalMs.clamp(0, totalDurationMs);
    var cursor = 0;
    for (var i = 0; i < clips.length; i++) {
      final clip = clips[i];
      final dur = clip.trimmedDurationMs;
      if (clamped < cursor + dur || i == clips.length - 1) {
        final offset = (clamped - cursor).clamp(0, dur);
        return (clipIndex: i, localMs: clip.trimStartMs + offset);
      }
      cursor += dur;
    }
    final last = clips.last;
    return (clipIndex: clips.length - 1, localMs: last.trimEndMs);
  }

  /// Pemetaan `(clipIndex, localMs)` sumber ke posisi global proyek (ms).
  int mapClipToGlobal(int clipIndex, int localMs) {
    if (clips.isEmpty) return 0;
    final safeIdx = clipIndex.clamp(0, clips.length - 1);
    var cursor = 0;
    for (var i = 0; i < safeIdx; i++) {
      cursor += clips[i].trimmedDurationMs;
    }
    final target = clips[safeIdx];
    final clampedLocal = localMs.clamp(target.trimStartMs, target.trimEndMs);
    return cursor + (clampedLocal - target.trimStartMs);
  }

  /// Awal posisi global (ms) dari klip di indeks [clipIndex].
  int clipStartGlobalMs(int clipIndex) {
    if (clips.isEmpty) return 0;
    final safeIdx = clipIndex.clamp(0, clips.length);
    var cursor = 0;
    for (var i = 0; i < safeIdx; i++) {
      cursor += clips[i].trimmedDurationMs;
    }
    return cursor;
  }

  StudioProject _touch({
    String? name,
    StudioAspectRatio? aspectRatio,
    List<StudioClipItem>? clips,
    int? updatedAtMs,
  }) => StudioProject(
    id: id,
    name: name ?? this.name,
    aspectRatio: aspectRatio ?? this.aspectRatio,
    updatedAtMs: updatedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    clips: clips ?? this.clips,
  );

  StudioProject withName(String nextName) =>
      _touch(name: nextName.trim().isEmpty ? name : nextName.trim());

  StudioProject withAspectRatio(StudioAspectRatio next) =>
      next == aspectRatio ? this : _touch(aspectRatio: next);

  StudioProject withClipsAdded(List<StudioClipItem> added) {
    if (added.isEmpty) return this;
    return _touch(clips: List.unmodifiable([...clips, ...added]));
  }

  /// Ubah batas *trim* klip pada [index], menjamin `[0, sourceDurationMs]` dan
  /// sisa panjang minimal [minClipDurationMs].
  StudioProject withClipTrimmed(
    int index, {
    int? startMs,
    int? endMs,
    int minClipDurationMs = kStudioMinClipDurationMs,
  }) {
    if (index < 0 || index >= clips.length) return this;
    final clip = clips[index];
    final maxDur = clip.sourceDurationMs;
    final minLen = maxDur < minClipDurationMs ? maxDur : minClipDurationMs;

    var nextStart = (startMs ?? clip.trimStartMs).clamp(0, maxDur);
    var nextEnd = (endMs ?? clip.trimEndMs).clamp(0, maxDur);

    if (startMs != null && endMs == null) {
      final maxStart = (nextEnd - minLen).clamp(0, maxDur);
      nextStart = nextStart.clamp(0, maxStart);
    } else if (endMs != null && startMs == null) {
      final minEnd = (nextStart + minLen).clamp(0, maxDur);
      nextEnd = nextEnd.clamp(minEnd, maxDur);
    } else if (nextEnd - nextStart < minLen) {
      nextEnd = (nextStart + minLen).clamp(0, maxDur);
      if (nextEnd - nextStart < minLen) {
        nextStart = (nextEnd - minLen).clamp(0, maxDur);
      }
    }

    if (nextStart == clip.trimStartMs && nextEnd == clip.trimEndMs) return this;
    final nextClips = List<StudioClipItem>.from(clips);
    nextClips[index] = clip.copyWith(
      trimStartMs: nextStart,
      trimEndMs: nextEnd,
    );
    return _touch(clips: List.unmodifiable(nextClips));
  }

  /// Belah klip di posisi global [globalMs]. Mengembalikan `null` jika titik
  /// potong berada terlalu dekat dengan tepi (`< minClipDurationMs`).
  StudioProject? splitAtGlobalMs(
    int globalMs, {
    required String newClipId,
    int minClipDurationMs = kStudioMinClipDurationMs,
  }) {
    final mapped = mapGlobalToClip(globalMs);
    if (mapped == null) return null;
    final clip = clips[mapped.clipIndex];
    final local = mapped.localMs;
    final leftLen = local - clip.trimStartMs;
    final rightLen = clip.trimEndMs - local;
    if (leftLen < minClipDurationMs || rightLen < minClipDurationMs) {
      return null;
    }

    final firstHalf = clip.copyWith(trimEndMs: local);
    final secondHalf = clip.copyWith(id: newClipId, trimStartMs: local);
    final nextClips = List<StudioClipItem>.from(clips)
      ..replaceRange(mapped.clipIndex, mapped.clipIndex + 1, [
        firstHalf,
        secondHalf,
      ]);
    return _touch(clips: List.unmodifiable(nextClips));
  }

  /// Hapus klip pada [index] dan otomatis *ripple* menutup celah.
  StudioProject withClipDeleted(int index) {
    if (index < 0 || index >= clips.length) return this;
    final nextClips = List<StudioClipItem>.from(clips)..removeAt(index);
    return _touch(clips: List.unmodifiable(nextClips));
  }

  /// Gandakan klip pada [index] tepat setelah posisinya.
  StudioProject withClipDuplicated(int index, {required String newClipId}) {
    if (index < 0 || index >= clips.length) return this;
    final copy = clips[index].copyWith(id: newClipId);
    final nextClips = List<StudioClipItem>.from(clips)..insert(index + 1, copy);
    return _touch(clips: List.unmodifiable(nextClips));
  }

  /// Ubah urutan klip mengikuti kontrak `ReorderableListView` Flutter.
  StudioProject withClipReordered(int oldIndex, int newIndex) {
    if (oldIndex < 0 ||
        oldIndex >= clips.length ||
        newIndex < 0 ||
        newIndex > clips.length) {
      return this;
    }
    var target = newIndex;
    if (oldIndex < target) target -= 1;
    if (target == oldIndex) return this;
    final nextClips = List<StudioClipItem>.from(clips);
    final item = nextClips.removeAt(oldIndex);
    nextClips.insert(target, item);
    return _touch(clips: List.unmodifiable(nextClips));
  }

  Map<String, Object?> toJson() => {
    'version': schemaVersion,
    'id': id,
    'name': name,
    'aspectRatio': aspectRatio.name,
    'updatedAtMs': updatedAtMs,
    'clips': [for (final c in clips) c.toJson()],
  };

  factory StudioProject.fromJson(Map<String, Object?> json) {
    final rawClips = json['clips'];
    final clips = <StudioClipItem>[
      if (rawClips is List)
        for (final item in rawClips)
          if (item is Map<Object?, Object?>)
            StudioClipItem.fromJson({
              for (final e in item.entries)
                if (e.key is String) e.key as String: e.value,
            }),
    ];
    return StudioProject(
      id: (json['id'] as String?) ?? '',
      name: ((json['name'] as String?) ?? '').trim().isEmpty
          ? 'Proyek tanpa judul'
          : (json['name'] as String).trim(),
      aspectRatio: StudioAspectRatio.fromName(json['aspectRatio'] as String?),
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      clips: List.unmodifiable(clips),
    );
  }

  String encodeJson() => jsonEncode(toJson());

  static StudioProject? decodeJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<Object?, Object?>) return null;
      final normalized = <String, Object?>{
        for (final e in decoded.entries)
          if (e.key is String) e.key as String: e.value,
      };
      final project = StudioProject.fromJson(normalized);
      return project.id.isEmpty ? null : project;
    } catch (_) {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is StudioProject &&
      other.id == id &&
      other.name == name &&
      other.aspectRatio == aspectRatio &&
      listEquals(other.clips, clips);

  @override
  int get hashCode => Object.hash(id, name, aspectRatio, Object.hashAll(clips));
}

/// Riwayat *undo/redo* proyek Studio Multi-Klip (batas **50 langkah**).
class StudioProjectHistory extends ChangeNotifier {
  StudioProjectHistory(StudioProject initial) : _states = [initial];

  static const int maxHistory = 50;

  final List<StudioProject> _states;
  int _index = 0;
  StudioProject? _live;

  StudioProject get current => _live ?? _states[_index];
  bool get canUndo => _index > 0;
  bool get canRedo => _index < _states.length - 1;

  void preview(StudioProject next) {
    _live = next;
    notifyListeners();
  }

  /// Batalkan pratinjau sementara (mis. saat gestur drag *trim* dibatalkan).
  void cancelPreview() {
    if (_live == null) return;
    _live = null;
    notifyListeners();
  }

  void commit(StudioProject next) {
    _live = null;
    if (next == _states[_index]) {
      notifyListeners();
      return;
    }
    _states
      ..removeRange(_index + 1, _states.length)
      ..add(next);
    if (_states.length > maxHistory) {
      _states.removeRange(0, _states.length - maxHistory);
    }
    _index = _states.length - 1;
    notifyListeners();
  }

  void undo() {
    if (!canUndo) return;
    _live = null;
    _index--;
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    _live = null;
    _index++;
    notifyListeners();
  }
}
