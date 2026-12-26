import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../data/album_cover_store.dart';
import '../../data/album_group_store.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../data/media_trash.dart';
import '../../data/virtual_album_store.dart';
import '../album_groups/album_group_page.dart';
import 'album_card.dart';
import 'album_detail_page.dart';

/// Pembuat kartu album (dipakai halaman Album dan "Lihat semua").
class AlbumEntries {
  const AlbumEntries(
    this.controller,
    this.favorites, [
    this.virtualAlbums,
    this.groups,
    this.albumCovers,
  ]);

  final GalleryController controller;
  final FavoritesStore favorites;
  final VirtualAlbumStore? virtualAlbums;
  final AlbumGroupStore? groups;
  final AlbumCoverStore? albumCovers;

  AlbumSummary? _withCustomCover(
    String albumKey,
    AlbumSummary? base, {
    bool Function(AssetEntity asset)? isValid,
  }) {
    if (base == null || base.count == 0) return base;
    final custom = albumCovers?.customCoverOf(albumKey);
    if (custom == null) return base;
    if (isValid != null && !isValid(custom)) return base;
    return AlbumSummary(cover: custom, count: base.count);
  }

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
    String? groupKey,
    RequestType? feedType,
  }) {
    final albumKey = key is ValueKey<String> ? key.value : 'folder:${album.id}';
    final resolvedSummary = _withCustomCover(
      albumKey,
      summary,
      isValid: feedType == RequestType.video
          ? (a) => a.type == AssetType.video
          : null,
    );
    return AlbumEntry(
      key: key ?? ValueKey(album.id),
      name: name,
      summary: resolvedSummary,
      icon: icon,
      groupKey: groupKey,
      open: (_) => AlbumDetailPage(
        title: name,
        albumKey: albumKey,
        controller: controller,
        favorites: favorites,
        initialAssets: feedType == null
            ? null
            : controller.cachedFeedFor(feedType),
        initialHasMore: feedType == null
            ? null
            : controller.feedHasMore(feedType),
        forceBackgroundRefresh:
            feedType != null && controller.isFeedSeededFromCache(feedType),
        // Ikut berubah saat galeri berubah (screenshot/GIF baru, file
        // dihapus aplikasi lain) tanpa membuka ulang album.
        reloadOn: controller.libraryChanges,
        loadAssets: (_) => controller.assetsForAlbum(album),
        loadPage: (page) => controller.assetsForAlbum(album, page: page),
        loadCount: (count) => controller.assetsForAlbumCount(album, count),
      ),
    );
  }

  /// Folder perangkat dengan nama aslinya. Kunci grup = bucket id
  /// (`AssetPathEntity.id`), tetap selama path folder tidak berubah.
  AlbumEntry folder(AssetPathEntity album) => path(
    album,
    name: album.name,
    summary: controller.albumSummaries[album.id],
    groupKey: AlbumGroupStore.folderKey(album.id),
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
      feedType: RequestType.common,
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
      feedType: RequestType.video,
    );
  }

  AlbumEntry favoritesAlbum() => AlbumEntry(
    key: const ValueKey('__favorites__'),
    name: 'Favorit',
    summary: _withCustomCover(
      '__favorites__',
      favorites.summary,
      isValid: (a) => favorites.isFavorite(a.id),
    ),
    icon: Symbols.favorite_rounded,
    open: (_) => AlbumDetailPage(
      title: 'Favorit',
      albumKey: '__favorites__',
      controller: controller,
      favorites: favorites,
      emptyMessage: favoritesEmptyMessage,
      storeVersion: () => favorites.revision,
      // Muat ulang saat favorit / Sampah berubah; entitas yang sudah ada
      // dipakai lagi, file yang sudah dihapus dari HP dibersihkan dari DB.
      reloadOn: Listenable.merge([favorites, MediaTrash.changes]),
      // Galeri berubah (mis. tanggal diganti): minta ulang semua entitas
      // agar tanggal & urutan ikut berubah.
      refreshOn: controller.libraryChanges,
      loadAssets: (known) => favorites.loadAssets(known: known),
    ),
  );

  /// Album virtual (isi dimuat dari [VirtualAlbumStore]).
  AlbumEntry virtualAlbum(VirtualAlbumStore store, VirtualAlbum album) =>
      AlbumEntry(
        key: ValueKey('__valbum_${album.id}__'),
        name: album.name,
        summary: _withCustomCover(
          'valbum:${album.id}',
          store.summaryOf(album.id),
          isValid: (a) => store.contains(album.id, a.id),
        ),
        // Penanda album virtual (folder perangkat di "Album saya" tanpa ikon).
        icon: Symbols.collections_bookmark_rounded,
        groupKey: AlbumGroupStore.virtualAlbumKey(album.id),
        open: (_) => virtualAlbumPage(store, album),
      );

  /// Semua album "Album saya" (sebelum dikelompokkan): album virtual
  /// (terbaru dibuat dulu) lalu folder perangkat selain album penting.
  List<AlbumEntry> myAlbums() {
    final store = virtualAlbums;
    return [
      if (store != null)
        for (final a in store.albums) virtualAlbum(store, a),
      for (final a in controller.otherAlbums) folder(a),
    ];
  }

  /// Album yang tampil di grup [groupId], urutan manual (yang belum pernah
  /// diurutkan di depan, urutan sama dengan [all]).
  List<AlbumEntry> membersOf(int groupId, List<AlbumEntry> all) {
    final store = groups;
    if (store == null) return const [];
    return sorted([
      for (final e in all)
        if (e.groupKey != null && store.groupOf(e.groupKey!) == groupId) e,
    ]);
  }

  /// Urutkan menurut urutan manual (3d).
  List<AlbumEntry> sorted(List<AlbumEntry> entries) =>
      groups?.sortByPosition(entries, (e) => e.orderKey) ?? entries;

  /// Simpan hasil drag di [entries] (daftar yang sedang tampil).
  void reorder(List<AlbumEntry> entries, int from, int to) {
    final store = groups;
    if (store == null) return;
    final keys = [for (final e in entries) e.orderKey];
    keys.insert(to, keys.removeAt(from));
    store.reorder(keys.nonNulls.toList());
  }

  /// Album yang tidak masuk grup mana pun.
  List<AlbumEntry> ungrouped(List<AlbumEntry> all) {
    final store = groups;
    if (store == null) return all;
    return [
      for (final e in all)
        if (e.groupKey == null || store.groupOf(e.groupKey!) == null) e,
    ];
  }

  /// Kartu grup bertumpuk. Cover = cover album pertama di grup yang punya
  /// cover; jumlah = album yang tampil.
  AlbumEntry group(AlbumGroup group, List<AlbumEntry> members) => AlbumEntry(
    key: ValueKey('__group_${group.id}__'),
    name: group.name,
    summary: AlbumSummary(
      cover: members.map((m) => m.summary?.cover).nonNulls.firstOrNull,
      count: members.length,
    ),
    isGroup: true,
    orderKey: AlbumGroupStore.groupKey(group.id),
    open: (_) => AlbumGroupPage(
      groupId: group.id,
      controller: controller,
      favorites: favorites,
    ),
  );

  Widget virtualAlbumPage(VirtualAlbumStore store, VirtualAlbum album) =>
      AlbumDetailPage(
        title: album.name,
        albumKey: 'valbum:${album.id}',
        controller: controller,
        favorites: favorites,
        virtualAlbumId: album.id,
        storeVersion: () => store.revision,
        // Muat ulang saat isi album berubah (tambah / keluarkan / Urungkan)
        // atau Sampah berubah; entitas yang sudah tampil dipakai lagi.
        reloadOn: Listenable.merge([store, MediaTrash.changes]),
        // Galeri berubah (mis. tanggal diganti): minta ulang semua entitas
        // agar tanggal & urutan ikut berubah.
        refreshOn: controller.libraryChanges,
        loadAssets: (known) => store.loadAssets(album.id, known: known),
      );

  /// Buka isi album. Cover Favorit & album virtual dimuat ulang setelah
  /// kembali, bukan selagi viewer/video terbuka.
  void open(BuildContext context, AlbumEntry entry) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: entry.open)).then((_) => refreshCovers());
  }

  void refreshCovers() {
    favorites.refreshCoverIfStale();
    virtualAlbums?.refreshCoversIfStale();
  }
}
