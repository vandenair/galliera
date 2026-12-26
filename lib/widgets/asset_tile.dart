import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../core/theme/app_theme.dart';
import '../data/clip_origin_store.dart';
import '../data/favorites_store.dart';
import '../data/thumb_disk_cache.dart';
import '../data/video_thumbs.dart';
import '../data/watch_progress_store.dart';
import '../features/selection/drag_select_region.dart';
import '../features/selection/selection_controller.dart';

class AssetTile extends StatefulWidget {
  const AssetTile({
    super.key,
    required this.asset,
    required this.onTap,
    this.radius = AppRadius.xs,
    this.showDuration = true,
    this.favorites,
    this.selection,
  });

  final AssetEntity asset;
  final VoidCallback onTap;
  final double radius;
  final bool showDuration;

  /// Bila diberikan, ikon hati kecil tampil di kiri bawah saat item ini
  /// favorit. Hanya ikon ini yang mendengarkan store, jadi toggle favorit
  /// tidak membangun ulang seluruh grid (bisa terjadi selagi video berputar
  /// di viewer di atasnya).
  final FavoritesStore? favorites;

  /// Bila diberikan, tile ikut mode pilih banyak: tanda centang di kiri atas
  /// dan bisa dipilih lewat tekan lama + geser ([DragSelectRegion]).
  final SelectionController? selection;

  @override
  State<AssetTile> createState() => _AssetTileState();
}

/// Cache memori thumbnail (LRU) lintas tile.
///
/// Tile yang keluar layar dibuang oleh grid; saat muncul lagi, thumbnail
/// diambil dari sini tanpa decode ulang / tanpa kedip placeholder. Instance
/// `Uint8List` yang sama juga membuat `MemoryImage` kena image cache Flutter.
/// ±400 px JPEG q82 ≈ 20–40 KB → 400 entri ≈ 8–16 MB.
abstract final class ThumbnailCache {
  static const _capacity = 1200;
  static final _entries = <String, Uint8List>{};

  /// Kunci memuat waktu ubah agar file yang diedit mendapat thumbnail baru.
  static String keyOf(AssetEntity asset) =>
      '${asset.id}_${asset.modifiedDateSecond ?? 0}';

  static Uint8List? get(String key) {
    final value = _entries.remove(key);
    if (value != null) _entries[key] = value; // tandai baru dipakai
    return value;
  }

  static void put(String key, Uint8List value) {
    _entries.remove(key);
    _entries[key] = value;
    while (_entries.length > _capacity) {
      _entries.remove(_entries.keys.first); // buang yang paling lama
    }
  }

  /// Pangkas jumlah entri LRU menjadi maksimal [maxEntries] (dipanggil saat
  /// aplikasi masuk ke latar belakang).
  static void trimTo(int maxEntries) {
    final target = maxEntries < 0 ? 0 : maxEntries;
    while (_entries.length > target) {
      _entries.remove(_entries.keys.first);
    }
  }

  static void remove(String key) => _entries.remove(key);

  static void clear() => _entries.clear();
}

/// Antrean terbatas dengan prioritas LIFO untuk permintaan thumbnail ke
/// MediaStore/`photo_manager` agar scroll cepat ke bawah tidak membanjiri
/// MethodChannel dan thread decode Android.
class ThumbLoadQueue {
  ThumbLoadQueue({
    this.maxConcurrent = 8,
    this.maxVideoConcurrent = 3,
    this.maxPending = 96,
  });

  static final ThumbLoadQueue instance = ThumbLoadQueue();

  final int maxConcurrent;
  final int maxVideoConcurrent;
  final int maxPending;

  final List<_ThumbJob> _pending = [];
  int _active = 0;
  int _activeVideo = 0;
  int _nextSeq = 0;

  @visibleForTesting
  int get activeCount => _active;

  @visibleForTesting
  int get pendingCount => _pending.length;

