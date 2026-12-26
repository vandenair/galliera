import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';

/// Menampilkan *Modal Bottom Sheet* MD3 ringkas untuk **Connect to Devices**
/// (CTD) di pemutar video (`F11c-gvf`).
///
/// Aman di orientasi *landscape* (*scrollable*) dengan target sentuh >= `48 dp`
/// dan menampilkan `SnackBar` informatif bila perangkat tidak mendukung.
Future<void> showCtdSheet(
  BuildContext context, {
  required Future<bool> Function() onOpenAudioOutput,
  required Future<bool> Function() onOpenCast,
}) {
  final messenger = ScaffoldMessenger.of(context);
  return showModalBottomSheet<void>(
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
                  AppSpacing.sm,
                ),
                child: Text(
                  'Hubungkan ke perangkat',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'Output Audio, Speaker, headset, atau Bluetooth',
                child: ListTile(
                  minTileHeight: 56,
                  leading: Icon(
                    Symbols.speaker_group_rounded,
                    color: scheme.onSurface,
                  ),
                  title: const Text('Output Audio'),
                  subtitle: const Text('Speaker, headset, atau Bluetooth'),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    final ok = await onOpenAudioOutput();
                    if (!ok) {
                      messenger
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          const SnackBar(
                            behavior: SnackBarBehavior.floating,
                            content: Text(
                              'Pemilih output audio tidak tersedia di perangkat ini.',
                            ),
                          ),
                        );
                    }
                  },
                ),
              ),
              Semantics(
                button: true,
                label:
                    'Cast atau Layar Nirkabel, Proyeksikan ke TV atau layar eksternal',
                child: ListTile(
                  minTileHeight: 56,
                  leading: Icon(Symbols.cast_rounded, color: scheme.onSurface),
                  title: const Text('Cast / Layar Nirkabel'),
                  subtitle: const Text(
                    'Proyeksikan ke TV atau layar eksternal',
                  ),
                  onTap: () async {
                    Navigator.of(sheetContext).pop();
                    final ok = await onOpenCast();
                    if (!ok) {
                      messenger
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          const SnackBar(
                            behavior: SnackBarBehavior.floating,
                            content: Text(
                              'Pengaturan Cast / layar nirkabel tidak tersedia di perangkat ini.',
                            ),
                          ),
                        );
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
