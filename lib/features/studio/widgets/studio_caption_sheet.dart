import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/theme/app_theme.dart';
import '../../../editor/photo_advanced_models.dart' show kEditorPaletteColors;
import '../../clip/zoomable_timeline.dart' show formatRulerTime;
import '../studio_project_models.dart';

/// Hasil dari lembar edit teks/caption Studio (`F13e-3-tsf`).
sealed class StudioCaptionSheetResult {
  const StudioCaptionSheetResult();
}

class StudioCaptionSave extends StudioCaptionSheetResult {
  const StudioCaptionSave(this.item);

  final StudioCaptionItem item;
}

class StudioCaptionDelete extends StudioCaptionSheetResult {
  const StudioCaptionDelete(this.id);

  final String id;
}

/// Lembar MD3 untuk menambah, mengubah, atau menghapus item teks/caption pada
/// timeline proyek Studio Multi-Klip (`F13e-3-tsf`).
Future<StudioCaptionSheetResult?> showStudioCaptionSheet(
  BuildContext context, {
  required StudioProject project,
  required int playheadMs,
  required String Function() nextId,
  StudioCaptionItem? editing,
}) {
  return showModalBottomSheet<StudioCaptionSheetResult>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => _StudioCaptionSheetBody(
      totalDurationMs: project.totalDurationMs,
      playheadMs: playheadMs,
      nextId: nextId,
      editing: editing,
    ),
  );
}

class _StudioCaptionSheetBody extends StatefulWidget {
  const _StudioCaptionSheetBody({
    required this.totalDurationMs,
    required this.playheadMs,
    required this.nextId,
    required this.editing,
  });

  final int totalDurationMs;
  final int playheadMs;
  final String Function() nextId;
  final StudioCaptionItem? editing;

  @override
  State<_StudioCaptionSheetBody> createState() =>
      _StudioCaptionSheetBodyState();
}

class _StudioCaptionSheetBodyState extends State<_StudioCaptionSheetBody> {
  late final TextEditingController _textCtrl;
  late double _startMs;
  late double _endMs;
  late double _sizeScale;
  late int _colorValue;
  late StudioCaptionBgStyle _bgStyle;

  int get _maxMs =>
      math.max(kStudioMinCaptionDurationMs, widget.totalDurationMs);

