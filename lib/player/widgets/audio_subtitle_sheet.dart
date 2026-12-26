import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/theme/app_theme.dart';
import '../../data/subtitle_picker.dart';
import '../video_tracks_helper.dart';

/// Membuka *Modal Bottom Sheet* MD3 **Audio & Subtitle** (`F11a-gvf`).
///
/// Dirancang aman untuk *portrait* maupun *landscape* (batas tinggi layar +
/// konten *scrollable* agar tidak *overflow*).
Future<void> showAudioSubtitleSheet(
  BuildContext context, {
  required Player player,
  required ValueListenable<int> subDelayMs,
  required ValueListenable<int> audioDelayMs,
  required ValueListenable<List<ExternalSubtitleFile>> sidecarSubtitles,
  required ValueListenable<List<ExternalSubtitleFile>> externalSubtitles,
  required ValueListenable<String?> activeExternalSubPath,
  ValueListenable<Tracks?>? fallbackTracks,
  ValueListenable<Track?>? fallbackActiveTrack,
  required Future<void> Function(AudioTrack track) onSelectAudioTrack,
  required Future<void> Function(SubtitleTrack track) onSelectSubtitleTrack,
  required Future<void> Function(ExternalSubtitleFile file)
  onSelectExternalSubtitle,
  required Future<void> Function() onPickExternalSubtitle,
  required Future<void> Function(int deltaSteps) onStepSubDelay,
  required Future<void> Function() onResetSubDelay,
  required Future<void> Function(int deltaSteps) onStepAudioDelay,
  required Future<void> Function() onResetAudioDelay,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _AudioSubtitleSheet(
      player: player,
      subDelayMs: subDelayMs,
      audioDelayMs: audioDelayMs,
      sidecarSubtitles: sidecarSubtitles,
      externalSubtitles: externalSubtitles,
      activeExternalSubPath: activeExternalSubPath,
      fallbackTracks: fallbackTracks,
      fallbackActiveTrack: fallbackActiveTrack,
      onSelectAudioTrack: onSelectAudioTrack,
      onSelectSubtitleTrack: onSelectSubtitleTrack,
      onSelectExternalSubtitle: onSelectExternalSubtitle,
      onPickExternalSubtitle: onPickExternalSubtitle,
      onStepSubDelay: onStepSubDelay,
      onResetSubDelay: onResetSubDelay,
      onStepAudioDelay: onStepAudioDelay,
      onResetAudioDelay: onResetAudioDelay,
    ),
  );
}

class _AudioSubtitleSheet extends StatefulWidget {
  const _AudioSubtitleSheet({
    required this.player,
    required this.subDelayMs,
    required this.audioDelayMs,
    required this.sidecarSubtitles,
    required this.externalSubtitles,
    required this.activeExternalSubPath,
    this.fallbackTracks,
    this.fallbackActiveTrack,
    required this.onSelectAudioTrack,
    required this.onSelectSubtitleTrack,
    required this.onSelectExternalSubtitle,
    required this.onPickExternalSubtitle,
    required this.onStepSubDelay,
    required this.onResetSubDelay,
    required this.onStepAudioDelay,
    required this.onResetAudioDelay,
  });

  final Player player;
  final ValueListenable<int> subDelayMs;
  final ValueListenable<int> audioDelayMs;
  final ValueListenable<List<ExternalSubtitleFile>> sidecarSubtitles;
  final ValueListenable<List<ExternalSubtitleFile>> externalSubtitles;
  final ValueListenable<String?> activeExternalSubPath;
  final ValueListenable<Tracks?>? fallbackTracks;
  final ValueListenable<Track?>? fallbackActiveTrack;
  final Future<void> Function(AudioTrack track) onSelectAudioTrack;
  final Future<void> Function(SubtitleTrack track) onSelectSubtitleTrack;
  final Future<void> Function(ExternalSubtitleFile file)
  onSelectExternalSubtitle;
  final Future<void> Function() onPickExternalSubtitle;
  final Future<void> Function(int deltaSteps) onStepSubDelay;
  final Future<void> Function() onResetSubDelay;
  final Future<void> Function(int deltaSteps) onStepAudioDelay;
  final Future<void> Function() onResetAudioDelay;

