import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/album_group_store.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../albums/album_card.dart';
import '../albums/album_entries.dart';
import '../virtual_albums/virtual_album_scope.dart';
import 'album_group_scope.dart';

/// Buka pemilih album untuk grup [groupId] (layar penuh di atas halaman
/// saat ini).
Future<void> openGroupMemberPicker(
  NavigatorState navigator, {
  required int groupId,
  required GalleryController controller,
  required FavoritesStore favorites,
}) {
  return navigator.push(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => GroupMemberPickerPage(
        groupId: groupId,
        controller: controller,
        favorites: favorites,
      ),
    ),
  );
}

/// Pemilih isi grup: grid album "Album saya" yang belum masuk grup lain.
/// Anggota grup tampil tercentang; hapus centang = keluarkan dari grup.
/// "Simpan" menerapkan perubahan lalu menutup halaman.
class GroupMemberPickerPage extends StatefulWidget {
  const GroupMemberPickerPage({
    super.key,
    required this.groupId,
    required this.controller,
    required this.favorites,
  });

  final int groupId;
  final GalleryController controller;
  final FavoritesStore favorites;

  @override
  State<GroupMemberPickerPage> createState() => _GroupMemberPickerPageState();
}

class _GroupMemberPickerPageState extends State<GroupMemberPickerPage> {
  late final AlbumGroupStore _groups = AlbumGroupScope.of(context);
  late final AlbumEntries _make = AlbumEntries(
    widget.controller,
    widget.favorites,
    VirtualAlbumScope.of(context),
    _groups,
  );

  /// Kunci album yang dicentang; diisi anggota grup saat pertama dibangun.
  Set<String>? _selected;

  /// Album yang boleh dipilih: tidak di grup mana pun, atau di grup ini.
  List<AlbumEntry> _candidates() => _make.sorted([
    for (final e in _make.myAlbums())
      if (e.groupKey != null &&
          (_groups.groupOf(e.groupKey!) == null ||
              _groups.groupOf(e.groupKey!) == widget.groupId))
        e,
  ]);

  void _toggle(AlbumEntry entry) {
    final key = entry.groupKey!;
    setState(() {
      final selected = _selected!;
      if (!selected.remove(key)) selected.add(key);
    });
  }

  void _submit() {
    _groups.setMembers(
      widget.groupId,
      visibleKeys: {for (final e in _candidates()) e.groupKey!},
      selected: _selected ?? const {},
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final virtualAlbums = VirtualAlbumScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.controller,
        widget.favorites,
        virtualAlbums,
        _groups,
      ]),
      builder: (context, _) {
        final candidates = _candidates();
        final selected = _selected ??= {
          for (final e in candidates)
            if (_groups.groupOf(e.groupKey!) == widget.groupId) e.groupKey!,
        };
        final visible = {for (final e in candidates) e.groupKey!};
        final n = selected.where(visible.contains).length;
        final groupName = _groups.byId(widget.groupId)?.name ?? '';

        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: 'Tutup',
              icon: const Icon(Symbols.close_rounded),
              onPressed: () => Navigator.pop(context),
            ),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(n == 0 ? 'Pilih album' : '$n dipilih'),
                Text(
                  groupName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: _submit,
                child: Text(n == 0 ? 'Simpan' : 'Simpan ($n)'),
              ),
            ),
          ),
          body: candidates.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      'Semua album di Album saya sudah masuk grup lain',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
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
                        entries: candidates,
                        onOpen: (_, entry) => _toggle(entry),
                        isSelected: (e) => selected.contains(e.groupKey),
                      ),
                    ),
                  ],
                ),
        );
      },
    );
  }
}
