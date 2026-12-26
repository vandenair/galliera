import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/marathon_prefs_store.dart';
import '../../player/intro_skip_helper.dart';

/// Preset cepat durasi intro (ms).
const List<({int ms, String label})> kIntroDurationPresets = [
  (ms: 45000, label: '0:45'),
  (ms: 60000, label: '1:00'),
  (ms: 90000, label: '1:30'),
  (ms: 120000, label: '2:00'),
];

/// Pilihan bahasa cepat untuk Audio/Subtitle album maraton.
const List<({String? value, String label})> kAudioLangOptions = [
  (value: null, label: 'Bawaan video'),
  (value: 'id', label: 'Indonesia'),
  (value: 'en', label: 'English'),
  (value: 'ja', label: 'Jepang'),
  (value: 'ko', label: 'Korea'),
  (value: 'zh', label: 'Mandarin'),
];

const List<({String? value, String label})> kSubLangOptions = [
  (value: null, label: 'Bawaan video'),
  (value: AlbumMarathonPrefs.subOffValue, label: 'Mati'),
  (value: 'id', label: 'Indonesia'),
  (value: 'en', label: 'English'),
  (value: 'ja', label: 'Jepang'),
  (value: 'ko', label: 'Korea'),
  (value: 'zh', label: 'Mandarin'),
];

/// Membuka *Modal Bottom Sheet* MD3 **Pengaturan Maraton** (`F11b-lib`) untuk
/// album [albumKey]. Perubahan langsung disimpan ke [store].
Future<void> showMarathonPrefsSheet(
  BuildContext context, {
  required String albumKey,
  required String albumName,
  required MarathonPrefsStore store,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _MarathonPrefsSheet(
      albumKey: albumKey,
      albumName: albumName,
      store: store,
    ),
  );
}

class _MarathonPrefsSheet extends StatefulWidget {
  const _MarathonPrefsSheet({
    required this.albumKey,
    required this.albumName,
    required this.store,
  });

  final String albumKey;
  final String albumName;
  final MarathonPrefsStore store;

  @override
  State<_MarathonPrefsSheet> createState() => _MarathonPrefsSheetState();
}

class _MarathonPrefsSheetState extends State<_MarathonPrefsSheet> {
  late AlbumMarathonPrefs _prefs = widget.store.prefsOf(widget.albumKey);

  void _update(AlbumMarathonPrefs next) {
    setState(() => _prefs = next);
    widget.store.save(next);
  }

  Future<void> _pickCustomDuration() async {
    final initialSec = (_prefs.introDurationMs / 1000).round();
    final ctrl = TextEditingController(text: '$initialSec');
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Durasi intro kustom'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Durasi (detik)',
            helperText: 'Rentang 5–600 detik (contoh: 85)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              final sec = int.tryParse(ctrl.text.trim());
              if (sec == null) return;
              final clamped = sec.clamp(5, 600);
              Navigator.of(ctx).pop(clamped * 1000);
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (result != null && mounted) {
      _update(_prefs.copyWith(introDurationMs: result));
    }
  }

