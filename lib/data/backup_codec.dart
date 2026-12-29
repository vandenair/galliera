import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'backup_saf.dart';
import 'cinematic_store.dart';

/// Versi format JSON cadangan kurasi lokal Galliera.
const int kBackupSchemaVersion = 1;

/// Kunci identifikasi satu item media di file cadangan JSON.
@immutable
class BackupAssetKey {
  const BackupAssetKey({
    required this.relPath,
    required this.name,
    required this.size,
    required this.dateTaken,
    required this.hintId,
  });

  final String relPath;
  final String name;
  final int size;
  final int dateTaken;
  final String hintId;

  Map<String, Object?> toJson() => {
    'relPath': relPath,
    'name': name,
    'size': size,
    'dateTaken': dateTaken,
    'hintId': hintId,
  };

  factory BackupAssetKey.fromJson(String fallbackId, Map<String, Object?> m) =>
      BackupAssetKey(
        relPath: normalizeRelPath((m['relPath'] as String?) ?? ''),
        name: (m['name'] as String?) ?? '',
        size: (m['size'] as num?)?.toInt() ?? 0,
        dateTaken: (m['dateTaken'] as num?)?.toInt() ?? 0,
        hintId: (m['hintId'] as String?) ?? fallbackId,
      );
}

@immutable
class BackupFavorite {
  const BackupFavorite({required this.assetKey, required this.addedAt});

  final String assetKey;
  final int addedAt;

  Map<String, Object?> toJson() => {'assetKey': assetKey, 'addedAt': addedAt};

  factory BackupFavorite.fromJson(Map<String, Object?> m) => BackupFavorite(
    assetKey: (m['assetKey'] as String?) ?? '',
    addedAt: (m['addedAt'] as num?)?.toInt() ?? 0,
  );
}

@immutable
class BackupTag {
  const BackupTag({required this.name, required this.assets});

  final String name;
  final List<String> assets;

  Map<String, Object?> toJson() => {'name': name, 'assets': assets};

  factory BackupTag.fromJson(Map<String, Object?> m) => BackupTag(
    name: (m['name'] as String?) ?? '',
    assets: [
      for (final a in (m['assets'] as List<Object?>? ?? const []))
        if (a is String && a.isNotEmpty) a,
    ],
  );
}

@immutable
class BackupVirtualAlbumItem {
  const BackupVirtualAlbumItem({required this.assetKey, required this.addedAt});

  final String assetKey;
  final int addedAt;

  Map<String, Object?> toJson() => {'assetKey': assetKey, 'addedAt': addedAt};

