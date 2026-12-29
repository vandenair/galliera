import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller.dart';
import '../../data/gallery_repository.dart';
import '../../data/media_kit_init.dart';
import '../../data/media_share.dart';
import '../../data/media_tools.dart';
import '../../data/media_trash.dart';
import '../../widgets/asset_tile.dart';
import '../cleaner/cleaner_models.dart' show formatCleanBytes;
import '../clip/zoomable_timeline.dart' show formatRulerTime;
import '../viewer/media_viewer_page.dart';
import 'studio_caption_renderer.dart';
import 'studio_exporter.dart';
import 'studio_project_models.dart';
import 'studio_project_store.dart';
import 'widgets/studio_audio_sheet.dart';
import 'widgets/studio_caption_sheet.dart';
import 'widgets/studio_speed_sheet.dart';
import 'widgets/studio_timeline.dart';
import 'widgets/studio_transition_sheet.dart';

int _studioSeq = 0;

String nextStudioId(String prefix) =>
    '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${_studioSeq++}';

/// Bangun [StudioClipItem] dari [AssetEntity] video (tanpa media Private Vault).
Future<StudioClipItem?> buildStudioClipFromAsset(
  AssetEntity asset, {
  String? id,
  int? trimStartMs,
  int? trimEndMs,
}) async {
  if (asset.type != AssetType.video) return null;
  if (MediaTrash.trashedIds.contains(asset.id)) return null;
  File? file;
  try {
    file = await asset.file;
  } catch (_) {}
  if (file == null || !file.existsSync()) return null;

  var srcDurMs = asset.videoDuration.inMilliseconds;
  var hasAudio = true;
  final tech = await VideoTechProbe.probe(file.path);
  if (tech != null) {
    hasAudio = tech.hasAudio;
  }
  if (srcDurMs <= 0) srcDurMs = 1000;

  final start = (trimStartMs ?? 0).clamp(0, srcDurMs);
  final end = (trimEndMs ?? srcDurMs).clamp(start, srcDurMs);
  if (end - start <= 0) return null;

  return StudioClipItem(
    id: id ?? nextStudioId('clip'),
    assetId: asset.id,
    path: file.path,
    sourceDurationMs: srcDurMs,
    trimStartMs: start,
    trimEndMs: end,
    hasAudio: hasAudio,
    title: asset.title,
  );
}

/// Pemilih multi-video galeri (mengecualikan Sampah & Private Vault).
Future<List<AssetEntity>?> showStudioVideoPicker(
  BuildContext context, {
  required GalleryController controller,
  int minCount = 1,
}) {
  return Navigator.of(context).push<List<AssetEntity>>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) =>
          _StudioVideoPickerPage(controller: controller, minCount: minCount),
    ),
  );
}

/// Ruang kerja **Studio Editor Video Multi-Klip (`F13e-1-tsf`)**:
/// pratinjau sekuensial (`media_kit` single player), timeline multi-klip
/// dengan *trim* In/Out, *split*, duplikat, urut ulang, hapus *ripple*, rasio
/// proyek, *undo/redo* 50 langkah, *autosave* draf lokal, dan ekspor MP4
/// (Media3 Transformer + fallback FFmpegKit).
class StudioMultiClipPage extends StatefulWidget {
  const StudioMultiClipPage({
    super.key,
    required this.initialProject,
    required this.controller,
    required this.favorites,
  });

  final StudioProject initialProject;
  final GalleryController controller;
  final FavoritesStore favorites;

  @override
  State<StudioMultiClipPage> createState() => _StudioMultiClipPageState();
}

