import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/album_cover_store.dart';
import '../../data/album_group_store.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../data/media_folder.dart';
import '../../widgets/permission_view.dart';
import '../album_groups/album_group_scope.dart';
import '../album_groups/group_member_picker_page.dart';
import '../trash/trash_flow.dart';
import '../trash/trash_page.dart';
import '../vault/vault_page.dart';
import '../vault/vault_scope.dart';
import '../virtual_albums/album_name_dialog.dart';
import '../virtual_albums/item_picker_page.dart';
import '../virtual_albums/virtual_album_scope.dart';
import 'add_to_album_flow.dart';
import 'album_card.dart';
import 'album_entries.dart';
import 'all_albums_page.dart';

/// Tab Album: section "Album penting" (Terbaru, Favorit, Kamera, Screenshot,
/// Video, Download) + "Lihat semua", lalu "Album saya" (folder perangkat
/// lain + album virtual; grup menyusul di 3c).
class AlbumsPage extends StatelessWidget {
  const AlbumsPage({
    super.key,
    required this.controller,
    required this.favorites,
  });

  final GalleryController controller;
  final FavoritesStore favorites;

  static const favoritesEmptyMessage = AlbumEntries.favoritesEmptyMessage;

  /// Album penting berurutan tetap. Yang kosong / foldernya tidak ada
  /// disembunyikan, kecuali Favorit (agar fiturnya tetap terlihat). Selama
  /// jumlah belum termuat kartu tetap tampil (placeholder).
  List<AlbumEntry> _important(AlbumEntries make) {
    final folders = controller.importantFolders;
    AlbumEntry? folder(ImportantFolder kind) {
      final album = folders[kind];
      return album == null ? null : make.important(kind, album);
    }

    bool hasItems(AlbumEntry? e) => e != null && e.summary?.count != 0;

    return [
      ?_keepIf(make.recent(), hasItems),
      make.favoritesAlbum(),
      ?_keepIf(folder(ImportantFolder.camera), hasItems),
      ?_keepIf(folder(ImportantFolder.screenshots), hasItems),
      ?_keepIf(make.video(), hasItems),
      ?_keepIf(folder(ImportantFolder.download), hasItems),
    ];
  }

