import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/tag_store.dart';

/// Menyediakan [TagStore] untuk seluruh aplikasi (dipasang di atas
/// `MaterialApp`, jadi juga terjangkau dari route viewer dan bottom sheet).
///
/// Tidak mendaftarkan dependensi rebuild: widget yang menampilkan tag
/// mendengarkan store sendiri (`ListenableBuilder`), jadi perubahan tag hanya
/// membangun ulang widget kecil itu.
class TagScope extends InheritedWidget {
  const TagScope({super.key, required this.store, required super.child});

  final TagStore store;

  static TagStore of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<TagScope>();
    assert(scope != null, 'TagScope tidak ditemukan');
    return scope!.store;
  }

  @override
  bool updateShouldNotify(TagScope oldWidget) => store != oldWidget.store;
}

/// Tombol 🏷 di bar bawah viewer. Terisi (primary) bila item punya tag.
class TagButton extends StatelessWidget {
  const TagButton({super.key, required this.assetId});

  final String assetId;

  @override
  Widget build(BuildContext context) {
    final tags = TagScope.of(context);
    return ListenableBuilder(
      listenable: tags,
      builder: (context, _) {
        final tagged = tags.hasTags(assetId);
        return IconButton(
          tooltip: 'Tag',
          isSelected: tagged,
          icon: Icon(
            Symbols.sell_rounded,
            fill: tagged ? 1 : 0,
            color: tagged ? Theme.of(context).colorScheme.primary : null,
          ),
          onPressed: () => showTagSheet(context, assetIds: [assetId]),
        );
      },
    );
  }
}

/// Buka sheet Tag untuk satu item (viewer) atau banyak item (mode pilih).
///
/// Perubahan langsung diterapkan. Mengembalikan keadaan sebelum sheet dibuka
/// untuk item yang berubah (kosong bila tidak ada perubahan), untuk
/// "Urungkan" pada aksi massal.
Future<Map<String, Set<String>>> showTagSheet(
  BuildContext context, {
  required List<String> assetIds,
}) async {
  final tags = TagScope.of(context);
  final before = tags.snapshot(assetIds);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _TagSheet(tags: tags, assetIds: assetIds),
  );
  return {
    for (final e in before.entries)
      if (!_sameSet(e.value, tags.tagsOf(e.key))) e.key: e.value,
  };
}

bool _sameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);

class _TagSheet extends StatefulWidget {
  const _TagSheet({required this.tags, required this.assetIds});

  final TagStore tags;
  final List<String> assetIds;

  @override
  State<_TagSheet> createState() => _TagSheetState();
}

class _TagSheetState extends State<_TagSheet> {
  final _input = TextEditingController();
  final _focus = FocusNode();

  TagStore get _tags => widget.tags;
  bool get _bulk => widget.assetIds.length > 1;

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Tag pada item terpilih → jumlah item yang memakainya.
  Map<String, int> _applied() {
    final counts = <String, int>{};
    for (final id in widget.assetIds) {
      for (final t in _tags.tagsOf(id)) {
        counts[t] = (counts[t] ?? 0) + 1;
      }
    }
    return counts;
  }

  void _add(String raw) {
    final name = TagStore.normalize(raw);
    if (name.isEmpty) return;
    HapticFeedback.selectionClick();
    _tags.setMany(widget.assetIds, name, true);
    _input.clear();
  }