  @override
  void initState() {
    super.initState();
    final edit = widget.editing;
    _textCtrl = TextEditingController(text: edit?.text ?? '');
    if (edit != null) {
      final clamped = edit.clampedToProject(widget.totalDurationMs);
      _startMs = clamped.startMs.toDouble();
      _endMs = clamped.endMs.toDouble();
      _sizeScale = clamped.sizeScale;
      _colorValue = clamped.colorValue;
      _bgStyle = clamped.bgStyle;
    } else {
      final total = widget.totalDurationMs;
      final minLen = math.min(kStudioMinCaptionDurationMs, total);
      final rawStart = widget.playheadMs.clamp(0, math.max(0, total - minLen));
      final rawEnd = math.min(
        total,
        rawStart + kStudioDefaultCaptionDurationMs,
      );
      _startMs = rawStart.toDouble();
      _endMs = math.max(rawStart + minLen, rawEnd).toDouble();
      _sizeScale = 1.0;
      _colorValue = 0xFFFFFFFF;
      _bgStyle = StudioCaptionBgStyle.darkPill;
    }
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  void _onSave() {
    final text = _textCtrl.text.trim();
    if (text.isEmpty) return;
    final base = widget.editing;
    final item = StudioCaptionItem(
      id: base?.id ?? widget.nextId(),
      text: text,
      startMs: _startMs.round(),
      endMs: _endMs.round(),
      x: base?.x ?? 0.5,
      y: base?.y ?? 0.82,
      sizeScale: _sizeScale,
      colorValue: _colorValue,
      bgStyle: _bgStyle,
    ).clampedToProject(widget.totalDurationMs);
    Navigator.pop(context, StudioCaptionSave(item));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final maxMsDouble = _maxMs.toDouble();
    final safeStart = _startMs.clamp(0.0, maxMsDouble);
    final safeEnd = _endMs.clamp(safeStart, maxMsDouble);
    final canSlideRange = widget.totalDurationMs > kStudioMinCaptionDurationMs;
    final hasText = _textCtrl.text.trim().isNotEmpty;

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.editing == null ? 'Tambah teks' : 'Edit teks',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _textCtrl,
            autofocus: widget.editing == null,
            minLines: 2,
            maxLines: 3,
            maxLength: 180,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Teks / caption',
              hintText: 'Tulis caption (mendukung beberapa baris)…',
              border: OutlineInputBorder(),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Text('Waktu tampil', style: theme.textTheme.labelLarge),
              const Spacer(),
              Text(
                '${formatRulerTime(safeStart.round())} – ${formatRulerTime(safeEnd.round())}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          RangeSlider(
            values: RangeValues(safeStart, safeEnd),
            min: 0,
            max: maxMsDouble,
            onChanged: canSlideRange
                ? (range) {
                    final minLen = kStudioMinCaptionDurationMs.toDouble();
                    var nextStart = range.start;
                    var nextEnd = range.end;
                    if (nextEnd - nextStart < minLen) {
                      if ((nextStart - _startMs).abs() >
                          (nextEnd - _endMs).abs()) {
                        nextStart = math.max(0.0, nextEnd - minLen);
                      } else {
                        nextEnd = math.min(maxMsDouble, nextStart + minLen);
                      }
                    }
                    setState(() {
                      _startMs = nextStart;
                      _endMs = nextEnd;
                    });
                  }
                : null,
          ),
          Row(
            children: [
              Text('Ukuran teks', style: theme.textTheme.labelLarge),
              const Spacer(),
              Text(
                '${_sizeScale.toStringAsFixed(1)}×',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          Slider(
            value: _sizeScale.clamp(
              kStudioMinCaptionScale,
              kStudioMaxCaptionScale,
            ),
            min: kStudioMinCaptionScale,
            max: kStudioMaxCaptionScale,
            divisions: 16,
            label: '${_sizeScale.toStringAsFixed(1)}×',
            onChanged: (v) => setState(() => _sizeScale = v),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text('Warna teks', style: theme.textTheme.labelLarge),
          const SizedBox(height: AppSpacing.xs),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: [
              for (final colorVal in kEditorPaletteColors)
                Semantics(
                  button: true,
                  selected: colorVal == _colorValue,
                  label: _colorName(colorVal),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => setState(() => _colorValue = colorVal),
                    child: SizedBox(
                      width: 48,
                      height: 48,
                      child: Center(
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: Color(colorVal),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: colorVal == _colorValue
                                  ? scheme.primary
                                  : scheme.outline,
                              width: colorVal == _colorValue ? 3 : 1.5,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text('Latar teks', style: theme.textTheme.labelLarge),
          const SizedBox(height: AppSpacing.xs),
          SegmentedButton<StudioCaptionBgStyle>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: StudioCaptionBgStyle.none,
                label: Text('Tanpa'),
              ),
              ButtonSegment(
                value: StudioCaptionBgStyle.darkPill,
                label: Text('Gelap'),
              ),
              ButtonSegment(
                value: StudioCaptionBgStyle.lightPill,
                label: Text('Terang'),
              ),
            ],
            selected: {_bgStyle},
            onSelectionChanged: (s) => setState(() => _bgStyle = s.first),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Tip: seret teks langsung di area pratinjau untuk memindahkan posisinya.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              if (widget.editing != null) ...[
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: scheme.error,
                  ),
                  onPressed: () => Navigator.pop(
                    context,
                    StudioCaptionDelete(widget.editing!.id),
                  ),
                  icon: const Icon(Symbols.delete_rounded, size: 18),
                  label: const Text('Hapus'),
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: hasText ? _onSave : null,
                  child: const Text('Simpan'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  String _colorName(int value) => switch (value) {
    0xFFFFFFFF => 'Warna putih',
    0xFF141414 => 'Warna hitam',
    0xFFFF4D4F => 'Warna merah',
    0xFFFFD60A => 'Warna kuning',
    0xFF34C759 => 'Warna hijau',
    0xFF3B82F6 => 'Warna biru',
    _ => 'Pilih warna',
  };
}
