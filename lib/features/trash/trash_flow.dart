import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/media_trash.dart';

/// Menyediakan [TrashStore] untuk seluruh aplikasi (di atas `MaterialApp`,
/// seperti `TagScope`), jadi terjangkau dari route viewer.
class TrashScope extends InheritedWidget {
  const TrashScope({super.key, required this.store, required super.child});

  final TrashStore store;

  static TrashStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TrashScope>()?.store;

  static TrashStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'TrashScope tidak ditemukan');
    return store!;
  }

  @override
  bool updateShouldNotify(TrashScope oldWidget) => store != oldWidget.store;
}

/// Dialog konfirmasi; true = disetujui.
Future<bool> showTrashConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message),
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
          child: Text(action),
        ),
      ],
    ),
  );
  return confirmed == true;
}

/// Tawaran izin "Pengelola media": true = Buka Pengaturan, false = Nanti
/// saja, null = ditutup tanpa memilih.
Future<bool?> showManageMediaOffer(BuildContext context) {
  return showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Hapus tanpa dialog sistem?'),
      content: const Text(
        'Izinkan Galliera sebagai "Pengelola media" di Pengaturan. Memindahkan '
        'ke Sampah dan memulihkan jadi langsung, tanpa dialog Android tiap '
        'kali. Bisa diatur lagi dari halaman Sampah.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Nanti saja'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Buka Pengaturan'),
        ),
      ],
    ),
  );
}

/// Buka layar izin "Pengelola media", tunggu pengguna kembali ke aplikasi,
/// lalu cek ulang izinnya.
Future<TrashSupport> requestManageMedia(TrashStore store) async {
  final resumed = Completer<void>();
  final listener = AppLifecycleListener(
    onResume: () {
      if (!resumed.isCompleted) resumed.complete();
    },
  );
  try {
    if (await MediaTrash.openManageMediaSettings()) await resumed.future;
  } finally {
    listener.dispose();
  }
  return store.loadSupport(refresh: true);
}

void _showError(ScaffoldMessengerState messenger, String message) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// Hapus [ids] dari galeri (tombol Hapus viewer & toolbar mode pilih).
///
/// - Android 11+: pindah ke Sampah sistem (30 hari) + snackbar "Urungkan".
///   Tawaran izin "Pengelola media" muncul sekali. Dengan izin itu Galliera
///   menampilkan konfirmasinya sendiri (sistem tidak bertanya lagi); tanpa
///   izin, dialog sistem yang menjadi konfirmasi.
/// - Android ≤ 10: hapus permanen setelah konfirmasi, tanpa Urungkan.
///
/// Mengembalikan true bila item sudah hilang dari galeri. [onUndone]
/// dipanggil setelah "Urungkan" berhasil. [snackBarMargin] untuk halaman
/// yang punya bar bawah sendiri (viewer).
Future<bool> deleteAssets(
  BuildContext context,
  List<String> ids, {
  VoidCallback? onUndone,
  EdgeInsetsGeometry? snackBarMargin,
}) async {
  if (ids.isEmpty) return false;
  final store = TrashScope.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final n = ids.length;
  var support = await store.loadSupport(refresh: true);
  if (!context.mounted) return false;

  if (!support.trash) {
    final ok = await showTrashConfirm(
      context,
      title: n == 1 ? 'Hapus item ini?' : 'Hapus $n item?',
      message: 'Dihapus permanen dari HP dan tidak bisa dipulihkan.',
      action: 'Hapus',
    );
    if (!ok) return false;
    final result = await store.deletePermanently(ids);
    if (result == TrashResult.failed || result == TrashResult.notFound) {
      _showError(messenger, 'Item tidak bisa dihapus');
    }
    if (result.success) HapticFeedback.lightImpact();
    return result.success;
  }

  if (support.manageMediaSupported &&
      !support.canManageMedia &&
      !await TrashPrefs.offered()) {
    if (!context.mounted) return false;
    final open = await showManageMediaOffer(context);
    if (open == null) return false;
    await TrashPrefs.markOffered();
    if (open) support = await requestManageMedia(store);
  }

  if (support.canManageMedia) {
    if (!context.mounted) return false;
    final ok = await showTrashConfirm(
      context,
      title: n == 1 ? 'Pindahkan ke Sampah?' : 'Pindahkan $n item ke Sampah?',
      message: 'Item di Sampah dihapus permanen setelah 30 hari.',
      action: 'Pindahkan',
    );
    if (!ok) return false;
  }

  final result = await store.moveToTrash(ids);
  switch (result) {
    case TrashResult.ok || TrashResult.partial:
      HapticFeedback.lightImpact();
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('$n item dipindah ke Sampah'),
            duration: const Duration(seconds: 5),
            persist: false,
            margin: snackBarMargin,
            action: SnackBarAction(
              label: 'Urungkan',
              onPressed: () async {
                final undone = await store.restore(ids);
                if (undone.success) {
                  onUndone?.call();
                } else if (undone != TrashResult.denied) {
                  _showError(messenger, 'Item tidak bisa dikembalikan');
                }
              },
            ),
          ),
        );
      return true;
    case TrashResult.denied:
      return false;
    case TrashResult.notFound || TrashResult.failed:
      _showError(messenger, 'Item tidak bisa dipindah ke Sampah');
      return false;
  }
}
