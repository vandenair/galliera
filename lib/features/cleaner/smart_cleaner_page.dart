import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/rust_bridge.dart';
import 'cleaner_models.dart';
import 'cleaner_scanner.dart';
import 'swipe_clean_deck_page.dart';

/// Halaman ringkasan **Pembersih Pintar (`F10b-lib` — Swipe-to-Clean)**.
///
/// Menampilkan 3 kategori:
/// 1. Video besar (`> 200 MB`)
/// 2. Screenshot lama (`> 30 hari`)
/// 3. Foto mirip & buram (dipindai *on-demand* via Rust `I3b-core`)
class SmartCleanerPage extends StatefulWidget {
  const SmartCleanerPage({super.key});

  @override
  State<SmartCleanerPage> createState() => _SmartCleanerPageState();
}

class _SmartCleanerPageState extends State<SmartCleanerPage> {
  final CleanerKeptStore _keptStore = CleanerKeptStore();
  final SwipeCleanSession _session = SwipeCleanSession();

  bool _loadingQuick = true;
  List<CleanCandidate> _largeVideos = const [];
  List<CleanCandidate> _oldScreenshots = const [];

  bool _scanningSimilar = false;
  int _activeScanJobId = 0;
  bool _scanCancelled = false;
  double _scanProgress = 0.0;
  int _scanDoneCount = 0;
  int _scanTotalCount = 0;
  SimilarScanResult? _similarResult;

