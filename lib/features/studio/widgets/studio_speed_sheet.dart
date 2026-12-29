import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/theme/app_theme.dart';
import '../../clip/zoomable_timeline.dart' show formatRulerTime;
import '../studio_project_models.dart';

@immutable
class StudioSpeedResult {
  const StudioSpeedResult({
    required this.mode,
    required this.speed,
    required this.curve,
  });

  final StudioSpeedMode mode;
  final double speed;
  final List<StudioSpeedPoint> curve;
}

/// Lembar pengaturan kecepatan konstan & *Speed Curve* per klip (`F13e-2-tsf`).
Future<StudioSpeedResult?> showStudioSpeedSheet(
  BuildContext context, {
  required StudioClipItem clip,
}) {
  return showModalBottomSheet<StudioSpeedResult>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => _StudioSpeedSheetBody(clip: clip),
  );
}

class _StudioSpeedSheetBody extends StatefulWidget {
  const _StudioSpeedSheetBody({required this.clip});

  final StudioClipItem clip;

  @override
  State<_StudioSpeedSheetBody> createState() => _StudioSpeedSheetBodyState();
}

class _StudioSpeedSheetBodyState extends State<_StudioSpeedSheetBody> {
  static const _constantPresets = [0.25, 0.5, 1.0, 1.5, 2.0, 4.0];

  late StudioSpeedMode _mode = widget.clip.speedMode;
  late double _speed = widget.clip.speed.clamp(
    kStudioMinSpeed,
    kStudioMaxSpeed,
  );
  late List<StudioSpeedPoint> _points = _ensureFivePoints(
    widget.clip.normalizedCurve,
  );
  int? _activePointIndex;

  static List<StudioSpeedPoint> _ensureFivePoints(
    List<StudioSpeedPoint> curve,
  ) {
    if (curve.length == 5) return List<StudioSpeedPoint>.of(curve);
    final temp = StudioClipItem(
      id: '_',
      assetId: '_',
      path: '',
      sourceDurationMs: 1000,
      trimStartMs: 0,
      trimEndMs: 1000,
      speedMode: StudioSpeedMode.curve,
      speedCurve: curve,
    );
    return [
      for (var i = 0; i < 5; i++)
        StudioSpeedPoint(i / 4.0, temp.speedAtSourceMs((i * 250))),
    ];
  }

  StudioClipItem get _previewClip => widget.clip.copyWith(
    speedMode: _mode,
    speed: _speed,
    speedCurve: List.unmodifiable(_points),
  );

  bool _matchesPreset(StudioSpeedPreset preset) {
    if (_points.length != preset.points.length) return false;
    for (var i = 0; i < _points.length; i++) {
      if ((_points[i].speed - preset.points[i].speed).abs() > 0.05) {
        return false;
      }
    }
    return true;
  }