  factory BackupVirtualAlbumItem.fromJson(Map<String, Object?> m) =>
      BackupVirtualAlbumItem(
        assetKey: (m['assetKey'] as String?) ?? '',
        addedAt: (m['addedAt'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class BackupVirtualAlbum {
  const BackupVirtualAlbum({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.items,
  });

  final int id;
  final String name;
  final int createdAt;
  final List<BackupVirtualAlbumItem> items;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt,
    'items': [for (final i in items) i.toJson()],
  };

  factory BackupVirtualAlbum.fromJson(Map<String, Object?> m) =>
      BackupVirtualAlbum(
        id: (m['id'] as num?)?.toInt() ?? 0,
        name: (m['name'] as String?) ?? '',
        createdAt: (m['createdAt'] as num?)?.toInt() ?? 0,
        items: [
          for (final item in (m['items'] as List<Object?>? ?? const []))
            if (item is Map<String, Object?>)
              BackupVirtualAlbumItem.fromJson(item),
        ],
      );
}

@immutable
class BackupGroupMember {
  const BackupGroupMember({required this.memberKey, required this.addedAt});

  final String memberKey;
  final int addedAt;

  Map<String, Object?> toJson() => {'memberKey': memberKey, 'addedAt': addedAt};

  factory BackupGroupMember.fromJson(Map<String, Object?> m) =>
      BackupGroupMember(
        memberKey: (m['memberKey'] as String?) ?? '',
        addedAt: (m['addedAt'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class BackupAlbumGroup {
  const BackupAlbumGroup({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.members,
  });

  final int id;
  final String name;
  final int createdAt;
  final List<BackupGroupMember> members;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt,
    'members': [for (final m in members) m.toJson()],
  };

  factory BackupAlbumGroup.fromJson(Map<String, Object?> m) => BackupAlbumGroup(
    id: (m['id'] as num?)?.toInt() ?? 0,
    name: (m['name'] as String?) ?? '',
    createdAt: (m['createdAt'] as num?)?.toInt() ?? 0,
    members: [
      for (final member in (m['members'] as List<Object?>? ?? const []))
        if (member is Map<String, Object?>) BackupGroupMember.fromJson(member),
    ],
  );
}

@immutable
class BackupCinematicSegment {
  const BackupCinematicSegment({
    required this.assetKey,
    required this.startMs,
    required this.endMs,
    required this.barPct,
    required this.transitionMs,
  });

  final String assetKey;
  final int startMs;
  final int endMs;
  final double barPct;
  final int transitionMs;

  Map<String, Object?> toJson() => {
    'assetKey': assetKey,
    'startMs': startMs,
    'endMs': endMs,
    'barPct': barPct,
    'transitionMs': transitionMs,
  };

  factory BackupCinematicSegment.fromJson(Map<String, Object?> m) =>
      BackupCinematicSegment(
        assetKey: (m['assetKey'] as String?) ?? '',
        startMs: (m['startMs'] as num?)?.toInt() ?? 0,
        endMs: (m['endMs'] as num?)?.toInt() ?? 0,
        barPct: (m['barPct'] as num?)?.toDouble() ?? kCinematicBarPct,
        transitionMs:
            (m['transitionMs'] as num?)?.toInt() ?? kCinematicTransitionMs,
      );
}

@immutable
class BackupColorPreset {
  const BackupColorPreset({
    required this.id,
    required this.name,
    required this.filterId,
    required this.filterIntensity,
    required this.brightness,
    required this.contrast,
    required this.saturation,
    required this.warmth,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String name;
  final String filterId;
  final double filterIntensity;
  final double brightness;
  final double contrast;
  final double saturation;
  final double warmth;
  final int createdAt;
  final int updatedAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'filterId': filterId,
    'filterIntensity': filterIntensity,
    'brightness': brightness,
    'contrast': contrast,
    'saturation': saturation,
    'warmth': warmth,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  factory BackupColorPreset.fromJson(Map<String, Object?> m) =>
      BackupColorPreset(
        id: (m['id'] as num?)?.toInt() ?? 0,
        name: (m['name'] as String?) ?? '',
        filterId: (m['filterId'] as String?) ?? 'asli',
        filterIntensity: (m['filterIntensity'] as num?)?.toDouble() ?? 1.0,
        brightness: (m['brightness'] as num?)?.toDouble() ?? 0.0,
        contrast: (m['contrast'] as num?)?.toDouble() ?? 0.0,
        saturation: (m['saturation'] as num?)?.toDouble() ?? 0.0,
        warmth: (m['warmth'] as num?)?.toDouble() ?? 0.0,
        createdAt: (m['createdAt'] as num?)?.toInt() ?? 0,
        updatedAt: (m['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class BackupAlbumCover {
  const BackupAlbumCover({
    required this.albumKey,
    required this.assetKey,
    required this.updatedAt,
  });

  final String albumKey;
  final String assetKey;
  final int updatedAt;

  Map<String, Object?> toJson() => {
    'albumKey': albumKey,
    'assetKey': assetKey,
    'updatedAt': updatedAt,
  };

  factory BackupAlbumCover.fromJson(Map<String, Object?> m) => BackupAlbumCover(
    albumKey: (m['albumKey'] as String?) ?? '',
    assetKey: (m['assetKey'] as String?) ?? '',
    updatedAt: (m['updatedAt'] as num?)?.toInt() ?? 0,
  );
}

@immutable
class BackupAlbumMarathonPrefs {
  const BackupAlbumMarathonPrefs({
    required this.albumKey,
    this.introSkipEnabled = false,
    this.introDurationMs = 90000,
    this.useMkvChapters = true,
    this.preferredAudioLang,
    this.preferredSubLang,
    this.updatedAt = 0,
  });

  final String albumKey;
  final bool introSkipEnabled;
  final int introDurationMs;
  final bool useMkvChapters;
  final String? preferredAudioLang;
  final String? preferredSubLang;
  final int updatedAt;

  Map<String, Object?> toJson() => {
    'albumKey': albumKey,
    'introSkipEnabled': introSkipEnabled,
    'introDurationMs': introDurationMs,
    'useMkvChapters': useMkvChapters,
    'preferredAudioLang': preferredAudioLang,
    'preferredSubLang': preferredSubLang,
    'updatedAt': updatedAt,
  };

  factory BackupAlbumMarathonPrefs.fromJson(Map<String, Object?> m) =>
      BackupAlbumMarathonPrefs(
        albumKey: (m['albumKey'] as String?) ?? '',
        introSkipEnabled: (m['introSkipEnabled'] as bool?) ?? false,
        introDurationMs: (m['introDurationMs'] as num?)?.toInt() ?? 90000,
        useMkvChapters: (m['useMkvChapters'] as bool?) ?? true,
        preferredAudioLang: m['preferredAudioLang'] as String?,
        preferredSubLang: m['preferredSubLang'] as String?,
        updatedAt: (m['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class BackupEpisodeIntro {
  const BackupEpisodeIntro({
    required this.assetKey,
    required this.startMs,
    required this.endMs,
    required this.confidence,
    this.updatedAt = 0,
  });

  final String assetKey;
  final int startMs;
  final int endMs;
  final double confidence;
  final int updatedAt;

  Map<String, Object?> toJson() => {
    'assetKey': assetKey,
    'startMs': startMs,
    'endMs': endMs,
    'confidence': confidence,
    'updatedAt': updatedAt,
  };

  factory BackupEpisodeIntro.fromJson(Map<String, Object?> m) =>
      BackupEpisodeIntro(
        assetKey: (m['assetKey'] as String?) ?? '',
        startMs: (m['startMs'] as num?)?.toInt() ?? 0,
        endMs: (m['endMs'] as num?)?.toInt() ?? 0,
        confidence: (m['confidence'] as num?)?.toDouble() ?? 0.0,
        updatedAt: (m['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class BackupAssetNote {
  const BackupAssetNote({
    required this.assetKey,
    required this.note,
    required this.updatedAt,
  });

  final String assetKey;
  final String note;
  final int updatedAt;

  Map<String, Object?> toJson() => {
    'assetKey': assetKey,
    'note': note,
    'updatedAt': updatedAt,
  };

  factory BackupAssetNote.fromJson(Map<String, Object?> m) => BackupAssetNote(
    assetKey: (m['assetKey'] as String?) ?? '',
    note: (m['note'] as String?) ?? '',
    updatedAt: (m['updatedAt'] as num?)?.toInt() ?? 0,
  );
}

/// Seluruh isi cadangan kurasi lokal Galliera (JSON v1).
@immutable
class BackupPayload {
  const BackupPayload({
    this.version = kBackupSchemaVersion,
    required this.exportedAt,
    required this.assets,
    required this.favorites,
    required this.tags,
    required this.virtualAlbums,
    required this.albumGroups,
    required this.albumOrder,
    required this.cinematicSegments,
    this.colorPresets = const [],
    this.albumCovers = const [],
    this.albumMarathonPrefs = const [],
    this.episodeIntros = const [],
    this.assetNotes = const [],
  });

  final int version;
  final int exportedAt;
  final Map<String, BackupAssetKey> assets;
  final List<BackupFavorite> favorites;
  final List<BackupTag> tags;
  final List<BackupVirtualAlbum> virtualAlbums;
  final List<BackupAlbumGroup> albumGroups;
  final Map<String, int> albumOrder;
  final List<BackupCinematicSegment> cinematicSegments;
  final List<BackupColorPreset> colorPresets;
  final List<BackupAlbumCover> albumCovers;
  final List<BackupAlbumMarathonPrefs> albumMarathonPrefs;
  final List<BackupEpisodeIntro> episodeIntros;
  final List<BackupAssetNote> assetNotes;

  Map<String, Object?> _contentMap() {
    final sortedAssetKeys = assets.keys.toList()..sort();
    final sortedOrderKeys = albumOrder.keys.toList()..sort();
    return {
      'version': version,
      'app': 'galliera',
      'assets': {for (final k in sortedAssetKeys) k: assets[k]!.toJson()},
      'favorites': [for (final f in favorites) f.toJson()],
      'tags': [for (final t in tags) t.toJson()],
      'virtualAlbums': [for (final a in virtualAlbums) a.toJson()],
      'albumGroups': [for (final g in albumGroups) g.toJson()],
      'albumOrder': {for (final k in sortedOrderKeys) k: albumOrder[k]},
      'cinematicSegments': [for (final s in cinematicSegments) s.toJson()],
      'colorPresets': [for (final p in colorPresets) p.toJson()],
      'albumCovers': [for (final c in albumCovers) c.toJson()],
      'albumMarathonPrefs': [for (final m in albumMarathonPrefs) m.toJson()],
      'episodeIntros': [for (final e in episodeIntros) e.toJson()],
      'assetNotes': [for (final n in assetNotes) n.toJson()],
    };
  }

  Map<String, Object?> toJson() => {'exportedAt': exportedAt, ..._contentMap()};

  /// JSON rapi untuk disimpan ke file SAF.
  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// Representasi kanonik tanpa `exportedAt` untuk mendeteksi perubahan nyata
  /// (mencegah auto-ekspor berulang akibat refresh sampul).
  String encodeCanonical() => jsonEncode(_contentMap());

  factory BackupPayload.decode(String raw) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw const FormatException('File bukan JSON yang valid');
    }
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Struktur file cadangan tidak valid');
    }
    final version = (decoded['version'] as num?)?.toInt();
    if (version == null) {
      throw const FormatException('File cadangan tidak memiliki versi');
    }
    if (version != kBackupSchemaVersion) {
      throw FormatException('Versi cadangan ($version) belum didukung');
    }

    final rawAssets = decoded['assets'];
    final assets = <String, BackupAssetKey>{};
    if (rawAssets is Map<String, Object?>) {
      rawAssets.forEach((key, value) {
        if (value is Map<String, Object?>) {
          assets[key] = BackupAssetKey.fromJson(key, value);
        }
      });
    }

    final rawOrder = decoded['albumOrder'];
    final albumOrder = <String, int>{};
    if (rawOrder is Map<String, Object?>) {
      rawOrder.forEach((key, value) {
        if (value is num) albumOrder[key] = value.toInt();
      });
    }

    return BackupPayload(
      version: version,
      exportedAt: (decoded['exportedAt'] as num?)?.toInt() ?? 0,
      assets: assets,
      favorites: [
        for (final f in (decoded['favorites'] as List<Object?>? ?? const []))
          if (f is Map<String, Object?>) BackupFavorite.fromJson(f),
      ],
      tags: [
        for (final t in (decoded['tags'] as List<Object?>? ?? const []))
          if (t is Map<String, Object?>) BackupTag.fromJson(t),
      ],
      virtualAlbums: [
        for (final a
            in (decoded['virtualAlbums'] as List<Object?>? ?? const []))
          if (a is Map<String, Object?>) BackupVirtualAlbum.fromJson(a),
      ],
      albumGroups: [
        for (final g in (decoded['albumGroups'] as List<Object?>? ?? const []))
          if (g is Map<String, Object?>) BackupAlbumGroup.fromJson(g),
      ],
      albumOrder: albumOrder,
      cinematicSegments: [
        for (final s
            in (decoded['cinematicSegments'] as List<Object?>? ?? const []))
          if (s is Map<String, Object?>) BackupCinematicSegment.fromJson(s),
      ],
      colorPresets: [
        for (final p in (decoded['colorPresets'] as List<Object?>? ?? const []))
          if (p is Map<String, Object?>) BackupColorPreset.fromJson(p),
      ],
      albumCovers: [
        for (final c in (decoded['albumCovers'] as List<Object?>? ?? const []))
          if (c is Map<String, Object?>) BackupAlbumCover.fromJson(c),
      ],
      albumMarathonPrefs: [
        for (final m
            in (decoded['albumMarathonPrefs'] as List<Object?>? ?? const []))
          if (m is Map<String, Object?>) BackupAlbumMarathonPrefs.fromJson(m),
      ],
      episodeIntros: [
        for (final e
            in (decoded['episodeIntros'] as List<Object?>? ?? const []))
          if (e is Map<String, Object?>) BackupEpisodeIntro.fromJson(e),
      ],
      assetNotes: [
        for (final n in (decoded['assetNotes'] as List<Object?>? ?? const []))
          if (n is Map<String, Object?>) BackupAssetNote.fromJson(n),
      ],
    );
  }
}

/// Hasil pencocokan item cadangan terhadap MediaStore perangkat saat ini.
@immutable
class BackupMatchResult {
  const BackupMatchResult({
    required this.resolvedIds,
    required this.totalCount,
  });

  /// assetKey (di file JSON) → MediaStore id aktif di perangkat.
  final Map<String, String> resolvedIds;
  final int totalCount;

  int get matchedCount => resolvedIds.length;
}

/// Normalisasi path relatif folder (slash depan dihapus, akhiran `/`).
String normalizeRelPath(String raw) {
  final clean = raw.replaceAll('\\', '/').trim();
  final noLeading = clean.replaceFirst(RegExp(r'^/+'), '');
  if (noLeading.isEmpty) return '';
  return noLeading.endsWith('/') ? noLeading : '$noLeading/';
}

/// Pencocokan berlapis item cadangan ke daftar media perangkat saat ini:
/// 1. `hintId` cocok + nama/ukuran cocok (instal ulang di HP yang sama).
/// 2. `relPath` + `name` + `size` cocok.
/// 3. `name` + `size` + `dateTaken` (±2 detik) cocok (pindah folder/HP).
/// 4. `name` + `size` cocok (pilih `dateTaken` terdekat bila ada duplikat).
/// 5. `relPath` + `name` cocok (fallback bila ukuran berubah, mis. EXIF/edit).
abstract final class BackupMatcher {
  static const int dateToleranceMs = 2000;

  static BackupMatchResult match(
    Map<String, BackupAssetKey> backupAssets,
    List<MediaFingerprint> deviceMedia,
  ) {
    if (backupAssets.isEmpty || deviceMedia.isEmpty) {
      return BackupMatchResult(
        resolvedIds: const {},
        totalCount: backupAssets.length,
      );
    }

    final byId = <String, MediaFingerprint>{};
    final byRelNameSize = <String, List<MediaFingerprint>>{};
    final byNameSize = <String, List<MediaFingerprint>>{};
    final byRelName = <String, List<MediaFingerprint>>{};

    for (final dev in deviceMedia) {
      byId[dev.id] = dev;
      final lowerName = dev.name.toLowerCase();
      final normRel = normalizeRelPath(dev.relPath).toLowerCase();
      if (lowerName.isNotEmpty) {
        if (dev.size > 0) {
          (byRelNameSize['$normRel|$lowerName|${dev.size}'] ??= []).add(dev);
          (byNameSize['$lowerName|${dev.size}'] ??= []).add(dev);
        }
        if (normRel.isNotEmpty) {
          (byRelName['$normRel|$lowerName'] ??= []).add(dev);
        }
      }
    }

    final resolved = <String, String>{};
    backupAssets.forEach((assetKey, item) {
      final lowerName = item.name.toLowerCase();
      final normRel = normalizeRelPath(item.relPath).toLowerCase();

      // Lapisan 1: hintId + verifikasi nama atau ukuran.
      final byHint = byId[item.hintId];
      if (byHint != null) {
        final nameOk =
            lowerName.isEmpty || byHint.name.toLowerCase() == lowerName;
        final sizeOk = item.size > 0 && byHint.size == item.size;
        if (nameOk || sizeOk) {
          resolved[assetKey] = byHint.id;
          return;
        }
      }

      if (lowerName.isEmpty) return;

      // Lapisan 2: relPath + name + size.
      if (item.size > 0) {
        final exactPath = byRelNameSize['$normRel|$lowerName|${item.size}'];
        if (exactPath != null && exactPath.isNotEmpty) {
          resolved[assetKey] = _pickClosestDate(exactPath, item.dateTaken).id;
          return;
        }
      }

      // Lapisan 3: name + size + dateTaken (±2 detik).
      if (item.size > 0) {
        final sameNameSize = byNameSize['$lowerName|${item.size}'];
        if (sameNameSize != null && sameNameSize.isNotEmpty) {
          if (item.dateTaken > 0) {
            final nearDate = [
              for (final d in sameNameSize)
                if ((d.dateTaken - item.dateTaken).abs() <= dateToleranceMs) d,
            ];
            if (nearDate.isNotEmpty) {
              resolved[assetKey] = _pickClosestDate(
                nearDate,
                item.dateTaken,
              ).id;
              return;
            }
          }
          // Lapisan 4: name + size saja (pilih dateTaken terdekat).
          resolved[assetKey] = _pickClosestDate(
            sameNameSize,
            item.dateTaken,
          ).id;
          return;
        }
      }

      // Lapisan 5: relPath + name (ukuran berubah karena edit/EXIF).
      if (normRel.isNotEmpty) {
        final sameRelName = byRelName['$normRel|$lowerName'];
        if (sameRelName != null && sameRelName.isNotEmpty) {
          resolved[assetKey] = _pickClosestDate(sameRelName, item.dateTaken).id;
          return;
        }
      }
    });

    return BackupMatchResult(
      resolvedIds: resolved,
      totalCount: backupAssets.length,
    );
  }

  static MediaFingerprint _pickClosestDate(
    List<MediaFingerprint> candidates,
    int targetDateTaken,
  ) {
    if (candidates.length == 1 || targetDateTaken <= 0) return candidates.first;
    var best = candidates.first;
    var bestDiff = (best.dateTaken - targetDateTaken).abs();
    for (var i = 1; i < candidates.length; i++) {
      final diff = (candidates[i].dateTaken - targetDateTaken).abs();
      if (diff < bestDiff) {
        best = candidates[i];
        bestDiff = diff;
      }
    }
    return best;
  }
}

/// Format waktu relatif bahasa Indonesia untuk label "Cadangan terakhir: ...".
String formatBackupRelativeTime(DateTime? time, {DateTime? now}) {
  if (time == null) return 'Belum pernah';
  final ref = now ?? DateTime.now();
  final diff = ref.difference(time);
  if (diff.isNegative || diff.inMinutes < 1) return 'Baru saja';
  if (diff.inMinutes < 60) return '${diff.inMinutes} menit lalu';
  if (diff.inHours < 24) return '${diff.inHours} jam lalu';
  if (diff.inDays < 7) return '${diff.inDays} hari lalu';
  if (diff.inDays < 30) return '${diff.inDays ~/ 7} minggu lalu';
  final d = time.day.toString().padLeft(2, '0');
  final m = time.month.toString().padLeft(2, '0');
  return '$d/$m/${time.year}';
}