  /// Masukkan tugas muat thumbnail ke antrean. [priority] lebih kecil
  /// dijalankan lebih dulu (dipakai untuk viewport-first top-to-bottom).
  Future<Uint8List?> enqueue({
    required bool Function() isStillNeeded,
    required Future<Uint8List?> Function() task,
    bool isVideo = false,
    int priority = 0,
  }) {
    if (!isStillNeeded()) return Future<Uint8List?>.value(null);
    final job = _ThumbJob(
      isStillNeeded: isStillNeeded,
      task: task,
      completer: Completer<Uint8List?>(),
      isVideo: isVideo,
      priority: priority,
      seq: _nextSeq++,
    );
    if (_active < maxConcurrent &&
        (!isVideo || _activeVideo < maxVideoConcurrent)) {
      unawaited(_run(job));
      return job.completer.future;
    }
    if (_pending.length >= maxPending) {
      // Bersihkan job yang sudah keluar viewport agar slot antrean tidak penuh.
      for (var i = _pending.length - 1; i >= 0; i--) {
        if (!_pending[i].isStillNeeded()) {
          final stale = _pending.removeAt(i);
          if (!stale.completer.isCompleted) {
            stale.completer.complete(null);
          }
        }
      }
    }
    _pending.add(job);
    return job.completer.future;
  }

  void _pump() {
    while (_active < maxConcurrent && _pending.isNotEmpty) {
      var bestIdx = -1;
      for (var i = _pending.length - 1; i >= 0; i--) {
        final job = _pending[i];
        if (!job.isStillNeeded()) {
          _pending.removeAt(i);
          if (!job.completer.isCompleted) {
            job.completer.complete(null);
          }
          if (bestIdx > i) bestIdx--;
          continue;
        }
        if (job.isVideo && _activeVideo >= maxVideoConcurrent) {
          continue;
        }
        if (bestIdx == -1) {
          bestIdx = i;
        } else {
          final best = _pending[bestIdx];
          if (job.priority < best.priority ||
              (job.priority == best.priority && job.seq > best.seq)) {
            bestIdx = i;
          }
        }
      }
      if (bestIdx == -1) break;
      final nextJob = _pending.removeAt(bestIdx);
      unawaited(_run(nextJob));
    }
  }

  Future<void> _run(_ThumbJob job) async {
    _active++;
    if (job.isVideo) _activeVideo++;
    try {
      final result = await job.task();
      if (!job.completer.isCompleted) {
        job.completer.complete(result);
      }
    } catch (e, st) {
      if (!job.completer.isCompleted) {
        job.completer.completeError(e, st);
      }
    } finally {
      _active--;
      if (job.isVideo) _activeVideo--;
      _pump();
    }
  }
}

class _ThumbJob {
  const _ThumbJob({
    required this.isStillNeeded,
    required this.task,
    required this.completer,
    required this.isVideo,
    required this.priority,
    required this.seq,
  });

  final bool Function() isStillNeeded;
  final Future<Uint8List?> Function() task;
  final Completer<Uint8List?> completer;
  final bool isVideo;
  final int priority;
  final int seq;
}

class _AssetTileState extends State<AssetTile> {
  Uint8List? _bytes;
  File? _file;
  bool _fadeIn = false;

  /// Thumbnail tidak bisa dibuat (file rusak / format tidak dikenal).
  bool _failed = false;

  bool _listeningCustomCover = false;

  @override
  void initState() {
    super.initState();
    _syncCustomCoverListener();
    _initOrLoad();
  }

  @override
  void dispose() {
    if (_listeningCustomCover) {
      VideoThumbs.instance.customCoverChanges.removeListener(
        _onCustomCoverChanged,
      );
      _listeningCustomCover = false;
    }
    super.dispose();
  }

  void _syncCustomCoverListener() {
    final isVideo = widget.asset.type == AssetType.video;
    if (isVideo && !_listeningCustomCover) {
      VideoThumbs.instance.customCoverChanges.addListener(
        _onCustomCoverChanged,
      );
      _listeningCustomCover = true;
    } else if (!isVideo && _listeningCustomCover) {
      VideoThumbs.instance.customCoverChanges.removeListener(
        _onCustomCoverChanged,
      );
      _listeningCustomCover = false;
    }
  }

