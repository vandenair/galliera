import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/color_preset_store.dart';
import '../../editor/color_filters.dart';
import '../../editor/photo_edit_state.dart';

/// Panel overlay gelap non-blokir untuk mengatur filter warna GPU di pemutar
/// video (`F9b-gvf`). Memakai ulang [PhotoFilter.all] (10 preset + intensitas)
/// dan [AdjustTool] (4 slider Atur) dari Editor Foto 5a.
class VideoColorFilterPanel extends StatefulWidget {
  const VideoColorFilterPanel({
    super.key,
    required this.colorEdit,
    required this.safePadding,
    required this.onClose,
  });

  final ValueNotifier<PhotoEdit> colorEdit;
  final EdgeInsets safePadding;
  final VoidCallback onClose;

  @override
  State<VideoColorFilterPanel> createState() => _VideoColorFilterPanelState();
}

enum _FilterTab { preset, adjust }

class _VideoColorFilterPanelState extends State<VideoColorFilterPanel> {
  _FilterTab _tab = _FilterTab.preset;
  AdjustTool _selectedTool = AdjustTool.brightness;

  void _selectPreset(PhotoFilter filter) {
    HapticFeedback.selectionClick();
    final current = widget.colorEdit.value;
    widget.colorEdit.value = filter.isNone
        ? current.withFilter(PhotoFilter.none.id).withIntensity(1)
        : current.withFilter(filter.id);
  }

  void _selectCustomPreset(ColorPreset preset) {
    HapticFeedback.selectionClick();
    widget.colorEdit.value = preset.toPhotoEdit();
  }

  void _resetAll() {
    HapticFeedback.selectionClick();
    widget.colorEdit.value = PhotoEdit.original;
  }

  void _resetActiveTool() {
    final current = widget.colorEdit.value;
    if (current.valueOf(_selectedTool) == 0) return;
    HapticFeedback.selectionClick();
    widget.colorEdit.value = current.withAdjust(_selectedTool, 0);
  }