  /// Album asli baru (folder perangkat di `DCIM/<Nama>/`): dialog nama →
  /// pemilih item → tanya Salin / Pindah → pindahkan/salin ke folder baru.
  Future<void> _createRealAlbum(BuildContext context) async {
    final existing = [
      for (final a in controller.albums)
        if (!a.isAll) a.name,
    ];
    final name = await showRealAlbumNameDialog(
      context,
      existingNames: existing,
    );
    if (name == null || !context.mounted) return;
    final ids = await Navigator.of(context).push<List<String>>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ItemPickerPage(
          controller: controller,
          albumName: name,
          onSubmit: (_) {},
        ),
      ),
    );
    if (ids == null || ids.isEmpty || !context.mounted) return;
    final mode = await askFolderTransferMode(
      context,
      folderName: name,
      count: ids.length,
    );
    if (mode == null || !context.mounted) return;
    await transferIdsToFolder(
      context,
      assetIds: ids,
      folderName: name,
      targetRelativePath: MediaFolder.newAlbumRelativePath(name),
      mode: mode,
    );
  }

  /// Album virtual baru: dialog nama → buat album → buka isinya, dengan
  /// pemilih item langsung di atasnya (Batal = album kosong tetap ada).
  Future<void> _createVirtualAlbum(
    BuildContext context,
    AlbumEntries make,
  ) async {
    final store = make.virtualAlbums!;
    final name = await showAlbumNameDialog(context, store: store);
    if (name == null || !context.mounted) return;
    final album = store.create(name);
    final navigator = Navigator.of(context);
    unawaited(
      navigator
          .push(
            MaterialPageRoute(
              builder: (_) => make.virtualAlbumPage(store, album),
            ),
          )
          .then((_) => make.refreshCovers()),
    );
    unawaited(
      navigator.push(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => ItemPickerPage(
            controller: controller,
            albumName: album.name,
            onSubmit: (ids) => store.addMany(album.id, ids),
          ),
        ),
      ),
    );
  }

  /// Grup baru: dialog nama → buat grup → buka isinya, dengan pemilih album
  /// langsung di atasnya (Batal = grup kosong tetap ada).
  Future<void> _createGroup(BuildContext context, AlbumEntries make) async {
    final store = make.groups!;
    final name = await showGroupNameDialog(context, store: store);
    if (name == null || !context.mounted) return;
    final group = store.create(name);
    final entry = make.group(group, const []);
    final navigator = Navigator.of(context);
    unawaited(
      navigator
          .push(MaterialPageRoute(builder: entry.open))
          .then((_) => make.refreshCovers()),
    );
    unawaited(
      openGroupMemberPicker(
        navigator,
        groupId: group.id,
        controller: controller,
        favorites: favorites,
      ),
    );
  }

  /// Label jumlah di kanan "Album saya": "X grup · Y album" (bagian yang 0
  /// tidak ditampilkan).
  static String _mineLabel(int groups, int albums) => [
    if (groups > 0) '${formatCount(groups)} grup',
    if (albums > 0) '${formatCount(albums)} album',
  ].join(' · ');

  static AlbumEntry? _keepIf(AlbumEntry? e, bool Function(AlbumEntry?) test) =>
      test(e) ? e : null;

  @override
  Widget build(BuildContext context) {
    final virtualAlbums = VirtualAlbumScope.of(context);
    final groups = AlbumGroupScope.of(context);
    final albumCovers = AlbumCoverScope.maybeOf(context);
    final make = AlbumEntries(
      controller,
      favorites,
      virtualAlbums,
      groups,
      albumCovers,
    );
    return ListenableBuilder(
      listenable: Listenable.merge([
        controller,
        favorites,
        virtualAlbums,
        groups,
        ?albumCovers,
      ]),
      builder: (context, _) {
        if (controller.status == GalleryStatus.denied) {
          return PermissionView(
            onRequest: controller.bootstrap,
            onOpenSettings: controller.openSettings,
          );
        }
        if (controller.status == GalleryStatus.loading &&
            controller.albums.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }

        final theme = Theme.of(context);
        final important = _important(make);
        // Urutan manual (drag). Item yang belum pernah diurutkan di depan
        // dengan urutan bawaan: grup (terbaru dulu), album virtual (terbaru
        // dibuat dulu), folder perangkat. Album yang masuk grup hanya tampil
        // di dalam grupnya.
        final all = make.myAlbums();
        final groupCards = [
          for (final g in groups.groups)
            make.group(g, make.membersOf(g.id, all)),
        ];
        final loose = make.ungrouped(all);
        final mine = make.sorted([...groupCards, ...loose]);

        return CustomScrollView(
          // Bangun kartu ±1 layar di luar viewport agar cover sudah termuat
          // sebelum terlihat (album jumlahnya sedikit, murah).
          cacheExtent: 1000,
          slivers: [
            SliverAppBar(
              pinned: true,
              title: const Text('Album'),
              actions: [
                if (mine.isNotEmpty)
                  PopupMenuButton<AlbumAutoSort>(
                    tooltip: 'Urutkan Album saya',
                    icon: const Icon(Symbols.sort_rounded),
                    onSelected: (mode) {
                      final keys = [
                        for (final e in mine)
                          if (e.orderKey != null) e.orderKey!,
                      ];
                      if (mode == AlbumAutoSort.resetDefault) {
                        groups.clearOrder(keys);
                        return;
                      }
                      final sortedKeys = computeAutoSortedAlbumKeys([
                        for (final e in mine)
                          if (e.orderKey != null)
                            (
                              key: e.orderKey!,
                              name: e.name,
                              count: e.summary?.count ?? 0,
                            ),
                      ], mode);
                      groups.reorder(sortedKeys);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: AlbumAutoSort.nameAsc,
                        child: Text('Nama (A–Z)'),
                      ),
                      PopupMenuItem(
                        value: AlbumAutoSort.nameDesc,
                        child: Text('Nama (Z–A)'),
                      ),
                      PopupMenuItem(
                        value: AlbumAutoSort.countDesc,
                        child: Text('Jumlah terbanyak'),
                      ),
                      PopupMenuDivider(),
                      PopupMenuItem(
                        value: AlbumAutoSort.resetDefault,
                        child: Text('Reset urutan manual'),
                      ),
                    ],
                  ),
                PopupMenuButton<String>(
                  tooltip: 'Buat',
                  icon: const Icon(Symbols.add_rounded),
                  onSelected: (value) => switch (value) {
                    'real_album' => _createRealAlbum(context),
                    'virtual_album' => _createVirtualAlbum(context, make),
                    'group' => _createGroup(context, make),
                    _ => null,
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'real_album',
                      child: Text('Album baru'),
                    ),
                    PopupMenuItem(
                      value: 'virtual_album',
                      child: Text('Album virtual baru'),
                    ),
                    PopupMenuItem(value: 'group', child: Text('Grup baru')),
                  ],
                ),
              ],
            ),
            _SectionHeader(
              title: 'Album penting',
              trailing: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => AllAlbumsPage(
                      controller: controller,
                      favorites: favorites,
                    ),
                  ),
                ),
                child: const Text('Lihat semua'),
              ),
            ),
            _padded(AlbumGrid(entries: important, onOpen: make.open)),
            if (mine.isNotEmpty) ...[
              _SectionHeader(
                title: 'Album saya',
                trailing: Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.xs),
                  child: Text(
                    _mineLabel(groupCards.length, loose.length),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              _padded(
                AlbumGrid(
                  entries: mine,
                  onOpen: make.open,
                  onReorder: (from, to) => make.reorder(mine, from, to),
                ),
              ),
            ],
            const _VaultRow(),
            const _TrashRow(),
            // Ruang nav bar mengambang (Scaffold shell extendBody).
            SliverToBoxAdapter(
              child: SizedBox(
                height: AppSpacing.xl + MediaQuery.paddingOf(context).bottom,
              ),
            ),
          ],
        );
      },
    );
  }

  static Widget _padded(Widget sliver) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
    sliver: sliver,
  );
}

