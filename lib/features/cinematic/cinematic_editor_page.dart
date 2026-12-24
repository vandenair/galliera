import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/cinematic_detector.dart';
import '../../data/cinematic_store.dart';
import '../../data/clip_cutter.dart';
import '../../data/media_kit_init.dart';
import '../../data/rust_bridge.dart';
import '../../player/widgets/cinematic_bars.dart';

String _formatMmSs(int ms) {
  final clamped = ms < 0 ? 0 : ms;
  final totalSec = clamped ~/ 1000;
  final h = totalSec ~/ 3600;
  final m = (totalSec ~/ 60) % 60;
  final s = totalSec % 60;
  final core =
      '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  return h > 0 ? '$h:$core' : core;
}

/// Editor segmen Mode Sinematik terpisah dari trimmer Potong Klip (Fase 6A-2).
class CinematicEditorPage extends StatefulWidget {
  const CinematicEditorPage({
    super.key,
    required this.asset,
    this.initialPosition,
  });

  final AssetEntity asset;
  final Duration? initialPosition;

  @override
  State<CinematicEditorPage> createState() => _CinematicEditorPageState();
}

class _CinematicEditorPageState extends State<CinematicEditorPage> {
  static const int _minSegmentMs = 1000;
  static const int _defaultSegmentMs = 5000;
  static const int _stripFrames = 12;
  static const List<({double pct, String label})> _barPresets = [
    (pct: 0.10, label: '10% Standar'),
    (pct: 0.12, label: '12% (2.39:1)'),
    (pct: 0.15, label: '15% Lebar'),
  ];

  late final Player _player;
  late final VideoController _controller;
  final List<StreamSubscription<Object?>> _subs = [];
  final ValueNotifier<Duration> _playhead = ValueNotifier(Duration.zero);

  bool _storeLoaded = false;
  bool _ready = false;
  bool _failed = false;
  bool _dirty = false;
  bool _detecting = false;
  bool _cancelDetect = false;
  double _detectProgress = 0;

  Duration _total = Duration.zero;
  List<CinematicSegment> _segments = [];
  int? _selectedIndex;
  List<Uint8List> _strip = const [];

