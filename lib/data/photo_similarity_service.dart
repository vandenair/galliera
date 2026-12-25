import 'package:flutter/foundation.dart';

import 'rust_bridge.dart';

/// Sidik visual satu foto (`dHash` & `pHash` 64-bit hasil *parse* sekali
/// serta skor ketajaman *Variance of Laplacian*) untuk `F10b-lib`.
@immutable
class PhotoFingerprint {
  const PhotoFingerprint({
    required this.id,
    required this.dHash,
    required this.pHash,
    required this.blurScore,
  });

  factory PhotoFingerprint.fromVisualHash(String id, PhotoVisualHash hash) =>
      PhotoFingerprint(
        id: id,
        dHash: hash.dHash,
        pHash: hash.pHash,
        blurScore: hash.blurScore,
      );

  final String id;
  final int dHash;
  final int pHash;
  final double blurScore;

  String get dHashHex => PhotoVisualHash.formatHash64Hex(dHash);
  String get pHashHex => PhotoVisualHash.formatHash64Hex(pHash);
}

/// Satu klaster foto mirip/duplikat, diurutkan dari yang paling tajam.
@immutable
class DuplicatePhotoCluster {
  DuplicatePhotoCluster(List<PhotoFingerprint> members)
    : members = List<PhotoFingerprint>.unmodifiable(members);

  final List<PhotoFingerprint> members;

  /// ID foto terbaik (skor ketajaman tertinggi) dalam klaster.
  String get bestId => members.first.id;

  /// ID foto kandidat lain di luar [bestId] yang bisa dirapikan.
  List<String> get redundantIds => [for (final m in members.skip(1)) m.id];
}

/// Layanan murni untuk menghitung kemiripan visual (`dHash`/`pHash` 64-bit),
/// menyaring foto buram, dan mengelompokkan *near-duplicate* tanpa
/// *over-chaining* (siap dipakai `F10b-lib` Swipe-to-Clean).
abstract final class PhotoSimilarityService {
  /// Ambang default *Variance of Laplacian* pada sisi panjang standar 256 px.
  static const double defaultBlurThreshold = 90.0;

  /// Jarak Hamming maksimum default `dHash` (dari 64 bit).
  static const int defaultMaxDHashDistance = 10;

  /// Jarak Hamming maksimum default `pHash` (dari 64 bit).
  static const int defaultMaxPHashDistance = 10;

  /// Jarak Hamming 64-bit cepat memakai XOR + *popcount* Brian Kernighan.
  /// Aman untuk seluruh 64 bit termasuk bit-63 (`int` bertanda negatif).
  static int hammingDistance64(int a, int b) {
    var x = a ^ b;
    var count = 0;
    while (x != 0) {
      x &= x - 1;
      count++;
    }
    return count;
  }

  /// Helper jarak Hamming dari dua string hex 64-bit.
  static int hammingDistanceHex(String hexA, String hexB) => hammingDistance64(
    PhotoVisualHash.parseHash64Hex(hexA),
    PhotoVisualHash.parseHash64Hex(hexB),
  );

  /// True bila skor ketajaman di bawah [blurThreshold].
  static bool isBlurry(
    double blurScore, {
    double blurThreshold = defaultBlurThreshold,
  }) => blurScore < blurThreshold;

  /// Saring kandidat foto buram, diurutkan dari yang paling buram.
  static List<PhotoFingerprint> findBlurryPhotos(
    List<PhotoFingerprint> items, {
    double blurThreshold = defaultBlurThreshold,
  }) {
    final blurry = [
      for (final item in items)
        if (isBlurry(item.blurScore, blurThreshold: blurThreshold)) item,
    ];
    blurry.sort((a, b) => a.blurScore.compareTo(b.blurScore));
    return blurry;
  }

  /// True bila kedua foto mirip berdasarkan ambang gabungan `dHash` & `pHash`.
  static bool areNearDuplicates(
    PhotoFingerprint a,
    PhotoFingerprint b, {
    int maxDHashDistance = defaultMaxDHashDistance,
    int maxPHashDistance = defaultMaxPHashDistance,
  }) =>
      hammingDistance64(a.dHash, b.dHash) <= maxDHashDistance &&
      hammingDistance64(a.pHash, b.pHash) <= maxPHashDistance;

  /// Kelompokkan foto *near-duplicate* dengan *complete-linkage* agar
  /// tidak terjadi *over-chaining* (kandidat hanya bergabung bila mirip dengan
  /// **seluruh** anggota klaster yang sudah ada).
  ///
  /// Jangkar tiap klaster dipilih dari skor ketajaman tertinggi; hanya klaster
  /// berisi >= 2 foto yang dikembalikan (diurutkan dari klaster terbesar).
  static List<DuplicatePhotoCluster> groupNearDuplicates(
    List<PhotoFingerprint> items, {
    int maxDHashDistance = defaultMaxDHashDistance,
    int maxPHashDistance = defaultMaxPHashDistance,
  }) {
    if (items.length < 2) return const [];

    final sorted = List<PhotoFingerprint>.from(items)
      ..sort((a, b) => b.blurScore.compareTo(a.blurScore));
    final assigned = List<bool>.filled(sorted.length, false);
    final clusters = <DuplicatePhotoCluster>[];

    for (var i = 0; i < sorted.length; i++) {
      if (assigned[i]) continue;
      final anchor = sorted[i];
      final members = <PhotoFingerprint>[anchor];
      assigned[i] = true;

      for (var j = i + 1; j < sorted.length; j++) {
        if (assigned[j]) continue;
        final candidate = sorted[j];
        var matchesAll = true;
        for (final member in members) {
          if (!areNearDuplicates(
            candidate,
            member,
            maxDHashDistance: maxDHashDistance,
            maxPHashDistance: maxPHashDistance,
          )) {
            matchesAll = false;
            break;
          }
        }
        if (matchesAll) {
          members.add(candidate);
          assigned[j] = true;
        }
      }

      if (members.length >= 2) {
        clusters.add(DuplicatePhotoCluster(members));
      }
    }

    clusters.sort((a, b) => b.members.length.compareTo(a.members.length));
    return clusters;
  }
}
