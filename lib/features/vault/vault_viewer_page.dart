import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/gallery_controller_scope.dart';
import '../../data/media_kit_init.dart';
import '../../data/rust_bridge.dart';
import '../../data/vault_security_channel.dart';
import '../../data/vault_store.dart';
import 'vault_scope.dart';

/// Preview/pemutar aman untuk isi **Brankas Pribadi** (`FLAG_SECURE` aktif).
///
/// File sementara di `<cache>/vault_tmp/` selalu dihapus segera saat halaman
/// ditutup (`dispose`) maupun saat Brankas dikunci otomatis.
class VaultViewerPage extends StatefulWidget {
  const VaultViewerPage({super.key, required this.item});

  final VaultItem item;

  @override
  State<VaultViewerPage> createState() => _VaultViewerPageState();
}

class _VaultViewerPageState extends State<VaultViewerPage> {
  String? _tempPath;
  double _progress = 0.0;
  bool _loading = true;
  bool _failed = false;
  bool _restoring = false;
  int _activeJobId = 0;

  Player? _player;
  VideoController? _videoController;

  @override
  void initState() {
    super.initState();
    unawaited(VaultSecurityChannel.pushSecureScreen());
    unawaited(_decryptAndOpen());
  }

  @override
  void dispose() {
    if (_activeJobId > 0) {
      RustBridge.instance.cancelVaultJob(_activeJobId);
      _activeJobId = 0;
    }
    _player?.dispose();
    final path = _tempPath;
    if (path != null) {
      unawaited(File(path).delete().catchError((_) => File(path)));
    }
    unawaited(VaultSecurityChannel.popSecureScreen());
    super.dispose();
  }

  Future<void> _decryptAndOpen() async {
    final store = VaultScope.of(context);
    final jobId = RustBridge.instance.nextVaultJobId();
    _activeJobId = jobId;
    final path = await store.decryptItemToTempFile(
      widget.item,
      jobId: jobId,
      onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      },
    );
    _activeJobId = 0;
    if (!mounted) {
      if (path != null) {
        unawaited(File(path).delete().catchError((_) => File(path)));
      }
      return;
    }
    if (path == null) {
      setState(() {
        _loading = false;
        _failed = true;
      });
      return;
    }

    _tempPath = path;
    if (widget.item.isVideo) {
      ensureMediaKitInitialized();
      if (!mounted) return;
      final player = Player();
      final controller = VideoController(player);
      _player = player;
      _videoController = controller;
      await player.open(Media(path), play: true);
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _progress = 1.0;
    });
  }

  Future<void> _restoreItem() async {
    if (_restoring) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Keluarkan dari Brankas?'),
        content: Text(
          '"${widget.item.originalFilename}" akan didekripsi dan dikembalikan '
          'ke galeri publik.',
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

    final store = VaultScope.of(context);
    final gallery = GalleryControllerScope.maybeOf(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _restoring = true);
    final ok = await store.restoreFromVault(widget.item);
    if (!mounted) return;
    setState(() => _restoring = false);
    if (ok) {
      gallery?.refreshNow();
      Navigator.of(context).pop();
    } else {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Gagal mengeluarkan item dari Brankas')),
        );
    }
  }

  Future<void> _deleteItem() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Hapus permanen?'),
        content: Text(
          '"${widget.item.originalFilename}" akan dihapus permanen dari Brankas '
          'dan tidak dapat dipulihkan.',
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
    final store = VaultScope.of(context);
    await store.deleteFromVaultPermanently([widget.item]);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final path = _tempPath;
    final videoController = _videoController;

    return Theme(
      data: AppTheme.dark(),
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black.withValues(alpha: 0.7),
          foregroundColor: Colors.white,
          title: Text(
            widget.item.originalFilename,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(
              icon: _restoring
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Symbols.lock_open_rounded),
              tooltip: 'Keluarkan dari Brankas',
              onPressed: _restoring ? null : _restoreItem,
            ),
            IconButton(
              icon: const Icon(Symbols.delete_forever_rounded),
              tooltip: 'Hapus permanen',
              onPressed: _restoring ? null : _deleteItem,
            ),
          ],
        ),
        body: _loading
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.xl),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 200,
                        child: LinearProgressIndicator(
                          value: _progress > 0 ? _progress : null,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        widget.item.isVideo
                            ? 'Mendekripsi video… ${(_progress * 100).round()}%'
                            : 'Mendekripsi foto…',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                      OutlinedButton(
                        onPressed: () {
                          if (_activeJobId > 0) {
                            RustBridge.instance.cancelVaultJob(_activeJobId);
                          }
                          Navigator.of(context).pop();
                        },
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        child: const Text('Batal'),
                      ),
                    ],
                  ),
                ),
              )
            : _failed || path == null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Symbols.broken_image_rounded,
                      color: Colors.white54,
                      size: 48,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    const Text(
                      'File tidak bisa dibuka',
                      style: TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    FilledButton.tonal(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Kembali'),
                    ),
                  ],
                ),
              )
            : widget.item.isVideo && videoController != null
            ? Center(
                child: Video(
                  controller: videoController,
                  controls: AdaptiveVideoControls,
                ),
              )
            : InteractiveViewer(
                maxScale: 4.0,
                child: Center(
                  child: Image.file(
                    File(path),
                    fit: BoxFit.contain,
                    cacheWidth: 1600,
                    errorBuilder: (_, _, _) => const Icon(
                      Symbols.broken_image_rounded,
                      color: Colors.white54,
                      size: 48,
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}
