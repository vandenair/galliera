import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../core/theme/app_theme.dart';
import '../data/favorites_store.dart';

class AssetTile extends StatefulWidget {
  const AssetTile({
    super.key,
    required this.asset,
    required this.onTap,
    this.radius = AppRadius.xs,
    this.showDuration = true,
    this.favorites,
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
  static const _capacity = 400;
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
}

class _AssetTileState extends State<AssetTile> {
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant AssetTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (ThumbnailCache.keyOf(oldWidget.asset) !=
        ThumbnailCache.keyOf(widget.asset)) {
      _bytes = null;
      _load();
    }
  }

  Future<void> _load() async {
    final asset = widget.asset;
    final key = ThumbnailCache.keyOf(asset);

    // Cache hit: tampil di frame pertama, tanpa placeholder.
    final cached = ThumbnailCache.get(key);
    if (cached != null) {
      _bytes = cached;
      return;
    }

    final data = await asset.thumbnailDataWithSize(
      const ThumbnailSize.square(400),
      quality: 82,
    );
    if (data != null) ThumbnailCache.put(key, data);
    // Abaikan hasil bila tile sudah dipakai untuk asset lain.
    if (mounted && ThumbnailCache.keyOf(widget.asset) == key) {
      setState(() => _bytes = data);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isVideo = widget.asset.type == AssetType.video;

    return Material(
      // Placeholder polos (tanpa spinner per tile) sesuai DESIGN.md.
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(widget.radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_bytes != null)
              Image.memory(_bytes!, fit: BoxFit.cover, gaplessPlayback: true),
            if (isVideo && widget.showDuration)
              Positioned(
                right: AppSpacing.xs,
                bottom: AppSpacing.xs,
                child: _DurationBadge(seconds: widget.asset.duration),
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
          ],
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

class _DurationBadge extends StatelessWidget {
  const _DurationBadge({required this.seconds});

  final int seconds;

  @override
  Widget build(BuildContext context) {
    final duration = Duration(seconds: seconds);
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = duration.inSeconds.remainder(60).toString().padLeft(2, '0');

    final media = GallieraColors.of(context);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: media.onMedia,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(2, 1, 6, 1),
      decoration: BoxDecoration(
        color: media.mediaScrim,
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Symbols.play_arrow_rounded,
            fill: 1,
            size: 14,
            color: media.onMedia,
          ),
          const SizedBox(width: 2),
          Text('$minutes:$secs', style: style),
        ],
      ),
    );
  }
}
