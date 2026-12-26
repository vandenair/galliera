import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/album_cover_store.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../albums/album_card.dart';
import '../albums/album_entries.dart';
import '../virtual_albums/album_name_dialog.dart';
import '../virtual_albums/virtual_album_scope.dart';
import 'album_group_scope.dart';
import 'group_member_picker_page.dart';

/// Isi satu grup: grid album 3 kolom (folder perangkat / album virtual).
/// Menu ⋮: Atur album, Ganti nama, Hapus grup.
class AlbumGroupPage extends StatelessWidget {
  const AlbumGroupPage({
    super.key,
    required this.groupId,
    required this.controller,
    required this.favorites,
  });

  final int groupId;
  final GalleryController controller;
  final FavoritesStore favorites;

  void _arrange(BuildContext context) {
    openGroupMemberPicker(
      Navigator.of(context),
      groupId: groupId,
      controller: controller,
      favorites: favorites,
    );
  }

  Future<void> _rename(BuildContext context) async {
    final store = AlbumGroupScope.of(context);
    final group = store.byId(groupId);
    if (group == null) return;
    final name = await showGroupNameDialog(context, store: store, group: group);
    if (name != null) store.rename(group.id, name);
  }

  /// Hapus grup: konfirmasi → tutup halaman → snackbar "Urungkan". Album di
  /// dalamnya kembali ke "Album saya".
  Future<void> _delete(BuildContext context) async {
    final store = AlbumGroupScope.of(context);
    final group = store.byId(groupId);
    if (group == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Hapus grup "${group.name}"?'),
        content: const Text(
          'Album di dalamnya kembali ke Album saya. Tidak ada file atau album '
          'yang dihapus.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    final deleted = store.delete(group.id);
    if (deleted == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Grup "${group.name}" dihapus'),
          duration: const Duration(seconds: 5),
          persist: false,
          action: SnackBarAction(
            label: 'Urungkan',
            onPressed: () => store.restoreGroup(deleted),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final groups = AlbumGroupScope.of(context);
    final virtualAlbums = VirtualAlbumScope.of(context);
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
        final group = groups.byId(groupId);
        final members = make.membersOf(groupId, make.myAlbums());
        return Scaffold(
          appBar: AppBar(
            title: Text(group?.name ?? ''),
            actions: [
              if (group != null)
                PopupMenuButton<String>(
                  tooltip: 'Lainnya',
                  icon: const Icon(Symbols.more_vert_rounded),
                  onSelected: (value) => switch (value) {
                    'arrange' => _arrange(context),
                    'rename' => _rename(context),
                    'delete' => _delete(context),
                    _ => null,
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'arrange', child: Text('Atur album')),
                    PopupMenuItem(value: 'rename', child: Text('Ganti nama')),
                    PopupMenuItem(value: 'delete', child: Text('Hapus grup')),
                  ],
                ),
            ],
          ),
          body: group == null
              ? const SizedBox.shrink()
              : members.isEmpty
              ? _EmptyGroup(onAdd: () => _arrange(context))
              : CustomScrollView(
                  cacheExtent: 1000,
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.sm,
                        AppSpacing.lg,
                        AppSpacing.xl,
                      ),
                      sliver: AlbumGrid(
                        entries: members,
                        onOpen: make.open,
                        onReorder: (from, to) =>
                            make.reorder(members, from, to),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

class _EmptyGroup extends StatelessWidget {
  const _EmptyGroup({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Grup kosong',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton.tonalIcon(
              onPressed: onAdd,
              icon: const Icon(Symbols.add_rounded),
              label: const Text('Tambah album'),
            ),
          ],
        ),
      ),
    );
  }
}