/// Judul section (titleMedium) + aksi di kanan. Tinggi minimal 48 agar
/// tombol teks tetap target sentuh penuh.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.xs,
      ),
      sliver: SliverToBoxAdapter(
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: theme.colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// Baris Brankas Pribadi (F10a-lib) di tab Album.
class _VaultRow extends StatelessWidget {
  const _VaultRow();

  @override
  Widget build(BuildContext context) {
    final vault = VaultScope.maybeOf(context);
    if (vault == null) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    return ListenableBuilder(
      listenable: vault,
      builder: (context, _) {
        final theme = Theme.of(context);
        final count = vault.itemCount;
        return SliverPadding(
          padding: const EdgeInsets.only(top: AppSpacing.lg),
          sliver: SliverToBoxAdapter(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
              ),
              leading: const Icon(Symbols.lock_rounded),
              title: const Text('Brankas Pribadi'),
              trailing: Text(
                !vault.isConfigured
                    ? 'Atur PIN'
                    : count == 0
                    ? 'Kosong'
                    : '${formatCount(count)} item',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const VaultPage())),
            ),
          ),
        );
      },
    );
  }
}

/// Baris Sampah di akhir tab Album (Android 11+; Sampah sistem 30 hari).
class _TrashRow extends StatelessWidget {
  const _TrashRow();

  @override
  Widget build(BuildContext context) {
    final store = TrashScope.of(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (!store.support.trash) {
          return const SliverToBoxAdapter(child: SizedBox.shrink());
        }
        final theme = Theme.of(context);
        final count = store.items?.length;
        return SliverPadding(
          padding: const EdgeInsets.only(top: AppSpacing.lg),
          sliver: SliverToBoxAdapter(
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
              ),
              leading: const Icon(Symbols.delete_rounded),
              title: const Text('Sampah'),
              trailing: count == null
                  ? null
                  : Text(
                      count == 0 ? 'Kosong' : '${formatCount(count)} item',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
              onTap: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const TrashPage())),
            ),
          ),
        );
      },
    );
  }
}