class _StudioMultiClipPageState extends State<StudioMultiClipPage>
    with WidgetsBindingObserver {
  late final StudioProjectHistory _history = StudioProjectHistory(
    widget.initialProject,
  );
  late final Player _player;
  late final Player _audioPlayer;
  late final VideoController _videoController;
  final List<StreamSubscription<Object?>> _subs = [];

  int _selectedClipIndex = 0;
  int _activePlayerClipIndex = -1;
  String? _activePlayerClipId;
  String? _activePlayerClipPath;
  String? _activeAudioTrackId;
  String? _activeAudioPath;
  String? _selectedCaptionId;
  bool _switchingAudio = false;
  int _lastAudioSyncMs = 0;
  int _playheadMs = 0;
  double _zoom = 1.0;
  bool _switchingClip = false;
  bool _isTrimPreviewing = false;
  bool _isPlaying = false;
  double _lastAppliedRate = 1.0;
  int _lastRateUpdateMs = 0;
  Set<String> _missingClipIds = const {};
  Set<String> _missingAudioIds = const {};
  Size? _firstClipSize;

  StudioProject get _project => _history.current;

  StudioClipItem? get _selectedClip {
    final clips = _project.clips;
    if (clips.isEmpty) return null;
    final safe = _selectedClipIndex.clamp(0, clips.length - 1);
    return clips[safe];
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ensureMediaKitInitialized();
    _player = Player();
    _audioPlayer = Player();
    _videoController = VideoController(_player);
    _subs
      ..add(_player.stream.position.listen(_onPlayerPosition))
      ..add(_player.stream.completed.listen(_onPlayerCompleted))
      ..add(
        _player.stream.playing.listen((playing) {
          if (mounted && playing != _isPlaying) {
            setState(() => _isPlaying = playing);
          }
        }),
      );
    _history.addListener(_onHistoryChanged);
    _refreshMissingClips();
    unawaited(_loadFirstClipSize());
    if (_project.clips.isNotEmpty) {
      unawaited(
        _openClipInPlayer(0, localMs: _project.clips.first.trimStartMs),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Guardrail R6a-core: jeda otomatis saat aplikasi ke background.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      if (_player.state.playing) {
        unawaited(_player.pause());
      }
      if (_audioPlayer.state.playing) {
        unawaited(_audioPlayer.pause());
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _history.removeListener(_onHistoryChanged);
    unawaited(StudioProjectStore.instance.flushAutosave());
    for (final s in _subs) {
      s.cancel();
    }
    _audioPlayer.dispose();
    _player.dispose();
    _history.dispose();
    super.dispose();
  }

  void _onHistoryChanged() {
    _refreshMissingClips();
    StudioProjectStore.instance.scheduleAutosave(_project);
    if (!mounted) return;

    final clips = _project.clips;
    if (clips.isEmpty) {
      _selectedClipIndex = 0;
      _playheadMs = 0;
      _activePlayerClipIndex = -1;
      _activePlayerClipId = null;
      _activePlayerClipPath = null;
      unawaited(_player.pause());
      unawaited(_audioPlayer.pause());
      setState(() {});
      return;
    }

    final maxIdx = clips.length - 1;
    if (_selectedClipIndex > maxIdx) _selectedClipIndex = maxIdx;
    if (_selectedCaptionId != null &&
        !_project.captions.any((c) => c.id == _selectedCaptionId)) {
      _selectedCaptionId = null;
    }
    if (_activePlayerClipIndex >= 0 && _activePlayerClipIndex < clips.length) {
      _syncClipVolume(clips[_activePlayerClipIndex]);
    }
    unawaited(
      _syncAudioTrackPlayback(
        globalMs: _playheadMs.clamp(0, _project.totalDurationMs),
        playing: _player.state.playing,
      ),
    );

    if (!_isTrimPreviewing) {
      final clampedHead = _playheadMs.clamp(0, _project.totalDurationMs);
      final activeOutOfSync =
          _activePlayerClipIndex < 0 ||
          _activePlayerClipIndex >= clips.length ||
          clips[_activePlayerClipIndex].id != _activePlayerClipId ||
          clips[_activePlayerClipIndex].path != _activePlayerClipPath ||
          _missingClipIds.contains(clips[_activePlayerClipIndex].id);
      if (activeOutOfSync) {
        final mapped = _project.mapGlobalToClip(clampedHead);
        if (mapped != null) {
          _playheadMs = clampedHead;
          _selectedClipIndex = mapped.clipIndex;
          unawaited(_player.pause());
          unawaited(
            _openClipInPlayer(
              mapped.clipIndex,
              localMs: mapped.localMs,
              autoPlay: false,
            ),
          );
        }
      }
    }
    setState(() {});
  }

  void _refreshMissingClips() {
    _missingClipIds = findMissingClipIds(
      _project,
      trashedIds: MediaTrash.trashedIds,
    );
    _missingAudioIds = findMissingAudioIds(_project);
  }

  void _syncClipVolume(StudioClipItem clip) {
    final vol = clip.hasAudio ? (clip.volume * 100.0).clamp(0.0, 200.0) : 0.0;
    unawaited(_player.setVolume(vol));
  }

  StudioAudioTrack? _findActiveAudioTrack(int globalMs) {
    final total = _project.totalDurationMs;
    for (final track in _project.audioTracks) {
      if (_missingAudioIds.contains(track.id)) continue;
      if (track.sourceMsAtGlobal(globalMs, total) != null) return track;
    }
    return null;
  }

  Future<void> _syncAudioTrackPlayback({
    required int globalMs,
    required bool playing,
    bool forceSeek = false,
  }) async {
    if (_switchingAudio) return;
    final total = _project.totalDurationMs;
    final active = _findActiveAudioTrack(globalMs);
    if (active == null) {
      if (_audioPlayer.state.playing) {
        await _audioPlayer.pause();
      }
      return;
    }
    final targetMs = active.sourceMsAtGlobal(globalMs, total);
    if (targetMs == null) {
      if (_audioPlayer.state.playing) {
        await _audioPlayer.pause();
      }
      return;
    }
    final vol = (active.effectiveVolume * 100.0).clamp(0.0, 200.0);
    final needsOpen =
        _activeAudioTrackId != active.id || _activeAudioPath != active.path;
    if (needsOpen) {
      _switchingAudio = true;
      _activeAudioTrackId = active.id;
      _activeAudioPath = active.path;
      try {
        await _audioPlayer.open(
          Media(active.path, start: Duration(milliseconds: targetMs)),
          play: playing,
        );
        unawaited(_audioPlayer.setVolume(vol));
      } catch (e) {
        debugPrint('[Studio] buka audio terpisah gagal: $e');
      } finally {
        _switchingAudio = false;
      }
      return;
    }

    unawaited(_audioPlayer.setVolume(vol));
    final drift = (_audioPlayer.state.position.inMilliseconds - targetMs).abs();
    if (forceSeek || drift > 250) {
      unawaited(_audioPlayer.seek(Duration(milliseconds: targetMs)));
    }
    if (playing && !_audioPlayer.state.playing) {
      unawaited(_audioPlayer.play());
    } else if (!playing && _audioPlayer.state.playing) {
      unawaited(_audioPlayer.pause());
    }
  }

  Future<void> _loadFirstClipSize() async {
    final first = _project.clips.firstOrNull;
    if (first == null) return;
    try {
      final asset = await AssetEntity.fromId(first.assetId);
      if (asset != null && mounted) {
        final s = asset.orientatedSize;
        if (s.width > 0 && s.height > 0) {
          setState(() => _firstClipSize = s);
        }
      }
    } catch (_) {}
  }

  Future<void> _openClipInPlayer(
    int clipIndex, {
    required int localMs,
    bool autoPlay = false,
  }) async {
    final clips = _project.clips;
    if (clipIndex < 0 || clipIndex >= clips.length) return;
    final clip = clips[clipIndex];
    if (_missingClipIds.contains(clip.id)) {
      await _player.pause();
      if (mounted) {
        setState(() {
          _activePlayerClipIndex = clipIndex;
          _activePlayerClipId = clip.id;
          _activePlayerClipPath = clip.path;
        });
      }
      return;
    }

    _switchingClip = true;
    _activePlayerClipIndex = clipIndex;
    _activePlayerClipId = clip.id;
    _activePlayerClipPath = clip.path;
    final clampedStart = localMs.clamp(clip.trimStartMs, clip.trimEndMs);
    final initialRate = clip
        .speedAtSourceMs(clampedStart)
        .clamp(kStudioMinSpeed, kStudioMaxSpeed);
    try {
      await _player.open(
        Media(clip.path, start: Duration(milliseconds: clampedStart)),
        play: autoPlay,
      );
      _lastAppliedRate = initialRate;
      _lastRateUpdateMs = DateTime.now().millisecondsSinceEpoch;
      _syncClipVolume(clip);
      unawaited(_player.setRate(initialRate));
    } catch (e) {
      debugPrint('[Studio] buka klip gagal: $e');
    } finally {
      _switchingClip = false;
    }
  }

  void _advanceToNextClipOrStop(int currentIdx) {
    final clips = _project.clips;
    final nextIdx = _findNextPlayableClipIndex(currentIdx + 1);
    if (nextIdx != null) {
      final nextClip = clips[nextIdx];
      setState(() {
        _selectedClipIndex = nextIdx;
        _playheadMs = _project.clipStartGlobalMs(nextIdx);
      });
      unawaited(
        _openClipInPlayer(
          nextIdx,
          localMs: nextClip.trimStartMs,
          autoPlay: true,
        ),
      );
    } else {
      unawaited(_player.pause());
      unawaited(_audioPlayer.pause());
      setState(() => _playheadMs = _project.totalDurationMs);
    }
  }

  void _onPlayerCompleted(bool completed) {
    if (!completed || _switchingClip || !mounted) return;
    final idx = _activePlayerClipIndex;
    final clips = _project.clips;
    if (idx < 0 || idx >= clips.length) return;
    _advanceToNextClipOrStop(idx);
  }

  void _onPlayerPosition(Duration position) {
    if (_switchingClip || !mounted) return;
    final idx = _activePlayerClipIndex;
    final clips = _project.clips;
    if (idx < 0 || idx >= clips.length) return;
    final clip = clips[idx];
    final localMs = position.inMilliseconds;

    if (localMs >= clip.trimEndMs && _player.state.playing) {
      _advanceToNextClipOrStop(idx);
      return;
    }

    // Perbarui rate pemutaran mengikuti speed curve (throttled agar mulus).
    if (_player.state.playing && clip.speedMode == StudioSpeedMode.curve) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final targetRate = clip
          .speedAtSourceMs(localMs)
          .clamp(kStudioMinSpeed, kStudioMaxSpeed);
      if ((targetRate - _lastAppliedRate).abs() >= 0.05 &&
          nowMs - _lastRateUpdateMs >= 80) {
        _lastAppliedRate = targetRate;
        _lastRateUpdateMs = nowMs;
        unawaited(_player.setRate(targetRate));
      }
    }

    final global = _project.mapClipToGlobal(idx, localMs);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_player.state.playing && nowMs - _lastAudioSyncMs >= 200) {
      _lastAudioSyncMs = nowMs;
      unawaited(_syncAudioTrackPlayback(globalMs: global, playing: true));
    }
    if ((global - _playheadMs).abs() >= 30) {
      setState(() => _playheadMs = global);
    }
  }

  int? _findNextPlayableClipIndex(int startIdx) {
    final clips = _project.clips;
    for (var i = startIdx; i < clips.length; i++) {
      if (!_missingClipIds.contains(clips[i].id) &&
          clips[i].trimmedDurationMs > 0) {
        return i;
      }
    }
    return null;
  }

  Future<void> _togglePlay() async {
    if (_project.clips.isEmpty) return;
    if (_player.state.playing) {
      await _player.pause();
      await _audioPlayer.pause();
      return;
    }
    var targetGlobal = _playheadMs;
    if (targetGlobal >= _project.totalDurationMs - 80) {
      targetGlobal = 0;
    }
    final mapped = _project.mapGlobalToClip(targetGlobal);
    if (mapped == null) return;
    final playable =
        _missingClipIds.contains(_project.clips[mapped.clipIndex].id)
        ? _findNextPlayableClipIndex(mapped.clipIndex + 1)
        : mapped.clipIndex;
    if (playable == null) {
      _showInfo('Semua klip tidak tersedia di perangkat.');
      return;
    }
    final clip = _project.clips[playable];
    final localStart = playable == mapped.clipIndex
        ? mapped.localMs
        : clip.trimStartMs;
    final needsReload =
        _activePlayerClipIndex != playable ||
        _activePlayerClipId != clip.id ||
        _activePlayerClipPath != clip.path;
    if (needsReload) {
      await _openClipInPlayer(playable, localMs: localStart, autoPlay: true);
    } else {
      _syncClipVolume(clip);
      await _player.seek(Duration(milliseconds: localStart));
      await _player.play();
    }
    unawaited(
      _syncAudioTrackPlayback(
        globalMs: targetGlobal,
        playing: true,
        forceSeek: true,
      ),
    );
  }

  Future<void> _seekGlobal(int globalMs) async {
    final clamped = globalMs.clamp(0, _project.totalDurationMs);
    final mapped = _project.mapGlobalToClip(clamped);
    if (mapped == null) return;
    setState(() {
      _playheadMs = clamped;
      _selectedClipIndex = mapped.clipIndex;
    });
    final target = _project.clips[mapped.clipIndex];
    final needsReload =
        _activePlayerClipIndex != mapped.clipIndex ||
        _activePlayerClipId != target.id ||
        _activePlayerClipPath != target.path;
    if (needsReload) {
      await _openClipInPlayer(
        mapped.clipIndex,
        localMs: mapped.localMs,
        autoPlay: false,
      );
    } else {
      await _player.seek(Duration(milliseconds: mapped.localMs));
    }
    unawaited(
      _syncAudioTrackPlayback(
        globalMs: clamped,
        playing: _player.state.playing,
        forceSeek: true,
      ),
    );
  }

  Future<void> _selectClip(int index) async {
    if (index < 0 || index >= _project.clips.length) return;
    HapticFeedback.selectionClick();
    final startGlobal = _project.clipStartGlobalMs(index);
    setState(() {
      _selectedClipIndex = index;
      _playheadMs = startGlobal;
    });
    await _openClipInPlayer(
      index,
      localMs: _project.clips[index].trimStartMs,
      autoPlay: false,
    );
  }

  void _onTrimPreview(int index, {int? startMs, int? endMs}) {
    _isTrimPreviewing = true;
    final next = _project.withClipTrimmed(
      index,
      startMs: startMs,
      endMs: endMs,
    );
    _history.preview(next);
  }

  void _onTrimCancel() {
    _isTrimPreviewing = false;
    _history.cancelPreview();
  }

  void _onTrimCommit(int index, {int? startMs, int? endMs}) {
    _isTrimPreviewing = false;
    final next = _project.withClipTrimmed(
      index,
      startMs: startMs,
      endMs: endMs,
    );
    _history.commit(next);
    if (index < 0 || index >= _project.clips.length) return;
    final updatedClip = _project.clips[index];
    final targetLocalMs = endMs != null && startMs == null
        ? updatedClip.trimEndMs
        : updatedClip.trimStartMs;
    final targetGlobal = _project.mapClipToGlobal(index, targetLocalMs);
    setState(() {
      _selectedClipIndex = index;
      _playheadMs = targetGlobal;
    });
    if (_activePlayerClipIndex == index &&
        _activePlayerClipId == updatedClip.id &&
        _activePlayerClipPath == updatedClip.path) {
      unawaited(_player.seek(Duration(milliseconds: targetLocalMs)));
    } else {
      unawaited(
        _openClipInPlayer(index, localMs: targetLocalMs, autoPlay: false),
      );
    }
  }

  Future<void> _addClips() async {
    final picked = await showStudioVideoPicker(
      context,
      controller: widget.controller,
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    final built = <StudioClipItem>[];
    for (final a in picked) {
      final item = await buildStudioClipFromAsset(a);
      if (item != null) built.add(item);
    }
    if (built.isEmpty || !mounted) return;
    final next = _project.withClipsAdded(built);
    _history.commit(next);
    if (_firstClipSize == null) unawaited(_loadFirstClipSize());
    if (_activePlayerClipIndex < 0) {
      await _openClipInPlayer(0, localMs: next.clips.first.trimStartMs);
    }
  }

  void _splitAtPlayhead() {
    final result = _project.splitAtGlobalMs(
      _playheadMs,
      newClipId: nextStudioId('clip'),
    );
    if (result == null) {
      _showInfo('Geser playhead menjauh dari tepi klip (min 0,3 detik).');
      return;
    }
    HapticFeedback.mediumImpact();
    _history.commit(result);
    final mapped = result.mapGlobalToClip(_playheadMs);
    if (mapped != null) {
      setState(() => _selectedClipIndex = mapped.clipIndex);
    }
  }

  void _duplicateSelected() {
    if (_project.clips.isEmpty) return;
    HapticFeedback.selectionClick();
    final next = _project.withClipDuplicated(
      _selectedClipIndex,
      newClipId: nextStudioId('clip'),
    );
    _history.commit(next);
    setState(
      () => _selectedClipIndex = (_selectedClipIndex + 1).clamp(
        0,
        next.clips.length - 1,
      ),
    );
  }

  Future<void> _deleteSelected() async {
    if (_project.clips.isEmpty) return;
    if (_project.clips.length == 1) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Hapus klip terakhir?'),
          content: const Text(
            'Proyek akan menjadi kosong. Video asli di galeri tidak dihapus.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Hapus'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    await _player.pause();
    HapticFeedback.lightImpact();
    final next = _project.withClipDeleted(_selectedClipIndex);
    _history.commit(next);
    if (next.clips.isNotEmpty) {
      final nextIdx = _selectedClipIndex.clamp(0, next.clips.length - 1);
      setState(() {
        _selectedClipIndex = nextIdx;
        _playheadMs = next.clipStartGlobalMs(nextIdx);
      });
      await _openClipInPlayer(
        nextIdx,
        localMs: next.clips[nextIdx].trimStartMs,
      );
    } else {
      _activePlayerClipIndex = -1;
    }
  }

  Future<void> _openReorderSheet() async {
    if (_project.clips.length < 2) return;
    var temp = _project;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final theme = Theme.of(ctx);
          return DraggableScrollableSheet(
            expand: false,
            initialChildSize: 0.6,
            minChildSize: 0.35,
            maxChildSize: 0.88,
            builder: (context, scroll) => Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.lg,
                    AppSpacing.sm,
                    AppSpacing.sm,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Urutkan klip',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      FilledButton(
                        onPressed: () {
                          _history.commit(temp);
                          Navigator.pop(sheetCtx);
                        },
                        child: const Text('Selesai'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ReorderableListView.builder(
                    scrollController: scroll,
                    itemCount: temp.clips.length,
                    onReorder: (oldIndex, newIndex) {
                      HapticFeedback.selectionClick();
                      setSheetState(() {
                        temp = temp.withClipReordered(oldIndex, newIndex);
                      });
                    },
                    itemBuilder: (context, index) {
                      final clip = temp.clips[index];
                      return ListTile(
                        key: ValueKey(clip.id),
                        minTileHeight: 56,
                        leading: CircleAvatar(child: Text('${index + 1}')),
                        title: Text(
                          clip.title ?? 'Klip ${index + 1}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${(clip.trimmedDurationMs / 1000).toStringAsFixed(1)} dtk',
                        ),
                        trailing: const Icon(Symbols.drag_handle_rounded),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _openTransitionSheet(int index) async {
    if (index < 0 || index >= _project.clips.length - 1) return;
    final clip = _project.clips[index];
    final result = await showStudioTransitionSheet(
      context,
      initialType: clip.transition,
      initialDurationMs: clip.transitionDurationMs,
      maxAllowedMs: _project.maxTransitionMs(index),
      canApplyAll: _project.clips.length > 2,
    );
    if (result == null || !mounted) return;
    HapticFeedback.selectionClick();
    final next = result.applyAll
        ? _project.withAllTransitions(
            type: result.type,
            durationMs: result.durationMs,
          )
        : _project.withClipTransition(
            index,
            type: result.type,
            durationMs: result.durationMs,
          );
    _history.commit(next);
  }

  Future<void> _openCaptionSheet({StudioCaptionItem? editing}) async {
    if (_project.clips.isEmpty) return;
    await _player.pause();
    await _audioPlayer.pause();
    if (!mounted) return;
    final result = await showStudioCaptionSheet(
      context,
      project: _project,
      playheadMs: _playheadMs,
      nextId: () => nextStudioId('cap'),
      editing: editing,
    );
    if (result == null || !mounted) return;
    HapticFeedback.selectionClick();
    switch (result) {
      case StudioCaptionSave(:final item):
        final next = editing == null
            ? _project.withCaptionAdded(item)
            : _project.withCaptionUpdated(item);
        _history.commit(next);
        setState(() => _selectedCaptionId = item.id);
      case StudioCaptionDelete(:final id):
        _history.commit(_project.withCaptionDeleted(id));
        if (_selectedCaptionId == id) {
          setState(() => _selectedCaptionId = null);
        }
    }
  }

  Future<void> _openAudioSheet({String? focusTrackId}) async {
    if (_project.clips.isEmpty) return;
    await _player.pause();
    await _audioPlayer.pause();
    if (!mounted) return;
    await showStudioAudioSheet(
      context,
      project: _project,
      selectedClipIndex: _selectedClipIndex,
      missingAudioIds: _missingAudioIds,
      nextId: () => nextStudioId('aud'),
      focusTrackId: focusTrackId,
      onCommit: (updated) {
        HapticFeedback.selectionClick();
        _history.commit(updated);
      },
    );
  }

  Future<void> _openSpeedSheet() async {
    final clip = _selectedClip;
    if (clip == null) return;
    final idx = _selectedClipIndex.clamp(0, _project.clips.length - 1);
    final result = await showStudioSpeedSheet(context, clip: clip);
    if (result == null || !mounted) return;
    HapticFeedback.selectionClick();
    final next = _project.withClipSpeed(
      idx,
      mode: result.mode,
      speed: result.speed,
      curve: result.curve,
    );
    _history.commit(next);
    if (_activePlayerClipIndex == idx && _activePlayerClipId == clip.id) {
      final updated = _project.clips[idx];
      final rate = updated
          .speedAtSourceMs(_player.state.position.inMilliseconds)
          .clamp(kStudioMinSpeed, kStudioMaxSpeed);
      _lastAppliedRate = rate;
      unawaited(_player.setRate(rate));
    }
  }

  /// Hitung overlay transisi visual ringan untuk pratinjau sekuensial.
  ({StudioTransitionType type, double progress, bool isOutgoing})?
  _computeTransitionPreview() {
    final clips = _project.clips;
    if (clips.length < 2) return null;
    for (var i = 0; i < clips.length - 1; i++) {
      final dur = _project.effectiveTransitionMs(i);
      if (dur <= 0) continue;
      final boundary = _project.clipStartGlobalMs(i + 1);
      final half = dur / 2.0;
      if (_playheadMs >= boundary - half && _playheadMs < boundary) {
        final p = ((_playheadMs - (boundary - half)) / half).clamp(0.0, 1.0);
        return (type: clips[i].transition, progress: p, isOutgoing: true);
      }
      if (_playheadMs >= boundary && _playheadMs <= boundary + half) {
        final p = (1.0 - ((_playheadMs - boundary) / half)).clamp(0.0, 1.0);
        return (type: clips[i].transition, progress: p, isOutgoing: false);
      }
    }
    return null;
  }

  Future<void> _openAspectRatioSheet() async {
    final picked = await showModalBottomSheet<StudioAspectRatio>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        final scheme = Theme.of(sheetCtx).colorScheme;
        return SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: AppSpacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                  'Rasio proyek',
                  style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              for (final r in StudioAspectRatio.values)
                ListTile(
                  minTileHeight: 52,
                  leading: Icon(
                    Symbols.aspect_ratio_rounded,
                    color: r == _project.aspectRatio ? scheme.primary : null,
                  ),
                  title: Text(r.label),
                  trailing: r == _project.aspectRatio
                      ? Icon(Symbols.check_rounded, color: scheme.primary)
                      : null,
                  onTap: () => Navigator.pop(sheetCtx, r),
                ),
            ],
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    _history.commit(_project.withAspectRatio(picked));
  }

  Future<void> _renameProjectDialog() async {
    final ctrl = TextEditingController(text: _project.name);
    final nextName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ganti nama proyek'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 60,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (nextName == null || nextName.isEmpty || !mounted) return;
    _history.commit(_project.withName(nextName));
  }

  Future<void> _openExportSheet() async {
    if (_project.clips.isEmpty) {
      _showInfo('Tambahkan minimal 1 klip sebelum mengekspor.');
      return;
    }
    await _player.pause();
    await StudioProjectStore.instance.saveProject(_project);
    if (!mounted) return;

    var resolution = StudioExportResolution.p1080;
    final chosen = await showModalBottomSheet<StudioExportResolution>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final theme = Theme.of(ctx);
          final est = formatCleanBytes(
            estimateExportBytes(
              totalDurationMs: _project.totalDurationMs,
              resolution: resolution,
            ),
          );
          final validCount = _project.clips
              .where((c) => !_missingClipIds.contains(c.id))
              .length;
          return SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Ekspor video gabungan',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    '$validCount klip',
                    'Durasi ${formatRulerTime(_project.totalDurationMs)}',
                    'Rasio ${_project.aspectRatio.label}',
                    if (_project.captions.isNotEmpty)
                      '${_project.captions.length} teks',
                    if (_project.audioTracks.isNotEmpty)
                      '${_project.audioTracks.length} audio',
                  ].join(' · '),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                SegmentedButton<StudioExportResolution>(
                  showSelectedIcon: false,
                  segments: [
                    for (final r in StudioExportResolution.values)
                      ButtonSegment(value: r, label: Text(r.label)),
                  ],
                  selected: {resolution},
                  onSelectionChanged: (s) =>
                      setSheetState(() => resolution = s.first),
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  'Perkiraan ukuran: ~$est (MP4, disimpan ke folder Klip)',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                  ),
                  onPressed: () => Navigator.pop(sheetCtx, resolution),
                  icon: const Icon(Symbols.download_rounded),
                  label: const Text('Mulai ekspor'),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (chosen == null || !mounted) return;
    await _runExport(chosen);
  }

  Future<void> _runExport(StudioExportResolution resolution) async {
    final job = StudioExporter.export(
      project: _project,
      resolution: resolution,
      missingClipIds: _missingClipIds,
      firstClipSize: _firstClipSize,
    );

    final navigator = Navigator.of(context);
    final cancelling = ValueNotifier<bool>(false);
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        isDismissible: false,
        enableDrag: false,
        backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (sheetCtx) => PopScope(
          canPop: false,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ValueListenableBuilder<String>(
                  valueListenable: job.stageLabel,
                  builder: (context, label, _) => Text(
                    label,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                ValueListenableBuilder<double?>(
                  valueListenable: job.progress,
                  builder: (context, p, _) => Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      LinearProgressIndicator(value: p),
                      const SizedBox(height: 6),
                      Text(p == null ? '…' : '${(p * 100).round()}%'),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Align(
                  alignment: Alignment.centerRight,
                  child: ValueListenableBuilder<bool>(
                    valueListenable: cancelling,
                    builder: (context, isCancelling, _) => TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: isCancelling
                          ? null
                          : () {
                              cancelling.value = true;
                              unawaited(job.cancel());
                            },
                      child: Text(isCancelling ? 'Membatalkan…' : 'Batal'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final outcome = await job.result;
    cancelling.dispose();
    job.dispose();
    if (!mounted) return;
    navigator.pop();

    if (outcome.status == StudioExportStatus.cancelled) return;
    if (outcome.status != StudioExportStatus.ok || outcome.savedAsset == null) {
      _showInfo(outcome.errorMessage ?? 'Gagal mengekspor proyek.');
      return;
    }

    final saved = outcome.savedAsset!;
    widget.controller.refreshNow();
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (doneCtx) => Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Video selesai diekspor',
              style: Theme.of(
                doneCtx,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              'Tersimpan di folder Klip (${outcome.engineUsed == 'media3' ? 'Media3' : 'FFmpeg'}).',
              style: Theme.of(doneCtx).textTheme.bodySmall?.copyWith(
                color: Theme.of(doneCtx).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () {
                      Navigator.pop(doneCtx);
                      unawaited(MediaShare.share([saved.id]));
                    },
                    icon: const Icon(Symbols.share_rounded),
                    label: const Text('Bagikan'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () {
                      Navigator.pop(doneCtx);
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => MediaViewerPage(
                            assets: [saved],
                            initialIndex: 0,
                            favorites: widget.favorites,
                            autoPlay: true,
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Symbols.play_arrow_rounded, fill: 1),
                    label: const Text('Buka hasil'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showInfo(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  double _previewAspectRatio() {
    final explicit = _project.aspectRatio.ratio;
    if (explicit != null) return explicit;
    final first = _firstClipSize;
    if (first != null && first.width > 0 && first.height > 0) {
      return first.width / first.height;
    }
    return 16 / 9;
  }

  @override
  Widget build(BuildContext context) {
    final active = _selectedClip;
    final activeMissing = active != null && _missingClipIds.contains(active.id);

    return Theme(
      data: AppTheme.dark(),
      child: Builder(
        builder: (context) {
          final theme = Theme.of(context);
          final scheme = theme.colorScheme;
          return Scaffold(
            backgroundColor: Colors.black,
            appBar: AppBar(
              backgroundColor: Colors.black,
              foregroundColor: Colors.white,
              title: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _renameProjectDialog,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 6,
                  ),
                  child: Text(
                    _project.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              actions: [
                IconButton(
                  tooltip: 'Urungkan',
                  icon: const Icon(Symbols.undo_rounded),
                  onPressed: _history.canUndo ? _history.undo : null,
                ),
                IconButton(
                  tooltip: 'Ulangi',
                  icon: const Icon(Symbols.redo_rounded),
                  onPressed: _history.canRedo ? _history.redo : null,
                ),
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: FilledButton(
                    onPressed: _project.clips.isEmpty ? null : _openExportSheet,
                    child: const Text('Ekspor'),
                  ),
                ),
              ],
            ),
            body: SafeArea(
              top: false,
              child: Column(
                children: [
                  // Area pratinjau sekuensial dengan rasio proyek.
                  Expanded(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: _project.clips.isEmpty
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Symbols.movie_edit_rounded,
                                    size: 48,
                                    color: Colors.white54,
                                  ),
                                  const SizedBox(height: AppSpacing.sm),
                                  const Text(
                                    'Belum ada klip di proyek ini',
                                    style: TextStyle(color: Colors.white70),
                                  ),
                                  const SizedBox(height: AppSpacing.md),
                                  FilledButton.tonalIcon(
                                    onPressed: _addClips,
                                    icon: const Icon(Symbols.add_rounded),
                                    label: const Text('Tambah klip'),
                                  ),
                                ],
                              )
                            : AspectRatio(
                                aspectRatio: _previewAspectRatio(),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerLowest,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: activeMissing
                                      ? Center(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Symbols.broken_image_rounded,
                                                color: scheme.error,
                                                size: 36,
                                              ),
                                              const SizedBox(height: 8),
                                              const Text(
                                                'File klip hilang atau di Sampah',
                                                style: TextStyle(
                                                  color: Colors.white70,
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                      : GestureDetector(
                                          onTap: _togglePlay,
                                          child: Builder(
                                            builder: (context) {
                                              final tp =
                                                  _computeTransitionPreview();
                                              final videoOpacity =
                                                  tp != null &&
                                                      tp.type ==
                                                          StudioTransitionType
                                                              .crossfade
                                                  ? (1.0 - tp.progress * 0.65)
                                                        .clamp(0.2, 1.0)
                                                  : 1.0;
                                              final slideDx =
                                                  tp != null &&
                                                      tp.type ==
                                                          StudioTransitionType
                                                              .slideLeft
                                                  ? (tp.isOutgoing
                                                        ? -tp.progress * 0.18
                                                        : tp.progress * 0.18)
                                                  : 0.0;
                                              final scrimColor = tp == null
                                                  ? null
                                                  : switch (tp.type) {
                                                      StudioTransitionType
                                                          .fadeBlack =>
                                                        Colors.black.withValues(
                                                          alpha: tp.progress,
                                                        ),
                                                      StudioTransitionType
                                                          .fadeWhite =>
                                                        Colors.white.withValues(
                                                          alpha: tp.progress,
                                                        ),
                                                      _ => null,
                                                    };
                                              return LayoutBuilder(
                                                builder: (context, constraints) {
                                                  final pvW =
                                                      constraints.maxWidth;
                                                  final pvH =
                                                      constraints.maxHeight;
                                                  final shortSide = math.min(
                                                    pvW,
                                                    pvH,
                                                  );
                                                  final visibleCaptions = [
                                                    for (final c
                                                        in _project.captions)
                                                      if (c.isVisibleAt(
                                                        _playheadMs,
                                                      ))
                                                        c,
                                                  ];
                                                  return Stack(
                                                    fit: StackFit.expand,
                                                    children: [
                                                      Opacity(
                                                        opacity: videoOpacity,
                                                        child: FractionalTranslation(
                                                          translation: Offset(
                                                            slideDx,
                                                            0,
                                                          ),
                                                          child: Video(
                                                            controller:
                                                                _videoController,
                                                            controls:
                                                                NoVideoControls,
                                                            fill: Colors.black,
                                                          ),
                                                        ),
                                                      ),
                                                      if (scrimColor != null)
                                                        IgnorePointer(
                                                          child: ColoredBox(
                                                            color: scrimColor,
                                                          ),
                                                        ),
                                                      for (final cap
                                                          in visibleCaptions)
                                                        _StudioPreviewCaption(
                                                          key: ValueKey(cap.id),
                                                          caption: cap,
                                                          previewWidth: pvW,
                                                          previewHeight: pvH,
                                                          shortSide: shortSide,
                                                          selected:
                                                              cap.id ==
                                                              _selectedCaptionId,
                                                          onTap: () => setState(
                                                            () =>
                                                                _selectedCaptionId =
                                                                    cap.id,
                                                          ),
                                                          onDoubleTap: () =>
                                                              _openCaptionSheet(
                                                                editing: cap,
                                                              ),
                                                          onDragUpdate: (dxNorm, dyNorm) {
                                                            final moved = cap
                                                                .copyWith(
                                                                  x:
                                                                      cap.x +
                                                                      dxNorm,
                                                                  y:
                                                                      cap.y +
                                                                      dyNorm,
                                                                );
                                                            _history.preview(
                                                              _project
                                                                  .withCaptionUpdated(
                                                                    moved,
                                                                  ),
                                                            );
                                                          },
                                                          onDragEnd: () {
                                                            _history.commit(
                                                              _project,
                                                            );
                                                          },
                                                        ),
                                                      if (!_isPlaying)
                                                        IgnorePointer(
                                                          child: Center(
                                                            child: Container(
                                                              width: 56,
                                                              height: 56,
                                                              decoration:
                                                                  const BoxDecoration(
                                                                    color: Color(
                                                                      0x88000000,
                                                                    ),
                                                                    shape: BoxShape
                                                                        .circle,
                                                                  ),
                                                              child: const Icon(
                                                                Symbols
                                                                    .play_arrow_rounded,
                                                                fill: 1,
                                                                size: 34,
                                                                color: Colors
                                                                    .white,
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                    ],
                                                  );
                                                },
                                              );
                                            },
                                          ),
                                        ),
                                ),
                              ),
                      ),
                    ),
                  ),
                  // Transport bar & zoom timeline.
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: _isPlaying ? 'Jeda' : 'Putar proyek',
                          constraints: const BoxConstraints.tightFor(
                            width: 48,
                            height: 48,
                          ),
                          icon: Icon(
                            _isPlaying
                                ? Symbols.pause_rounded
                                : Symbols.play_arrow_rounded,
                            fill: 1,
                            color: Colors.white,
                          ),
                          onPressed: _project.clips.isEmpty
                              ? null
                              : _togglePlay,
                        ),
                        Text(
                          '${formatRulerTime(_playheadMs)} / ${formatRulerTime(_project.totalDurationMs)}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: Colors.white,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Perkecil timeline',
                          constraints: const BoxConstraints.tightFor(
                            width: 48,
                            height: 48,
                          ),
                          icon: const Icon(Symbols.zoom_out_rounded, size: 20),
                          onPressed: _zoom <= 1.0
                              ? null
                              : () => setState(
                                  () => _zoom = (_zoom - 0.75).clamp(1.0, 4.0),
                                ),
                        ),
                        Text(
                          '${_zoom.toStringAsFixed(1)}×',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: Colors.white70,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Perbesar timeline',
                          constraints: const BoxConstraints.tightFor(
                            width: 48,
                            height: 48,
                          ),
                          icon: const Icon(Symbols.zoom_in_rounded, size: 20),
                          onPressed: _zoom >= 4.0
                              ? null
                              : () => setState(
                                  () => _zoom = (_zoom + 0.75).clamp(1.0, 4.0),
                                ),
                        ),
                      ],
                    ),
                  ),
                  // Timeline multi-klip horizontal.
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLowest,
                    ),
                    child: StudioTimeline(
                      project: _project,
                      selectedClipIndex: _selectedClipIndex,
                      missingClipIds: _missingClipIds,
                      missingAudioIds: _missingAudioIds,
                      selectedCaptionId: _selectedCaptionId,
                      playheadMs: _playheadMs,
                      zoom: _zoom,
                      onSelectClip: _selectClip,
                      onSeekGlobal: _seekGlobal,
                      onTrimPreview: _onTrimPreview,
                      onTrimCommit: _onTrimCommit,
                      onTrimCancel: _onTrimCancel,
                      onTapTransition: _openTransitionSheet,
                      onTapCaption: (cap) {
                        setState(() => _selectedCaptionId = cap.id);
                        unawaited(_openCaptionSheet(editing: cap));
                      },
                      onTapAudioTrack: (track) =>
                          unawaited(_openAudioSheet(focusTrackId: track.id)),
                    ),
                  ),
                  // Bar alat klip bawah (scrollable, ≥ 48 dp).
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLow,
                      border: Border(
                        top: BorderSide(color: scheme.outlineVariant),
                      ),
                    ),
                    child: SizedBox(
                      height: 68,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.xs,
                        ),
                        child: Row(
                          children: [
                            _StudioToolButton(
                              icon: Symbols.add_rounded,
                              label: 'Tambah',
                              onTap: _addClips,
                            ),
                            _StudioToolButton(
                              icon: Symbols.content_cut_rounded,
                              label: 'Bagi',
                              onTap: _project.clips.isEmpty
                                  ? null
                                  : _splitAtPlayhead,
                            ),
                            _StudioToolButton(
                              icon: Symbols.speed_rounded,
                              label: 'Kecepatan',
                              onTap: _project.clips.isEmpty
                                  ? null
                                  : _openSpeedSheet,
                            ),
                            _StudioToolButton(
                              icon: Symbols.title_rounded,
                              label: 'Teks',
                              onTap: _project.clips.isEmpty
                                  ? null
                                  : () => _openCaptionSheet(),
                            ),
                            _StudioToolButton(
                              icon: Symbols.music_note_rounded,
                              label: 'Audio',
                              onTap: _project.clips.isEmpty
                                  ? null
                                  : () => _openAudioSheet(),
                            ),
                            _StudioToolButton(
                              icon: Symbols.auto_awesome_motion_rounded,
                              label: 'Transisi',
                              onTap:
                                  _project.clips.length < 2 ||
                                      _selectedClipIndex >=
                                          _project.clips.length - 1
                                  ? null
                                  : () => _openTransitionSheet(
                                      _selectedClipIndex,
                                    ),
                            ),
                            _StudioToolButton(
                              icon: Symbols.content_copy_rounded,
                              label: 'Duplikat',
                              onTap: _project.clips.isEmpty
                                  ? null
                                  : _duplicateSelected,
                            ),
                            _StudioToolButton(
                              icon: Symbols.swap_horiz_rounded,
                              label: 'Urutkan',
                              onTap: _project.clips.length < 2
                                  ? null
                                  : _openReorderSheet,
                            ),
                            _StudioToolButton(
                              icon: Symbols.delete_rounded,
                              label: 'Hapus',
                              onTap: _project.clips.isEmpty
                                  ? null
                                  : _deleteSelected,
                            ),
                            _StudioToolButton(
                              icon: Symbols.aspect_ratio_rounded,
                              label: _project.aspectRatio.label,
                              onTap: _openAspectRatioSheet,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _StudioPreviewCaption extends StatelessWidget {
  const _StudioPreviewCaption({
    super.key,
    required this.caption,
    required this.previewWidth,
    required this.previewHeight,
    required this.shortSide,
    required this.selected,
    required this.onTap,
    required this.onDoubleTap,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  final StudioCaptionItem caption;
  final double previewWidth;
  final double previewHeight;
  final double shortSide;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
  final void Function(double dxNorm, double dyNorm) onDragUpdate;
  final VoidCallback onDragEnd;

  @override
  Widget build(BuildContext context) {
    final fontSize = studioCaptionFontSize(shortSide, caption.sizeScale);
    final style = studioCaptionTextStyle(
      shortSide: shortSide,
      caption: caption,
    );
    final bgColor = studioCaptionBgColor(caption.bgStyle);
    final padX = bgColor == null ? fontSize * 0.25 : fontSize * 0.52;
    final padY = bgColor == null ? fontSize * 0.22 : fontSize * 0.28;
    final alignX = caption.x * 2.0 - 1.0;
    final alignY = caption.y * 2.0 - 1.0;

    return Align(
      alignment: Alignment(alignX, alignY),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: previewWidth * 0.88),
        child: Semantics(
          button: true,
          label: 'Caption ${caption.text}',
          hint: 'Seret untuk pindah, ketuk dua kali untuk edit',
          child: GestureDetector(
            onTap: onTap,
            onDoubleTap: onDoubleTap,
            onPanUpdate: (d) {
              if (previewWidth <= 0 || previewHeight <= 0) return;
              onDragUpdate(
                d.delta.dx / previewWidth,
                d.delta.dy / previewHeight,
              );
            },
            onPanEnd: (_) => onDragEnd(),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: padX, vertical: padY),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(fontSize * 0.42),
                border: selected
                    ? Border.all(
                        color: Theme.of(context).colorScheme.primary,
                        width: 1.5,
                      )
                    : null,
              ),
              child: Text(
                caption.text,
                textAlign: TextAlign.center,
                style: style,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StudioToolButton extends StatelessWidget {
  const _StudioToolButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    final fg = enabled ? Colors.white : Colors.white38;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: SizedBox(
          width: 68,
          height: 60,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: fg, size: 22),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                style: Theme.of(
                  context,
                ).textTheme.labelSmall?.copyWith(color: fg),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StudioVideoPickerPage extends StatefulWidget {
  const _StudioVideoPickerPage({
    required this.controller,
    required this.minCount,
  });

  final GalleryController controller;
  final int minCount;

  @override
  State<_StudioVideoPickerPage> createState() => _StudioVideoPickerPageState();
}

class _StudioVideoPickerPageState extends State<_StudioVideoPickerPage> {
  final ScrollController _scroll = ScrollController();
  final List<AssetEntity> _videos = [];
  final List<AssetEntity> _picked = [];
  Map<String, int> _indexOf = const {};
  int _page = 0;
  bool _hasMore = false;
  bool _loadingMore = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadVideos());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _rebuildIndex() {
    _indexOf = {for (var i = 0; i < _videos.length; i++) _videos[i].id: i};
  }

  Future<void> _loadVideos() async {
    try {
      final trashed = MediaTrash.trashedIds;
      final raw = await widget.controller.loadVideoPage(0);
      if (!mounted) return;
      setState(() {
        _videos
          ..clear()
          ..addAll(raw.where((a) => !trashed.contains(a.id)));
        _rebuildIndex();
        _page = 0;
        _hasMore = raw.length >= GalleryRepository.pageSize;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;
    setState(() => _loadingMore = true);
    try {
      final nextPage = _page + 1;
      final raw = await widget.controller.loadVideoPage(nextPage);
      if (!mounted) return;
      final trashed = MediaTrash.trashedIds;
      final seen = _indexOf.keys.toSet();
      final added = [
        for (final a in raw)
          if (!trashed.contains(a.id) && seen.add(a.id)) a,
      ];
      setState(() {
        _videos.addAll(added);
        _rebuildIndex();
        _page = nextPage;
        _hasMore = raw.length >= GalleryRepository.pageSize;
      });
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _toggle(AssetEntity asset) {
    HapticFeedback.selectionClick();
    setState(() {
      final idx = _picked.indexWhere((a) => a.id == asset.id);
      if (idx >= 0) {
        _picked.removeAt(idx);
      } else {
        _picked.add(asset);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _picked.isEmpty ? 'Pilih video' : '${_picked.length} dipilih',
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: FilledButton(
              onPressed: _picked.length < widget.minCount
                  ? null
                  : () => Navigator.pop(context, List<AssetEntity>.of(_picked)),
              child: const Text('Lanjut'),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _videos.isEmpty
          ? const Center(child: Text('Belum ada video di perangkat.'))
          : NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification.metrics.axis == Axis.vertical &&
                    notification.metrics.pixels >
                        notification.metrics.maxScrollExtent - 800) {
                  unawaited(_loadMore());
                }
                return false;
              },
              child: GridView.builder(
                controller: _scroll,
                padding: const EdgeInsets.all(AppSpacing.sm),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 4,
                  mainAxisSpacing: 4,
                ),
                itemCount: _videos.length,
                findChildIndexCallback: (key) =>
                    key is ValueKey<String> ? _indexOf[key.value] : null,
                itemBuilder: (context, index) {
                  final asset = _videos[index];
                  final pickIdx = _picked.indexWhere((a) => a.id == asset.id);
                  final selected = pickIdx >= 0;
                  return Stack(
                    key: ValueKey(asset.id),
                    fit: StackFit.expand,
                    children: [
                      AssetTile(
                        key: ValueKey('tile_${asset.id}'),
                        asset: asset,
                        onTap: () => _toggle(asset),
                      ),
                      if (selected)
                        IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: scheme.primary,
                                width: 3,
                              ),
                            ),
                            child: Align(
                              alignment: Alignment.topRight,
                              child: Container(
                                margin: const EdgeInsets.all(6),
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: scheme.primary,
                                  shape: BoxShape.circle,
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  '${pickIdx + 1}',
                                  style: TextStyle(
                                    color: scheme.onPrimary,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
    );
  }
}
