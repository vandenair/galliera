import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import 'album_card.dart';
import 'album_detail_page.dart';

/// Pembuat kartu album (dipakai halaman Album dan "Lihat semua").
class AlbumEntries {
  const AlbumEntries(this.controller, this.favorites);

  final GalleryController controller;
  final FavoritesStore favorites;

  static const favoritesEmptyMessage =
      'Belum ada favorit. Ketuk ♡ saat melihat foto atau video.';

  /// Nama tampilan album penting.
  static const importantNames = {
    ImportantFolder.camera: 'Kamera',
    ImportantFolder.screenshots: 'Screenshot',
    ImportantFolder.download: 'Download',
  };

  static const importantIcons = {
    ImportantFolder.camera: Symbols.photo_camera_rounded,
    ImportantFolder.screenshots: Symbols.screenshot_region_rounded,
    ImportantFolder.download: Symbols.download_rounded,
  };

  /// Album dari path photo_manager (folder perangkat, Terbaru, Video).
  /// [key] dibedakan untuk path "semua": id-nya sama di tiap jenis media.
  AlbumEntry path(
    AssetPathEntity album, {
    required String name,
    required AlbumSummary? summary,
    Key? key,
    IconData? icon,
  }) {
    return AlbumEntry(
      key: key ?? ValueKey(album.id),
      name: name,
      summary: summary,
      icon: icon,
      open: (_) => AlbumDetailPage(
        title: name,
        controller: controller,
        favorites: favorites,
        loadAssets: (_) => controller.assetsForAlbum(album),
        loadPage: (page) => controller.assetsForAlbum(album, page: page),
      ),
    );
  }

  /// Folder perangkat dengan nama aslinya.
  AlbumEntry folder(AssetPathEntity album) => path(
    album,
    name: album.name,
    summary: controller.albumSummaries[album.id],
  );

  /// Album penting Kamera/Screenshot/Download (nama tampilan + ikon).
  AlbumEntry important(ImportantFolder kind, AssetPathEntity album) => path(
    album,
    name: importantNames[kind]!,
    summary: controller.albumSummaries[album.id],
    icon: importantIcons[kind],
  );

  AlbumEntry? recent() {
    final all = controller.allAlbum;
    if (all == null) return null;
    return path(
      all,
      key: const ValueKey('__recent__'),
      name: 'Terbaru',
      summary: controller.albumSummaries[all.id],
      icon: Symbols.schedule_rounded,
    );
  }

  AlbumEntry? video() {
    final album = controller.videoAlbum;
    if (album == null) return null;
    return path(
      album,
      key: const ValueKey('__video__'),
      name: 'Video',
      summary: controller.videoSummary,
      icon: Symbols.play_circle_rounded,
    );
  }

  AlbumEntry favoritesAlbum() => AlbumEntry(
    key: const ValueKey('__favorites__'),
    name: 'Favorit',
    summary: favorites.summary,
    icon: Symbols.favorite_rounded,
    open: (_) => AlbumDetailPage(
      title: 'Favorit',
      controller: controller,
      favorites: favorites,
      emptyMessage: favoritesEmptyMessage,
      // Muat ulang saat favorit berubah; entitas yang sudah ada dipakai
      // lagi, file yang sudah dihapus dari HP dibersihkan dari DB.
      reloadOn: favorites,
      loadAssets: (known) => favorites.loadAssets(known: known),
    ),
  );

  /// Buka isi album. Cover Favorit dimuat ulang setelah kembali, bukan
  /// selagi viewer/video terbuka.
  void open(BuildContext context, AlbumEntry entry) {
    Navigator.of(context)
        .push(MaterialPageRoute(builder: entry.open))
        .then((_) => favorites.refreshCoverIfStale());
  }
}
