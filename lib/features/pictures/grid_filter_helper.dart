import 'package:flutter/foundation.dart';

import '../cleaner/cleaner_models.dart';

/// Rasio petak grid foto/video (`F13a-lib`).
///
/// Nilai rasio tetap menjaga perhitungan tata letak `SliverGrid` O(1) dan
/// mencegah *layout jank* saat menggulir ribuan item.
enum GridAspectRatio {
  square(1.0, '1:1', 'Persegi 1:1'),
  portrait34(0.75, '3:4', 'Potret 3:4'),
  portrait45(0.8, '4:5', 'Potret 4:5');

  const GridAspectRatio(this.ratio, this.shortLabel, this.label);

  final double ratio;
  final String shortLabel;
  final String label;

  static GridAspectRatio fromName(String? raw) => values.firstWhere(
    (e) => e.name == raw,
    orElse: () => GridAspectRatio.square,
  );
}

/// Jenis saringan cepat di helper murni (terpisah dari UI agar mudah diuji).
enum GridFilterKind {
  all,
  photo,
  video,
  favorites,
  screenshot,
  uncategorized,
  edited,
  tag,
}

/// Ambang default ukuran file sangat kecil (1 KB = 1024 byte).
const int kSmallFileMinBytes = 1024;

/// Deteksi screenshot konsisten dengan `F10b-lib` ([isScreenshotPathOrName]).
bool isScreenshotMedia({String? relativePath, String? title}) =>
    isScreenshotPathOrName(relativePath: relativePath, title: title);

/// Normalisasi nama/path folder menjadi kunci kanonis huruf kecil.
///
/// Contoh: `DCIM/Camera/` → `camera`, `WhatsApp Images` → `whatsapp images`.
String normalizeFolderKey(String raw) {
  var cleaned = raw.trim().replaceAll(r'\', '/');
  while (cleaned.startsWith('/')) {
    cleaned = cleaned.substring(1);
  }
  while (cleaned.endsWith('/')) {
    cleaned = cleaned.substring(0, cleaned.length - 1);
  }
  if (cleaned.isEmpty) return '';
  final lower = cleaned.toLowerCase();
  final slash = lower.lastIndexOf('/');
  return slash >= 0 ? lower.substring(slash + 1) : lower;
}

/// Normalisasi path relatif penuh tanpa slash tepi dalam huruf kecil.
String _normalizeFullPath(String raw) {
  var cleaned = raw.trim().replaceAll(r'\', '/');
  while (cleaned.startsWith('/')) {
    cleaned = cleaned.substring(1);
  }
  while (cleaned.endsWith('/')) {
    cleaned = cleaned.substring(0, cleaned.length - 1);
  }
  return cleaned.toLowerCase();
}

/// Bernilai `true` jika [relativePath] cocok dengan salah satu kunci di
/// [excludedFolderKeys] (baik nama folder daun maupun path penuh).
bool isFolderExcluded({
  String? relativePath,
  required Set<String> excludedFolderKeys,
}) {
  if (excludedFolderKeys.isEmpty) return false;
  if (relativePath == null || relativePath.trim().isEmpty) return false;
  final full = _normalizeFullPath(relativePath);
  if (full.isEmpty) return false;
  if (excludedFolderKeys.contains(full)) return true;
  final leaf = normalizeFolderKey(full);
  return leaf.isNotEmpty && excludedFolderKeys.contains(leaf);
}

/// Bernilai `true` hanya bila [sizeBytes] diketahui (`> 0`) dan `< minBytes`.
///
/// *Fail-safe:* jika metadata ukuran belum tersedia (`null` atau `<= 0`),
/// mengembalikan `false` agar foto normal tidak pernah salah disembunyikan.
bool isSmallMediaFile(int? sizeBytes, {int minBytes = kSmallFileMinBytes}) {
  if (sizeBytes == null || sizeBytes <= 0) return false;
  return sizeBytes < minBytes;
}

final RegExp _editedSuffixPattern = RegExp(
  r'_(edit|klip)(?:\s*\(\d+\)|_\d+)?$',
  caseSensitive: false,
);
final RegExp _editedPrefixPattern = RegExp(
  r'^(collage|gif)_',
  caseSensitive: false,
);

/// Deteksi media hasil edit tanpa mengubah skema DB:
/// 1. Tercatat di `original_backups` (timpa asli Editor Foto `5a`).
/// 2. Tercatat di `clip_origins` (klip buatan Editor Video `5b`/`6D`/`F7`).
/// 3. Pola nama file simpan lokal `MediaSaver` (`*_edit`, `*_klip`, `Collage_*`,
///    `GIF_*`, termasuk varian nomor MediaStore).
bool isEditedMedia({
  required String id,
  String? title,
  Set<String> originalBackupIds = const {},
  Set<String> clipOriginIds = const {},
}) {
  if (originalBackupIds.contains(id) || clipOriginIds.contains(id)) {
    return true;
  }
  final raw = (title ?? '').trim();
  if (raw.isEmpty) return false;
  final dot = raw.lastIndexOf('.');
  final stem = (dot > 0 ? raw.substring(0, dot) : raw).trim().toLowerCase();
  if (stem.isEmpty) return false;
  return _editedSuffixPattern.hasMatch(stem) ||
      _editedPrefixPattern.hasMatch(stem);
}

/// Preferensi tampilan & penyaringan grid Tab Gambar (disimpan di
/// `SharedPreferences`, di-memoize bersama `GalleryGrouping`).
@immutable
class GridFilterOptions {
  const GridFilterOptions({
    this.hideScreenshotsInPictures = false,
    this.hideSmallFiles = true,
    this.excludedFolderKeys = const {},
  });

  final bool hideScreenshotsInPictures;
  final bool hideSmallFiles;
  final Set<String> excludedFolderKeys;

  bool get hasActiveDisplayExclusions =>
      hideScreenshotsInPictures || excludedFolderKeys.isNotEmpty;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! GridFilterOptions) return false;
    return other.hideScreenshotsInPictures == hideScreenshotsInPictures &&
        other.hideSmallFiles == hideSmallFiles &&
        setEquals(other.excludedFolderKeys, excludedFolderKeys);
  }

  @override
  int get hashCode => Object.hash(
    hideScreenshotsInPictures,
    hideSmallFiles,
    Object.hashAllUnordered(excludedFolderKeys),
  );
}

