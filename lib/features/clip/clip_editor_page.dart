import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/cinematic_store.dart';
import '../../data/clip_cutter.dart';
import '../../data/clip_origin_store.dart';
import '../../data/media_kit_init.dart';
import '../../data/media_saver.dart';
import '../../data/media_share.dart';
import '../cinematic/cinematic_editor_page.dart';
import '../gif/gif_trimmer.dart';
import '../virtual_albums/virtual_album_scope.dart';

/// Waktu presisi `mm:ss.mmm` (atau `h:mm:ss.mmm`).
String formatClipTime(Duration d) {
  final ms = d.inMilliseconds;
  final h = ms ~/ 3600000;
  final m = (ms ~/ 60000) % 60;
  final s = (ms ~/ 1000) % 60;
  final f = ms % 1000;
  final core =
      '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
      '.${f.toString().padLeft(3, '0')}';
  return h > 0 ? '$h:$core' : core;
}

enum _Handle { start, end }

/// Potong klip (Fase 5b): pilih rentang dari satu video, simpan sebagai
/// video baru di folder Klip. Halaman tetap terbuka setelah simpan agar bisa
/// memotong lagi / membagikan klip terakhir. Selalu gelap, seperti viewer.
class ClipEditorPage extends StatefulWidget {
  const ClipEditorPage({
    super.key,
    required this.asset,
    this.initialStart,
    this.initialEnd,
    this.pickRangeOnly = false,
  });

  final AssetEntity asset;

  /// Awal rentang ("Potong dari sini" di pemutar / edit keranjang); null = awal video.
  final Duration? initialStart;

  /// Akhir rentang (dipakai saat edit rentang dari Checkout Klip); null = akhir video.
  final Duration? initialEnd;

  /// Jika true, hanya memilih & mengembalikan `(start, end)` tanpa merender file.
  final bool pickRangeOnly;

  @override
  State<ClipEditorPage> createState() => _ClipEditorPageState();
}

class _ClipEditorPageState extends State<ClipEditorPage> {
  static const _minLength = Duration(milliseconds: 500);
  static const _stripFrames = 12;

  late final Player _player;
  late final VideoController _controller;
  final List<StreamSubscription<Object?>> _subs = [];
  final ValueNotifier<Duration?> _playhead = ValueNotifier(null);

  String? _path;
  bool _ready = false;
  bool _failed = false;

  Duration _total = Duration.zero;
  Duration _start = Duration.zero;
  Duration _end = Duration.zero;
  Duration _initialStart = Duration.zero;
  Duration _initialEnd = Duration.zero;
  _Handle _active = _Handle.start;

  List<Uint8List> _strip = const [];
  ClipMode _mode = ClipMode.precise;
  bool _burnCinematic = false;

  ClipJob? _job;

  /// Rentang + mode yang terakhir disimpan (null = belum pernah simpan).
  (Duration, Duration, ClipMode)? _saved;
  AssetEntity? _lastSaved;
  Uint8List? _savedPreview;
  Timer? _savedPreviewTimer;

  bool _seekInFlight = false;
  Duration? _pendingSeek;
  bool _looping = false;

  bool get _busy => _job != null;

  /// Rentang berubah sejak dibuka / sejak simpan terakhir.
  bool get _dirty {
    final saved = _saved;
    return saved == null
        ? _start != _initialStart || _end != _initialEnd
        : _start != saved.$1 || _end != saved.$2;
  }

  /// Rentang & mode ini sudah disimpan (Simpan dinonaktifkan).
  bool get _alreadySaved => _saved == (_start, _end, _mode);

  @override
  void initState() {
    super.initState();
    ensureMediaKitInitialized();
    _player = Player();
    _controller = VideoController(_player);
    unawaited(_open());
    unawaited(_loadStrip());
  }