  int _totalFreedBytes = 0;
  int _totalFreedCount = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    if (_scanningSimilar && _activeScanJobId > 0) {
      _scanCancelled = true;
      RustBridge.instance.cancelPhotoAnalysis(_activeScanJobId);
    }
    _keptStore.dispose();
    _session.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    await _keptStore.load();
    if (!mounted) return;
    await _scanQuickCategories();
  }

  Future<void> _scanQuickCategories() async {
    if (!mounted) return;
    setState(() => _loadingQuick = true);
    final keptIds = _keptStore.ids;
    final results = await Future.wait<List<CleanCandidate>>([
      CleanerScanner.scanLargeVideos(keptIds: keptIds),
      CleanerScanner.scanOldScreenshots(keptIds: keptIds),
    ]);
    if (!mounted) return;
    setState(() {
      _largeVideos = results[0];
      _oldScreenshots = results[1];
      _loadingQuick = false;
    });
  }

  Future<void> _startSimilarScan() async {
    if (_scanningSimilar) return;
    if (!RustBridge.instance.supportsPhotoAnalysis) {
      setState(() {
        _similarResult = const SimilarScanResult(
          status: PhotoScanStatus.unsupported,
        );
      });
      return;
    }

    final jobId = RustBridge.instance.nextAnalysisJobId();
    setState(() {
      _scanningSimilar = true;
      _activeScanJobId = jobId;
      _scanCancelled = false;
      _scanProgress = 0.0;
      _scanDoneCount = 0;
      _scanTotalCount = 0;
    });

    final result = await CleanerScanner.scanSimilarAndBlurryPhotos(
      keptIds: _keptStore.ids,
      jobId: jobId,
      isCancelled: () => _scanCancelled || !mounted,
      onProgress: (progress, scanned, total) {
        if (!mounted || _scanCancelled) return;
        setState(() {
          _scanProgress = progress;
          _scanDoneCount = scanned;
          _scanTotalCount = total;
        });
      },
    );

    if (!mounted) return;
    setState(() {
      _scanningSimilar = false;
      _activeScanJobId = 0;
      if (result.status != PhotoScanStatus.cancelled) {
        _similarResult = result;
      }
    });
  }

  void _cancelSimilarScan() {
    if (!_scanningSimilar) return;
    _scanCancelled = true;
    final jobId = _activeScanJobId;
    if (jobId > 0) RustBridge.instance.cancelPhotoAnalysis(jobId);
    setState(() {
      _scanningSimilar = false;
      _activeScanJobId = 0;
    });
  }

  void _onMovedToTrash(Set<String> removedIds, int freedBytes) {
    if (!mounted) return;
    setState(() {
      _totalFreedBytes += freedBytes;
      _totalFreedCount += removedIds.length;
      _largeVideos = _largeVideos
          .where((c) => !removedIds.contains(c.id))
          .toList(growable: false);
      _oldScreenshots = _oldScreenshots
          .where((c) => !removedIds.contains(c.id))
          .toList(growable: false);
      final sim = _similarResult;
      if (sim != null) {
        final remaining = sim.candidates
            .where((c) => !removedIds.contains(c.id))
            .toList(growable: false);
        _similarResult = SimilarScanResult(
          status: sim.status,
          candidates: remaining,
          clusterCount: remaining.where((c) => c.isSharpestInCluster).length,
          blurryCount: remaining.where((c) => c.isBlurry).length,
          scannedCount: sim.scannedCount,
        );
      }
    });
  }

  Future<void> _openDeck(
    CleanCategory category,
    List<CleanCandidate> items,
  ) async {
    if (items.isEmpty) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SwipeCleanDeckPage(
          category: category,
          candidates: items,
          session: _session,
          keptStore: _keptStore,
          onMovedToTrash: _onMovedToTrash,
        ),
      ),
    );
    if (!mounted) return;
    // Saring ulang item yang baru saja dipilih "Pertahankan".
    final keptIds = _keptStore.ids;
    setState(() {
      _largeVideos = _largeVideos
          .where((c) => !keptIds.contains(c.id) && !_session.isStaged(c.id))
          .toList(growable: false);
      _oldScreenshots = _oldScreenshots
          .where((c) => !keptIds.contains(c.id) && !_session.isStaged(c.id))
          .toList(growable: false);
      final sim = _similarResult;
      if (sim != null) {
        final remaining = sim.candidates
            .where((c) => !keptIds.contains(c.id) && !_session.isStaged(c.id))
            .toList(growable: false);
        _similarResult = SimilarScanResult(
          status: sim.status,
          candidates: remaining,
          clusterCount: remaining.where((c) => c.isSharpestInCluster).length,
          blurryCount: remaining.where((c) => c.isBlurry).length,
          scannedCount: sim.scannedCount,
        );
      }
    });
  }

  Future<void> _confirmResetKept() async {
    final count = _keptStore.count;
    if (count == 0) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Belum ada item di daftar dipertahankan'),
          ),
        );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Reset daftar dipertahankan?'),
        content: Text(
          '$count item yang sebelumnya ditandai "Pertahankan" akan muncul '
          'kembali saat galeri dipindai.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _keptStore.reset();
    _similarResult = null;
    await _scanQuickCategories();
  }

  int _bytesOf(List<CleanCandidate> items) {
    var sum = 0;
    for (final item in items) {
      sum += item.sizeBytes;
    }
    return sum;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final largeBytes = _bytesOf(_largeVideos);
    final shotBytes = _bytesOf(_oldScreenshots);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Pembersih Pintar'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Opsi lainnya',
            onSelected: (value) {
              if (value == 'reset_kept') unawaited(_confirmResetKept());
              if (value == 'rescan') unawaited(_scanQuickCategories());
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'rescan', child: Text('Pindai ulang')),
              PopupMenuItem(
                value: 'reset_kept',
                child: Text(
                  _keptStore.count == 0
                      ? 'Reset daftar dipertahankan'
                      : 'Reset daftar dipertahankan (${_keptStore.count})',
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: _scanQuickCategories,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  AppSpacing.xl,
                ),
                children: [
                  Text(
                    'Rapikan media dengan cepat lewat kartu swipe. Item yang '
                    'ditandai hapus masuk ke antrean dulu sebelum dipindah ke Sampah 30 hari.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),

                  if (_totalFreedCount > 0) ...[
                    Card(
                      color: scheme.primaryContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.lg),
                        child: Row(
                          children: [
                            Icon(
                              Symbols.task_alt_rounded,
                              color: scheme.onPrimaryContainer,
                            ),
                            const SizedBox(width: AppSpacing.md),
                            Expanded(
                              child: Text(
                                '$_totalFreedCount item dipindah ke Sampah · '
                                'berpotensi membebaskan ${formatCleanBytes(_totalFreedBytes)}',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                  ],

                  // 1. Video Besar (> 200 MB)
                  _CategoryCard(
                    icon: Symbols.movie_rounded,
                    title: 'Video besar (> 200 MB)',
                    subtitle: _loadingQuick
                        ? 'Memeriksa ukuran video…'
                        : _largeVideos.isEmpty
                        ? 'Galeri sudah bersih di kategori ini'
                        : '${_largeVideos.length} video · potensi hemat ${formatCleanBytes(largeBytes)}',
                    loading: _loadingQuick,
                    count: _largeVideos.length,
                    onTap: _loadingQuick || _largeVideos.isEmpty
                        ? null
                        : () => _openDeck(
                            CleanCategory.largeVideos,
                            _largeVideos,
                          ),
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // 2. Screenshot Lama (> 30 hari)
                  _CategoryCard(
                    icon: Symbols.screenshot_rounded,
                    title: 'Screenshot lama (> 30 hari)',
                    subtitle: _loadingQuick
                        ? 'Memeriksa folder Screenshots…'
                        : _oldScreenshots.isEmpty
                        ? 'Galeri sudah bersih di kategori ini'
                        : '${_oldScreenshots.length} screenshot · potensi hemat ${formatCleanBytes(shotBytes)}',
                    loading: _loadingQuick,
                    count: _oldScreenshots.length,
                    onTap: _loadingQuick || _oldScreenshots.isEmpty
                        ? null
                        : () => _openDeck(
                            CleanCategory.oldScreenshots,
                            _oldScreenshots,
                          ),
                  ),
                  const SizedBox(height: AppSpacing.md),

                  // 3. Foto Mirip & Buram (I3b-core on-demand)
                  _SimilarCategoryCard(
                    scanning: _scanningSimilar,
                    progress: _scanProgress,
                    scannedCount: _scanDoneCount,
                    totalCount: _scanTotalCount,
                    result: _similarResult,
                    rustSupported: RustBridge.instance.supportsPhotoAnalysis,
                    onStartScan: _startSimilarScan,
                    onCancelScan: _cancelSimilarScan,
                    onOpenDeck: () {
                      final items = _similarResult?.candidates ?? const [];
                      if (items.isNotEmpty) {
                        unawaited(
                          _openDeck(CleanCategory.similarAndBlurry, items),
                        );
                      }
                    },
                  ),
                ],
              ),
            ),
          ),
          StagedTrashSummaryBar(
            session: _session,
            onMovedToTrash: _onMovedToTrash,
          ),
        ],
      ),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.loading,
    required this.count,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool loading;
  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final clean = !loading && count == 0;
    return Card(
      color: scheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 76),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: clean
                        ? scheme.surfaceContainer
                        : scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Icon(
                    clean ? Symbols.verified_rounded : icon,
                    color: clean
                        ? scheme.onSurfaceVariant
                        : scheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                if (loading)
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                else if (count > 0)
                  Icon(
                    Symbols.chevron_right_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SimilarCategoryCard extends StatelessWidget {
  const _SimilarCategoryCard({
    required this.scanning,
    required this.progress,
    required this.scannedCount,
    required this.totalCount,
    required this.result,
    required this.rustSupported,
    required this.onStartScan,
    required this.onCancelScan,
    required this.onOpenDeck,
  });

  final bool scanning;
  final double progress;
  final int scannedCount;
  final int totalCount;
  final SimilarScanResult? result;
  final bool rustSupported;
  final VoidCallback onStartScan;
  final VoidCallback onCancelScan;
  final VoidCallback onOpenDeck;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final res = result;
    final hasItems = res != null && res.candidates.isNotEmpty;
    final isUnsupported =
        !rustSupported || res?.status == PhotoScanStatus.unsupported;

    String subtitle;
    if (scanning) {
      subtitle = totalCount > 0
          ? 'Memindai $scannedCount / $totalCount foto… ${(progress * 100).round()}%'
          : 'Menyiapkan pemindaian foto…';
    } else if (isUnsupported) {
      subtitle =
          'Membutuhkan mesin analisis Rust (Android ARM64 ABI v3+) untuk memindai foto.';
    } else if (res == null) {
      subtitle =
          'Pindai hingga 600 foto terbaru di perangkat untuk mencari duplikat & buram (tanpa screenshot).';
    } else if (res.status == PhotoScanStatus.failed) {
      final detail = res.errorMessage;
      subtitle = detail != null && detail.isNotEmpty
          ? 'Pemindaian gagal ($detail). Ketuk "Pindai ulang".'
          : 'Pemindaian gagal. Ketuk "Pindai ulang" untuk mencoba lagi.';
    } else if (res.candidates.isEmpty) {
      subtitle =
          'Galeri sudah bersih di kategori ini (${res.scannedCount} foto dipindai)';
    } else {
      subtitle =
          '${res.scannedCount} foto dipindai · ${res.clusterCount} grup mirip · '
          '${res.blurryCount} foto buram · ${formatCleanBytes(res.totalBytes)}';
    }

    return Card(
      color: scheme.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: InkWell(
        onTap: (!scanning && hasItems) ? onOpenDeck : null,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: hasItems
                          ? scheme.secondaryContainer
                          : scheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Icon(
                      res != null &&
                              res.status == PhotoScanStatus.completed &&
                              !hasItems
                          ? Symbols.verified_rounded
                          : Symbols.auto_awesome_motion_rounded,
                      color: hasItems
                          ? scheme.onSecondaryContainer
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Foto mirip & buram',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!scanning && hasItems)
                    Icon(
                      Symbols.chevron_right_rounded,
                      color: scheme.onSurfaceVariant,
                    ),
                ],
              ),
              if (scanning) ...[
                const SizedBox(height: AppSpacing.md),
                LinearProgressIndicator(
                  value: totalCount > 0 ? progress.clamp(0.0, 1.0) : null,
                  borderRadius: BorderRadius.circular(4),
                ),
                const SizedBox(height: AppSpacing.sm),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton(
                    onPressed: onCancelScan,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    child: const Text('Batal'),
                  ),
                ),
              ] else if (!isUnsupported) ...[
                const SizedBox(height: AppSpacing.md),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  children: [
                    if (hasItems)
                      FilledButton.tonalIcon(
                        onPressed: onOpenDeck,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        icon: const Icon(Symbols.swipe_rounded),
                        label: const Text('Mulai rapikan'),
                      ),
                    OutlinedButton.icon(
                      onPressed: onStartScan,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      icon: const Icon(Symbols.search_rounded),
                      label: Text(res == null ? 'Pindai foto' : 'Pindai ulang'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