/// Helper murni gabungan untuk menyaring daftar media Tab Gambar (`F13a-lib`).
///
/// Aturan penting:
/// - Saat [filterKind] adalah [GridFilterKind.screenshot], toggle
///   `hideScreenshotsInPictures` diabaikan agar pengguna tetap bisa meninjau
///   screenshot lewat chip filter.
/// - `excludedFolderKeys` menyembunyikan folder dari feed utama Tab Gambar.
/// - `hideSmallFiles` bersifat *fail-safe* bila ukuran file `null`/`<= 0`.
List<T> applyPicturesGridFilters<T>({
  required List<T> items,
  required GridFilterKind filterKind,
  required GridFilterOptions options,
  required String Function(T item) idOf,
  required String? Function(T item) relativePathOf,
  required String? Function(T item) titleOf,
  int? Function(T item)? sizeBytesOf,
  bool Function(String id)? isInAnyVirtualAlbum,
  Set<String> originalBackupIds = const {},
  Set<String> clipOriginIds = const {},
}) {
  if (items.isEmpty) return items;

  final onlyScreenshots = filterKind == GridFilterKind.screenshot;
  final onlyUncategorized = filterKind == GridFilterKind.uncategorized;
  final onlyEdited = filterKind == GridFilterKind.edited;
  final hideScreenshots = !onlyScreenshots && options.hideScreenshotsInPictures;
  final hasExcluded = options.excludedFolderKeys.isNotEmpty;
  final checkSmall = options.hideSmallFiles && sizeBytesOf != null;

  if (!onlyScreenshots &&
      !onlyUncategorized &&
      !onlyEdited &&
      !hideScreenshots &&
      !hasExcluded &&
      !checkSmall) {
    return items;
  }

  final filtered = <T>[];
  for (final item in items) {
    final relPath = relativePathOf(item);
    final title = titleOf(item);

    if (hasExcluded &&
        isFolderExcluded(
          relativePath: relPath,
          excludedFolderKeys: options.excludedFolderKeys,
        )) {
      continue;
    }

    if (checkSmall && isSmallMediaFile(sizeBytesOf(item))) {
      continue;
    }

    if (onlyScreenshots) {
      if (!isScreenshotMedia(relativePath: relPath, title: title)) continue;
    } else if (hideScreenshots) {
      if (isScreenshotMedia(relativePath: relPath, title: title)) continue;
    }

    final id = idOf(item);
    if (onlyUncategorized && (isInAnyVirtualAlbum?.call(id) ?? false)) {
      continue;
    }
    if (onlyEdited &&
        !isEditedMedia(
          id: id,
          title: title,
          originalBackupIds: originalBackupIds,
          clipOriginIds: clipOriginIds,
        )) {
      continue;
    }

    filtered.add(item);
  }
  return filtered;
}
