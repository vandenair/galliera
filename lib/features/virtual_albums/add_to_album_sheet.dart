import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/virtual_album_store.dart';
import '../../widgets/asset_tile.dart';
import '../albums/album_card.dart';
import 'album_name_dialog.dart';
import 'virtual_album_scope.dart';

/// Hasil "Tambah ke album": album tujuan + keadaan sebelumnya (item yang
/// baru ditambahkan) untuk "Urungkan".
class AddToAlbumResult {
  const AddToAlbumResult(this.album, this.previous);

  final VirtualAlbum album;
  final Map<String, int?> previous;

  int get added => previous.length;
}

/// Pilih album virtual tujuan untuk [assetIds] (sheet daftar album +
/// "Album baru"), lalu tambahkan. null = dibatalkan.
Future<AddToAlbumResult?> addToVirtualAlbum(
  BuildContext context, {
  required List<String> assetIds,
}) async {
  final store = VirtualAlbumScope.of(context);
  store.refreshCoversIfStale();
  final picked = await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _AddToAlbumSheet(store: store, assetIds: assetIds),
  );
  if (picked == null || !context.mounted) return null;

  VirtualAlbum? album;
  if (picked == _newAlbum) {
    final name = await showAlbumNameDialog(context, store: store);
    if (name == null) return null;
    album = store.create(name);
  } else {
    album = store.byId(picked);
  }
  if (album == null) return null;
  HapticFeedback.lightImpact();
  return AddToAlbumResult(album, store.addMany(album.id, assetIds));
}

/// Penanda pilihan "Album baru" di sheet.
const _newAlbum = -1;

class _AddToAlbumSheet extends StatelessWidget {
  const _AddToAlbumSheet({required this.store, required this.assetIds});

  final VirtualAlbumStore store;
  final List<String> assetIds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final albums = store.albums;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: albums.length > 4 ? 0.6 : 0.45,
          minChildSize: 0.3,
          maxChildSize: 0.95,
          builder: (context, scroll) => ListView(
            controller: scroll,
            padding: const EdgeInsets.only(bottom: AppSpacing.lg),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.xl,
                  0,
                  AppSpacing.xl,
                  AppSpacing.sm,
                ),
                child: Text(
                  'Tambah ke album',
                  style: theme.textTheme.titleLarge,
                ),
              ),
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xl,
                ),
                leading: _Leading(
                  child: Material(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    child: Icon(
                      Symbols.add_rounded,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
                title: const Text('Album baru'),
                onTap: () => Navigator.pop(context, _newAlbum),
              ),
              for (final album in albums)
                _AlbumTile(store: store, album: album, assetIds: assetIds),
            ],
          ),
        );
      },
    );
  }
}

class _AlbumTile extends StatelessWidget {
  const _AlbumTile({
    required this.store,
    required this.album,
    required this.assetIds,
  });

  final VirtualAlbumStore store;
  final VirtualAlbum album;
  final List<String> assetIds;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final summary = store.summaryOf(album.id);
    final cover = summary.cover;
    final allIn = assetIds.every((id) => store.contains(album.id, id));
    void pick() => Navigator.pop(context, album.id);

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      leading: _Leading(
        child: cover == null
            ? Material(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              )
            : AssetTile(
                key: ValueKey(cover.id),
                asset: cover,
                radius: AppRadius.sm,
                showDuration: false,
                onTap: pick,
              ),
      ),
      title: Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${formatCount(summary.count)} item'),
      // Semua item terpilih sudah ada di album ini.
      trailing: allIn
          ? Icon(
              Symbols.check_circle_rounded,
              fill: 1,
              color: scheme.primary,
              semanticLabel: 'Sudah ada di album',
            )
          : null,
      onTap: pick,
    );
  }
}

class _Leading extends StatelessWidget {
  const _Leading({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      SizedBox(width: 48, height: 48, child: child);
}

/// Ikon "Tambah ke album" di bar bawah viewer. Terisi (primary) bila item
/// sudah ada di album virtual mana pun.
class AddToAlbumButton extends StatelessWidget {
  const AddToAlbumButton({super.key, required this.assetId});

  final String assetId;

  @override
  Widget build(BuildContext context) {
    final store = VirtualAlbumScope.of(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final inAlbum = store.inAnyAlbum(assetId);
        return IconButton(
          tooltip: 'Tambah ke album',
          isSelected: inAlbum,
          icon: Icon(
            Symbols.library_add_rounded,
            fill: inAlbum ? 1 : 0,
            color: inAlbum ? Theme.of(context).colorScheme.primary : null,
          ),
          onPressed: () => addToVirtualAlbum(context, assetIds: [assetId]),
        );
      },
    );
  }
}