  Future<void> _pickCustomLanguage({required bool isSubtitle}) async {
    final current = isSubtitle
        ? _prefs.preferredSubLang
        : _prefs.preferredAudioLang;
    final ctrl = TextEditingController(
      text: current == AlbumMarathonPrefs.subOffValue ? '' : (current ?? ''),
    );
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isSubtitle ? 'Kode bahasa subtitle' : 'Kode bahasa audio'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Kode atau nama bahasa',
            helperText: 'Contoh: id, en, ja, jpn, fr, Spanyol',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Terapkan'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (result == null || !mounted) return;
    if (isSubtitle) {
      _update(
        result.isEmpty
            ? _prefs.copyWith(clearSubLang: true)
            : _prefs.copyWith(preferredSubLang: result),
      );
    } else {
      _update(
        result.isEmpty
            ? _prefs.copyWith(clearAudioLang: true)
            : _prefs.copyWith(preferredAudioLang: result),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final maxH = MediaQuery.sizeOf(context).height * 0.88;
    final isPresetDuration = kIntroDurationPresets.any(
      (p) => p.ms == _prefs.introDurationMs,
    );

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: AppSpacing.md),
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.sm,
              AppSpacing.sm,
              AppSpacing.xs,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Pengaturan Maraton',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                      Text(
                        widget.albumName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Tutup',
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Symbols.close_rounded),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xs,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(AppRadius.lg),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        SwitchListTile(
                          title: const Text('Aktifkan Lewati Intro'),
                          subtitle: const Text(
                            'Tampilkan tombol loncat relatif (+durasi) di 5 menit awal bila tanpa chapter.',
                          ),
                          value: _prefs.introSkipEnabled,
                          onChanged: (v) =>
                              _update(_prefs.copyWith(introSkipEnabled: v)),
                        ),
                        const Divider(height: 1),
                        SwitchListTile(
                          title: const Text('Deteksi otomatis Chapter MKV'),
                          subtitle: const Text(
                            'Prioritaskan chapter OP/Intro bawaan; fallback ke loncat relatif bila tidak ada chapter.',
                          ),
                          value: _prefs.useMkvChapters,
                          onChanged: (v) =>
                              _update(_prefs.copyWith(useMkvChapters: v)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'Durasi fallback Lewati Intro',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: [
                      for (final preset in kIntroDurationPresets)
                        ChoiceChip(
                          label: Text(
                            preset.ms == 90000
                                ? '${preset.label} (Anime)'
                                : preset.label,
                          ),
                          selected: _prefs.introDurationMs == preset.ms,
                          onSelected: (_) => _update(
                            _prefs.copyWith(introDurationMs: preset.ms),
                          ),
                        ),
                      ActionChip(
                        avatar: const Icon(Symbols.edit_rounded, size: 16),
                        label: Text(
                          isPresetDuration
                              ? 'Kustom'
                              : 'Kustom (${formatIntroDuration(_prefs.introDurationMs)})',
                        ),
                        onPressed: _pickCustomDuration,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    'Bahasa Audio bawaan',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  _LanguageChipRow(
                    options: kAudioLangOptions,
                    selectedValue: _prefs.preferredAudioLang,
                    onSelect: (val) => _update(
                      val == null
                          ? _prefs.copyWith(clearAudioLang: true)
                          : _prefs.copyWith(preferredAudioLang: val),
                    ),
                    onCustom: () => _pickCustomLanguage(isSubtitle: false),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    'Bahasa Subtitle bawaan',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  _LanguageChipRow(
                    options: kSubLangOptions,
                    selectedValue: _prefs.preferredSubLang,
                    onSelect: (val) => _update(
                      val == null
                          ? _prefs.copyWith(clearSubLang: true)
                          : _prefs.copyWith(preferredSubLang: val),
                    ),
                    onCustom: () => _pickCustomLanguage(isSubtitle: true),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LanguageChipRow extends StatelessWidget {
  const _LanguageChipRow({
    required this.options,
    required this.selectedValue,
    required this.onSelect,
    required this.onCustom,
  });

  final List<({String? value, String label})> options;
  final String? selectedValue;
  final ValueChanged<String?> onSelect;
  final VoidCallback onCustom;

  @override
  Widget build(BuildContext context) {
    final matchesPreset = options.any((o) => o.value == selectedValue);
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        for (final opt in options)
          ChoiceChip(
            label: Text(opt.label),
            selected: selectedValue == opt.value,
            onSelected: (_) => onSelect(opt.value),
          ),
        ActionChip(
          avatar: const Icon(Symbols.translate_rounded, size: 16),
          label: Text(
            matchesPreset || selectedValue == null
                ? 'Lainnya'
                : selectedValue!.toUpperCase(),
          ),
          onPressed: onCustom,
        ),
      ],
    );
  }
}
