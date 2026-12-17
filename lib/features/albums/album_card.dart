import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:reorderable_grid/reorderable_grid.dart';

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
    this.groupKey,
    this.isGroup = false,
    String? orderKey,
  }) : _orderKey = orderKey;

  final Key key;
  final String name;

  /// `null` hanya sesaat pertama kali (sebelum ringkasan selesai dimuat).
  /// Untuk grup: count = jumlah album yang tampil di grup.
  final AlbumSummary? summary;
  final WidgetBuilder open;

  /// Ikon jenis album di pojok kanan atas cover (album penting).
  final IconData? icon;

  /// Kunci keanggotaan grup (`AlbumGroupStore.folderKey` /
  /// `virtualAlbumKey`); null = album yang tidak bisa digrup.
  final String? groupKey;

  /// Kartu grup: cover bertumpuk, teks jumlah "N album".
  final bool isGroup;

  final String? _orderKey;

  /// Kunci urutan manual (3d): `group:<id>` untuk grup, selain itu
  /// [groupKey]. null = tidak bisa diurutkan.
  String? get orderKey => _orderKey ?? groupKey;
}

/// Grid album 3 kolom (sliver): cover radius 12, nama + jumlah di bawah.
class AlbumGrid extends StatelessWidget {
  const AlbumGrid({
    super.key,
    required this.entries,
    required this.onOpen,
    this.isSelected,
    this.isDisabled,
    this.onReorder,
  });

  static const columns = 3;

  final List<AlbumEntry> entries;
  final void Function(BuildContext context, AlbumEntry entry) onOpen;

  /// Bila diberikan, kartu menampilkan tanda centang (pemilih album).
  final bool Function(AlbumEntry entry)? isSelected;

  /// Bila diberikan dan bernilai true, kartu diredupkan dan tidak bisa diketuk
  /// (mis. penguncian jenis grup di pemilih anggota grup).
  final bool Function(AlbumEntry entry)? isDisabled;

  /// Bila diberikan, tekan lama mengangkat kartu untuk dipindah (drag);
  /// dipanggil dengan index asal dan index akhir.
  final void Function(int from, int to)? onReorder;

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

        final gridDelegate = SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: AppSpacing.lg,
          crossAxisSpacing: gap,
          mainAxisExtent: cell + textHeight,
        );

        Widget card(BuildContext context, int index, {Key? key}) {
          final entry = entries[index];
          final disabled = isDisabled?.call(entry) ?? false;
          final child = AlbumCard(
            key: disabled ? null : key,
            name: entry.name,
            summary: entry.summary,
            icon: entry.icon,
            isGroup: entry.isGroup,
            selected: isSelected?.call(entry),
            onOpen: disabled ? () {} : () => onOpen(context, entry),
          );
          if (!disabled) return child;
          return IgnorePointer(
            key: key,
            child: Opacity(opacity: 0.38, child: child),
          );
        }

        final reorder = onReorder;
        if (reorder == null) {
          return SliverGrid(
            gridDelegate: gridDelegate,
            delegate: SliverChildBuilderDelegate(
              (context, index) => card(context, index, key: entries[index].key),
              childCount: entries.length,
            ),
          );
        }
        // Tekan lama = angkat kartu (tap tetap membuka album). Grid
        // menggeser kartu lain + auto-scroll di tepi layar.
        return SliverReorderableGrid(
          gridDelegate: gridDelegate,
          itemCount: entries.length,
          onReorderStart: (_) => HapticFeedback.mediumImpact(),
          onReorder: reorder,
          proxyDecorator: _liftedCard,
          itemBuilder: (context, index) =>
              ReorderableGridDelayedDragStartListener(
                key: entries[index].key,
                index: index,
                child: card(context, index),
              ),
        );
      },
    );
  }

  /// Kartu yang sedang di-drag: sedikit membesar dan berbayang.
  static Widget _liftedCard(
    Widget child,
    int index,
    Animation<double> animation,
  ) {
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = Curves.easeOut.transform(animation.value);
        return Transform.scale(
          scale: 1 + 0.06 * t,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              boxShadow: [
                for (final s in AppShadows.elevation3)
                  s.copyWith(color: s.color.withValues(alpha: s.color.a * t)),
              ],
            ),
            child: Material(type: MaterialType.transparency, child: child),
          ),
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
    this.isGroup = false,
    this.selected,
  });

  final String name;
  final AlbumSummary? summary;
  final VoidCallback onOpen;
  final IconData? icon;

  /// Kartu grup: dua lapisan kartu di belakang cover + ikon folder.
  final bool isGroup;

  /// null = bukan pemilih; true/false = tanda centang di kiri atas.
  final bool? selected;

  /// Geser vertikal tiap lapisan tumpukan grup.
  static const _stackStep = 5.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = summary?.count;
    final badge = isGroup ? Symbols.folder_rounded : icon;

    final front = _Cover(
      cover: summary?.cover,
      icon: badge,
      selected: selected,
      onOpen: onOpen,
    );

    return Semantics(
      button: true,
      selected: selected,
      label: isGroup ? 'Grup $name' : 'Album $name',
      child: GestureDetector(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: isGroup ? _stacked(theme, front) : front,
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
              count == null
                  ? ''
                  : isGroup
                  ? '${formatCount(count)} album'
                  : formatCount(count),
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

  /// Tumpukan: cover di depan (turun 2 langkah), dua kartu di belakangnya
  /// makin sempit dan makin ke atas.
  Widget _stacked(ThemeData theme, Widget front) {
    final scheme = theme.colorScheme;
    Widget layer(double inset, double top, Color color) => Positioned(
      left: inset,
      right: inset,
      top: top,
      bottom: AppSpacing.lg,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: scheme.surface),
        ),
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        layer(AppSpacing.lg, 0, scheme.outlineVariant),
        layer(AppSpacing.sm, _stackStep, scheme.surfaceContainerHighest),
        Positioned.fill(top: _stackStep * 2, child: front),
      ],
    );
  }
}

/// Cover kartu + ikon jenis di kanan atas + tanda centang (pemilih).
class _Cover extends StatelessWidget {
  const _Cover({
    required this.cover,
    required this.icon,
    required this.selected,
    required this.onOpen,
  });

  final AssetEntity? cover;
  final IconData? icon;
  final bool? selected;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = GallieraColors.of(context);
    final cover = this.cover;
    final selected = this.selected;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (cover == null)
          Material(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(AppRadius.md),
            child: Center(
              child: Icon(
                icon ?? Symbols.photo_library_rounded,
                size: 32,
                weight: 500,
                opticalSize: 24,
                color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.38),
              ),
            ),
          )
        else
          AssetTile(
            key: ValueKey(cover.id),
            asset: cover,
            radius: AppRadius.md,
            onTap: onOpen,
            showDuration: false,
          ),
        if (selected == true)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0x33000000),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
            ),
          ),
        if (icon != null && cover != null)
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
                  child: Icon(icon, size: 16, fill: 1, color: media.onMedia),
                ),
              ),
            ),
          ),
        if (selected != null)
          Positioned(
            top: AppSpacing.xs,
            left: AppSpacing.xs,
            child: IgnorePointer(
              child: selected
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                        color: media.onMedia,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Symbols.check_circle_rounded,
                        fill: 1,
                        size: 24,
                        color: theme.colorScheme.primary,
                      ),
                    )
                  : Icon(
                      Symbols.circle_rounded,
                      size: 24,
                      color: media.onMedia,
                      shadows: const [
                        Shadow(color: Color(0x66000000), blurRadius: 3),
                      ],
                    ),
            ),
          ),
      ],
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
