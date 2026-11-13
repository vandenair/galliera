import 'package:flutter/material.dart';

class PermissionView extends StatelessWidget {
  const PermissionView({
    super.key,
    required this.onRequest,
    this.onManageLimited,
    this.limited = false,
  });

  final VoidCallback onRequest;
  final VoidCallback? onManageLimited;
  final bool limited;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.photo_library_outlined, size: 72, color: theme.colorScheme.primary),
            const SizedBox(height: 20),
            Text(
              limited ? 'Akses galeri terbatas' : 'Izinkan akses galeri',
              style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              limited
                  ? 'Pilih lebih banyak foto dan video agar Galliera bisa menampilkan koleksi lengkapmu.'
                  : 'Galliera membutuhkan izin foto dan video untuk menampilkan koleksi seperti Samsung Gallery.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.65),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: limited ? (onManageLimited ?? onRequest) : onRequest,
              child: Text(limited ? 'Kelola item' : 'Izinkan'),
            ),
          ],
        ),
      ),
    );
  }
}

class EmptyGalleryView extends StatelessWidget {
  const EmptyGalleryView({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Text(
        message,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.6),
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
              style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}
