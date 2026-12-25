import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/gallery_controller_scope.dart';
import '../../data/media_trash.dart';
import '../../data/rust_bridge.dart';
import '../../data/vault_security_channel.dart';
import '../../data/vault_store.dart';
import '../trash/trash_flow.dart';
import '../virtual_albums/item_picker_page.dart';
import 'vault_pin_sheets.dart';
import 'vault_scope.dart';
import 'vault_viewer_page.dart';

/// Halaman utama **Brankas Pribadi (`F10a-lib`)**:
/// - Mengaktifkan `FLAG_SECURE` selama berada di dalam layar Brankas.
/// - Mengunci ulang otomatis & menolkan Master Key saat halaman ditutup.
class VaultPage extends StatefulWidget {
  const VaultPage({super.key});

  @override
  State<VaultPage> createState() => _VaultPageState();
}

class _VaultPageState extends State<VaultPage> {
  final Set<String> _selectedIds = {};
  VaultStore? _store;
  bool _busy = false;

  bool get _selecting => _selectedIds.isNotEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(VaultSecurityChannel.pushSecureScreen());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _store = VaultScope.of(context);
  }

  @override
  void dispose() {
    _store?.lock();
    unawaited(VaultSecurityChannel.popSecureScreen());
    super.dispose();
  }

  Future<void> _pickAndImportMedia() async {
    final store = VaultScope.of(context);
    final gallery = GalleryControllerScope.maybeOf(context);
    if (gallery == null) return;
    final trash = TrashScope.of(context);

    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ItemPickerPage(
          controller: gallery,
          albumName: 'Brankas Pribadi',
          onSubmit: (ids) {
            if (ids.isNotEmpty) {
              unawaited(_encryptPickedIds(store, trash, ids));
            }
          },
        ),
      ),
    );
  }

  Future<void> _encryptPickedIds(
    VaultStore store,
    TrashStore trash,
    List<String> ids,
  ) async {
    final gallery = GalleryControllerScope.maybeOf(context);
    final messenger = ScaffoldMessenger.of(context);
    final entities = await Future.wait(ids.map(AssetEntity.fromId));
    final valid = [for (final a in entities) ?a];
    if (valid.isEmpty || !mounted) return;

    var cancelled = false;
    final progressNotifier = ValueNotifier<(int, int, double)>((
      0,
      valid.length,
      0,
    ));
    final navigator = Navigator.of(context, rootNavigator: true);

    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => PopScope(
          canPop: false,
          child: ValueListenableBuilder<(int, int, double)>(
            valueListenable: progressNotifier,
            builder: (_, state, _) {
              final (current, total, pct) = state;
              return AlertDialog(
                title: const Text('Memindahkan ke Brankas…'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(
                      value: pct > 0 ? pct : null,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text('Mengenkripsi $current dari $total item…'),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () {
                      cancelled = true;
                      Navigator.of(dialogContext).pop();
                    },
                    child: const Text('Batal'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );

    final result = await store.moveAssetsToVault(
      valid,
      trashStore: trash,
      onProgress: (cur, tot, p) => progressNotifier.value = (cur, tot, p),
      isCancelled: () => cancelled,
    );
    progressNotifier.dispose();
    if (!cancelled && mounted) {
      navigator.pop();
    }
    if (!mounted) return;
    if (result.moved > 0) {
      gallery?.refreshNow();
    } else if (result.error != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(result.error!)));
    }
  }

  Future<void> _restoreSelected() async {
    final store = VaultScope.of(context);
    final gallery = GalleryControllerScope.maybeOf(context);
    final targets = store.items
        .where((it) => _selectedIds.contains(it.id))
        .toList(growable: false);
    if (targets.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Keluarkan ${targets.length} item?'),
        content: const Text(
          'Item terpilih akan didekripsi dan dikembalikan ke galeri publik.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Keluarkan'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    var restoredCount = 0;
    for (final item in targets) {
      if (await store.restoreFromVault(item)) restoredCount++;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selectedIds.clear();
    });
    if (restoredCount > 0) gallery?.refreshNow();
  }

  Future<void> _deleteSelected() async {
    final store = VaultScope.of(context);
    final targets = store.items
        .where((it) => _selectedIds.contains(it.id))
        .toList(growable: false);
    if (targets.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Hapus permanen ${targets.length} item?'),
        content: const Text(
          'Item yang dihapus permanen dari Brankas tidak dapat dipulihkan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialogContext).colorScheme.error,
            ),
            child: const Text('Hapus permanen'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    await store.deleteFromVaultPermanently(targets);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selectedIds.clear();
    });
  }

  Future<void> _toggleBiometric(VaultStore store) async {
    final next = !store.biometricEnabled;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await store.setBiometricEnabled(next);
    if (!mounted) return;
    if (!ok && next) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Biometrik tidak bisa diaktifkan di perangkat ini'),
          ),
        );
    }
  }

  void _toggleSelect(String id) {
    setState(() {
      if (!_selectedIds.remove(id)) _selectedIds.add(id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = VaultScope.of(context);
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (!store.isLoaded) {
          return Scaffold(
            appBar: AppBar(title: const Text('Brankas Pribadi')),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        if (!store.isConfigured) {
          return Scaffold(
            appBar: AppBar(title: const Text('Brankas Pribadi')),
            body: VaultPinSetupView(
              store: store,
              onCompleted: () => setState(() {}),
            ),
          );
        }
        if (!store.isUnlocked) {
          return Scaffold(
            appBar: AppBar(title: const Text('Brankas Pribadi')),
            body: VaultUnlockView(
              store: store,
              onUnlocked: () => setState(() {}),
            ),
          );
        }

        final items = store.items;
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;

        return Scaffold(
          appBar: AppBar(
            leading: _selecting
                ? IconButton(
                    icon: const Icon(Symbols.close_rounded),
                    tooltip: 'Batal pilih',
                    onPressed: () => setState(() => _selectedIds.clear()),
                  )
                : null,
            title: Text(
              _selecting ? '${_selectedIds.length} dipilih' : 'Brankas Pribadi',
            ),
            actions: _selecting
                ? [
                    IconButton(
                      icon: const Icon(Symbols.lock_open_rounded),
                      tooltip: 'Keluarkan dari Brankas',
                      onPressed: _busy ? null : _restoreSelected,
                    ),
                    IconButton(
                      icon: const Icon(Symbols.delete_forever_rounded),
                      tooltip: 'Hapus permanen',
                      onPressed: _busy ? null : _deleteSelected,
                    ),
                  ]
                : [
                    IconButton(
                      icon: const Icon(Symbols.add_rounded),
                      tooltip: 'Tambah foto atau video',
                      onPressed: RustBridge.instance.supportsVaultCrypto
                          ? _pickAndImportMedia
                          : null,
                    ),
                    PopupMenuButton<String>(
                      tooltip: 'Pengaturan Brankas',
                      onSelected: (value) async {
                        switch (value) {
                          case 'change_pin':
                            await showChangeVaultPinSheet(
                              context,
                              store: store,
                            );
                          case 'biometric':
                            await _toggleBiometric(store);
                          case 'lock':
                            store.lock();
                        }
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem(
                          value: 'change_pin',
                          child: Text('Ganti PIN'),
                        ),
                        if (store.biometricAvailable || store.biometricEnabled)
                          CheckedPopupMenuItem(
                            value: 'biometric',
                            checked: store.biometricEnabled,
                            child: const Text('Buka dengan biometrik'),
                          ),
                        const PopupMenuDivider(),
                        const PopupMenuItem(
                          value: 'lock',
                          child: Text('Kunci sekarang'),
                        ),
                      ],
                    ),
                  ],
          ),
          body: Stack(
            children: [
              if (items.isEmpty)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Symbols.lock_rounded,
                          size: 56,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: AppSpacing.md),
                        Text(
                          'Brankas masih kosong',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          'Foto dan video yang dipindah ke sini akan dienkripsi '
                          'dan tidak tampil di galeri publik.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.lg),
                        FilledButton.tonalIcon(
                          onPressed: RustBridge.instance.supportsVaultCrypto
                              ? _pickAndImportMedia
                              : null,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          icon: const Icon(Symbols.add_rounded),
                          label: const Text('Tambah foto/video'),
                        ),
                      ],
                    ),
                  ),
                )
              else
                GridView.builder(
                  padding: const EdgeInsets.all(2),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 2,
                    mainAxisSpacing: 2,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final selected = _selectedIds.contains(item.id);
                    return _VaultGridTile(
                      key: ValueKey(item.id),
                      store: store,
                      item: item,
                      selected: selected,
                      onTap: () {
                        if (_selecting) {
                          _toggleSelect(item.id);
                        } else {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => VaultViewerPage(item: item),
                            ),
                          );
                        }
                      },
                      onLongPress: () => _toggleSelect(item.id),
                    );
                  },
                ),
              if (_busy)
                const Positioned.fill(
                  child: ColoredBox(
                    color: Color(0x55000000),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _VaultGridTile extends StatefulWidget {
  const _VaultGridTile({
    super.key,
    required this.store,
    required this.item,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
  });

  final VaultStore store;
  final VaultItem item;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  State<_VaultGridTile> createState() => _VaultGridTileState();
}

class _VaultGridTileState extends State<_VaultGridTile> {
  Future<dynamic>? _thumbFuture;

  @override
  void initState() {
    super.initState();
    _thumbFuture = widget.store.loadThumbnailBytes(widget.item);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(AppRadius.xs),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Stack(
          fit: StackFit.expand,
          children: [
            FutureBuilder<dynamic>(
              future: _thumbFuture,
              builder: (context, snapshot) {
                final data = snapshot.data;
                if (data != null) {
                  return Image.memory(
                    data,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: 360,
                  );
                }
                return Center(
                  child: Icon(
                    widget.item.isVideo
                        ? Symbols.movie_rounded
                        : Symbols.image_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                );
              },
            ),
            if (widget.item.isVideo)
              Positioned(
                right: 4,
                bottom: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Symbols.play_arrow_rounded,
                        size: 13,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        _formatDurationMs(widget.item.durationMs),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (widget.selected)
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.30),
                    border: Border.all(color: scheme.primary, width: 3),
                  ),
                  child: Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        Symbols.check_circle_rounded,
                        fill: 1,
                        color: scheme.primary,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _formatDurationMs(int ms) {
  final totalSec = (ms / 1000).round();
  final m = totalSec ~/ 60;
  final s = totalSec % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}