  void _onCustomCoverChanged() {
    if (!mounted || widget.asset.type != AssetType.video) return;
    final change = VideoThumbs.instance.customCoverChanges.value;
    if (change.assetId != null && change.assetId != widget.asset.id) return;
    final key = ThumbnailCache.keyOf(widget.asset);
    final oldFile = _file;
    if (oldFile != null) {
      PaintingBinding.instance.imageCache.evict(FileImage(oldFile));
    }
    ThumbnailCache.remove(key);
    setState(() {
      _bytes = null;
      _file = null;
      _fadeIn = false;
      _failed = false;
      _initOrLoad();
    });
  }

  @override
  void didUpdateWidget(covariant AssetTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncCustomCoverListener();
    if (ThumbnailCache.keyOf(oldWidget.asset) !=
        ThumbnailCache.keyOf(widget.asset)) {
      _bytes = null;
      _file = null;
      _fadeIn = false;
      _failed = false;
      _initOrLoad();
    }
  }

  void _initOrLoad() {
    final asset = widget.asset;
    final key = ThumbnailCache.keyOf(asset);
    final isVideo = asset.type == AssetType.video;

    // 0. Sampul video manual (`F10c-gvf`) selalu menang atas semua cache.
    if (isVideo) {
      final customFile = VideoThumbs.instance.cachedCustomSmallFileSync(
        asset.id,
      );
      if (customFile != null) {
        _file = customFile;
        return;
      }
    }

    // 1. RAM hit (sinkron, instan pada frame 1).
    final cached = ThumbnailCache.get(key);
    if (cached != null) {
      _bytes = cached;
      if (isVideo && VideoThumbs.instance.needsCheck(asset)) {
        _checkVideo(key, asset, cached);
      }
      return;
    }

    // 2. Disk path hit (sinkron via indeks `_knownPresent`, decode IO thread).
    final syncFile = ThumbDiskCache.instance.cachedFileSync(key);
    if (syncFile != null) {
      _file = syncFile;
      return;
    }

    // 3. Fallback asinkron.
    unawaited(_load(key, asset, isVideo));
  }

  Future<void> _load(String key, AssetEntity asset, bool isVideo) async {
    // Video yang sudah punya thumbnail pintar (sampul / frame terang).
    if (isVideo) {
      final smart = await VideoThumbs.instance.cachedSmall(asset);
      if (!mounted || ThumbnailCache.keyOf(widget.asset) != key) return;
      if (smart != null) {
        _show(key, smart);
        return;
      }
    }

    // Cache disk (tanpa alokasi Uint8List di heap Dart; tampil instan).
    final diskFile = await ThumbDiskCache.instance.getFile(key);
    if (!mounted || ThumbnailCache.keyOf(widget.asset) != key) return;
    if (diskFile != null) {
      setState(() {
        _fadeIn = false;
        _file = diskFile;
      });
      return;
    }

    _enqueueWhenIdle(key, asset, isVideo);
  }