  @override
  State<_AudioSubtitleSheet> createState() => _AudioSubtitleSheetState();
}

class _AudioSubtitleSheetState extends State<_AudioSubtitleSheet> {
  int _tab = 0; // 0 = Subtitle, 1 = Audio
  bool _pickingFile = false;

  Future<void> _handlePickSubtitle() async {
    if (_pickingFile) return;
    setState(() => _pickingFile = true);
    try {
      await widget.onPickExternalSubtitle();
    } finally {
      if (mounted) setState(() => _pickingFile = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final screenHeight = MediaQuery.sizeOf(context).height;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: screenHeight * 0.85),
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
                  child: Text(
                    'Audio & Subtitle',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment<int>(
                  value: 0,
                  icon: Icon(Symbols.subtitles_rounded, size: 18),
                  label: Text('Subtitle'),
                ),
                ButtonSegment<int>(
                  value: 1,
                  icon: Icon(Symbols.audiotrack_rounded, size: 18),
                  label: Text('Audio'),
                ),
              ],
              selected: {_tab},
              onSelectionChanged: (selected) {
                if (selected.isEmpty) return;
                setState(() => _tab = selected.first);
              },
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Flexible(
            child: ListenableBuilder(
              listenable: Listenable.merge([
                ?widget.fallbackTracks,
                ?widget.fallbackActiveTrack,
              ]),
              builder: (context, _) => StreamBuilder<Tracks>(
                stream: widget.player.stream.tracks,
                initialData: widget.player.state.tracks,
                builder: (context, tracksSnap) {
                  final tracks = resolveEffectiveTracks(
                    tracksSnap.data ?? widget.player.state.tracks,
                    widget.fallbackTracks?.value,
                  );
                  return StreamBuilder<Track>(
                    stream: widget.player.stream.track,
                    initialData: widget.player.state.track,
                    builder: (context, activeSnap) {
                      final active = resolveEffectiveActiveTrack(
                        activeSnap.data ?? widget.player.state.track,
                        widget.fallbackActiveTrack?.value,
                      );
                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.lg,
                          0,
                          AppSpacing.lg,
                          AppSpacing.lg,
                        ),
                        child: _tab == 0
                            ? _buildSubtitleTab(tracks, active)
                            : _buildAudioTab(tracks, active),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubtitleTab(Tracks tracks, Track active) {
    final embedded = filterSubtitleTracks(tracks.subtitle);
    final selectedSubId = active.subtitle.id;

    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.sidecarSubtitles,
        widget.externalSubtitles,
        widget.activeExternalSubPath,
      ]),
      builder: (context, _) {
        final sidecars = widget.sidecarSubtitles.value;
        final externals = widget.externalSubtitles.value;
        final activeExtPath = widget.activeExternalSubPath.value;
        final externalNames = <String>{
          for (final f in sidecars) f.name.toLowerCase(),
          for (final f in externals) f.name.toLowerCase(),
        };
        final visibleEmbedded = [
          for (final t in embedded)
            if (!externalNames.contains((t.title ?? '').trim().toLowerCase()))
              t,
        ];
        final isOff =
            activeExtPath == null &&
            (selectedSubId == 'no' || selectedSubId.isEmpty);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _TrackOptionTile(
              title: 'Mati (Tanpa subtitle)',
              selected: isOff,
              onTap: () => widget.onSelectSubtitleTrack(SubtitleTrack.no()),
            ),
            for (var i = 0; i < visibleEmbedded.length; i++)
              _TrackOptionTile(
                title: formatSubtitleTrackLabel(visibleEmbedded[i], index: i),
                badge: visibleEmbedded[i].isDefault == true ? 'Utama' : null,
                selected:
                    activeExtPath == null &&
                    visibleEmbedded[i].id == selectedSubId,
                onTap: () => widget.onSelectSubtitleTrack(visibleEmbedded[i]),
              ),
            for (final file in sidecars)
              _TrackOptionTile(
                title: file.name,
                badge: 'Di folder',
                subtitle: file.extension.isEmpty ? null : file.extension,
                selected: activeExtPath == file.path,
                onTap: () => widget.onSelectExternalSubtitle(file),
              ),
            for (final file in externals)
              _TrackOptionTile(
                title: file.name,
                badge: 'Eksternal',
                subtitle: file.extension.isEmpty ? null : file.extension,
                selected: activeExtPath == file.path,
                onTap: () => widget.onSelectExternalSubtitle(file),
              ),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(
              onPressed: _pickingFile ? null : _handlePickSubtitle,
              icon: _pickingFile
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Symbols.folder_open_rounded),
              label: const Text('Muat file .srt/.ass…'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            ),
            const SizedBox(height: AppSpacing.md),
            ValueListenableBuilder<int>(
              valueListenable: widget.subDelayMs,
              builder: (context, delayMs, _) => _SyncDelayCard(
                label: 'Sinkronisasi subtitle',
                delayMs: delayMs,
                onStep: widget.onStepSubDelay,
                onReset: widget.onResetSubDelay,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildAudioTab(Tracks tracks, Track active) {
    final audios = filterAudioTracks(tracks.audio);
    final selectedAudioId = active.audio.id;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (audios.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: Text(
              'Tidak ada track audio terpisah yang terdeteksi.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          )
        else
          for (var i = 0; i < audios.length; i++)
            _TrackOptionTile(
              title: formatAudioTrackLabel(audios[i], index: i),
              badge: audios[i].isDefault == true ? 'Utama' : null,
              selected:
                  audios[i].id == selectedAudioId ||
                  (selectedAudioId == 'auto' &&
                      (audios[i].isDefault == true || i == 0)),
              onTap: () => widget.onSelectAudioTrack(audios[i]),
            ),
        const SizedBox(height: AppSpacing.md),
        ValueListenableBuilder<int>(
          valueListenable: widget.audioDelayMs,
          builder: (context, delayMs, _) => _SyncDelayCard(
            label: 'Sinkronisasi audio',
            delayMs: delayMs,
            onStep: widget.onStepAudioDelay,
            onReset: widget.onResetAudioDelay,
          ),
        ),
      ],
    );
  }
}

class _TrackOptionTile extends StatelessWidget {
  const _TrackOptionTile({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    this.badge,
  });

  final String title;
  final String? subtitle;
  final String? badge;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: badge == null ? title : '$title, $badge',
      child: Material(
        color: selected
            ? scheme.secondaryContainer.withValues(alpha: 0.65)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    selected
                        ? Symbols.radio_button_checked_rounded
                        : Symbols.radio_button_unchecked_rounded,
                    size: 22,
                    color: selected ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: selected
                                ? scheme.onSecondaryContainer
                                : scheme.onSurface,
                          ),
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty)
                          Text(
                            subtitle!,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (badge != null) ...[
                    const SizedBox(width: AppSpacing.sm),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: Text(
                        badge!,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SyncDelayCard extends StatelessWidget {
  const _SyncDelayCard({
    required this.label,
    required this.delayMs,
    required this.onStep,
    required this.onReset,
  });

  final String label;
  final int delayMs;
  final Future<void> Function(int deltaSteps) onStep;
  final Future<void> Function() onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final formatted = MediaSyncDelay.formatDisplay(delayMs);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (delayMs != 0)
                TextButton(
                  onPressed: onReset,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                  ),
                  child: const Text('Reset (0,0 dtk)'),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Row(
            children: [
              Semantics(
                button: true,
                label: 'Mundurkan $label 0,1 detik',
                child: OutlinedButton(
                  onPressed: delayMs <= MediaSyncDelay.minMs
                      ? null
                      : () => onStep(-1),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                  ),
                  child: const Text('−0,1 dtk'),
                ),
              ),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  label: '$label saat ini $formatted',
                  child: Text(
                    formatted,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: delayMs == 0 ? scheme.onSurface : scheme.primary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'Majukan $label 0,1 detik',
                child: OutlinedButton(
                  onPressed: delayMs >= MediaSyncDelay.maxMs
                      ? null
                      : () => onStep(1),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                  ),
                  child: const Text('+0,1 dtk'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