  String _formatSigned(double value) {
    final rounded = value.round();
    if (rounded > 0) return '+$rounded';
    return '$rounded';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final safe = widget.safePadding;

    // Tangkap sentuhan di latar panel sebagai sibling (bukan pembungkus
    // tombol/slider) agar tap chip/tab instan tanpa jeda disambiguasi
    // double-tap, sementara background tetap memblokir VideoGestureLayer.
    return Container(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.82),
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.lg),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              onDoubleTap: () {},
              onVerticalDragStart: (_) {},
              onVerticalDragUpdate: (_) {},
              onHorizontalDragStart: (_) {},
              onHorizontalDragUpdate: (_) {},
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              12 + safe.left,
              6,
              12 + safe.right,
              8 + safe.bottom,
            ),
            child: ValueListenableBuilder<PhotoEdit>(
              valueListenable: widget.colorEdit,
              builder: (context, edit, _) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(context, edit, primary),
                  const SizedBox(height: 4),
                  if (_tab == _FilterTab.preset)
                    _buildPresetSection(context, edit, primary)
                  else
                    _buildAdjustSection(context, edit, primary),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context, PhotoEdit edit, Color primary) {
    final labelStyle = Theme.of(context).textTheme.labelLarge;
    return Row(
      children: [
        _TabPill(
          label: 'Preset',
          selected: _tab == _FilterTab.preset,
          primary: primary,
          onTap: () => setState(() => _tab = _FilterTab.preset),
        ),
        const SizedBox(width: 6),
        _TabPill(
          label: 'Atur',
          selected: _tab == _FilterTab.adjust,
          primary: primary,
          onTap: () => setState(() => _tab = _FilterTab.adjust),
        ),
        const Spacer(),
        TextButton(
          onPressed: edit.hasColor ? _resetAll : null,
          style: TextButton.styleFrom(
            foregroundColor: Colors.white,
            disabledForegroundColor: Colors.white38,
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            textStyle: labelStyle,
          ),
          child: const Text('Reset'),
        ),
        IconButton(
          tooltip: 'Tutup panel filter',
          icon: const Icon(Symbols.close_rounded, color: Colors.white),
          onPressed: widget.onClose,
        ),
      ],
    );
  }

  Widget _buildPresetSection(
    BuildContext context,
    PhotoEdit edit,
    Color primary,
  ) {
    final labelStyle = Theme.of(context).textTheme.labelMedium;
    final presetStore = ColorPresetScope.maybeOf(context);
    final showIntensity = !edit.filter.isNone;

    Widget buildPresetRow(List<ColorPreset> customPresets) {
      final matchedCustom = customPresets.cast<ColorPreset?>().firstWhere(
        (p) => p!.matches(edit),
        orElse: () => null,
      );
      return SizedBox(
        height: 48,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            if (customPresets.isNotEmpty) ...[
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    'Kustom',
                    style: labelStyle?.copyWith(color: Colors.white54),
                  ),
                ),
              ),
              for (var i = 0; i < customPresets.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                _buildCustomPresetPill(
                  customPresets[i],
                  selected: matchedCustom?.id == customPresets[i].id,
                  primary: primary,
                  labelStyle: labelStyle,
                ),
              ],
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Container(
                    width: 1,
                    height: 22,
                    color: Colors.white24,
                  ),
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    'Bawaan',
                    style: labelStyle?.copyWith(color: Colors.white54),
                  ),
                ),
              ),
            ],
            for (var i = 0; i < PhotoFilter.all.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              _buildBuiltInPresetPill(
                PhotoFilter.all[i],
                selected:
                    matchedCustom == null &&
                    edit.filterId == PhotoFilter.all[i].id,
                primary: primary,
                labelStyle: labelStyle,
              ),
            ],
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (presetStore == null)
          buildPresetRow(const [])
        else
          ListenableBuilder(
            listenable: presetStore,
            builder: (context, _) => buildPresetRow(presetStore.presets),
          ),
        if (showIntensity) ...[
          const SizedBox(height: 2),
          SizedBox(
            height: 48,
            child: Row(
              children: [
                Text(
                  'Intensitas',
                  style: labelStyle?.copyWith(color: Colors.white70),
                ),
                Expanded(
                  child: SliderTheme(
                    data: _sliderTheme(context, primary),
                    child: Slider(
                      value: edit.intensity.clamp(0.0, 1.0),
                      min: 0.0,
                      max: 1.0,
                      onChanged: (value) {
                        widget.colorEdit.value = edit.withIntensity(value);
                      },
                    ),
                  ),
                ),
                SizedBox(
                  width: 44,
                  child: Text(
                    '${(edit.intensity * 100).round()}%',
                    textAlign: TextAlign.end,
                    style: labelStyle?.copyWith(
                      color: Colors.white,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildCustomPresetPill(
    ColorPreset preset, {
    required bool selected,
    required Color primary,
    required TextStyle? labelStyle,
  }) {
    return Center(
      child: Semantics(
        button: true,
        selected: selected,
        label: 'Preset kustom ${preset.name}',
        excludeSemantics: true,
        child: Material(
          color: selected ? primary : Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _selectCustomPreset(preset),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Symbols.bookmark_rounded,
                      size: 16,
                      fill: 1,
                      color: selected ? Colors.white : Colors.white70,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      preset.name,
                      style: labelStyle?.copyWith(
                        color: Colors.white,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBuiltInPresetPill(
    PhotoFilter filter, {
    required bool selected,
    required Color primary,
    required TextStyle? labelStyle,
  }) {
    return Center(
      child: Semantics(
        button: true,
        selected: selected,
        label: 'Filter ${filter.name}',
        excludeSemantics: true,
        child: Material(
          color: selected ? primary : Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(999),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _selectPreset(filter),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Center(
                  child: Text(
                    filter.name,
                    style: labelStyle?.copyWith(
                      color: Colors.white,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAdjustSection(
    BuildContext context,
    PhotoEdit edit,
    Color primary,
  ) {
    final labelStyle = Theme.of(context).textTheme.labelMedium;
    final currentValue = edit.valueOf(_selectedTool);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: AdjustTool.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final tool = AdjustTool.values[index];
              final selected = tool == _selectedTool;
              final modified = edit.valueOf(tool) != 0;
              return Center(
                child: Semantics(
                  button: true,
                  selected: selected,
                  label: modified ? '${tool.label} (diubah)' : tool.label,
                  excludeSemantics: true,
                  child: Material(
                    color: selected
                        ? primary
                        : Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _selectedTool = tool);
                      },
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: 48,
                          minHeight: 48,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                tool.label,
                                style: labelStyle?.copyWith(
                                  color: Colors.white,
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                              ),
                              if (modified && !selected) ...[
                                const SizedBox(width: 6),
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 2),
        SizedBox(
          height: 48,
          child: Row(
            children: [
              Expanded(
                child: SliderTheme(
                  data: _sliderTheme(context, primary),
                  child: Slider(
                    value: currentValue.clamp(-100.0, 100.0),
                    min: -100.0,
                    max: 100.0,
                    onChanged: (value) {
                      final snapped = value.abs() < 2 ? 0.0 : value;
                      widget.colorEdit.value = edit.withAdjust(
                        _selectedTool,
                        snapped,
                      );
                    },
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'Reset ${_selectedTool.label} ke 0',
                child: InkWell(
                  onTap: _resetActiveTool,
                  borderRadius: BorderRadius.circular(999),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          _formatSigned(currentValue),
                          style: labelStyle?.copyWith(
                            color: currentValue == 0
                                ? Colors.white70
                                : Colors.white,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  SliderThemeData _sliderTheme(BuildContext context, Color primary) {
    return SliderTheme.of(context).copyWith(
      activeTrackColor: primary,
      inactiveTrackColor: Colors.white24,
      thumbColor: Colors.white,
      overlayColor: primary.withValues(alpha: 0.24),
      trackHeight: 3,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.label,
    required this.selected,
    required this.primary,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: selected
            ? primary.withValues(alpha: 0.28)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                child: Text(
                  label,
                  style: style?.copyWith(
                    color: selected ? Colors.white : Colors.white70,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