  @override
  void dispose() {
    unawaited(_job?.cancel());
    for (final sub in _subs) {
      sub.cancel();
    }
    _savedPreviewTimer?.cancel();
    _player.dispose();
    _playhead.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Pemutar
  // ---------------------------------------------------------------------------

  Future<void> _open() async {
    File? file;
    try {
      file = await widget.asset.file;
    } catch (_) {}
    if (!mounted) return;
    if (file == null || !file.existsSync()) {
      setState(() => _failed = true);
      return;
    }
    _path = file.path;
    _subs
      ..add(_player.stream.duration.listen(_onDuration))
      ..add(_player.stream.position.listen(_onPosition))
      ..add(
        _player.stream.playing.listen((_) {
          if (mounted) setState(() {});
        }),
      );
    try {
      await _player.open(Media(file.path), play: false);
    } catch (e) {
      debugPrint('[Klip] buka gagal: $e');
      if (mounted) setState(() => _failed = true);
      return;
    }
    _onDuration(_player.state.duration);
  }

  /// Durasi pasti dari pemutar (durasi MediaStore dibulatkan ke detik).
  void _onDuration(Duration d) {
    if (d <= Duration.zero || _ready || !mounted) return;
    final latestStart = d > _minLength ? d - _minLength : Duration.zero;
    final start = _clamp(
      widget.initialStart ?? Duration.zero,
      Duration.zero,
      latestStart,
    );
    final end = widget.initialEnd != null
        ? _clamp(widget.initialEnd!, start + _minLength, d)
        : d;
    setState(() {
      _total = d;
      _start = _initialStart = start;
      _end = _initialEnd = end;
      _ready = true;
    });
    _requestSeek(start);
  }

  void _onPosition(Duration position) {
    _playhead.value = position;
    // Putar rentang berulang.
    if (_player.state.playing && position >= _end && !_looping) {
      _looping = true;
      _player.seek(_start).whenComplete(() => _looping = false);
    }
  }

  Future<void> _togglePlay() async {
    if (!_ready || _busy) return;
    if (_player.state.playing) {
      await _player.pause();
      return;
    }
    final pos = _player.state.position;
    if (pos < _start || pos >= _end - _frameStep) await _player.seek(_start);
    await _player.play();
  }

  /// Durasi satu frame dari fps track video; cadangan 30 fps.
  Duration get _frameStep {
    final state = _player.state;
    var fps = state.track.video.fps;
    if (fps == null || fps <= 0) {
      fps = state.tracks.video
          .map((t) => t.fps)
          .firstWhere((f) => f != null && f > 0, orElse: () => 30);
    }
    return Duration(
      microseconds: (Duration.microsecondsPerSecond / fps!).round(),
    );
  }

  /// Seek berantai: satu seek berjalan, sisanya hanya target terakhir.
  Future<void> _requestSeek(Duration target) async {
    if (_seekInFlight) {
      _pendingSeek = target;
      return;
    }
    _seekInFlight = true;
    var next = target;
    while (mounted) {
      try {
        await _player.seek(next);
      } catch (e) {
        debugPrint('[Klip] seek gagal: $e');
      }
      final pending = _pendingSeek;
      _pendingSeek = null;
      if (pending == null || pending == next) break;
      next = pending;
    }
    _seekInFlight = false;
  }

  static Duration _clamp(Duration v, Duration lo, Duration hi) =>
      v < lo ? lo : (v > hi ? hi : v);

  Future<void> _loadStrip() async {
    final frames = await ClipCutter.frames(
      widget.asset.id,
      count: _stripFrames,
      size: 240,
    );
    if (mounted) setState(() => _strip = frames);
  }

  // ---------------------------------------------------------------------------
  // Rentang
  // ---------------------------------------------------------------------------

  void _onTrimChanged(Duration start, Duration end) {
    final handle = start == _start && end != _end ? _Handle.end : _Handle.start;
    if (_player.state.playing) _player.pause();
    setState(() {
      _start = start;
      _end = end;
      _active = handle;
    });
    _requestSeek(handle == _Handle.start ? start : end);
  }

  void _selectHandle(_Handle handle) {
    if (!_ready || _busy) return;
    if (_player.state.playing) _player.pause();
    setState(() => _active = handle);
    _requestSeek(handle == _Handle.start ? _start : _end);
  }

  /// Geser handle aktif satu frame ([direction] −1 / 1).
  void _nudge(int direction) {
    if (!_ready || _busy) return;
    if (_player.state.playing) _player.pause();
    final step = _frameStep * direction;
    Duration target;
    if (_active == _Handle.start) {
      final latest = _end - _minLength;
      target = _clamp(_start + step, Duration.zero, latest);
      if (target == _start) return _atBound();
      setState(() => _start = target);
    } else {
      target = _clamp(_end + step, _start + _minLength, _total);
      if (target == _end) return _atBound();
      setState(() => _end = target);
    }
    HapticFeedback.selectionClick();
    _requestSeek(target);
  }

  void _atBound() => HapticFeedback.heavyImpact();

  // ---------------------------------------------------------------------------
  // Simpan
  // ---------------------------------------------------------------------------

  Future<void> _applyRange() async {
    if (!_ready || _busy) return;
    await _player.pause();
    if (!mounted) return;
    Navigator.of(context).pop((_start, _end));
  }

  Future<void> _openCinematicEditor() async {
    if (_busy) return;
    await _player.pause();
    if (!mounted) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CinematicEditorPage(
          asset: widget.asset,
          initialPosition: _start,
        ),
      ),
    );
    if (mounted) setState(() => _saved = null);
  }

  List<CinematicSegment> _overlappingCinematicSegments(BuildContext context) {
    final segments = CinematicScope.of(context).segmentsOf(widget.asset.id);
    final sMs = _start.inMilliseconds;
    final eMs = _end.inMilliseconds;
    return [
      for (final seg in segments)
        if (seg.endMs > sMs && seg.startMs < eMs) seg,
    ];
  }

  Future<void> _save() async {
    final path = _path;
    if (path == null || _busy || !_ready) return;
    await _player.pause();
    if (!mounted) return;
    final start = _start;
    final end = _end;
    final mode = _mode;
    final burnSegments = _burnCinematic
        ? _overlappingCinematicSegments(context)
        : const <CinematicSegment>[];
    final job = ClipCutter.cut(
      assetId: widget.asset.id,
      path: path,
      start: start,
      end: end,
      mode: mode,
      cinematicSegments: burnSegments,
    );
    setState(() => _job = job);

    String? temp;
    try {
      temp = await job.result;
    } on ClipCancelled {
      // Dibatalkan: tanpa pesan.
    } catch (e) {
      debugPrint('[Klip] gagal: $e');
      _showError('Gagal membuat klip');
    }
    if (!mounted) {
      if (temp != null) unawaited(ClipCutter.deleteTemp(temp));
      return;
    }
    setState(() {
      _job = null;
      if (temp != null) _saved = (start, end, mode);
    });
    if (temp != null) unawaited(_store(temp));
  }

  /// Simpan ke galeri di latar, catat asal klip, masukkan ke album virtual
  /// video asalnya, lalu thumbnail konfirmasi kiri bawah.
  Future<void> _store(String temp) async {
    final clips = ClipOriginScope.of(context);
    final albums = VirtualAlbumScope.of(context);
    try {
      final asset = await MediaSaver.saveClip(
        temp,
        sourceTitle: widget.asset.title,
      );
      clips.record(asset.id, widget.asset);
      for (final albumId in albums.albumsContaining(widget.asset.id)) {
        albums.addMany(albumId, [asset.id]);
      }
      final thumb = await asset.thumbnailDataWithSize(
        const ThumbnailSize.square(240),
        quality: 85,
      );
      if (!mounted) return;
      setState(() => _lastSaved = asset);
      if (thumb != null) _showSavedPreview(thumb);
    } catch (e) {
      debugPrint('[Klip] simpan gagal: $e');
      _showError('Klip gagal disimpan ke galeri');
    } finally {
      await ClipCutter.deleteTemp(temp);
    }
  }

  void _showSavedPreview(Uint8List bytes) {
    _savedPreviewTimer?.cancel();
    setState(() => _savedPreview = bytes);
    _savedPreviewTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _savedPreview = null);
    });
  }

  Future<void> _shareLast() async {
    final asset = _lastSaved;
    if (asset == null) return;
    final error = await MediaShare.share([asset.id]);
    if (error != null) _showError(error);
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _onPopBlocked() async {
    final busy = _busy;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(busy ? 'Batalkan pembuatan klip?' : 'Buang perubahan?'),
        content: Text(
          busy
              ? 'Klip yang sedang dibuat tidak akan disimpan.'
              : 'Rentang potongan belum disimpan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(busy ? 'Lanjutkan' : 'Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(busy ? 'Batalkan' : 'Buang'),
          ),
        ],
      ),
    );
    if (leave != true || !mounted) return;
    await _job?.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: AppTheme.dark(),
      child: Builder(builder: _buildScaffold),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return PopScope(
      canPop: !_dirty && !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onPopBlocked();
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
          title: Text(widget.pickRangeOnly ? 'Edit rentang klip' : 'Potong klip'),
          actions: [
            if (!widget.pickRangeOnly)
              IconButton(
                tooltip: 'Atur momen sinematik',
                icon: const Icon(Symbols.theaters_rounded),
                onPressed: _busy ? null : _openCinematicEditor,
              ),
            if (!widget.pickRangeOnly && _lastSaved != null)
              IconButton(
                tooltip: 'Bagikan klip terakhir',
                icon: const Icon(Symbols.share_rounded),
                onPressed: _busy ? null : _shareLast,
              ),
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: FilledButton(
                onPressed: widget.pickRangeOnly
                    ? (!_ready || _busy ? null : _applyRange)
                    : (!_ready || _busy || _alreadySaved ? null : _save),
                child: Text(widget.pickRangeOnly ? 'Terapkan' : 'Simpan'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final preview = _buildPreview(context);
              final controls = _buildControls(context);
              if (constraints.maxWidth > constraints.maxHeight) {
                return Row(
                  children: [
                    Expanded(flex: 5, child: preview),
                    Expanded(
                      flex: 6,
                      child: Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppSpacing.lg,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: controls,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              }
              return Column(
                children: [
                  Expanded(child: preview),
                  ...controls,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPreview(BuildContext context) {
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
    final playing = _player.state.playing;
    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpacing.lg),
          child: Semantics(
            button: true,
            label: playing ? 'Jeda' : 'Putar rentang',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _togglePlay,
              child: Video(
                controller: _controller,
                controls: NoVideoControls,
                fill: Colors.transparent,
              ),
            ),
          ),
        ),
        if (!_ready)
          const Center(child: CircularProgressIndicator())
        else
          IgnorePointer(
            child: Center(
              child: AnimatedOpacity(
                opacity: playing ? 0 : 1,
                duration: const Duration(milliseconds: 150),
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(
                    color: Color(0x66000000),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Symbols.play_arrow_rounded,
                    fill: 1,
                    size: 40,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        // Konfirmasi simpan: thumbnail berborder putih di kiri bawah.
        Positioned(
          left: AppSpacing.lg,
          bottom: AppSpacing.lg,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: _savedPreview == null
                ? const SizedBox.shrink()
                : Container(
                    key: ValueKey(_savedPreview),
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white, width: 2),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Image.memory(
                      _savedPreview!,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      semanticLabel: 'Klip tersimpan',
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildControls(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = _ready && !_busy;
    final playing = _player.state.playing;

    return [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: Row(
          children: [
            Expanded(
              child: _HandleLabel(
                label: 'Awal',
                time: _start,
                active: _active == _Handle.start,
                alignment: CrossAxisAlignment.start,
                onTap: enabled ? () => _selectHandle(_Handle.start) : null,
              ),
            ),
            Text(
              formatGifLength(_end - _start),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Expanded(
              child: _HandleLabel(
                label: 'Akhir',
                time: _end,
                active: _active == _Handle.end,
                alignment: CrossAxisAlignment.end,
                onTap: enabled ? () => _selectHandle(_Handle.end) : null,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: AppSpacing.sm),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: _ready
            ? GifTrimmer(
                windowStart: Duration.zero,
                windowEnd: _total,
                start: _start,
                end: _end,
                minLength: _minLength,
                maxLength: _total,
                enabled: enabled,
                strip: _ClipStrip(frames: _strip),
                playhead: _playhead,
                onChanged: _onTrimChanged,
              )
            : const SizedBox(height: 60),
      ),
      const SizedBox(height: AppSpacing.sm),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        child: Row(
          children: [
            IconButton(
              tooltip: playing ? 'Jeda' : 'Putar rentang',
              icon: Icon(
                playing ? Symbols.pause_rounded : Symbols.play_arrow_rounded,
                fill: 1,
              ),
              onPressed: enabled ? _togglePlay : null,
            ),
            const Spacer(),
            Text(
              _active == _Handle.start ? 'Awal per frame' : 'Akhir per frame',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            IconButton(
              tooltip: 'Mundur 1 frame',
              icon: const Icon(Symbols.chevron_left_rounded),
              onPressed: enabled ? () => _nudge(-1) : null,
            ),
            IconButton(
              tooltip: 'Maju 1 frame',
              icon: const Icon(Symbols.chevron_right_rounded),
              onPressed: enabled ? () => _nudge(1) : null,
            ),
          ],
        ),
      ),
      if (!widget.pickRangeOnly) ...[
        const SizedBox(height: AppSpacing.sm),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<ClipMode>(
              segments: const [
                ButtonSegment(value: ClipMode.precise, label: Text('Presisi')),
                ButtonSegment(value: ClipMode.fast, label: Text('Cepat')),
              ],
              selected: {_mode},
              showSelectedIcon: false,
              onSelectionChanged: _busy
                  ? null
                  : (value) {
                      HapticFeedback.selectionClick();
                      setState(() => _mode = value.first);
                    },
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          _mode == ClipMode.precise
              ? 'Tepat di frame yang dipilih'
              : 'Tanpa render · bisa meleset ±1–2 detik',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        if (_overlappingCinematicSegments(context).isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xs),
          FilterChip(
            avatar: const Icon(Symbols.theaters_rounded, size: 18),
            label: const Text('Bakar bar sinematik'),
            selected: _burnCinematic,
            onSelected: _busy
                ? null
                : (value) {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _burnCinematic = value;
                      _saved = null;
                    });
                  },
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        _buildRenderPanel(context),
      ] else
        const SizedBox(height: AppSpacing.lg),
    ];
  }

  /// Progres + Batal saat memotong; ruang kosong setinggi sama bila tidak.
  Widget _buildRenderPanel(BuildContext context) {
    final theme = Theme.of(context);
    final job = _job;
    return SizedBox(
      height: 72,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: job == null
            ? const SizedBox.expand()
            : Padding(
                key: const ValueKey('render'),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Row(
                  children: [
                    Expanded(
                      child: ValueListenableBuilder<double?>(
                        valueListenable: job.progress,
                        builder: (context, progress, _) => Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              progress == null
                                  ? 'Membuat klip…'
                                  : 'Membuat klip… ${(progress * 100).round()}%',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            LinearProgressIndicator(
                              value: progress,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.lg),
                    OutlinedButton(
                      onPressed: () => job.cancel(),
                      child: const Text('Batal'),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Label waktu handle (Awal / Akhir); ketuk = jadikan handle aktif (yang
/// digeser tombol ‹ ›).
class _HandleLabel extends StatelessWidget {
  const _HandleLabel({
    required this.label,
    required this.time,
    required this.active,
    required this.alignment,
    required this.onTap,
  });

  final String label;
  final Duration time;
  final bool active;
  final CrossAxisAlignment alignment;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = active ? scheme.primary : Colors.white;
    return Semantics(
      button: true,
      selected: active,
      label: '$label ${formatClipTime(time)}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: AppSpacing.xs,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: alignment,
              children: [
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: active ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  formatClipTime(time),
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: color,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Strip frame trimmer: frame JPEG kecil merata sepanjang video.
class _ClipStrip extends StatelessWidget {
  const _ClipStrip({required this.frames});

  final List<Uint8List> frames;

  @override
  Widget build(BuildContext context) {
    if (frames.isEmpty) return const SizedBox.shrink();
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return Row(
      children: [
        for (final bytes in frames)
          Expanded(
            child: Image.memory(
              bytes,
              fit: BoxFit.cover,
              cacheHeight: (60 * dpr).round(),
              gaplessPlayback: true,
              excludeFromSemantics: true,
              filterQuality: FilterQuality.low,
            ),
          ),
      ],
    );
  }
}
