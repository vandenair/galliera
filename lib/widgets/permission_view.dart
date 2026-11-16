import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../core/theme/app_theme.dart';

/// Layar izin galeri (status `denied` / akses terbatas).
///
/// Dua aksi: "Izinkan" (dialog sistem) dan "Buka Pengaturan". Setelah
/// ditolak permanen Android tidak menampilkan dialog lagi, dan aplikasi tidak
/// bisa membedakannya dengan andal, jadi jalan ke Pengaturan selalu ada.
/// Kembali dari Pengaturan → izin dicek ulang otomatis
/// (`GalleryController.refreshOnResume`).
class PermissionView extends StatelessWidget {
  const PermissionView({
    super.key,
    required this.onRequest,
    required this.onOpenSettings,
    this.onManageLimited,
    this.limited = false,
  });

  final VoidCallback onRequest;
  final VoidCallback onOpenSettings;
  final VoidCallback? onManageLimited;
  final bool limited;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Symbols.photo_library_rounded,
              size: 64,
              color: scheme.primary,
            ),
            const SizedBox(height: AppSpacing.xl),
            Text(
              limited ? 'Akses galeri terbatas' : 'Izinkan akses galeri',
              style: theme.textTheme.titleLarge,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              limited
                  ? 'Pilih lebih banyak foto dan video agar Galliera bisa '
                        'menampilkan galerimu dengan lengkap.'
                  : 'Galliera perlu izin foto dan video untuk menampilkan '
                        'galerimu. Semua tetap di perangkat ini.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.xl),
            FilledButton(
              onPressed: limited ? (onManageLimited ?? onRequest) : onRequest,
              child: Text(limited ? 'Kelola item' : 'Izinkan'),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextButton(
              onPressed: onOpenSettings,
              child: const Text('Buka Pengaturan'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Status kosong / gagal: ikon + pesan + satu aksi lanjut (opsional).
class EmptyGalleryView extends StatelessWidget {
  const EmptyGalleryView({
    super.key,
    required this.message,
    this.icon,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final IconData? icon;

  /// Aksi lanjut, mis. "Coba lagi", "Lihat semua", "Hapus pencarian".
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final label = actionLabel;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 48, color: scheme.onSurfaceVariant),
              const SizedBox(height: AppSpacing.lg),
            ],
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (label != null && onAction != null) ...[
              const SizedBox(height: AppSpacing.lg),
              FilledButton.tonal(onPressed: onAction, child: Text(label)),
            ],
          ],
        ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