  /// Tunda permintaan MediaStore saat pengguna sedang fling sangat cepat agar
  /// scroll tetap 90Hz dan tidak membanjiri MethodChannel.
  void _enqueueWhenIdle(String key, AssetEntity asset, bool isVideo) {
    if (!mounted || ThumbnailCache.keyOf(widget.asset) != key) return;
    if (Scrollable.recommendDeferredLoadingForContext(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _enqueueWhenIdle(key, asset, isVideo);
      });
      return;
    }
    unawaited(_fetchFromMediaStore(key, asset, isVideo));
  }

  int _viewportPriority() {
    final ro = context.findRenderObject();
    if (ro is RenderBox && ro.attached && ro.hasSize) {
      final dy = ro.localToGlobal(Offset.zero).dy;
      final screenH = MediaQuery.sizeOf(context).height;
      // Tile di layar (0..screenH) diprioritaskan top-to-bottom (dy),
      // tile off-screen di cacheExtent mendapat prioritas lebih rendah.
      if (dy >= -ro.size.height && dy <= screenH) {
        return dy.round().clamp(0, 99999);
      }
      return 100000 + dy.abs().round();
    }
    return 50000;
  }

  Future<void> _fetchFromMediaStore(
    String key,
    AssetEntity asset,
    bool isVideo,
  ) async {
    Uint8List? data;
    try {
      data = await ThumbLoadQueue.instance.enqueue(
        isVideo: isVideo,
        priority: _viewportPriority(),
        isStillNeeded: () =>
            mounted && ThumbnailCache.keyOf(widget.asset) == key,
        task: () => asset.thumbnailDataWithSize(
          const ThumbnailSize.square(256),
          quality: 78,
        ),
      );
    } catch (e) {
      // File rusak: tile menampilkan ikon gagal, bukan error tak tertangani.
      final reason = e is PlatformException ? e.code : e.runtimeType;
      debugPrint('[Thumb] gagal ${asset.id}: $reason');
      if (mounted && ThumbnailCache.keyOf(widget.asset) == key) {
        setState(() => _failed = true);
      }
      return;
    }
    if (data == null || data.isEmpty) return;
    _show(key, data, fadeIn: true);
    unawaited(ThumbDiskCache.instance.put(key, data));

    if (isVideo) _checkVideo(key, asset, data);
  }

  /// Periksa sekali di background; tile berganti bila ada thumbnail yang
  /// lebih baik (thumbnail sistem gelap). Ditunda sebentar: saat scroll
  /// cepat tile sudah lewat / dipakai item lain dan tidak perlu diperiksa.
  Future<void> _checkVideo(
    String key,
    AssetEntity asset,
    Uint8List? systemThumb,
  ) async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!mounted || ThumbnailCache.keyOf(widget.asset) != key) return;
    final smart = await VideoThumbs.instance.resolve(asset, systemThumb);
    if (smart != null) _show(key, smart);
  }

  void _show(String key, Uint8List? data, {bool fadeIn = false}) {
    if (data != null) ThumbnailCache.put(key, data);
    // Abaikan hasil bila tile sudah dipakai untuk asset lain.
    if (mounted && ThumbnailCache.keyOf(widget.asset) == key) {
      setState(() {
        _fadeIn = fadeIn;
        _bytes = data;
      });
    }
  }

  Widget _fadeFrame(
    BuildContext context,
    Widget child,
    int? frame,
    bool wasSynchronouslyLoaded,
  ) {
    if (wasSynchronouslyLoaded) return child;
    return AnimatedOpacity(
      opacity: frame == null ? 0 : 1,
      duration: const Duration(milliseconds: 100),
      curve: Curves.easeOut,
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = widget.asset.type == AssetType.video;
    final selection = widget.selection;
    final decodeWidth =
        ((MediaQuery.sizeOf(context).width / 3) *
                MediaQuery.devicePixelRatioOf(context))
            .round()
            .clamp(160, 256);
    final w = widget.asset.orientatedWidth;
    final h = widget.asset.orientatedHeight;
    final isTall = w > 0 && h > w * 2;
    final decodeHeight = isTall ? (decodeWidth * 2).clamp(320, 512) : null;

    // SliverChildBuilderDelegate & SliverReorderableGrid sudah memasang
    // RepaintBoundary per item secara bawaan (addRepaintBoundaries: true),
    // jadi tidak perlu membungkus Material dengan RepaintBoundary ganda.
    final tile = Material(
      // Placeholder tonal lembut (bukan nyaris putih) sesuai DESIGN.md.
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(widget.radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_file != null)
              Image.file(
                _file!,
                fit: BoxFit.cover,
                cacheWidth: decodeWidth,
                cacheHeight: decodeHeight,
                gaplessPlayback: true,
                frameBuilder: _fadeIn ? _fadeFrame : null,
              )
            else if (_bytes != null)
              Image.memory(
                _bytes!,
                fit: BoxFit.cover,
                cacheWidth: decodeWidth,
                cacheHeight: decodeHeight,
                gaplessPlayback: true,
                frameBuilder: _fadeIn ? _fadeFrame : null,
              )
            else if (_failed)
              Icon(
                isVideo ? Symbols.movie_rounded : Symbols.broken_image_rounded,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            if (isVideo && widget.showDuration)
              Positioned(
                right: AppSpacing.xs,
                bottom: AppSpacing.xs,
                child: _VideoBadge(
                  assetId: widget.asset.id,
                  seconds: widget.asset.duration,
                ),
              )
            else if (widget.showDuration && _isGif(widget.asset))
              const Positioned(
                right: AppSpacing.xs,
                bottom: AppSpacing.xs,
                child: _GifBadge(),
              ),
            if (widget.favorites case final favorites?)
              Positioned(
                left: AppSpacing.xs,
                bottom: AppSpacing.xs,
                child: _FavoriteBadge(
                  favorites: favorites,
                  assetId: widget.asset.id,
                ),
              ),
            if (selection != null)
              Positioned.fill(
                child: _SelectionMark(
                  selection: selection,
                  assetId: widget.asset.id,
                ),
              ),
            if (isVideo && widget.showDuration)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _WatchProgressBar(assetId: widget.asset.id),
              ),
          ],
        ),
      ),
    );

    if (selection == null) return tile;
    // Penanda untuk DragSelectRegion (item mana yang ada di bawah jari).
    return MetaData(metaData: SelectableItemId(widget.asset.id), child: tile);
  }
}

