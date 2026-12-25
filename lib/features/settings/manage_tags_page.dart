import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/tag_store.dart';
import '../tags/tag_sheet.dart';

/// Halaman kelola `#Tag` terpusat (`R7b-lib`): lihat semua tag, ganti nama
/// (otomatis gabung bila nama sudah ada), atau hapus dengan aksi "Urungkan".
class ManageTagsPage extends StatelessWidget {
  const ManageTagsPage({super.key});

  Future<void> _rename(BuildContext context, TagStore tags, String tag) async {
    final messenger = ScaffoldMessenger.of(context);
    final newName = await showDialog<String>(
      context: context,
      builder: (_) => _RenameTagDialog(tags: tags, oldTag: tag),
    );
    if (newName == null || !context.mounted) return;
    final norm = TagStore.normalize(newName);
    if (norm.isEmpty || norm == tag) return;
    final merged = tags.exists(norm);
    final previous = tags.renameTag(tag, norm);
    if (previous.isEmpty) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          persist: false,
          duration: const Duration(seconds: 5),
          content: Text(
            merged ? '#$tag digabung ke #$norm' : '#$tag diganti jadi #$norm',
          ),
          action: SnackBarAction(
            label: 'Urungkan',
            onPressed: () => tags.restore(previous),
          ),
        ),
      );
  }

  Future<void> _delete(BuildContext context, TagStore tags, String tag) async {
    final count = tags.countOf(tag);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Symbols.delete_rounded),
        title: Text('Hapus #$tag?'),
        content: Text(
          'Tag #$tag akan dilepas dari $count item. Foto dan video asli '
          'tidak dihapus.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final previous = tags.deleteTag(tag);
    if (previous.isEmpty) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          persist: false,
          duration: const Duration(seconds: 5),
          content: Text('#$tag dihapus'),
          action: SnackBarAction(
            label: 'Urungkan',
            onPressed: () => tags.restore(previous),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final tags = TagScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Kelola #Tag')),
      body: ListenableBuilder(
        listenable: tags,
        builder: (context, _) {
          final allTags = tags.byUsage;
          if (allTags.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Symbols.sell_rounded,
                      size: 48,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      'Belum ada #Tag',
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Tambahkan tag dari preview foto/video atau mode pilih '
                      'banyak untuk memudahkan pencarian.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.lg,
              AppSpacing.xl,
            ),
            children: [
              Material(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppRadius.lg),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (var i = 0; i < allTags.length; i++) ...[
                      if (i > 0)
                        Divider(
                          height: 1,
                          thickness: 1,
                          indent: AppSpacing.lg,
                          endIndent: AppSpacing.lg,
                          color: scheme.outlineVariant,
                        ),
                      ListTile(
                        leading: const Icon(Symbols.sell_rounded),
                        title: Text('#${allTags[i]}'),
                        subtitle: Text('${tags.countOf(allTags[i])} item'),
                        minTileHeight: 56,
                        trailing: PopupMenuButton<String>(
                          tooltip: 'Opsi #${allTags[i]}',
                          icon: const Icon(Symbols.more_vert_rounded),
                          onSelected: (value) {
                            if (value == 'rename') {
                              _rename(context, tags, allTags[i]);
                            } else if (value == 'delete') {
                              _delete(context, tags, allTags[i]);
                            }
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'rename',
                              child: Row(
                                children: [
                                  Icon(Symbols.edit_rounded),
                                  SizedBox(width: AppSpacing.md),
                                  Text('Ganti nama'),
                                ],
                              ),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Row(
                                children: [
                                  Icon(
                                    Symbols.delete_rounded,
                                    color: scheme.error,
                                  ),
                                  const SizedBox(width: AppSpacing.md),
                                  Text(
                                    'Hapus',
                                    style: TextStyle(color: scheme.error),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _RenameTagDialog extends StatefulWidget {
  const _RenameTagDialog({required this.tags, required this.oldTag});

  final TagStore tags;
  final String oldTag;

  @override
  State<_RenameTagDialog> createState() => _RenameTagDialogState();
}

class _RenameTagDialogState extends State<_RenameTagDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.oldTag,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _validate(String raw) {
    final norm = TagStore.normalize(raw);
    if (norm.isEmpty) return 'Nama tag tidak valid';
    if (norm == widget.oldTag) return 'Masukkan nama yang berbeda';
    return null;
  }

  void _submit() {
    final err = _validate(_controller.text);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.of(context).pop(TagStore.normalize(_controller.text));
  }

  @override
  Widget build(BuildContext context) {
    final norm = TagStore.normalize(_controller.text);
    final willMerge =
        norm.isNotEmpty && norm != widget.oldTag && widget.tags.exists(norm);
    final scheme = Theme.of(context).colorScheme;

    return AlertDialog(
      title: Text('Ganti nama #${widget.oldTag}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            maxLength: TagStore.maxLength,
            decoration: InputDecoration(
              prefixText: '#',
              labelText: 'Nama tag baru',
              errorText: _error,
              helperText: norm.isNotEmpty && norm != _controller.text
                  ? 'Disimpan sebagai #$norm'
                  : null,
            ),
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _submit(),
          ),
          if (willMerge) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              'Tag #$norm sudah ada. Semua item akan digabung ke #$norm.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: scheme.primary),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Simpan')),
      ],
    );
  }
}