  void _reset() {
    setState(() {
      if (_mode == StudioSpeedMode.constant) {
        _speed = 1.0;
      } else {
        _points = List<StudioSpeedPoint>.of(StudioSpeedPreset.normal.points);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final srcDur = formatRulerTime(widget.clip.trimmedDurationMs);
    final effDur = formatRulerTime(_previewClip.effectiveDurationMs);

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
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Kecepatan klip',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Durasi: $srcDur → $effDur',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _reset,
                icon: const Icon(Symbols.restart_alt_rounded, size: 18),
                label: const Text('Reset'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          SegmentedButton<StudioSpeedMode>(
            showSelectedIcon: false,
            segments: [
              for (final m in StudioSpeedMode.values)
                ButtonSegment(value: m, label: Text(m.label)),
            ],
            selected: {_mode},
            onSelectionChanged: (sel) => setState(() => _mode = sel.first),
          ),
          const SizedBox(height: AppSpacing.md),
          if (_mode == StudioSpeedMode.constant)
            _buildConstantControls(theme, scheme)
          else
            _buildCurveControls(theme, scheme),
          const SizedBox(height: AppSpacing.lg),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
            ),
            onPressed: () => Navigator.pop(
              context,
              StudioSpeedResult(
                mode: _mode,
                speed: _speed,
                curve: List.unmodifiable(_points),
              ),
            ),
            child: const Text('Terapkan'),
          ),
        ],
      ),
    );
  }

  Widget _buildConstantControls(ThemeData theme, ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Text(
            '${_speed.toStringAsFixed(_speed == _speed.roundToDouble() ? 1 : 2)}×',
            style: theme.textTheme.headlineSmall?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        Slider(
          value: _speed,
          min: kStudioMinSpeed,
          max: kStudioMaxSpeed,
          divisions: 15,
          label: '${_speed.toStringAsFixed(2)}×',
          onChanged: (v) => setState(() => _speed = v),
        ),
        Wrap(
          spacing: AppSpacing.xs,
          runSpacing: AppSpacing.xs,
          alignment: WrapAlignment.center,
          children: [
            for (final preset in _constantPresets)
              ChoiceChip(
                label: Text(
                  preset == preset.roundToDouble()
                      ? '${preset.toInt()}×'
                      : '$preset×',
                ),
                selected: (_speed - preset).abs() < 0.02,
                onSelected: (_) => setState(() => _speed = preset),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildCurveControls(ThemeData theme, ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 76,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: StudioSpeedPreset.all.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
            itemBuilder: (context, idx) {
              final preset = StudioSpeedPreset.all[idx];
              final selected = _matchesPreset(preset);
              return Semantics(
                button: true,
                selected: selected,
                label: 'Preset kurva ${preset.label}',
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  onTap: () => setState(
                    () => _points = List<StudioSpeedPoint>.of(preset.points),
                  ),
                  child: Container(
                    width: 82,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: selected
                          ? scheme.primaryContainer
                          : scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      border: Border.all(
                        color: selected
                            ? scheme.primary
                            : scheme.outlineVariant,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    child: Column(
                      children: [
                        Expanded(
                          child: CustomPaint(
                            size: Size.infinite,
                            painter: _SpeedCurvePainter(
                              points: preset.points,
                              lineColor: selected
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                              fillColor:
                                  (selected ? scheme.primary : scheme.outline)
                                      .withValues(alpha: 0.16),
                              refColor: scheme.outlineVariant,
                              showHandles: false,
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          preset.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: selected
                                ? scheme.onPrimaryContainer
                                : scheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Container(
          height: 156,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final h = constraints.maxHeight;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (d) {
                  final best = _nearestPointIndex(d.localPosition, w, h);
                  setState(() => _activePointIndex = best);
                  if (best != null) _updatePointY(best, d.localPosition.dy, h);
                },
                onPanUpdate: (d) {
                  final idx = _activePointIndex;
                  if (idx != null) _updatePointY(idx, d.localPosition.dy, h);
                },
                onPanEnd: (_) => setState(() => _activePointIndex = null),
                onPanCancel: () => setState(() => _activePointIndex = null),
                child: Semantics(
                  label:
                      'Editor grafik kurva kecepatan. Geser titik ke atas atau bawah untuk mengubah kecepatan.',
                  child: CustomPaint(
                    size: Size(w, h),
                    painter: _SpeedCurvePainter(
                      points: _points,
                      lineColor: scheme.primary,
                      fillColor: scheme.primary.withValues(alpha: 0.18),
                      refColor: scheme.outlineVariant,
                      activeIndex: _activePointIndex,
                      showHandles: true,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              '0.25× (lambat)',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            Text(
              _activePointIndex != null
                  ? 'Titik ${_activePointIndex! + 1}: ${_points[_activePointIndex!].speed.toStringAsFixed(2)}×'
                  : 'Geser titik kontrol',
              style: theme.textTheme.labelSmall?.copyWith(
                color: _activePointIndex != null
                    ? scheme.primary
                    : scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              '4.0× (cepat)',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ],
    );
  }

  static double _speedToY(double speed, double height) {
    final norm =
        ((speed - kStudioMinSpeed) / (kStudioMaxSpeed - kStudioMinSpeed)).clamp(
          0.0,
          1.0,
        );
    return (1.0 - norm) * height;
  }

  static double _yToSpeed(double y, double height) {
    final norm = (1.0 - (y / height)).clamp(0.0, 1.0);
    final raw = kStudioMinSpeed + norm * (kStudioMaxSpeed - kStudioMinSpeed);
    return (raw * 10).round() / 10.0;
  }

  int? _nearestPointIndex(Offset local, double w, double h) {
    var bestIdx = 0;
    var bestDist = double.infinity;
    for (var i = 0; i < _points.length; i++) {
      final px = _points[i].tNorm * w;
      final py = _speedToY(_points[i].speed, h);
      final dist = (Offset(px, py) - local).distance;
      if (dist < bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    }
    return bestDist <= 48.0 ? bestIdx : null;
  }

  void _updatePointY(int idx, double dy, double h) {
    final nextSpeed = _yToSpeed(dy, h).clamp(kStudioMinSpeed, kStudioMaxSpeed);
    final current = _points[idx];
    if ((nextSpeed - current.speed).abs() < 0.01) return;
    setState(() {
      _points = List<StudioSpeedPoint>.of(_points)
        ..[idx] = StudioSpeedPoint(current.tNorm, nextSpeed);
    });
  }
}

class _SpeedCurvePainter extends CustomPainter {
  const _SpeedCurvePainter({
    required this.points,
    required this.lineColor,
    required this.fillColor,
    required this.refColor,
    this.activeIndex,
    this.showHandles = true,
  });

  final List<StudioSpeedPoint> points;
  final Color lineColor;
  final Color fillColor;
  final Color refColor;
  final int? activeIndex;
  final bool showHandles;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final w = size.width;
    final h = size.height;

    // Garis referensi 1.0×.
    final refY = _StudioSpeedSheetBodyState._speedToY(1.0, h);
    final refPaint = Paint()
      ..color = refColor
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, refY), Offset(w, refY), refPaint);

    final path = Path();
    final fillPath = Path();
    for (var i = 0; i < points.length; i++) {
      final x = points[i].tNorm * w;
      final y = _StudioSpeedSheetBodyState._speedToY(points[i].speed, h);
      if (i == 0) {
        path.moveTo(x, y);
        fillPath.moveTo(x, h);
        fillPath.lineTo(x, y);
      } else {
        path.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }
    fillPath
      ..lineTo(w, h)
      ..close();

    canvas.drawPath(fillPath, Paint()..color = fillColor);
    canvas.drawPath(
      path,
      Paint()
        ..color = lineColor
        ..strokeWidth = showHandles ? 2.5 : 1.8
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );

    if (!showHandles) return;
    for (var i = 0; i < points.length; i++) {
      final x = points[i].tNorm * w;
      final y = _StudioSpeedSheetBodyState._speedToY(points[i].speed, h);
      final active = i == activeIndex;
      canvas.drawCircle(
        Offset(x, y),
        active ? 9 : 7,
        Paint()..color = lineColor,
      );
      canvas.drawCircle(
        Offset(x, y),
        active ? 4 : 3,
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpeedCurvePainter old) =>
      old.points != points ||
      old.lineColor != lineColor ||
      old.activeIndex != activeIndex ||
      old.showHandles != showHandles;
}
