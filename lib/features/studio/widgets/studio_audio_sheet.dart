import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../../core/theme/app_theme.dart';
import '../../clip/zoomable_timeline.dart' show formatRulerTime;
import '../studio_project_models.dart';
import '../studio_project_store.dart';

/// Hasil pemilihan file audio lokal lewat SAF (`galliera/audio_picker`).
@immutable
class PickedStudioAudio {
  const PickedStudioAudio({
    required this.path,
    required this.name,
    required this.durationMs,
  });

  final String path;
  final String name;
  final int durationMs;
}

/// Jembatan pemilih audio lokal (`F13e-3-tsf`).
abstract final class StudioAudioPicker {
  static const _channel = MethodChannel('galliera/audio_picker');

  static Future<({PickedStudioAudio? audio, String? errorMessage})>
  pickAudio() async {
    try {
      final raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'pickAudio',
      );
      if (raw == null) return (audio: null, errorMessage: null);
      final error = raw['error'] as String?;
      if (error != null) {
        final msg = switch (error) {
          'unsupported_format' =>
            'Format audio tidak didukung. Pilih .m4a, .mp3, .aac, .wav, .ogg, atau .flac.',
          'file_too_large' => 'Ukuran file audio melebihi batas 100 MB.',
          'empty_file' => 'File audio kosong.',
          'invalid_audio' => 'Durasi file audio tidak dapat dibaca.',
          _ => 'Gagal memuat file audio.',
        };
        return (audio: null, errorMessage: msg);
      }
      final path = (raw['path'] as String?)?.trim() ?? '';
      final name = (raw['name'] as String?)?.trim() ?? 'Audio';
      final durationMs = (raw['durationMs'] as num?)?.toInt() ?? 0;
      if (path.isEmpty || durationMs <= 0) {
        return (audio: null, errorMessage: 'File audio tidak valid.');
      }
      if (isVaultProtectedPath(path)) {
        return (
          audio: null,
          errorMessage: 'Sumber audio dari Private Vault tidak diizinkan.',
        );
      }
      return (
        audio: PickedStudioAudio(
          path: path,
          name: name,
          durationMs: durationMs,
        ),
        errorMessage: null,
      );
    } on PlatformException catch (e) {
      return (
        audio: null,
        errorMessage: e.message ?? 'Gagal membuka pemilih audio.',
      );
    } catch (_) {
      return (audio: null, errorMessage: 'Gagal membuka pemilih audio.');
    }
  }
}

/// Lembar MD3 untuk mengatur volume/bisu audio asli klip dan mengelola track
/// audio terpisah (tambah, offset, potong, volume, bisu, hapus).
Future<void> showStudioAudioSheet(
  BuildContext context, {
  required StudioProject project,
  required int selectedClipIndex,
  required Set<String> missingAudioIds,
  required String Function() nextId,
  required ValueChanged<StudioProject> onCommit,
  String? focusTrackId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetCtx) => _StudioAudioSheetBody(
      initialProject: project,
      selectedClipIndex: selectedClipIndex,
      missingAudioIds: missingAudioIds,
      nextId: nextId,
      onCommit: onCommit,
      focusTrackId: focusTrackId,
    ),
  );
}

class _StudioAudioSheetBody extends StatefulWidget {
  const _StudioAudioSheetBody({
    required this.initialProject,
    required this.selectedClipIndex,
    required this.missingAudioIds,
    required this.nextId,
    required this.onCommit,
    this.focusTrackId,
  });

  final StudioProject initialProject;
  final int selectedClipIndex;
  final Set<String> missingAudioIds;
  final String Function() nextId;
  final ValueChanged<StudioProject> onCommit;
  final String? focusTrackId;

  @override
  State<_StudioAudioSheetBody> createState() => _StudioAudioSheetBodyState();
}

class _StudioAudioSheetBodyState extends State<_StudioAudioSheetBody> {
  late StudioProject _draft = widget.initialProject;
  bool _picking = false;
  String? _inlineError;

  int get _safeClipIdx => _draft.clips.isEmpty
      ? -1
      : widget.selectedClipIndex.clamp(0, _draft.clips.length - 1);