/// Lingkaran centang di kiri atas selama mode pilih; item terpilih diberi
/// lapisan gelap tipis. Hanya widget ini yang mendengarkan seleksi.
class _SelectionMark extends StatelessWidget {
  const _SelectionMark({required this.selection, required this.assetId});

  final SelectionController selection;
  final String assetId;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: selection,
        builder: (context, _) {
          if (!selection.active) return const SizedBox.shrink();
          final selected = selection.isSelected(assetId);
          final order = selection.numbered && selected
              ? selection.pickOrder(assetId)
              : null;
          final media = GallieraColors.of(context);
          final primary = Theme.of(context).colorScheme.primary;
          return Semantics(
            selected: selected,
            label: !selected
                ? 'Belum dipilih'
                : order != null
                ? 'Dipilih, urutan $order'
                : 'Dipilih',
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (selected) const ColoredBox(color: Color(0x33000000)),
                Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xs),
                    child: order != null
                        ? _OrderBadge(order: order)
                        : selected
                        ? DecoratedBox(
                            decoration: BoxDecoration(
                              color: media.onMedia,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Symbols.check_circle_rounded,
                              fill: 1,
                              size: 22,
                              color: primary,
                            ),
                          )
                        : Icon(
                            Symbols.circle_rounded,
                            size: 22,
                            color: media.onMedia,
                            shadows: const [
                              Shadow(color: Color(0x66000000), blurRadius: 3),
                            ],
                          ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Nomor urut pilih (pengganti centang di grid bernomor): lingkaran
/// seukuran lingkaran pilih (22 dp); putih + teks hitam di mode terang,
/// kebalikannya di mode gelap. Angka ≥ 100 diperkecil agar muat.
class _OrderBadge extends StatelessWidget {
  const _OrderBadge({required this.order});

  final int order;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = dark ? Colors.black : Colors.white;
    final foreground = dark ? Colors.white : Colors.black;
    return Container(
      width: 22,
      height: 22,
      padding: const EdgeInsets.all(3),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background,
        shape: BoxShape.circle,
        // Bayangan tipis agar lingkaran terbaca di atas foto terang/gelap.
        boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 3)],
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          '$order',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            color: foreground,
            fontSize: 12,
            height: 1,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _FavoriteBadge extends StatelessWidget {
  const _FavoriteBadge({required this.favorites, required this.assetId});

  final FavoritesStore favorites;
  final String assetId;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: favorites,
      builder: (context, _) {
        if (!favorites.isFavorite(assetId)) return const SizedBox.shrink();
        return Icon(
          Symbols.favorite_rounded,
          fill: 1,
          size: 16,
          color: GallieraColors.of(context).onMedia,
          semanticLabel: 'Favorit',
          // Bayangan tipis agar tetap terbaca di atas foto terang.
          shadows: const [Shadow(color: Color(0x66000000), blurRadius: 3)],
        );
      },
    );
  }
}

/// GIF dikenali dari MIME (bila tersedia) atau ekstensi nama file.
bool _isGif(AssetEntity asset) {
  if (asset.type != AssetType.image) return false;
  final mime = asset.mimeType?.toLowerCase();
  if (mime != null && mime.isNotEmpty) return mime == 'image/gif';
  return asset.title?.toLowerCase().endsWith('.gif') ?? false;
}

/// Badge "GIF" di kanan bawah tile, gaya sama dengan badge durasi video,
/// agar GIF bisa dibedakan dari foto biasa.
class _GifBadge extends StatelessWidget {
  const _GifBadge();