  @override
  void initState() {
    super.initState();
    ensureMediaKitInitialized();
    _player = Player();
    _controller = VideoController(_player);
    _subs.add(_player.stream.position.listen((p) => _playhead.value = p));
    _subs.add(_player.stream.playing.listen((_) {
      if (mounted) setState(() {});
    }));
    _subs.add(_player.stream.duration.listen((d) {
      if (d > Duration.zero && mounted && _total != d) {
        setState(() => _total = d);
      }
    }));
    unawaited(_open());
    unawaited(_loadStrip());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_storeLoaded) return;
    _storeLoaded = true;
    final existing = CinematicScope.of(context).segmentsOf(widget.asset.id);
    _segments = List<CinematicSegment>.from(existing);
    if (_segments.isNotEmpty) _selectedIndex = 0;
  }

  @override
  void dispose() {
    _cancelDetect = true;
    for (final sub in _subs) {
      sub.cancel();
    }
    _player.dispose();
    _playhead.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final file = await widget.asset.file;
      if (!mounted) return;
      if (file == null || !await file.exists()) {
        setState(() => _failed = true);
        return;
      }
      final start = widget.initialPosition ?? Duration.zero;
      await _player.open(Media(file.path, start: start), play: false);
      final dur = _player.state.duration > Duration.zero
          ? _player.state.duration
          : widget.asset.videoDuration;
      if (!mounted) return;
      setState(() {
        _total = dur;
        _playhead.value = start;
        _ready = true;
      });
    } catch (e) {
      debugPrint('[Sinematik] buka video gagal: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _loadStrip() async {
    final frames = await ClipCutter.frames(
      widget.asset.id,
      count: _stripFrames,
      size: 240,
    );
    if (mounted) setState(() => _strip = frames);
  }

  CinematicSegment? _segmentAt(Duration pos) {
    for (final seg in _segments) {
      if (seg.contains(pos)) return seg;
    }
    return null;
  }

  Future<void> _togglePlay() async {
    if (!_ready) return;
    if (_player.state.playing) {
      await _player.pause();
    } else {
      await _player.play();
    }
  }

  void _seekToMs(int ms) {
    final totalMs = _total.inMilliseconds;
    if (totalMs <= 0) return;
    final clamped = Duration(milliseconds: ms.clamp(0, totalMs));
    _playhead.value = clamped;
    unawaited(_player.seek(clamped));
  }

  void _addMoment() {
    final totalMs = _total.inMilliseconds;
    if (totalMs < _minSegmentMs) return;
    final posMs = _playhead.value.inMilliseconds.clamp(
      0,
      totalMs - _minSegmentMs,
    );
    final endMs = (posMs + _defaultSegmentMs).clamp(
      posMs + _minSegmentMs,
      totalMs,
    );
    final added = CinematicSegment(
      assetId: widget.asset.id,
      startMs: posMs,
      endMs: endMs,
      barPct: kCinematicBarPct,
      transitionMs: kCinematicTransitionMs,
    );
    HapticFeedback.selectionClick();
    setState(() {
      _segments = [..._segments, added]
        ..sort((a, b) => a.startMs.compareTo(b.startMs));
      _selectedIndex = _segments.indexOf(added);
      _dirty = true;
    });
  }

  void _updateSelected(CinematicSegment updated) {
    final idx = _selectedIndex;
    if (idx == null || idx < 0 || idx >= _segments.length) return;
    final next = List<CinematicSegment>.from(_segments);
    next[idx] = updated;
    next.sort((a, b) => a.startMs.compareTo(b.startMs));
    setState(() {
      _segments = next;
      _selectedIndex = next.indexOf(updated);
      _dirty = true;
    });
  }

  void _deleteSelected() {
    final idx = _selectedIndex;
    if (idx == null || idx < 0 || idx >= _segments.length) return;
    HapticFeedback.selectionClick();
    setState(() {
      _segments.removeAt(idx);
      _selectedIndex = _segments.isEmpty
          ? null
          : idx.clamp(0, _segments.length - 1);
      _dirty = true;
    });
  }

  Future<void> _autoDetect() async {
    if (_detecting || _total.inMilliseconds < _minSegmentMs) return;
    await _player.pause();
    setState(() {
      _detecting = true;
      _cancelDetect = false;
      _detectProgress = 0;
    });

    final detected = await CinematicDetector.detect(
      assetId: widget.asset.id,
      duration: _total,
      isCancelled: () => _cancelDetect || !mounted,
      onProgress: (p) {
        if (mounted) setState(() => _detectProgress = p);
      },
    );

    if (!mounted) return;
    final wasCancelled = _cancelDetect;
    setState(() => _detecting = false);
    if (wasCancelled) return;

    if (detected.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Tidak ditemukan segmen letterbox otomatis'),
            persist: false,
          ),
        );
      return;
    }

    if (_segments.isNotEmpty) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Ditemukan ${detected.length} segmen'),
          content: const Text(
            'Ganti seluruh segmen saat ini dengan hasil deteksi otomatis?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Batal'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Ganti'),
            ),
          ],
        ),
      );
      if (replace != true || !mounted) return;
    }

    setState(() {
      _segments = detected;
      _selectedIndex = detected.isNotEmpty ? 0 : null;
      _dirty = true;
    });
    _seekToMs(detected.first.startMs);
  }

  Future<void> _save() async {
    await _player.pause();
    if (!mounted) return;
    CinematicScope.of(context).replaceSegments(widget.asset.id, _segments);
    _dirty = false;
    Navigator.of(context).pop(true);
  }

  Future<void> _confirmDiscard() async {
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Buang perubahan?'),
        content: const Text('Perubahan momen sinematik belum disimpan.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Buang'),
          ),
        ],
      ),
    );
    if (leave == true && mounted) {
      _cancelDetect = true;
      Navigator.of(context).pop(false);
    }
  }

  Size _videoSize() {
    final w = (_player.state.width ?? widget.asset.width).toDouble();
    final h = (_player.state.height ?? widget.asset.height).toDouble();
    if (w > 0 && h > 0) return Size(w, h);
    return const Size(16, 9);
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: AppTheme.dark(),
      child: Builder(builder: _buildScaffold),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final selected =
        _selectedIndex != null &&
            _selectedIndex! >= 0 &&
            _selectedIndex! < _segments.length
        ? _segments[_selectedIndex!]
        : null;

    return PopScope(
      canPop: !_dirty && !_detecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmDiscard());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          leading: IconButton(
            icon: const Icon(Symbols.close_rounded),
            tooltip: 'Tutup',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          title: const Text('Momen sinematik'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: FilledButton(
                onPressed: _ready && !_detecting ? _save : null,
                child: const Text('Simpan'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              Expanded(child: _buildPreview()),
              _buildToolbar(scheme),
              _buildTimeline(scheme),
              if (_detecting)
                _buildDetectProgress(scheme)
              else if (selected != null)
                _buildSegmentEditor(context, selected)
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.md,
                    AppSpacing.lg,
                    AppSpacing.lg,
                  ),
                  child: Text(
                    _segments.isEmpty
                        ? 'Ketuk "+ Momen" atau "Deteksi otomatis" untuk menandai adegan sinematik.'
                        : 'Ketuk salah satu blok momen di timeline untuk mengedit rentang & tinggi bar.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPreview() {
    if (_failed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Symbols.videocam_off_rounded,
              size: 48,
              color: Colors.white.withValues(alpha: 0.6),
            ),
            const SizedBox(height: AppSpacing.md),
            const Text(
              'Video ini tidak bisa dibuka',
              style: TextStyle(color: Colors.white),
            ),
          ],
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _togglePlay,
          child: ValueListenableBuilder<Duration>(
            valueListenable: _playhead,
            builder: (context, pos, _) {
              final activeSeg = _segmentAt(pos);
              return CinematicVideoStage(
                active: activeSeg != null,
                barPct: activeSeg?.barPct ?? kCinematicBarPct,
                transitionMs: 180,
                transition: activeSeg != null
                    ? CinematicTransitionKind.resumeFade
                    : CinematicTransitionKind.instant,
                userFit: BoxFit.contain,
                videoSize: _videoSize(),
                videoBuilder: (fit) => Video(
                  controller: _controller,
                  controls: NoVideoControls,
                  fit: fit,
                  fill: Colors.transparent,
                ),
              );
            },
          ),
        ),
        if (!_ready)
          const Center(child: CircularProgressIndicator())
        else
          IgnorePointer(
            child: Center(
              child: AnimatedOpacity(
                opacity: _player.state.playing ? 0 : 1,
                duration: const Duration(milliseconds: 150),
                child: Container(
                  width: 60,
                  height: 60,
                  decoration: const BoxDecoration(
                    color: Color(0x66000000),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Symbols.play_arrow_rounded,
                    fill: 1,
                    size: 36,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildToolbar(ColorScheme scheme) {
    final rustReady = RustBridge.instance.isAvailable;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sm,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: _player.state.playing ? 'Jeda' : 'Putar',
            icon: Icon(
              _player.state.playing
                  ? Symbols.pause_rounded
                  : Symbols.play_arrow_rounded,
              fill: 1,
            ),
            onPressed: _ready && !_detecting ? _togglePlay : null,
          ),
          ValueListenableBuilder<Duration>(
            valueListenable: _playhead,
            builder: (_, pos, _) => Text(
              '${_formatMmSs(pos.inMilliseconds)} / ${_formatMmSs(_total.inMilliseconds)}',
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: AppSpacing.xs,
                runSpacing: AppSpacing.xs,
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (rustReady)
                    Tooltip(
                      message: 'Deteksi otomatis via Rust',
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.padded,
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                          ),
                        ),
                        onPressed: _ready && !_detecting ? _autoDetect : null,
                        icon: const Icon(Symbols.auto_awesome_rounded, size: 18),
                        label: const Text('Deteksi'),
                      ),
                    ),
                  FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.padded,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                      ),
                    ),
                    onPressed: _ready && !_detecting ? _addMoment : null,
                    icon: const Icon(Symbols.add_rounded, size: 18),
                    label: const Text('Momen'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeline(ColorScheme scheme) {
    final totalMs = _total.inMilliseconds;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: Column(
        children: [
          SizedBox(
            height: 56,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                void scrubAt(double dx) {
                  if (totalMs <= 0 || width <= 0) return;
                  final ratio = (dx / width).clamp(0.0, 1.0);
                  _seekToMs((ratio * totalMs).round());
                }

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) => scrubAt(d.localPosition.dx),
                  onHorizontalDragUpdate: (d) => scrubAt(d.localPosition.dx),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Filmstrip latar
                        if (_strip.isEmpty)
                          ColoredBox(color: scheme.surfaceContainerHigh)
                        else
                          Row(
                            children: [
                              for (final frame in _strip)
                                Expanded(
                                  child: Image.memory(
                                    frame,
                                    fit: BoxFit.cover,
                                    height: double.infinity,
                                    gaplessPlayback: true,
                                    filterQuality: FilterQuality.low,
                                    excludeFromSemantics: true,
                                  ),
                                ),
                            ],
                          ),
                        // Blok momen sinematik di atas filmstrip
                        if (totalMs > 0)
                          for (var i = 0; i < _segments.length; i++)
                            Builder(
                              builder: (_) {
                                final seg = _segments[i];
                                final isSelected = i == _selectedIndex;
                                final left = (seg.startMs / totalMs) * width;
                                final right = (seg.endMs / totalMs) * width;
                                final segWidth = (right - left).clamp(
                                  12.0,
                                  width,
                                );
                                return Positioned(
                                  left: left.clamp(0.0, width - segWidth),
                                  top: 0,
                                  bottom: 0,
                                  width: segWidth,
                                  child: GestureDetector(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      setState(() => _selectedIndex = i);
                                      _seekToMs(seg.startMs);
                                    },
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color:
                                            (isSelected
                                                    ? scheme.primary
                                                    : scheme.secondaryContainer)
                                                .withValues(alpha: 0.45),
                                        border: Border.all(
                                          color: isSelected
                                              ? scheme.primary
                                              : Colors.white70,
                                          width: isSelected ? 2 : 1,
                                        ),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                        // Garis playhead
                        if (totalMs > 0)
                          ValueListenableBuilder<Duration>(
                            valueListenable: _playhead,
                            builder: (_, pos, _) {
                              final x = (pos.inMilliseconds / totalMs).clamp(
                                0.0,
                                1.0,
                              );
                              return Positioned(
                                left: (x * width - 1.5).clamp(0.0, width - 3),
                                top: 0,
                                bottom: 0,
                                child: const SizedBox(
                                  width: 3,
                                  child: ColoredBox(color: Colors.white),
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
        ],
      ),
    );
  }

  Widget _buildDetectProgress(ColorScheme scheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Menganalisis frame dengan Rust… ${(_detectProgress * 100).round()}%',
                  style: TextStyle(color: scheme.onSurface, fontSize: 13),
                ),
                const SizedBox(height: AppSpacing.xs),
                LinearProgressIndicator(value: _detectProgress),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          TextButton(
            onPressed: () => setState(() => _cancelDetect = true),
            child: const Text('Batal'),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentEditor(BuildContext context, CinematicSegment selected) {
    final totalMs = _total.inMilliseconds;
    final scheme = Theme.of(context).colorScheme;
    final maxMs = totalMs > _minSegmentMs ? totalMs.toDouble() : 1000.0;
    final startVal = selected.startMs.toDouble().clamp(0.0, maxMs);
    final endVal = selected.endMs.toDouble().clamp(startVal, maxMs);

    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                '${_formatMmSs(selected.startMs)} – ${_formatMmSs(selected.endMs)}',
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    spacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.end,
                    children: [
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () {
                          final posMs = _playhead.value.inMilliseconds.clamp(
                            0,
                            selected.endMs - _minSegmentMs,
                          );
                          _updateSelected(
                            CinematicSegment(
                              id: selected.id,
                              assetId: selected.assetId,
                              startMs: posMs,
                              endMs: selected.endMs,
                              barPct: selected.barPct,
                              transitionMs: selected.transitionMs,
                            ),
                          );
                        },
                        child: const Text('Set awal'),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () {
                          final posMs = _playhead.value.inMilliseconds.clamp(
                            selected.startMs + _minSegmentMs,
                            totalMs,
                          );
                          _updateSelected(
                            CinematicSegment(
                              id: selected.id,
                              assetId: selected.assetId,
                              startMs: selected.startMs,
                              endMs: posMs,
                              barPct: selected.barPct,
                              transitionMs: selected.transitionMs,
                            ),
                          );
                        },
                        child: const Text('Set akhir'),
                      ),
                      IconButton(
                        tooltip: 'Hapus segmen',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Symbols.delete_rounded),
                        color: scheme.error,
                        onPressed: _deleteSelected,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          RangeSlider(
            min: 0,
            max: maxMs,
            values: RangeValues(startVal, endVal),
            onChanged: (values) {
              final s = values.start.round();
              final e = values.end.round();
              if (e - s < _minSegmentMs) return;
              _updateSelected(
                CinematicSegment(
                  id: selected.id,
                  assetId: selected.assetId,
                  startMs: s,
                  endMs: e,
                  barPct: selected.barPct,
                  transitionMs: selected.transitionMs,
                ),
              );
            },
          ),
          Wrap(
            spacing: AppSpacing.xs,
            children: [
              for (final preset in _barPresets)
                ChoiceChip(
                  label: Text(preset.label),
                  selected: (selected.barPct - preset.pct).abs() < 0.01,
                  onSelected: (_) {
                    HapticFeedback.selectionClick();
                    _updateSelected(
                      CinematicSegment(
                        id: selected.id,
                        assetId: selected.assetId,
                        startMs: selected.startMs,
                        endMs: selected.endMs,
                        barPct: preset.pct,
                        transitionMs: selected.transitionMs,
                      ),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}