  Future<void> _pickAudioTrack() async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _inlineError = null;
    });
    final res = await StudioAudioPicker.pickAudio();
    if (!mounted) return;
    setState(() => _picking = false);
    if (res.errorMessage != null) {
      setState(() => _inlineError = res.errorMessage);
      return;
    }
    final audio = res.audio;
    if (audio == null) return;
    final track = StudioAudioTrack(
      id: widget.nextId(),
      path: audio.path,
      name: audio.name,
      sourceDurationMs: audio.durationMs,
      offsetMs: 0,
      trimStartMs: 0,
      trimEndMs: audio.durationMs,
      volume: 1.0,
    );
    setState(() => _draft = _draft.withAudioTrackAdded(track));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final clipIdx = _safeClipIdx;
    final selectedClip = clipIdx >= 0 ? _draft.clips[clipIdx] : null;
    final projectTotalMs = _draft.totalDurationMs;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.92,
      builder: (ctx, scroll) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.sm,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Audio & Musik',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () {
                    widget.onCommit(_draft);
                    Navigator.pop(ctx);
                  },
                  child: const Text('Terapkan'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.all(AppSpacing.lg),
              children: [
                if (selectedClip != null) ...[
                  Text(
                    'Audio asli klip ${clipIdx + 1}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: selectedClip.hasAudio
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Semantics(
                                    toggled: selectedClip.volume <= 0.001,
                                    child: IconButton.filledTonal(
                                      tooltip: selectedClip.volume <= 0.001
                                          ? 'Aktifkan audio asli klip ${clipIdx + 1}'
                                          : 'Bisukan audio asli klip ${clipIdx + 1}',
                                      constraints:
                                          const BoxConstraints.tightFor(
                                            width: 48,
                                            height: 48,
                                          ),
                                      icon: Icon(
                                        selectedClip.volume <= 0.001
                                            ? Symbols.volume_off_rounded
                                            : Symbols.volume_up_rounded,
                                      ),
                                      onPressed: () {
                                        final nextVol =
                                            selectedClip.volume <= 0.001
                                            ? 1.0
                                            : 0.0;
                                        setState(() {
                                          _draft = _draft.withClipVolume(
                                            clipIdx,
                                            nextVol,
                                          );
                                        });
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm),
                                  Expanded(
                                    child: Slider(
                                      value: selectedClip.volume.clamp(
                                        0.0,
                                        kStudioMaxVolume,
                                      ),
                                      min: 0.0,
                                      max: kStudioMaxVolume,
                                      divisions: 20,
                                      label:
                                          '${(selectedClip.volume * 100).round()}%',
                                      onChanged: (v) => setState(() {
                                        _draft = _draft.withClipVolume(
                                          clipIdx,
                                          v,
                                        );
                                      }),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 46,
                                    child: Text(
                                      '${(selectedClip.volume * 100).round()}%',
                                      textAlign: TextAlign.end,
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                              if (_draft.clips.length > 1)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(48, 48),
                                    ),
                                    onPressed: () => setState(() {
                                      _draft = _draft.withAllClipVolumes(
                                        selectedClip.volume,
                                      );
                                    }),
                                    child: const Text('Terapkan ke semua klip'),
                                  ),
                                ),
                            ],
                          )
                        : Text(
                            'Klip ini tidak memiliki audio asli.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                ],
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Track audio terpisah',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      '${_draft.audioTracks.length} track',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                  ),
                  onPressed: _picking ? null : _pickAudioTrack,
                  icon: const Icon(Symbols.library_music_rounded),
                  label: Text(
                    _picking
                        ? 'Membuka pemilih audio…'
                        : 'Tambah audio dari perangkat',
                  ),
                ),
                if (_inlineError != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    _inlineError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.md),
                if (_draft.audioTracks.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.md,
                    ),
                    child: Text(
                      'Belum ada track audio tambahan. Tambahkan file .m4a (hasil Ambil Audio) atau musik lokal lainnya.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  for (final track in _draft.audioTracks)
                    _AudioTrackCard(
                      key: ValueKey(track.id),
                      track: track,
                      projectTotalMs: projectTotalMs,
                      missing: widget.missingAudioIds.contains(track.id),
                      highlighted: track.id == widget.focusTrackId,
                      onChanged: (updated) => setState(() {
                        _draft = _draft.withAudioTrackUpdated(updated);
                      }),
                      onDelete: () => setState(() {
                        _draft = _draft.withAudioTrackDeleted(track.id);
                      }),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AudioTrackCard extends StatelessWidget {
  const _AudioTrackCard({
    super.key,
    required this.track,
    required this.projectTotalMs,
    required this.missing,
    required this.highlighted,
    required this.onChanged,
    required this.onDelete,
  });

  final StudioAudioTrack track;
  final int projectTotalMs;
  final bool missing;
  final bool highlighted;
  final ValueChanged<StudioAudioTrack> onChanged;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final srcMax = math.max(kStudioMinAudioDurationMs, track.sourceDurationMs);
    final canTrim = track.sourceDurationMs > kStudioMinAudioDurationMs;
    final canOffset = projectTotalMs > 0;
    final safeOffset = track.offsetMs
        .clamp(0, math.max(0, projectTotalMs))
        .toDouble();
    final playableMs = track.playableDurationMs(projectTotalMs);
    final overflows =
        projectTotalMs > 0 &&
        track.offsetMs + track.trimmedDurationMs > projectTotalMs;

    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: missing
              ? scheme.error
              : (highlighted ? scheme.primary : scheme.outlineVariant),
          width: missing || highlighted ? 1.8 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                missing
                    ? Symbols.broken_image_rounded
                    : Symbols.audio_file_rounded,
                color: missing ? scheme.error : scheme.primary,
                size: 20,
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      missing
                          ? 'File audio tidak ditemukan'
                          : 'Aktif ${formatRulerTime(playableMs)}${overflows ? ' (dipotong ke akhir proyek)' : ''}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: missing ? scheme.error : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: track.muted ? 'Bunyikan track' : 'Bisukan track',
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                icon: Icon(
                  track.muted
                      ? Symbols.volume_off_rounded
                      : Symbols.volume_up_rounded,
                ),
                onPressed: () => onChanged(track.copyWith(muted: !track.muted)),
              ),
              IconButton(
                tooltip: 'Hapus track audio',
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                icon: Icon(Symbols.delete_rounded, color: scheme.error),
                onPressed: onDelete,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Text('Volume', style: theme.textTheme.labelMedium),
              const Spacer(),
              Text(
                track.muted ? 'Bisu' : '${(track.volume * 100).round()}%',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          Slider(
            value: track.volume.clamp(0.0, kStudioMaxVolume),
            min: 0.0,
            max: kStudioMaxVolume,
            divisions: 20,
            onChanged: (v) =>
                onChanged(track.copyWith(volume: v, muted: false)),
          ),
          Row(
            children: [
              Text('Mulai di proyek', style: theme.textTheme.labelMedium),
              const Spacer(),
              Text(
                formatRulerTime(track.offsetMs),
                style: theme.textTheme.labelMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          Slider(
            value: safeOffset,
            min: 0,
            max: math.max(1000, projectTotalMs).toDouble(),
            onChanged: canOffset
                ? (v) => onChanged(track.copyWith(offsetMs: v.round()))
                : null,
          ),
          Row(
            children: [
              Text('Potong audio', style: theme.textTheme.labelMedium),
              const Spacer(),
              Text(
                '${formatRulerTime(track.trimStartMs)} – ${formatRulerTime(track.trimEndMs)}',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          RangeSlider(
            values: RangeValues(
              track.trimStartMs.clamp(0, srcMax).toDouble(),
              track.trimEndMs.clamp(track.trimStartMs, srcMax).toDouble(),
            ),
            min: 0,
            max: srcMax.toDouble(),
            onChanged: canTrim
                ? (range) {
                    final minLen = kStudioMinAudioDurationMs.toDouble();
                    var nextStart = range.start;
                    var nextEnd = range.end;
                    if (nextEnd - nextStart < minLen) {
                      if ((nextStart - track.trimStartMs).abs() >
                          (nextEnd - track.trimEndMs).abs()) {
                        nextStart = math.max(0.0, nextEnd - minLen);
                      } else {
                        nextEnd = math.min(
                          srcMax.toDouble(),
                          nextStart + minLen,
                        );
                      }
                    }
                    onChanged(
                      track.copyWith(
                        trimStartMs: nextStart.round(),
                        trimEndMs: nextEnd.round(),
                      ),
                    );
                  }
                : null,
          ),
        ],
      ),
    );
  }
}