  @override
  Widget build(BuildContext context) {
    final media = GallieraColors.of(context);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: media.onMedia,
      fontWeight: FontWeight.w600,
    );
    return Semantics(
      label: 'GIF',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        decoration: BoxDecoration(
          color: media.mediaScrim,
          borderRadius: BorderRadius.circular(AppRadius.xs),
        ),
        child: Text('GIF', style: style),
      ),
    );
  }
}

/// Badge durasi video; klip buatan Galliera memakai ikon gunting. Hanya
/// badge ini yang mendengarkan [ClipOriginStore] (bukan seluruh grid).
class _VideoBadge extends StatelessWidget {
  const _VideoBadge({required this.assetId, required this.seconds});

  final String assetId;
  final int seconds;

  @override
  Widget build(BuildContext context) {
    final clips = ClipOriginScope.maybeOf(context);
    if (clips == null) return _DurationBadge(seconds: seconds);
    return ListenableBuilder(
      listenable: clips,
      builder: (context, _) =>
          _DurationBadge(seconds: seconds, clip: clips.isClip(assetId)),
    );
  }
}

class _DurationBadge extends StatelessWidget {
  const _DurationBadge({required this.seconds, this.clip = false});

  final int seconds;
  final bool clip;

  @override
  Widget build(BuildContext context) {
    // ≥ 1 jam: h:mm:ss (1:05:00), selain itu mm:ss.
    final duration = Duration(seconds: seconds);
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    final text = duration.inHours > 0
        ? '${duration.inHours}:$minutes:$secs'
        : '$minutes:$secs';

    final media = GallieraColors.of(context);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: media.onMedia,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    // Tile tidak ikut membesar dengan ukuran font sistem; tanpa batas, badge
    // `1:05:00` meluap di grid 5 kolom pada font terbesar (ISU-016).
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: _badgeBox(context, media, style, text),
    );
  }

  Widget _badgeBox(
    BuildContext context,
    GallieraColors media,
    TextStyle? style,
    String text,
  ) {
    return Container(
      padding: const EdgeInsets.fromLTRB(2, 1, 6, 1),
      decoration: BoxDecoration(
        color: media.mediaScrim,
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (clip)
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: Icon(
                Symbols.content_cut_rounded,
                size: 12,
                color: media.onMedia,
                semanticLabel: 'Klip',
              ),
            )
          else
            Icon(
              Symbols.play_arrow_rounded,
              fill: 1,
              size: 14,
              color: media.onMedia,
            ),
          const SizedBox(width: 2),
          Text(text, style: style),
        ],
      ),
    );
  }
}

/// Bilah progres 3 dp warna `primary` di sisi paling bawah thumbnail video
/// yang pernah ditonton sebagian (Fase 8 — Lanjut Tonton).
class _WatchProgressBar extends StatelessWidget {
  const _WatchProgressBar({required this.assetId});

  final String assetId;

  @override
  Widget build(BuildContext context) {
    final store = WatchProgressScope.maybeOf(context);
    if (store == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final progress = store.progressOf(assetId);
        if (progress == null || !progress.shouldResume) {
          return const SizedBox.shrink();
        }
        return IgnorePointer(
          child: SizedBox(
            height: 3,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(color: Colors.black.withValues(alpha: 0.4)),
                FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: progress.fraction,
                  child: ColoredBox(color: scheme.primary),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
