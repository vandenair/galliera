import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/gallery_controller.dart';
import '../../widgets/asset_tile.dart';

/// Satu kartu di grid Album: album folder perangkat atau album otomatis
/// (Terbaru, Favorit, Video).
class AlbumEntry {
  const AlbumEntry({
    required this.key,
    required this.name,
    required this.summary,
    required this.open,
    this.icon,
  });

  final Key key;
  final String name;

  /// `null` hanya sesaat pertama kali (sebelum ringkasan selesai dimuat).
  final AlbumSummary? summary;
  final WidgetBuilder open;

  /// Ikon jenis album di pojok kanan atas cover (album penting).
  final IconData? icon;
}

/// Grid album 3 kolom (sliver): cover radius 12, nama + jumlah di bawah.
class AlbumGrid extends StatelessWidget {
  const AlbumGrid({super.key, required this.entries, required this.onOpen});

  static const columns = 3;

  final List<AlbumEntry> entries;
  final void Function(BuildContext context, AlbumEntry entry) onOpen;

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        const gap = AppSpacing.md;
        final cell =
            (constraints.crossAxisExtent - gap * (columns - 1)) / columns;
        // Tinggi teks di bawah cover: jarak + labelLarge (20) +
        // labelMedium (16), ikut skala font sistem.
        final scaler = MediaQuery.textScalerOf(context);
        final textHeight =
            AppSpacing.sm + scaler.scale(20) + scaler.scale(16) + 2;

        return SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: AppSpacing.lg,
            crossAxisSpacing: gap,
            mainAxisExtent: cell + textHeight,
          ),
          delegate: SliverChildBuilderDelegate((context, index) {
            final entry = entries[index];
            return AlbumCard(
              key: entry.key,
              name: entry.name,
              summary: entry.summary,
              icon: entry.icon,
              onOpen: () => onOpen(context, entry),
            );
          }, childCount: entries.length),
        );
      },
    );
  }
}

class AlbumCard extends StatelessWidget {
  const AlbumCard({
    super.key,
    required this.name,
    required this.summary,
    required this.onOpen,
    this.icon,
  });

  final String name;
  final AlbumSummary? summary;
  final VoidCallback onOpen;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = GallieraColors.of(context);
    final cover = summary?.cover;
    final count = summary?.count;

    return Semantics(
      button: true,
      label: 'Album $name',
      child: GestureDetector(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (cover == null)
                    Material(
                      color: theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    )
                  else
                    AssetTile(
                      key: ValueKey(cover.id),
                      asset: cover,
                      radius: AppRadius.md,
                      onTap: onOpen,
                      showDuration: false,
                    ),
                  if (icon != null)
                    Positioned(
                      top: AppSpacing.sm,
                      right: AppSpacing.sm,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: media.mediaScrim,
                            shape: BoxShape.circle,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(AppSpacing.xs),
                            child: Icon(
                              icon,
                              size: 16,
                              fill: 1,
                              color: media.onMedia,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
            Text(
              count == null ? '' : formatCount(count),
              maxLines: 1,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Angka dengan pemisah ribuan gaya Indonesia: 1284 menjadi "1.284".
String formatCount(int value) {
  final digits = value.toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write('.');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}
