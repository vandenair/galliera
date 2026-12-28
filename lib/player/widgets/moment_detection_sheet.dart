import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/rust_bridge.dart';
import '../moment_marker_helper.dart';

sealed class MomentSheetAction {
  const MomentSheetAction();
}

final class StartMomentScan extends MomentSheetAction {
  const StartMomentScan(this.mode, {this.forceRefresh = false});

  final MomentDetectionMode mode;
  final bool forceRefresh;
}

final class HideMomentMarkers extends MomentSheetAction {
  const HideMomentMarkers();
}

/// *Modal Bottom Sheet* MD3 ringkas untuk memilih mode **Deteksi Momen**
/// (`F12a-gvf`) — *scrollable* sehingga aman di orientasi *landscape*.
Future<MomentSheetAction?> showMomentDetectionSheet(
  BuildContext context, {
  required bool hasMarkers,
  required MomentDetectionMode currentMode,
  required int markerCount,
  required bool isScanning,
}) {
  return showModalBottomSheet<MomentSheetAction>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final scheme = theme.colorScheme;

      Widget modeTile({
        required MomentDetectionMode mode,
        required IconData icon,
        required String subtitle,
      }) {
        final selected = hasMarkers && currentMode == mode;
        return Semantics(
          button: true,
          selected: selected,
          label: '${formatMomentModeLabel(mode)}. $subtitle',
          child: ListTile(
            minTileHeight: 56,
            leading: Icon(
              icon,
              fill: selected ? 1 : 0,
              color: selected ? scheme.primary : scheme.onSurface,
            ),
            title: Text(
              formatMomentModeLabel(mode),
              style: selected
                  ? theme.textTheme.bodyLarge?.copyWith(
                      color: scheme.primary,
                      fontWeight: FontWeight.w600,
                    )
                  : null,
            ),
            subtitle: Text(subtitle),
            trailing: selected
                ? Icon(Symbols.check_rounded, color: scheme.primary)
                : null,
            onTap: () => Navigator.of(
              sheetContext,
            ).pop(StartMomentScan(mode, forceRefresh: false)),
          ),
        );
      }

      return SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.only(
            bottom:
                MediaQuery.viewInsetsOf(sheetContext).bottom + AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 32,
                  height: 4,
                  margin: const EdgeInsets.only(top: AppSpacing.md),
                  decoration: BoxDecoration(
                    color: scheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.lg,
                  AppSpacing.xs,
                ),
                child: Text(
                  'Deteksi Momen',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  0,
                  AppSpacing.lg,
                  AppSpacing.sm,
                ),
                child: Text(
                  isScanning
                      ? 'Pemindaian sedang berjalan di latar belakang.'
                      : hasMarkers
                      ? '$markerCount penanda aktif di seek bar (${formatMomentModeLabel(currentMode)}).'
                      : 'Tandai puncak audio dan perpindahan adegan otomatis di seek bar.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              modeTile(
                mode: MomentDetectionMode.all,
                icon: Symbols.auto_awesome_rounded,
                subtitle: 'Gabungan dentuman audio dan perpindahan kamera',
              ),
              modeTile(
                mode: MomentDetectionMode.beatOnly,
                icon: Symbols.graphic_eq_rounded,
                subtitle: 'Lonjakan energi & beat musik/suara',
              ),
              modeTile(
                mode: MomentDetectionMode.sceneOnly,
                icon: Symbols.movie_filter_rounded,
                subtitle: 'Potongan adegan tajam antar frame',
              ),
              if (hasMarkers) ...[
                const Divider(height: AppSpacing.lg),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.lg,
                  ),
                  child: Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    alignment: WrapAlignment.end,
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: () => Navigator.of(
                          sheetContext,
                        ).pop(StartMomentScan(currentMode, forceRefresh: true)),
                        icon: const Icon(Symbols.refresh_rounded, size: 20),
                        label: const Text('Pindai ulang'),
                      ),
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: () => Navigator.of(
                          sheetContext,
                        ).pop(const HideMomentMarkers()),
                        icon: const Icon(
                          Symbols.visibility_off_rounded,
                          size: 20,
                        ),
                        label: const Text('Sembunyikan penanda'),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    },
  );
}
