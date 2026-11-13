import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../data/favorites_store.dart';

/// Tombol hati (toggle) untuk viewer foto dan bilah atas kontrol video.
///
/// Belum favorit = outlined (warna ikon dari induk, mis. putih di viewer);
/// favorit = filled warna `primary`. Tanpa snackbar.
class FavoriteButton extends StatelessWidget {
  const FavoriteButton({
    super.key,
    required this.favorites,
    required this.assetId,
    this.onPressed,
  });

  final FavoritesStore favorites;
  final String assetId;

  /// Dipanggil setelah toggle (mis. untuk menunda auto-hide kontrol video).
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: favorites,
      builder: (context, _) {
        final favorite = favorites.isFavorite(assetId);
        return IconButton(
          tooltip: favorite ? 'Hapus dari Favorit' : 'Tambah ke Favorit',
          isSelected: favorite,
          icon: Icon(
            Symbols.favorite_rounded,
            fill: favorite ? 1 : 0,
            color: favorite ? Theme.of(context).colorScheme.primary : null,
          ),
          onPressed: () {
            HapticFeedback.lightImpact();
            favorites.toggle(assetId);
            onPressed?.call();
          },
        );
      },
    );
  }
}
