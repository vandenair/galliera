import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../data/media_trash.dart';
import '../../data/photo_similarity_service.dart';
import '../../data/rust_bridge.dart';
import 'cleaner_models.dart';

/// Status hasil pemindaian foto mirip & buram (`I3b-core`).
enum PhotoScanStatus { completed, cancelled, unsupported, failed }

/// Ringkasan hasil pindai **Foto Mirip & Buram**.
@immutable
class SimilarScanResult {
  const SimilarScanResult({
    required this.status,
    this.candidates = const [],
    this.clusterCount = 0,
    this.blurryCount = 0,
    this.scannedCount = 0,
    this.errorMessage,
  });

  final PhotoScanStatus status;
  final List<CleanCandidate> candidates;
  final int clusterCount;
  final int blurryCount;
  final int scannedCount;
  final String? errorMessage;

  int get totalBytes {
    var sum = 0;
    for (final c in candidates) {
      sum += c.sizeBytes;
    }
    return sum;
  }
}

/// Pemindai 3 kategori **Pembersih Pintar (`F10b-lib`)**.
abstract final class CleanerScanner {
  static const int _maxLargeVideos = 200;
  static const int _maxScreenshots = 400;
  static const int defaultMaxPhotosToAnalyze = 600;

  static Future<int> _safeFileSize(AssetEntity asset) async {
    try {
      final file = await asset.file;
      if (file == null) return 0;
      return await file.length();
    } catch (_) {
      return 0;
    }
  }

  /// Resolusi ukuran file secara paralel dengan konkurensi terbatas.
  static Future<List<CleanCandidate>> _resolveCandidates(
    List<AssetEntity> assets, {
    int concurrency = 6,
  }) async {
    final result = <CleanCandidate>[];
    for (var i = 0; i < assets.length; i += concurrency) {
      final end = (i + concurrency).clamp(0, assets.length);
      final batch = assets.sublist(i, end);
      final sizes = await Future.wait(batch.map(_safeFileSize));
      for (var j = 0; j < batch.length; j++) {
        result.add(CleanCandidate.fromAsset(batch[j], sizeBytes: sizes[j]));
      }
    }
    return result;
  }

  /// Pindai **Video Besar (`> 200 MB`)**, urut terbesar dulu.
  static Future<List<CleanCandidate>> scanLargeVideos({
    required Set<String> keptIds,
    int minBytes = kLargeVideoMinBytes,
  }) async {
    List<AssetEntity> raw = const [];
    try {
      final paths = await PhotoManager.getAssetPathList(
        type: RequestType.video,
        hasAll: true,
        onlyAll: true,
        filterOption: CustomFilter.sql(
          where: 'media_type = 3 AND _size >= $minBytes',
          orderBy: const [OrderByItem.desc('_size'), OrderByItem.desc('_id')],
        )..needTitle = true,
      );
      final allVideos = paths.firstOrNull;
      if (allVideos != null) {
        raw = await allVideos.getAssetListRange(start: 0, end: _maxLargeVideos);
      }
    } catch (e) {
      debugPrint('[Cleaner] filter SQL video besar gagal, fallback: $e');
      try {
        final paths = await PhotoManager.getAssetPathList(
          type: RequestType.video,
          hasAll: true,
          onlyAll: true,
        );
        final allVideos = paths.firstOrNull;
        if (allVideos != null) {
          raw = await allVideos.getAssetListRange(
            start: 0,
            end: _maxLargeVideos,
          );
        }
      } catch (_) {}
    }

    final trashed = MediaTrash.trashedIds;
    final filtered = [
      for (final asset in raw)
        if (!trashed.contains(asset.id) && !keptIds.contains(asset.id)) asset,
    ];
    final resolved = await _resolveCandidates(filtered, concurrency: 6);
    final large = [
      for (final item in resolved)
        if (item.sizeBytes >= minBytes) item,
    ];
    return sortLargeVideos(large, (c) => c.sizeBytes);
  }

