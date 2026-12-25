import 'dart:async';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../data/gallery_controller_scope.dart';
import '../../data/rust_bridge.dart';
import '../trash/trash_flow.dart';
import 'vault_pin_sheets.dart';
import 'vault_scope.dart';

/// Alur lengkap **"Pindahkan ke Brankas"** dari viewer preview foto/video
/// maupun Mode Pilih Banyak.
///
/// Mengembalikan `true` bila minimal 1 item berhasil dienkripsi dan dipindah.
Future<bool> moveAssetsToVaultFlow(
  BuildContext context, {
  required List<String> assetIds,
}) async {
  if (assetIds.isEmpty) return false;
  final messenger = ScaffoldMessenger.of(context);

  if (!RustBridge.instance.supportsVaultCrypto) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text(
            'Mesin enkripsi Brankas belum tersedia di perangkat ini',
          ),
        ),
      );
    return false;
  }

  final store = VaultScope.of(context);
  final trash = TrashScope.of(context);
  final gallery = GalleryControllerScope.maybeOf(context);
  if (!store.isLoaded) await store.load();
  if (!context.mounted) return false;

  final wasLocked = !store.isUnlocked;
  if (!store.isConfigured) {
    final setupOk = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: VaultPinSetupView(
          store: store,
          onCompleted: () => Navigator.of(dialogContext).pop(true),
        ),
      ),
    );
    if (setupOk != true || !context.mounted) return false;
  } else if (wasLocked) {
    final unlocked = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: VaultUnlockView(
          store: store,
          onUnlocked: () => Navigator.of(dialogContext).pop(true),
        ),
      ),
    );
    if (unlocked != true || !context.mounted) return false;
  }

  try {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          assetIds.length == 1
              ? 'Pindahkan ke Brankas?'
              : 'Pindahkan ${assetIds.length} item ke Brankas?',
        ),
        content: const Text(
          'File akan dienkripsi (ChaCha20-Poly1305) di penyimpanan privat '
          'aplikasi lalu disembunyikan dari galeri publik.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Pindahkan'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return false;

    final assets = await Future.wait(assetIds.map(AssetEntity.fromId));
    final valid = [for (final a in assets) ?a];
    if (valid.isEmpty || !context.mounted) return false;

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
                    const SizedBox(height: 8),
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
    if (!cancelled && context.mounted) {
      navigator.pop();
    }

    if (result.moved > 0) {
      gallery?.refreshNow();
      return true;
    }
    if (result.error != null) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(result.error!)));
    }
    return false;
  } finally {
    if (wasLocked) store.lock();
  }
}
