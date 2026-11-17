import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/media_trash.dart';
import '../../widgets/permission_view.dart';
import '../selection/selection_bars.dart';
import '../selection/selection_controller.dart';
import 'trash_flow.dart';

/// Halaman Sampah (Android 11+): item yang dibuang, sisa hari sebelum
/// dihapus permanen oleh sistem, Pulihkan / Hapus permanen (mode pilih),
/// dan Kosongkan Sampah.
///
/// Item di Sampah tidak bisa dibuka di viewer (photo_manager tidak bisa
/// mengambilnya); ketuk = pilih.
class TrashPage extends StatefulWidget {
  const TrashPage({super.key});

  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  final SelectionController _selection = SelectionController();
  late final TrashStore _store = TrashScope.of(context);
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_store.loadSupport(refresh: true));
      unawaited(_store.load());
    });
  }

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Jalankan satu aksi sekaligus (tombol tidak bisa ditekan dua kali).
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() => _run(() async {
    final ids = _selection.selectedInOrder;
    if (ids.isEmpty) return;
    await _store.loadSupport(refresh: true);
    final result = await _store.restore(ids);
    if (!mounted) return;
    if (result.success) {
      _selection.exit();
    } else if (result != TrashResult.denied) {
      _showError('Item tidak bisa dipulihkan');
    }
  });

  /// Hapus permanen. Dengan izin "Pengelola media" Galliera bertanya
  /// sendiri; tanpa izin, dialog sistem yang menjadi konfirmasi.
  Future<void> _deleteSelected() => _run(() async {
    final ids = _selection.selectedInOrder;
    if (ids.isEmpty) return;
    final support = await _store.loadSupport(refresh: true);
    if (!mounted) return;
    if (support.canManageMedia) {
      final ok = await showTrashConfirm(
        context,
        title: 'Hapus ${ids.length} item permanen?',
        message: 'Item dihapus dari HP dan tidak bisa dipulihkan.',
        action: 'Hapus',
      );
      if (!ok) return;
    }
    await _deletePermanently(ids);
  });

  Future<void> _emptyTrash() => _run(() async {
    final items = _store.items ?? const <TrashItem>[];
    if (items.isEmpty) return;
    final ok = await showTrashConfirm(
      context,
      title: 'Kosongkan Sampah?',
      message:
          '${items.length} item dihapus permanen dari HP dan tidak bisa '
          'dipulihkan.',
      action: 'Kosongkan',
    );
    if (!ok) return;
    await _deletePermanently([for (final i in items) i.id]);
  });

  Future<void> _deletePermanently(List<String> ids) async {
    final result = await _store.deletePermanently(ids);
    if (!mounted) return;
    if (result.success) {
      _selection.exit();
    } else if (result != TrashResult.denied) {
      _showError('Item tidak bisa dihapus');
    }
  }

  Future<void> _requestManageMedia() async {
    await TrashPrefs.markOffered();
    await requestManageMedia(_store);
  }

  void _onTap(TrashItem item) {
    if (_selection.active) {
      _selection.toggle(item.id);
    } else {
      _selection.start(item.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SelectionBackGuard(
      selection: _selection,
      child: ListenableBuilder(
        listenable: Listenable.merge([_store, _selection]),
        builder: (context, _) {
          final items = _store.items;
          _selection.universe = [for (final i in items ?? const []) i.id];
          final selecting = _selection.active;
          return Scaffold(
            // Grid mengalir di belakang toolbar mengambang.
            extendBody: true,
            appBar: selecting ? _selectionBar() : _normalBar(items),
            body: _body(items),
            bottomNavigationBar: selecting ? _toolbar() : null,
          );
        },
      ),
    );
  }

  PreferredSizeWidget _normalBar(List<TrashItem>? items) {
    final support = _store.support;
    final askPermission =
        support.manageMediaSupported && !support.canManageMedia;
    final hasItems = items != null && items.isNotEmpty;
    return AppBar(
      title: const Text('Sampah'),
      actions: [
        if (hasItems) StartSelectionButton(selection: _selection),
        if (hasItems || askPermission)
          PopupMenuButton<String>(
            tooltip: 'Lainnya',
            icon: const Icon(Symbols.more_vert_rounded),
            onSelected: (value) => switch (value) {
              'empty' => _emptyTrash(),
              'manage' => _requestManageMedia(),
              _ => null,
            },
            itemBuilder: (_) => [
              if (hasItems)
                const PopupMenuItem(
                  value: 'empty',
                  child: Text('Kosongkan Sampah'),
                ),
              if (askPermission)
                const PopupMenuItem(
                  value: 'manage',
                  child: Text('Izin pengelola media'),
                ),
            ],
          ),
      ],
    );
  }

  PreferredSizeWidget _selectionBar() => AppBar(
    leading: SelectionCloseButton(selection: _selection),
    title: SelectionTitle(selection: _selection),
    actions: [SelectAllButton(selection: _selection)],
  );

  Widget _toolbar() {
    final enabled = _selection.count > 0 && !_busy;
    return FloatingActionBar(
      child: Row(
        children: [
          ToolbarAction(
            icon: Symbols.restore_from_trash_rounded,
            label: 'Pulihkan',
            tooltip: 'Pulihkan item terpilih',
            onPressed: enabled ? _restore : null,
          ),
          ToolbarAction(
            icon: Symbols.delete_forever_rounded,
            label: 'Hapus permanen',
            tooltip: 'Hapus permanen item terpilih',
            onPressed: enabled ? _deleteSelected : null,
          ),
        ],
      ),
    );
  }

  Widget _body(List<TrashItem>? items) {
    if (items == null) {
      if (_store.failed) {
        return EmptyGalleryView(
          message: 'Sampah tidak bisa dimuat',
          icon: Symbols.error_rounded,
          actionLabel: 'Coba lagi',
          onAction: _store.load,
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    if (items.isEmpty) {
      return const EmptyGalleryView(
        message: 'Sampah kosong',
        icon: Symbols.delete_rounded,
      );
    }
    final theme = Theme.of(context);
    final support = _store.support;
    final now = DateTime.now();
    final bottom =
        MediaQuery.paddingOf(context).bottom +
        AppSizes.navBarHeight +
        AppSizes.navBarBottomMargin +
        AppSpacing.lg;
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.md,
          ),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Item di Sampah dihapus permanen oleh sistem setelah 30 '
                  'hari.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (support.manageMediaSupported && !support.canManageMedia)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _requestManageMedia,
                      child: const Text('Pulihkan tanpa dialog sistem'),
                    ),
                  ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(AppSpacing.lg, 0, AppSpacing.lg, bottom),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: AppSpacing.grid,
              crossAxisSpacing: AppSpacing.grid,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final item = items[index];
                return _TrashTile(
                  key: ValueKey(item.id),
                  item: item,
                  store: _store,
                  daysLeft: item.daysLeft(now),
                  selection: _selection,
                  onTap: () => _onTap(item),
                );
              },
              childCount: items.length,
              // Aturan performa #1: thumbnail tidak dimuat ulang saat
              // daftar bergeser (item dipulihkan / dihapus).
              findChildIndexCallback: (key) {
                final id = (key as ValueKey<String>).value;
                final index = items.indexWhere((i) => i.id == id);
                return index < 0 ? null : index;
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _TrashTile extends StatefulWidget {
  const _TrashTile({
    super.key,
    required this.item,
    required this.store,
    required this.daysLeft,
    required this.selection,
    required this.onTap,
  });

  final TrashItem item;
  final TrashStore store;
  final int daysLeft;
  final SelectionController selection;
  final VoidCallback onTap;

  @override
  State<_TrashTile> createState() => _TrashTileState();
}

class _TrashTileState extends State<_TrashTile> {
  Uint8List? _bytes;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _bytes = widget.store.cachedThumb(widget.item.id);
    if (_bytes == null) _load();
  }

  Future<void> _load() async {
    final bytes = await widget.store.thumbnail(widget.item);
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _failed = bytes == null;
    });
  }

  String get _daysLabel =>
      widget.daysLeft <= 0 ? 'Hari ini' : '${widget.daysLeft} hari';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final media = GallieraColors.of(context);
    final item = widget.item;
    final bytes = _bytes;
    final badgeStyle = theme.textTheme.labelSmall?.copyWith(
      color: media.onMedia,
      fontWeight: FontWeight.w600,
    );
    return Semantics(
      button: true,
      label:
          '${item.isVideo ? 'Video' : 'Foto'} ${item.name}, '
          'dihapus permanen ${_daysLabel.toLowerCase()}',
      child: GestureDetector(
        onTap: widget.onTap,
        onLongPress: widget.onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: theme.colorScheme.surfaceContainerLow,
              child: bytes != null
                  ? Image.memory(
                      bytes,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    )
                  : _failed
                  ? Icon(
                      item.isVideo
                          ? Symbols.movie_rounded
                          : Symbols.broken_image_rounded,
                      color: theme.colorScheme.onSurfaceVariant,
                    )
                  : null,
            ),
            Positioned(
              left: AppSpacing.xs,
              bottom: AppSpacing.xs,
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.15,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: media.mediaScrim,
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                  child: Text(_daysLabel, style: badgeStyle),
                ),
              ),
            ),
            if (item.isVideo)
              Positioned(
                right: AppSpacing.xs,
                top: AppSpacing.xs,
                child: Icon(
                  Symbols.play_circle_rounded,
                  fill: 1,
                  size: 18,
                  color: media.onMedia,
                  shadows: const [
                    Shadow(color: Color(0x66000000), blurRadius: 3),
                  ],
                ),
              ),
            _SelectionMark(selection: widget.selection, id: item.id),
          ],
        ),
      ),
    );
  }
}

/// Tanda centang mode pilih (sama dengan tile grid Gambar).
class _SelectionMark extends StatelessWidget {
  const _SelectionMark({required this.selection, required this.id});

  final SelectionController selection;
  final String id;

  @override
  Widget build(BuildContext context) {
    if (!selection.active) return const SizedBox.shrink();
    final selected = selection.isSelected(id);
    final media = GallieraColors.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    return IgnorePointer(
      child: Semantics(
        selected: selected,
        label: selected ? 'Dipilih' : 'Belum dipilih',
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (selected) const ColoredBox(color: Color(0x33000000)),
            Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xs),
                child: selected
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          color: media.onMedia,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Symbols.check_circle_rounded,
                          fill: 1,
                          size: 22,
                          color: primary,
                        ),
                      )
                    : Icon(
                        Symbols.circle_rounded,
                        size: 22,
                        color: media.onMedia,
                        shadows: const [
                          Shadow(color: Color(0x66000000), blurRadius: 3),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