  void _remove(String name) {
    HapticFeedback.selectionClick();
    _tags.setMany(widget.assetIds, name, false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final total = widget.assetIds.length;

    return Padding(
      // Sheet naik mengikuti keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListenableBuilder(
        listenable: _tags,
        builder: (context, _) {
          final applied = _applied();
          final onAll = {
            for (final e in applied.entries)
              if (e.value == total) e.key,
          };
          final appliedSorted = applied.keys.toList()..sort();

          final typed = _input.text;
          final normalized = TagStore.normalize(typed);
          final suggestions = typed.trim().isEmpty
              ? const <String>[]
              : _tags.suggest(typed, exclude: onAll);
          final canCreate =
              normalized.isNotEmpty &&
              !onAll.contains(normalized) &&
              !suggestions.contains(normalized);
          final frequent = _tags.byUsage
              .where((t) => !onAll.contains(t))
              .take(10)
              .toList();

          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.xl,
              0,
              AppSpacing.xl,
              AppSpacing.xl,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Tag', style: theme.textTheme.titleLarge),
                if (_bulk)
                  Text(
                    '$total item dipilih',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(height: AppSpacing.md),
                if (appliedSorted.isEmpty)
                  Text(
                    _bulk ? 'Item terpilih belum punya tag' : 'Belum ada tag',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                else
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      for (final t in appliedSorted)
                        _AppliedChip(
                          name: t,
                          // Massal: tag yang baru dipakai sebagian item;
                          // ketuk = pasang ke semua.
                          partial: onAll.contains(t)
                              ? null
                              : '${applied[t]}/$total',
                          onAddAll: () => _add(t),
                          onDelete: () => _remove(t),
                        ),
                    ],
                  ),
                const SizedBox(height: AppSpacing.lg),
                TextField(
                  controller: _input,
                  focusNode: _focus,
                  autofocus: !_bulk && appliedSorted.isEmpty,
                  textInputAction: TextInputAction.done,
                  // Nama mentah bisa sedikit lebih panjang (spasi ganda,
                  // tanda baca) sebelum dinormalisasi ke maks 25.
                  inputFormatters: [LengthLimitingTextInputFormatter(40)],
                  decoration: InputDecoration(
                    hintText: 'Tambah tag',
                    prefixIcon: const Icon(Symbols.tag_rounded),
                    helperText: normalized.isNotEmpty && normalized != typed
                        ? 'Disimpan sebagai #$normalized'
                        : 'Huruf kecil, angka, dan _ (maks ${TagStore.maxLength})',
                    suffixIcon: normalized.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Tambahkan #$normalized',
                            icon: const Icon(Symbols.add_rounded),
                            onPressed: () => _add(typed),
                          ),
                  ),
                  onSubmitted: (value) {
                    if (TagStore.normalize(value).isEmpty) {
                      Navigator.of(context).pop();
                    } else {
                      _add(value);
                      // Keyboard tetap terbuka untuk tag berikutnya.
                      _focus.requestFocus();
                    }
                  },
                ),
                if (suggestions.isNotEmpty || canCreate) ...[
                  const SizedBox(height: AppSpacing.md),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      if (canCreate)
                        ActionChip(
                          avatar: const Icon(Symbols.add_rounded),
                          label: Text('Buat #$normalized'),
                          onPressed: () => _add(normalized),
                        ),
                      for (final t in suggestions)
                        _SuggestionChip(
                          name: t,
                          count: _tags.countOf(t),
                          onPressed: () => _add(t),
                        ),
                    ],
                  ),
                ] else if (frequent.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    'Sering dipakai',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      for (final t in frequent)
                        _SuggestionChip(
                          name: t,
                          count: _tags.countOf(t),
                          onPressed: () => _add(t),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _AppliedChip extends StatelessWidget {
  const _AppliedChip({
    required this.name,
    required this.partial,
    required this.onAddAll,
    required this.onDelete,
  });

  final String name;

  /// "2/5" bila hanya sebagian item terpilih yang memakai tag ini.
  final String? partial;
  final VoidCallback onAddAll;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final partial = this.partial;
    return InputChip(
      label: Text(partial == null ? '#$name' : '#$name · $partial'),
      selected: partial == null,
      showCheckmark: false,
      tooltip: partial == null ? null : 'Pasang ke semua item terpilih',
      onPressed: partial == null ? null : onAddAll,
      onDeleted: onDelete,
      deleteButtonTooltipMessage: 'Hapus #$name',
    );
  }
}

class _SuggestionChip extends StatelessWidget {
  const _SuggestionChip({
    required this.name,
    required this.count,
    required this.onPressed,
  });

  final String name;
  final int count;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      label: Text('#$name  $count'),
      tooltip: 'Tambahkan #$name',
      onPressed: onPressed,
    );
  }
}
