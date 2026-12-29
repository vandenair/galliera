import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/theme/app_theme.dart';
import '../studio_project_models.dart';

@immutable
class StudioTransitionResult {
  const StudioTransitionResult({
    required this.type,
    required this.durationMs,
    this.applyAll = false,
  });

  final StudioTransitionType type;
  final int durationMs;
  final bool applyAll;
}

/// Lembar pengaturan transisi keluar antar klip (`F13e-2-tsf`).
Future<StudioTransitionResult?> showStudioTransitionSheet(
  BuildContext context, {
  required StudioTransitionType initialType,
  required int initialDurationMs,
  required int maxAllowedMs,
  required bool canApplyAll,
}) {
  return showModalBottomSheet<StudioTransitionResult>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => _StudioTransitionSheetBody(
      initialType: initialType,
      initialDurationMs: initialDurationMs,
      maxAllowedMs: maxAllowedMs,
      canApplyAll: canApplyAll,
    ),
  );
}

IconData studioTransitionIcon(StudioTransitionType type) => switch (type) {
  StudioTransitionType.none => Symbols.content_cut_rounded,
  StudioTransitionType.crossfade => Symbols.blur_on_rounded,
  StudioTransitionType.fadeBlack => Symbols.contrast_rounded,
  StudioTransitionType.fadeWhite => Symbols.wb_sunny_rounded,
  StudioTransitionType.slideLeft => Symbols.swipe_left_rounded,
};

class _StudioTransitionSheetBody extends StatefulWidget {
  const _StudioTransitionSheetBody({
    required this.initialType,
    required this.initialDurationMs,
    required this.maxAllowedMs,
    required this.canApplyAll,
  });

  final StudioTransitionType initialType;
  final int initialDurationMs;
  final int maxAllowedMs;
  final bool canApplyAll;

  @override
  State<_StudioTransitionSheetBody> createState() =>
      _StudioTransitionSheetBodyState();
}

class _StudioTransitionSheetBodyState
    extends State<_StudioTransitionSheetBody> {
  late StudioTransitionType _type = widget.initialType;
  late double _durationMs =
      (widget.initialDurationMs > 0
              ? widget.initialDurationMs
              : kStudioDefaultTransitionMs)
          .clamp(kStudioMinTransitionMs, kStudioMaxTransitionMs)
          .toDouble();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasEffect = _type != StudioTransitionType.none;
    final clampedPreview = widget.maxAllowedMs > 0 && hasEffect
        ? _durationMs.round().clamp(100, widget.maxAllowedMs)
        : 0;
    final isClamped =
        hasEffect &&
        widget.maxAllowedMs > 0 &&
        clampedPreview < _durationMs.round();
    final tooShort = hasEffect && widget.maxAllowedMs < 100;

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
            'Transisi antar klip',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final t in StudioTransitionType.values)
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.sm),
                    child: Semantics(
                      button: true,
                      selected: t == _type,
                      label: 'Transisi ${t.label}',
                      child: InkWell(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        onTap: () => setState(() => _type = t),
                        child: Container(
                          constraints: const BoxConstraints(
                            minWidth: 88,
                            minHeight: 72,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: AppSpacing.sm,
                          ),
                          decoration: BoxDecoration(
                            color: t == _type
                                ? scheme.primaryContainer
                                : scheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(AppRadius.md),
                            border: Border.all(
                              color: t == _type
                                  ? scheme.primary
                                  : scheme.outlineVariant,
                              width: t == _type ? 2 : 1,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                studioTransitionIcon(t),
                                size: 22,
                                color: t == _type
                                    ? scheme.onPrimaryContainer
                                    : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                t.label,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: t == _type
                                      ? scheme.onPrimaryContainer
                                      : scheme.onSurface,
                                  fontWeight: t == _type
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
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Text(
                'Durasi',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: hasEffect
                      ? scheme.onSurface
                      : scheme.onSurfaceVariant.withValues(alpha: 0.6),
                ),
              ),
              const Spacer(),
              Text(
                hasEffect
                    ? '${(_durationMs / 1000).toStringAsFixed(1)} dtk'
                    : '—',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: hasEffect ? scheme.primary : scheme.onSurfaceVariant,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          Slider(
            value: _durationMs,
            min: kStudioMinTransitionMs.toDouble(),
            max: kStudioMaxTransitionMs.toDouble(),
            divisions: 7,
            label: '${(_durationMs / 1000).toStringAsFixed(1)} dtk',
            onChanged: hasEffect
                ? (v) => setState(() => _durationMs = v)
                : null,
          ),
          if (tooShort)
            Text(
              'Klip berdekatan terlalu pendek untuk menampilkan transisi.',
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
            )
          else if (isClamped)
            Text(
              'Otomatis dibatasi ke ${(clampedPreview / 1000).toStringAsFixed(2)} dtk agar ≤ 40% durasi klip terpendek.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              if (widget.canApplyAll) ...[
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () => Navigator.pop(
                      context,
                      StudioTransitionResult(
                        type: _type,
                        durationMs: hasEffect ? _durationMs.round() : 0,
                        applyAll: true,
                      ),
                    ),
                    child: const Text(
                      'Terapkan ke semua',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
              ],
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => Navigator.pop(
                    context,
                    StudioTransitionResult(
                      type: _type,
                      durationMs: hasEffect ? _durationMs.round() : 0,
                    ),
                  ),
                  child: const Text('Terapkan'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