  /// Pindai **Screenshot Lama (`> 30 hari`)**, urut terlama dulu.
  static Future<List<CleanCandidate>> scanOldScreenshots({
    required Set<String> keptIds,
    DateTime? now,
    Duration minAge = kOldScreenshotMinAge,
  }) async {
    final referenceNow = now ?? DateTime.now();
    final trashed = MediaTrash.trashedIds;
    final byId = <String, AssetEntity>{};

    try {
      final albums = await PhotoManager.getAssetPathList(
        type: RequestType.image,
        hasAll: true,
        onlyAll: false,
        filterOption: FilterOptionGroup(
          imageOption: const FilterOption(needTitle: true),
          orders: const [
            OrderOption(type: OrderOptionType.createDate, asc: true),
          ],
        ),
      );
      final screenshotAlbums = [
        for (final album in albums)
          if (!album.isAll && album.name.toLowerCase().contains('screenshot'))
            album,
      ];

      if (screenshotAlbums.isNotEmpty) {
        for (final album in screenshotAlbums) {
          final items = await album.getAssetListRange(
            start: 0,
            end: _maxScreenshots,
          );
          for (final a in items) {
            if (!trashed.contains(a.id) &&
                !keptIds.contains(a.id) &&
                referenceNow.difference(a.createDateTime) >= minAge) {
              byId[a.id] = a;
            }
          }
        }
      } else {
        final all = albums.where((a) => a.isAll).firstOrNull;
        if (all != null) {
          final items = await all.getAssetListRange(
            start: 0,
            end: _maxScreenshots,
          );
          for (final a in items) {
            if (!trashed.contains(a.id) &&
                !keptIds.contains(a.id) &&
                isScreenshotPathOrName(
                  relativePath: a.relativePath,
                  title: a.title,
                ) &&
                referenceNow.difference(a.createDateTime) >= minAge) {
              byId[a.id] = a;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[Cleaner] gagal memindai screenshot lama: $e');
    }

    final resolved = await _resolveCandidates(
      byId.values.toList(),
      concurrency: 8,
    );
    return sortOldScreenshots(resolved, (c) => c.createdAt);
  }

  /// Pindai **Foto Mirip & Buram** *on-demand* memakai engine Rust `I3b-core`
  /// (`analyzePhotosBatch`) + `PhotoSimilarityService`.
  ///
  /// Screenshot otomatis dikecualikan dari kandidat **Foto Buram** agar tidak
  /// menimbulkan *false positive*.
  static Future<SimilarScanResult> scanSimilarAndBlurryPhotos({
    required Set<String> keptIds,
    required int jobId,
    required bool Function() isCancelled,
    required void Function(double progress, int scannedCount, int totalCount)
    onProgress,
    int maxPhotos = defaultMaxPhotosToAnalyze,
    double blurThreshold = PhotoSimilarityService.defaultBlurThreshold,
    int maxDHashDistance = PhotoSimilarityService.defaultMaxDHashDistance,
    int maxPHashDistance = PhotoSimilarityService.defaultMaxPHashDistance,
  }) async {
    if (!RustBridge.instance.supportsPhotoAnalysis) {
      return const SimilarScanResult(status: PhotoScanStatus.unsupported);
    }

    try {
      final pathsRes = await PhotoManager.getAssetPathList(
        type: RequestType.image,
        hasAll: true,
        onlyAll: true,
        filterOption: FilterOptionGroup(
          imageOption: const FilterOption(needTitle: true),
          orders: const [
            OrderOption(type: OrderOptionType.createDate, asc: false),
          ],
        ),
      );
      final allImages = pathsRes.firstOrNull;
      if (allImages == null) {
        return const SimilarScanResult(status: PhotoScanStatus.completed);
      }

      final raw = await allImages.getAssetListRange(start: 0, end: maxPhotos);
      if (isCancelled()) {
        return const SimilarScanResult(status: PhotoScanStatus.cancelled);
      }

      final trashed = MediaTrash.trashedIds;
      final eligible = [
        for (final asset in raw)
          if (!trashed.contains(asset.id) && !keptIds.contains(asset.id)) asset,
      ];
      if (eligible.isEmpty) {
        onProgress(1.0, 0, 0);
        return const SimilarScanResult(status: PhotoScanStatus.completed);
      }

      // Fase 1 (0–25%): resolusi path & ukuran file lokal secara batch kecil.
      final assetsToAnalyze = <AssetEntity>[];
      final filePaths = <String>[];
      final sizeById = <String, int>{};
      final assetById = <String, AssetEntity>{};

      const batchSize = 8;
      for (var i = 0; i < eligible.length; i += batchSize) {
        if (isCancelled()) {
          return const SimilarScanResult(status: PhotoScanStatus.cancelled);
        }
        final end = (i + batchSize).clamp(0, eligible.length);
        final batch = eligible.sublist(i, end);
        final files = await Future.wait<File?>(
          batch.map((a) async {
            try {
              return await a.file;
            } catch (_) {
              return null;
            }
          }),
        );
        for (var j = 0; j < batch.length; j++) {
          final file = files[j];
          if (file == null) continue;
          try {
            final len = await file.length();
            if (len <= 0) continue;
            final asset = batch[j];
            assetsToAnalyze.add(asset);
            filePaths.add(file.path);
            sizeById[asset.id] = len;
            assetById[asset.id] = asset;
          } catch (_) {
            continue;
          }
        }
        final frac = end / eligible.length;
        onProgress(frac * 0.25, end, eligible.length);
      }

      if (filePaths.isEmpty) {
        onProgress(1.0, 0, 0);
        return const SimilarScanResult(status: PhotoScanStatus.completed);
      }
      if (isCancelled()) {
        return const SimilarScanResult(status: PhotoScanStatus.cancelled);
      }

      // Fase 2 (25–95%): analisis dHash/pHash/blur paralel di Rust (`I3b-core`).
      final totalFiles = filePaths.length;
      final hashes = await RustBridge.instance.analyzePhotosBatch(
        jobId: jobId,
        paths: filePaths,
        maxThreads: 2,
        onProgress: (rustProgress) {
          if (isCancelled()) return;
          final overall = 0.25 + rustProgress * 0.70;
          final count = (rustProgress * totalFiles).round().clamp(
            0,
            totalFiles,
          );
          onProgress(overall, count, totalFiles);
        },
      );

      if (isCancelled()) {
        return const SimilarScanResult(status: PhotoScanStatus.cancelled);
      }
      if (hashes == null) {
        return SimilarScanResult(
          status: PhotoScanStatus.failed,
          errorMessage: RustBridge.instance.lastAnalysisError,
        );
      }

      // Fase 3 (95–100%): klastering complete-linkage & filter buram non-screenshot.
      final fingerprints = <PhotoFingerprint>[];
      final nonScreenshotFingerprints = <PhotoFingerprint>[];
      final fpById = <String, PhotoFingerprint>{};

      for (final vh in hashes) {
        if (vh.index < 0 || vh.index >= assetsToAnalyze.length) continue;
        final asset = assetsToAnalyze[vh.index];
        final fp = PhotoFingerprint.fromVisualHash(asset.id, vh);
        fingerprints.add(fp);
        fpById[asset.id] = fp;
        if (!isScreenshotPathOrName(
          relativePath: asset.relativePath,
          title: asset.title,
        )) {
          nonScreenshotFingerprints.add(fp);
        }
      }

      final clusters = PhotoSimilarityService.groupNearDuplicates(
        fingerprints,
        maxDHashDistance: maxDHashDistance,
        maxPHashDistance: maxPHashDistance,
      );

      final candidates = <CleanCandidate>[];
      final clusteredIds = <String>{};

      for (final cluster in clusters) {
        final size = cluster.members.length;
        for (var i = 0; i < size; i++) {
          final member = cluster.members[i];
          final asset = assetById[member.id];
          if (asset == null) continue;
          clusteredIds.add(member.id);
          candidates.add(
            CleanCandidate.fromAsset(
              asset,
              sizeBytes: sizeById[member.id] ?? 0,
              clusterIndex: i + 1,
              clusterSize: size,
              isSharpestInCluster: member.id == cluster.bestId,
              blurScore: member.blurScore,
            ),
          );
        }
      }

      final blurry = PhotoSimilarityService.findBlurryPhotos(
        nonScreenshotFingerprints,
        blurThreshold: blurThreshold,
      );
      var blurryCount = 0;
      for (final fp in blurry) {
        if (clusteredIds.contains(fp.id)) continue;
        final asset = assetById[fp.id];
        if (asset == null) continue;
        blurryCount++;
        candidates.add(
          CleanCandidate.fromAsset(
            asset,
            sizeBytes: sizeById[fp.id] ?? 0,
            isBlurry: true,
            blurScore: fp.blurScore,
          ),
        );
      }

      onProgress(1.0, hashes.length, totalFiles);
      return SimilarScanResult(
        status: PhotoScanStatus.completed,
        candidates: candidates,
        clusterCount: clusters.length,
        blurryCount: blurryCount,
        scannedCount: hashes.length,
      );
    } catch (e) {
      debugPrint('[Cleaner] pindai foto mirip gagal: $e');
      return SimilarScanResult(
        status: PhotoScanStatus.failed,
        errorMessage: e.toString(),
      );
    }
  }
}
