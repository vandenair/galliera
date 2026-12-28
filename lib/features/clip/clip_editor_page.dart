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
import '../../data/media_edit.dart';
import '../../data/media_kit_init.dart';
import '../../data/media_saver.dart';
import '../../data/media_share.dart';
import '../../data/media_tools.dart';
import '../../data/moment_detector_service.dart';
import '../../data/rust_bridge.dart';
import '../../data/video_export_effects.dart';
import '../../data/waveform_service.dart';
import '../../player/moment_marker_helper.dart';
import '../../player/widgets/moment_detection_sheet.dart';
import '../cinematic/cinematic_editor_page.dart';
import '../gif/gif_trimmer.dart';
import '../virtual_albums/virtual_album_scope.dart';
import 'clip_moment_helper.dart';
import 'zoomable_timeline.dart';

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

enum _EditorTab { trim, cinematic, audio }

/// Editor video "CapCut Lite" (Fase 5b + Tahap 6D):
/// - Timeline zoomable (1×–16×) dengan penggaris waktu dan penanda sinematik.
/// - Scrub presisi langsung di preview maupun penggaris timeline.
/// - Perbaikan `ISU-019`: preview strip cepat saat drag & final seek terjamin.
/// - Panel alat bertab: Potong · Sinematik · Audio.
class ClipEditorPage extends StatefulWidget {
  const ClipEditorPage({
    super.key,
    required this.asset,
    this.initialStart,
    this.initialEnd,
    this.pickRangeOnly = false,
    this.initialEffects,
  });

  final AssetEntity asset;

  /// Awal rentang ("Potong dari sini" di pemutar / edit keranjang); null = awal video.
  final Duration? initialStart;

  /// Akhir rentang (dipakai saat edit rentang dari Checkout Klip); null = akhir video.
  final Duration? initialEnd;

  /// Jika true, hanya memilih & mengembalikan `(start, end)` tanpa merender file.
  final bool pickRangeOnly;

  /// Snapshot efek tampilan dari pemutar (`F9c-tsf`: filter warna + Mode Sinematik).
  final VideoExportEffects? initialEffects;

  @override
  State<ClipEditorPage> createState() => _ClipEditorPageState();
}

class _ClipEditorPageState extends State<ClipEditorPage> {
  static const _minLength = Duration(milliseconds: 500);
  static const _stripFrames = 16;
  static const _previewScrubDpPerFrame = 6.0;

  late final Player _player;
  late final VideoController _controller;
  final List<StreamSubscription<Object?>> _subs = [];
  final ValueNotifier<Duration?> _playhead = ValueNotifier(null);

  String? _path;
  bool _ready = false;
  bool _failed = false;
  VideoTechInfo? _techInfo;

  Duration _total = Duration.zero;
  Duration _start = Duration.zero;
  Duration _end = Duration.zero;
  Duration _initialStart = Duration.zero;
  Duration _initialEnd = Duration.zero;
  _Handle _active = _Handle.start;
  _EditorTab _tab = _EditorTab.trim;
  int _zoomIndex = 0;

  List<Uint8List> _strip = const [];
  ClipMode _mode = ClipMode.precise;
  bool _burnColor = false;
  bool _burnCinematic = false;
  bool _autoSwitchedFromFast = false;

  ClipJob? _job;
  AudioExtractJob? _audioJob;
  double _audioProgress = 0;
  bool _audioBusy = false;

  /// Rentang + mode + opsi efek yang terakhir disimpan (null = belum pernah simpan).
  (Duration, Duration, ClipMode, bool, bool)? _saved;
  AssetEntity? _lastSaved;
  Uint8List? _savedPreview;
  bool _savedAudioBadge = false;
  Timer? _savedPreviewTimer;

  // --- Seek & ISU-019 ---
  bool _seekInFlight = false;
  Duration? _pendingSeek;
  Duration? _lastTarget;
  bool _isDraggingTimeline = false;
  Uint8List? _dragPreviewFrame;
  bool _looping = false;

  // --- Scrub langsung di preview ---
  bool _previewScrubbing = false;
  bool _previewScrubWasPlaying = false;
  Duration _previewScrubOrigin = Duration.zero;
  Duration _previewScrubTarget = Duration.zero;
  int _previewScrubFrames = 0;
  double _previewScrubDx = 0;
  bool _previewScrubAtBound = false;

  // --- F12b-tsf: Waveform mini & Penanda momen editable ---
  List<double> _waveform = const [];
  List<MomentMarker> _allMarkers = const [];
  String? _momentCacheKey;
  MomentDetectionMode _momentScanMode = MomentDetectionMode.all;
  ClipMarkerFilter _markerFilter = ClipMarkerFilter.all;
  bool _showMarkers = true;
  bool _snapToMarkers = true;
  bool _hasManualMarkerEdits = false;
  int? _selectedMarkerIndex; // indeks pada _allMarkers
  bool _momentScanning = false;
  MomentDetectionProgress? _momentProgress;
  MomentDetectionHandle? _momentHandle;

  bool get _busy => _job != null || _audioBusy;

  double get _zoom => kTimelineZoomLevels[_zoomIndex];

  /// Rentang berubah sejak dibuka / sejak simpan terakhir.
  bool get _dirty {
    final saved = _saved;
    return saved == null
        ? _start != _initialStart || _end != _initialEnd
        : _start != saved.$1 || _end != saved.$2;
  }

  /// Rentang, mode, dan opsi efek ini sudah disimpan (Simpan dinonaktifkan).
  bool get _alreadySaved =>
      _saved == (_start, _end, _mode, _burnColor, _burnCinematic);

  bool get _hasColorFilter => widget.initialEffects?.hasColor ?? false;

  bool get _burningEffects => _burnColor || _burnCinematic;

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
    _momentHandle?.cancel();
    unawaited(_job?.cancel());
    unawaited(_audioJob?.cancel());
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
    unawaited(
      VideoTechProbe.probe(file.path).then((info) {
        if (mounted && info != null) setState(() => _techInfo = info);
      }),
    );
    unawaited(_loadCachedMomentsAndWaveform(file.path));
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
    if (!_isDraggingTimeline && !_previewScrubbing) {
      _playhead.value = position;
    }
    // Putar rentang berulang.
    if (_player.state.playing && position >= _end && !_looping) {
      _looping = true;
      _player.seek(_start).whenComplete(() => _looping = false);
    }
  }

  Future<void> _waitForPendingSeek() async {
    var waited = 0;
    while (_seekInFlight && waited < 500) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
      waited += 16;
    }
  }

  Future<void> _togglePlay() async {
    if (!_ready || _busy) return;
    if (_player.state.playing) {
      await _player.pause();
      return;
    }
    // ISU-019: tunggu seek terakhir selesai sebelum mulai memutar.
    await _waitForPendingSeek();
    if (!mounted) return;
    if (_dragPreviewFrame != null) {
      setState(() => _dragPreviewFrame = null);
    }
    final pos = _playhead.value ?? _player.state.position;
    if (pos < _start || pos >= _end - _frameStep) {
      await _player.seek(_start);
    } else if ((pos - _player.state.position).abs() >
        const Duration(milliseconds: 250)) {
      await _player.seek(pos);
    }
    if (mounted) await _player.play();
  }

  /// Durasi satu frame dari fps track video; cadangan 30 fps.
  Duration get _frameStep {
    final state = _player.state;
    var fps = state.track.video.fps ?? _techInfo?.fps;
    if (fps == null || fps <= 0) {
      fps = state.tracks.video
          .map((t) => t.fps)
          .firstWhere((f) => f != null && f > 0, orElse: () => 30);
    }
    return Duration(
      microseconds: (Duration.microsecondsPerSecond / fps!).round(),
    );
  }

  Uint8List? _nearestStripFrame(Duration target) {
    if (_strip.isEmpty || _total <= Duration.zero) return null;
    final ratio = (target.inMilliseconds / _total.inMilliseconds).clamp(
      0.0,
      1.0,
    );
    final idx = (ratio * (_strip.length - 1)).round().clamp(
      0,
      _strip.length - 1,
    );
    return _strip[idx];
  }

  /// Seek berantai (ISU-019): langsung perbarui playhead & tampilkan frame
  /// strip terdekat selama seek sibuk; satu seek berjalan, sisanya target terakhir.
  Future<void> _requestSeek(Duration target) async {
    final clamped = _clamp(target, Duration.zero, _total);
    _lastTarget = clamped;
    _playhead.value = clamped;
    if (_seekInFlight) {
      _pendingSeek = clamped;
      if (_isDraggingTimeline || _previewScrubbing) {
        final frame = _nearestStripFrame(clamped);
        if (frame != null && frame != _dragPreviewFrame && mounted) {
          setState(() => _dragPreviewFrame = frame);
        }
      }
      return;
    }
    _seekInFlight = true;
    var next = clamped;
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
    if (mounted &&
        !_isDraggingTimeline &&
        !_previewScrubbing &&
        _dragPreviewFrame != null) {
      setState(() => _dragPreviewFrame = null);
    }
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
  // Rentang & timeline zoomable
  // ---------------------------------------------------------------------------

  void _onTrimChanged(Duration start, Duration end) {
    final handle = start == _start && end != _end ? _Handle.end : _Handle.start;
    if (_player.state.playing) _player.pause();
    _isDraggingTimeline = true;
    setState(() {
      _start = start;
      _end = end;
      _active = handle;
    });
    _requestSeek(handle == _Handle.start ? start : end);
  }

  void _onTrimEnd() {
    _isDraggingTimeline = false;
    final target = _active == _Handle.start ? _start : _end;
    unawaited(_requestSeek(target));
    if (mounted && !_seekInFlight && _dragPreviewFrame != null) {
      setState(() => _dragPreviewFrame = null);
    }
  }

  void _onPlayheadChanged(Duration target) {
    if (_player.state.playing) _player.pause();
    _isDraggingTimeline = true;
    _requestSeek(target);
  }

  void _onPlayheadEnd() {
    _isDraggingTimeline = false;
    final target = _lastTarget ?? _playhead.value;
    if (target != null) {
      unawaited(_requestSeek(target));
    }
    if (mounted && !_seekInFlight && _dragPreviewFrame != null) {
      setState(() => _dragPreviewFrame = null);
    }
  }

  void _selectHandle(_Handle handle) {
    if (!_ready || _busy) return;
    if (_player.state.playing) _player.pause();
    setState(() => _active = handle);
    _requestSeek(handle == _Handle.start ? _start : _end);
  }

  void _setStartAtPlayhead() {
    if (!_ready || _busy) return;
    if (_player.state.playing) _player.pause();
    final cur = _playhead.value ?? _start;
    final next = clampTrimStart(cur, _end, _minLength);
    HapticFeedback.selectionClick();
    setState(() {
      _start = next;
      _active = _Handle.start;
    });
    _requestSeek(next);
  }

  void _setEndAtPlayhead() {
    if (!_ready || _busy) return;
    if (_player.state.playing) _player.pause();
    final cur = _playhead.value ?? _end;
    final next = clampTrimEnd(cur, _start, _total, _minLength);
    HapticFeedback.selectionClick();
    setState(() {
      _end = next;
      _active = _Handle.end;
    });
    _requestSeek(next);
  }

  void _changeZoom(int delta) {
    final next = (_zoomIndex + delta).clamp(0, kTimelineZoomLevels.length - 1);
    if (next == _zoomIndex) return;
    HapticFeedback.selectionClick();
    setState(() => _zoomIndex = next);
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
  // Scrub langsung di preview video (Tahap 6D)
  // ---------------------------------------------------------------------------

  void _onPreviewScrubStart(DragStartDetails _) {
    if (!_ready || _busy) return;
    _previewScrubWasPlaying = _player.state.playing;
    if (_previewScrubWasPlaying) _player.pause();
    _previewScrubOrigin = _playhead.value ?? _player.state.position;
    _previewScrubTarget = _previewScrubOrigin;
    _previewScrubFrames = 0;
    _previewScrubDx = 0;
    _previewScrubAtBound = false;
    HapticFeedback.lightImpact();
    setState(() => _previewScrubbing = true);
  }

  void _onPreviewScrubUpdate(DragUpdateDetails details) {
    if (!_previewScrubbing) return;
    _previewScrubDx += details.delta.dx;
    final frames = (_previewScrubDx / _previewScrubDpPerFrame).round();
    if (frames == _previewScrubFrames) return;

    var target = _previewScrubOrigin + _frameStep * frames;
    var atBound = false;
    if (target <= Duration.zero) {
      target = Duration.zero;
      atBound = true;
    } else if (_total > Duration.zero && target >= _total) {
      target = _total;
      atBound = true;
    }

    if (atBound) {
      if (!_previewScrubAtBound) HapticFeedback.heavyImpact();
    } else {
      HapticFeedback.selectionClick();
    }
    _previewScrubAtBound = atBound;
    if (target == _previewScrubTarget) return;

    setState(() {
      _previewScrubTarget = target;
      _previewScrubFrames =
          ((target - _previewScrubOrigin).inMicroseconds /
                  _frameStep.inMicroseconds)
              .round();
    });
    _requestSeek(target);
  }

  Future<void> _onPreviewScrubEnd() async {
    if (!_previewScrubbing) return;
    final finalTarget = _previewScrubTarget;
    final resume = _previewScrubWasPlaying;
    setState(() => _previewScrubbing = false);
    await _requestSeek(finalTarget);
    await _waitForPendingSeek();
    if (mounted && _dragPreviewFrame != null) {
      setState(() => _dragPreviewFrame = null);
    }
    if (resume && mounted) await _player.play();
  }

  // ---------------------------------------------------------------------------
  // Simpan klip & ambil audio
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
          initialPosition: _playhead.value ?? _start,
        ),
      ),
    );
    if (mounted) setState(() => _saved = null);
  }

  List<CinematicSegment> _overlappingCinematicSegments(BuildContext context) {
    final segments =
        CinematicScope.maybeOf(context)?.segmentsOf(widget.asset.id) ??
        widget.initialEffects?.cinematicSegments ??
        const <CinematicSegment>[];
    final sMs = _start.inMilliseconds;
    final eMs = _end.inMilliseconds;
    return [
      for (final seg in segments)
        if (seg.endMs > sMs && seg.startMs < eMs) seg,
    ];
  }

  bool _hasCinematicOption(BuildContext context) =>
      (widget.initialEffects?.manualCinematic ?? false) ||
      _overlappingCinematicSegments(context).isNotEmpty;

  void _setBurnOptions({bool? burnColor, bool? burnCinematic}) {
    final nextColor = burnColor ?? _burnColor;
    final nextCinematic = burnCinematic ?? _burnCinematic;
    final resolved = VideoExportEffects.resolveClipMode(
      currentMode: _mode,
      burnColor: nextColor,
      burnCinematic: nextCinematic,
    );
    HapticFeedback.selectionClick();
    setState(() {
      _burnColor = nextColor;
      _burnCinematic = nextCinematic;
      _mode = resolved.mode;
      if (resolved.autoSwitched) {
        _autoSwitchedFromFast = true;
      } else if (!nextColor && !nextCinematic) {
        _autoSwitchedFromFast = false;
      }
      _saved = null;
    });
  }

  Future<void> _save({bool shareAfter = false}) async {
    final path = _path;
    if (path == null || _busy || !_ready) return;
    await _player.pause();
    if (!mounted) return;
    final start = _start;
    final end = _end;
    final mode = _mode;
    final burnColor = _burnColor && _hasColorFilter;
    final burnCinematic = _burnCinematic;
    final burnSegments = burnCinematic
        ? _overlappingCinematicSegments(context)
        : const <CinematicSegment>[];
    final job = ClipCutter.cut(
      assetId: widget.asset.id,
      path: path,
      start: start,
      end: end,
      mode: mode,
      cinematicSegments: burnSegments,
      colorEdit: burnColor ? widget.initialEffects?.colorEdit : null,
      burnCinematic: burnCinematic,
      manualCinematic: widget.initialEffects?.manualCinematic ?? false,
      manualBarPct: widget.initialEffects?.manualBarPct ?? kCinematicBarPct,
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
      if (temp != null) {
        _saved = (start, end, mode, _burnColor, _burnCinematic);
      }
    });
    if (temp != null) unawaited(_store(temp, shareAfter: shareAfter));
  }

  /// Simpan ke galeri di latar, catat asal klip, masukkan ke album virtual
  /// video asalnya, lalu thumbnail konfirmasi kiri bawah.
  Future<void> _store(String temp, {bool shareAfter = false}) async {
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
      if (shareAfter) {
        final error = await MediaShare.share([asset.id]);
        if (error != null) _showError(error);
      }
    } catch (e) {
      debugPrint('[Klip] simpan gagal: $e');
      _showError('Klip gagal disimpan ke galeri');
    } finally {
      await ClipCutter.deleteTemp(temp);
    }
  }

  Future<void> _extractAudio() async {
    final path = _path;
    if (path == null || _busy || !_ready) return;
    await _player.pause();
    if (!mounted) return;

    final job = AudioExtractor.extract(
      inputPath: path,
      totalDuration: _total,
      onProgress: (v) {
        if (mounted) setState(() => _audioProgress = v);
      },
    );
    setState(() {
      _audioJob = job;
      _audioBusy = true;
      _audioProgress = 0;
    });

    String? tempPath;
    try {
      tempPath = await job.result;
      if (tempPath == null || !mounted) return;
      await MediaSaver.saveAudio(tempPath, sourceTitle: widget.asset.title);
      if (!mounted) return;
      _showSavedAudioBadge();
    } on AudioExtractException catch (e) {
      _showError(e.message);
    } catch (e) {
      debugPrint('[Audio] gagal: $e');
      _showError('Gagal mengambil audio');
    } finally {
      await GifRenderer.deleteTemp(tempPath);
      if (mounted) {
        setState(() {
          _audioJob = null;
          _audioBusy = false;
          _audioProgress = 0;
        });
      }
    }
  }

  void _showSavedPreview(Uint8List bytes) {
    _savedPreviewTimer?.cancel();
    setState(() {
      _savedAudioBadge = false;
      _savedPreview = bytes;
    });
    _savedPreviewTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _savedPreview = null);
    });
  }

  void _showSavedAudioBadge() {
    _savedPreviewTimer?.cancel();
    setState(() {
      _savedPreview = null;
      _savedAudioBadge = true;
    });
    _savedPreviewTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _savedAudioBadge = false);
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
        title: Text(busy ? 'Batalkan proses?' : 'Buang perubahan?'),
        content: Text(
          busy
              ? 'Proses yang sedang berjalan tidak akan disimpan.'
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
    _momentHandle?.cancel();
    await _job?.cancel();
    await _audioJob?.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  // ---------------------------------------------------------------------------
  // F12b-tsf: Waveform Mini, Cache v3, Penanda Editable & Deteksi Momen
  // ---------------------------------------------------------------------------

  List<({int allIndex, MomentMarker marker})> get _visibleMarkerEntries {
    if (!_showMarkers || _allMarkers.isEmpty) return const [];
    final entries = <({int allIndex, MomentMarker marker})>[];
    for (var i = 0; i < _allMarkers.length; i++) {
      final m = _allMarkers[i];
      final include = switch (_markerFilter) {
        ClipMarkerFilter.all => true,
        ClipMarkerFilter.beatOnly =>
          m.kind == MomentKind.beat || m.kind == MomentKind.manual,
        ClipMarkerFilter.sceneOnly =>
          m.kind == MomentKind.scene || m.kind == MomentKind.manual,
      };
      if (include) entries.add((allIndex: i, marker: m));
    }
    return entries;
  }

  Future<void> _loadCachedMomentsAndWaveform(String path) async {
    final cacheFuture = readCachedMomentsAnyMode(videoPath: path);
    final waveformFuture = extractAudioWaveform(videoPath: path);

    final cached = await cacheFuture;
    if (mounted && cached != null && _allMarkers.isEmpty && !_momentScanning) {
      setState(() {
        _allMarkers = List.unmodifiable(cached.markers);
        _momentCacheKey = cached.cacheKey;
        _momentScanMode = cached.mode;
        _showMarkers = true;
      });
    }

    final peaks = await waveformFuture;
    if (mounted && peaks.isNotEmpty) {
      setState(() => _waveform = peaks);
    }
  }

  Future<String?> _ensureMomentCacheKey() async {
    final existing = _momentCacheKey;
    if (existing != null) return existing;
    final path = _path;
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    final stat = await file.stat();
    final key = buildMomentCacheKey(
      path: path,
      fileSize: stat.size,
      modifiedMs: stat.modified.millisecondsSinceEpoch,
      mode: _momentScanMode,
      cooldownMs: kMomentDefaultCooldownMs,
      sensitivity: 1.0,
      maxMarkers: kMomentDefaultMaxMarkers,
    );
    _momentCacheKey = key;
    return key;
  }

  void _persistMarkersToCache() {
    final snapshot = List<MomentMarker>.unmodifiable(_allMarkers);
    unawaited(() async {
      final key = await _ensureMomentCacheKey();
      if (key == null) return;
      await MomentCache.instance.write(key, snapshot, allowDisk: true);
    }());
  }

  Future<void> _openMomentSheet() async {
    if (_momentScanning) return;
    final action = await showMomentDetectionSheet(
      context,
      hasMarkers: _allMarkers.isNotEmpty,
      currentMode: _momentScanMode,
      markerCount: _allMarkers.length,
      isScanning: _momentScanning,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case HideMomentMarkers():
        setState(() {
          _showMarkers = false;
          _selectedMarkerIndex = null;
        });
      case StartMomentScan(:final mode, :final forceRefresh):
        if (hasManualOrEditedMarkers(
          _allMarkers,
          hasUserEdits: _hasManualMarkerEdits,
        )) {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogCtx) => AlertDialog(
              title: const Text('Pindai ulang penanda?'),
              content: const Text(
                'Penanda manual & perubahan Anda akan diganti dengan hasil pindai baru.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx, false),
                  child: const Text('Batal'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogCtx, true),
                  child: const Text('Pindai ulang'),
                ),
              ],
            ),
          );
          if (confirmed != true || !mounted) return;
        }
        await _runMomentScan(mode, forceRefresh: forceRefresh);
    }
  }

  Future<void> _runMomentScan(
    MomentDetectionMode mode, {
    bool forceRefresh = false,
  }) async {
    final path = _path;
    if (path == null || path.isEmpty || _momentScanning) return;
    _momentHandle?.cancel();
    final handle = MomentDetectionHandle();
    _momentHandle = handle;
    setState(() {
      _momentScanning = true;
      _momentScanMode = mode;
      _momentProgress = const MomentDetectionProgress(
        fraction: 0.0,
        stageLabel: 'Menyiapkan…',
      );
    });

    final result = await detectVideoMoments(
      videoPath: path,
      mode: mode,
      totalDurationMs: _total.inMilliseconds,
      forceRefresh: forceRefresh,
      handle: handle,
      onProgress: (p) {
        if (!mounted || handle.isCancelled) return;
        setState(() => _momentProgress = p);
      },
    );

    if (!mounted || _momentHandle != handle) return;

    if (result.status == MomentDetectionStatus.completed) {
      if (!result.fromCache) {
        setState(() {
          _momentProgress = const MomentDetectionProgress(
            fraction: 1.0,
            stageLabel: 'Selesai',
          );
        });
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (!mounted || _momentHandle != handle) return;
      }
      final file = File(path);
      String? nextKey;
      if (await file.exists()) {
        final stat = await file.stat();
        nextKey = buildMomentCacheKey(
          path: path,
          fileSize: stat.size,
          modifiedMs: stat.modified.millisecondsSinceEpoch,
          mode: mode,
          cooldownMs: kMomentDefaultCooldownMs,
          sensitivity: 1.0,
          maxMarkers: kMomentDefaultMaxMarkers,
        );
      }
      if (!mounted) return;
      setState(() {
        _momentHandle = null;
        _momentScanning = false;
        _momentProgress = null;
        _allMarkers = List.unmodifiable(result.markers);
        _momentCacheKey = nextKey;
        _hasManualMarkerEdits = false;
        _selectedMarkerIndex = null;
        _showMarkers = true;
      });
      return;
    }

    setState(() {
      _momentHandle = null;
      _momentScanning = false;
      _momentProgress = null;
    });
    if (result.status != MomentDetectionStatus.cancelled &&
        result.errorMessage != null) {
      _showError(result.errorMessage!);
    }
  }

  void _cancelMomentScan() {
    _momentHandle?.cancel();
    setState(() {
      _momentHandle = null;
      _momentScanning = false;
      _momentProgress = null;
    });
  }

  void _addManualMarkerAtPlayhead() {
    if (!_ready || _total <= Duration.zero) return;
    final posMs = (_playhead.value ?? _start).inMilliseconds;
    final res = addManualMarker(
      _allMarkers,
      timestampMs: posMs,
      durationMs: _total.inMilliseconds,
    );
    HapticFeedback.selectionClick();
    setState(() {
      _allMarkers = res.markers;
      _selectedMarkerIndex = res.addedIndex;
      _hasManualMarkerEdits = true;
      _showMarkers = true;
    });
    _persistMarkersToCache();
  }

  void _onMoveVisibleMarker(
    int visibleIdx,
    int newTimestampMs, {
    bool commit = false,
  }) {
    final entries = _visibleMarkerEntries;
    if (visibleIdx < 0 || visibleIdx >= entries.length) return;
    final allIdx = entries[visibleIdx].allIndex;
    final res = moveClipMarker(
      _allMarkers,
      index: allIdx,
      newTimestampMs: newTimestampMs,
      durationMs: _total.inMilliseconds,
    );
    if (res.movedIndex < 0) return;
    setState(() {
      _allMarkers = res.markers;
      _selectedMarkerIndex = res.movedIndex;
      _hasManualMarkerEdits = true;
    });
    _requestSeek(
      Duration(milliseconds: res.markers[res.movedIndex].timestampMs),
    );
    if (commit) {
      _persistMarkersToCache();
    }
  }

  void _deleteSelectedMarker() {
    final idx = _selectedMarkerIndex;
    if (idx == null || idx < 0 || idx >= _allMarkers.length) return;
    HapticFeedback.selectionClick();
    setState(() {
      _allMarkers = removeClipMarker(_allMarkers, idx);
      _selectedMarkerIndex = null;
      _hasManualMarkerEdits = true;
    });
    _persistMarkersToCache();
  }

  void _jumpToAdjacentMoment({required bool next}) {
    final entries = _visibleMarkerEntries;
    if (entries.isEmpty) return;
    final visibleMarkers = [for (final e in entries) e.marker];
    final posMs = (_playhead.value ?? _start).inMilliseconds;
    final target = next
        ? findNextMoment(visibleMarkers, posMs)
        : findPreviousMoment(visibleMarkers, posMs);
    if (target == null) return;
    HapticFeedback.selectionClick();
    final targetEntry = entries.firstWhere(
      (e) =>
          e.marker.timestampMs == target.timestampMs &&
          e.marker.kind == target.kind,
      orElse: () => entries.first,
    );
    setState(() => _selectedMarkerIndex = targetEntry.allIndex);
    _requestSeek(Duration(milliseconds: target.timestampMs));
  }

  Widget _buildMomentControls(BuildContext context, bool enabled) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasMarkers = _allMarkers.isNotEmpty;
    final entries = _visibleMarkerEntries;
    final selectedAllIdx = _selectedMarkerIndex;
    final selectedMarker =
        (selectedAllIdx != null &&
            selectedAllIdx >= 0 &&
            selectedAllIdx < _allMarkers.length)
        ? _allMarkers[selectedAllIdx]
        : null;
    final progress = _momentProgress;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_momentScanning && progress != null)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.only(
                left: 14,
                right: 6,
                top: 2,
                bottom: 2,
              ),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      value: progress.fraction > 0 ? progress.fraction : null,
                      strokeWidth: 2.2,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${progress.stageLabel} ${(progress.fraction * 100).round()}%',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: _cancelMomentScan,
                    child: const Text('Batal'),
                  ),
                ],
              ),
            ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                Semantics(
                  button: true,
                  label: hasMarkers
                      ? 'Deteksi momen (${_allMarkers.length} penanda)'
                      : 'Deteksi momen otomatis',
                  child: ActionChip(
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    avatar: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        const Icon(Symbols.auto_awesome_rounded, size: 18),
                        if (hasMarkers && _showMarkers)
                          Positioned(
                            right: -2,
                            top: -2,
                            child: Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: scheme.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                      ],
                    ),
                    label: Text(
                      hasMarkers
                          ? 'Momen (${_allMarkers.length})'
                          : 'Deteksi Momen',
                    ),
                    onPressed: enabled && !_momentScanning
                        ? _openMomentSheet
                        : null,
                  ),
                ),
                const SizedBox(width: 6),
                Semantics(
                  button: true,
                  label: 'Tambah penanda manual di posisi saat ini',
                  child: ActionChip(
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    avatar: const Icon(Symbols.bookmark_add_rounded, size: 18),
                    label: const Text('+ Momen'),
                    onPressed: enabled ? _addManualMarkerAtPlayhead : null,
                  ),
                ),
                if (hasMarkers) ...[
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: _showMarkers
                        ? 'Sembunyikan penanda'
                        : 'Tampilkan penanda',
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    icon: Icon(
                      _showMarkers
                          ? Symbols.visibility_rounded
                          : Symbols.visibility_off_rounded,
                      size: 20,
                    ),
                    onPressed: enabled
                        ? () => setState(() {
                            _showMarkers = !_showMarkers;
                            if (!_showMarkers) _selectedMarkerIndex = null;
                          })
                        : null,
                  ),
                  if (_showMarkers) ...[
                    const SizedBox(width: 2),
                    IconButton(
                      tooltip: 'Lompat ke momen sebelumnya',
                      constraints: const BoxConstraints.tightFor(
                        width: 48,
                        height: 48,
                      ),
                      icon: const Icon(Symbols.skip_previous_rounded, size: 20),
                      onPressed: enabled && entries.isNotEmpty
                          ? () => _jumpToAdjacentMoment(next: false)
                          : null,
                    ),
                    IconButton(
                      tooltip: 'Lompat ke momen berikutnya',
                      constraints: const BoxConstraints.tightFor(
                        width: 48,
                        height: 48,
                      ),
                      icon: const Icon(Symbols.skip_next_rounded, size: 20),
                      onPressed: enabled && entries.isNotEmpty
                          ? () => _jumpToAdjacentMoment(next: true)
                          : null,
                    ),
                    const SizedBox(width: 4),
                    FilterChip(
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                      label: const Text('Snap'),
                      selected: _snapToMarkers,
                      avatar: const Icon(
                        Symbols.vertical_align_center_rounded,
                        size: 16,
                      ),
                      showCheckmark: false,
                      onSelected: enabled
                          ? (v) => setState(() => _snapToMarkers = v)
                          : null,
                    ),
                    const SizedBox(width: 6),
                    for (final option in const [
                      (ClipMarkerFilter.all, 'Semua'),
                      (ClipMarkerFilter.beatOnly, 'Beat'),
                      (ClipMarkerFilter.sceneOnly, 'Adegan'),
                    ]) ...[
                      ChoiceChip(
                        materialTapTargetSize: MaterialTapTargetSize.padded,
                        label: Text(option.$2),
                        selected: _markerFilter == option.$1,
                        onSelected: enabled
                            ? (_) => setState(() {
                                _markerFilter = option.$1;
                                final current = _selectedMarkerIndex;
                                if (current != null &&
                                    !_visibleMarkerEntries.any(
                                      (e) => e.allIndex == current,
                                    )) {
                                  _selectedMarkerIndex = null;
                                }
                              })
                            : null,
                      ),
                      const SizedBox(width: 4),
                    ],
                  ],
                ],
              ],
            ),
          ),
          if (selectedMarker != null && _showMarkers)
            Container(
              margin: const EdgeInsets.only(top: 2, bottom: 2),
              padding: const EdgeInsets.only(left: 12, right: 4),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: switch (selectedMarker.kind) {
                        MomentKind.beat => const Color(0xFFFFCA28),
                        MomentKind.scene => const Color(0xFF4DD0E1),
                        MomentKind.manual => const Color(0xFFB388FF),
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${formatMarkerKindLabel(selectedMarker.kind)} · ${formatMarkerTimestamp(selectedMarker.timestampMs)} — geser pin di timeline',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurface,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Hapus penanda',
                    constraints: const BoxConstraints.tightFor(
                      width: 48,
                      height: 48,
                    ),
                    icon: Icon(
                      Symbols.delete_rounded,
                      size: 20,
                      color: scheme.error,
                    ),
                    onPressed: enabled ? _deleteSelectedMarker : null,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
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

  String _techBadge() {
    final h = widget.asset.orientatedHeight;
    final res = h > 0 ? '${h}p' : null;
    final fps = _techInfo?.fps;
    final fpsLabel = (fps != null && fps > 0) ? InfoFormat.fps(fps) : null;
    if (res != null && fpsLabel != null) return '$res · $fpsLabel';
    return res ?? fpsLabel ?? '';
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
          title: Text(
            widget.pickRangeOnly ? 'Edit rentang klip' : 'Edit video',
          ),
          actions: [
            if (!widget.pickRangeOnly && _lastSaved != null)
              IconButton(
                tooltip: 'Bagikan klip terakhir',
                icon: const Icon(Symbols.share_rounded),
                onPressed: _busy ? null : _shareLast,
              ),
            if (widget.pickRangeOnly)
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.sm),
                child: FilledButton(
                  onPressed: !_ready || _busy ? null : _applyRange,
                  child: const Text('Terapkan'),
                ),
              )
            else ...[
              FilledButton(
                onPressed: !_ready || _busy || _alreadySaved
                    ? null
                    : () => _save(),
                child: const Text('Simpan'),
              ),
              PopupMenuButton<String>(
                tooltip: 'Opsi simpan',
                enabled: _ready && !_busy,
                icon: const Icon(Symbols.more_vert_rounded),
                onSelected: (value) {
                  if (value == 'save_share') {
                    _save(shareAfter: true);
                  } else if (value == 'save') {
                    _save();
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                    value: 'save',
                    child: Text('Simpan salinan'),
                  ),
                  const PopupMenuItem(
                    value: 'save_share',
                    child: Text('Simpan & kirim ke editor'),
                  ),
                ],
              ),
            ],
          ],
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final preview = _buildPreview(context);
              final timelineAndBar = _buildTimelineSection(context);
              final tabPanel = _buildTabPanel(context);
              final tabBar = widget.pickRangeOnly
                  ? null
                  : _buildTabBar(context);

              if (constraints.maxWidth > constraints.maxHeight) {
                return Column(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(flex: 5, child: preview),
                          Expanded(
                            flex: 6,
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.symmetric(
                                vertical: AppSpacing.sm,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ...timelineAndBar,
                                  if (!widget.pickRangeOnly) tabPanel,
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    ?tabBar,
                  ],
                );
              }
              return Column(
                children: [
                  Expanded(child: preview),
                  ...timelineAndBar,
                  if (!widget.pickRangeOnly) tabPanel,
                  ?tabBar,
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
    final tech = _techBadge();
    final dragFrame = _dragPreviewFrame;
    final applyColor = _burnColor && _hasColorFilter;
    final colorEdit = widget.initialEffects?.colorEdit;
    final overlapping = _burnCinematic
        ? _overlappingCinematicSegments(context)
        : const <CinematicSegment>[];
    final manualCinematic =
        _burnCinematic && (widget.initialEffects?.manualCinematic ?? false);
    final manualBarPct =
        widget.initialEffects?.manualBarPct ?? kCinematicBarPct;

    Widget previewMedia = Stack(
      fit: StackFit.expand,
      children: [
        Video(
          controller: _controller,
          controls: NoVideoControls,
          fill: Colors.transparent,
        ),
        if (dragFrame != null)
          IgnorePointer(
            child: Image.memory(
              dragFrame,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              filterQuality: FilterQuality.low,
            ),
          ),
      ],
    );
    if (applyColor && colorEdit != null) {
      previewMedia = ColorFiltered(
        colorFilter: ColorFilter.matrix(colorEdit.matrix),
        child: previewMedia,
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Semantics(
            button: true,
            label: playing ? 'Jeda' : 'Putar rentang',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _togglePlay,
              onHorizontalDragStart: _onPreviewScrubStart,
              onHorizontalDragUpdate: _onPreviewScrubUpdate,
              onHorizontalDragEnd: (_) => _onPreviewScrubEnd(),
              onHorizontalDragCancel: _onPreviewScrubEnd,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  previewMedia,
                  if (_burnCinematic &&
                      (overlapping.isNotEmpty || manualCinematic))
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ValueListenableBuilder<Duration?>(
                          valueListenable: _playhead,
                          builder: (context, pos, _) {
                            double barPct = 0;
                            if (overlapping.isNotEmpty) {
                              final p = pos ?? _start;
                              for (final seg in overlapping) {
                                if (seg.contains(p)) {
                                  barPct = seg.barPct;
                                  break;
                                }
                              }
                            } else if (manualCinematic) {
                              barPct = manualBarPct;
                            }
                            if (barPct <= 0) return const SizedBox.shrink();
                            return Column(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  flex: (barPct * 1000).round(),
                                  child: const ColoredBox(color: Colors.black),
                                ),
                                Spacer(
                                  flex: ((1 - barPct * 2) * 1000).round().clamp(
                                    1,
                                    1000,
                                  ),
                                ),
                                Expanded(
                                  flex: (barPct * 1000).round(),
                                  child: const ColoredBox(color: Colors.black),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (!_ready)
          const Center(child: CircularProgressIndicator())
        else if (!_previewScrubbing)
          IgnorePointer(
            child: Center(
              child: AnimatedOpacity(
                opacity: playing ? 0 : 1,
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
                    size: 38,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        // Overlay scrub langsung di preview.
        if (_previewScrubbing)
          Center(
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      formatClipTime(_previewScrubTarget),
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: Colors.white,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _previewScrubFrames == 0
                          ? '0 frame'
                          : '${_previewScrubFrames > 0 ? '+' : '−'}${_previewScrubFrames.abs()} frame',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: Colors.white70,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        // HUD posisi playhead (kiri bawah).
        if (_ready)
          Positioned(
            left: AppSpacing.md,
            bottom: AppSpacing.md,
            child: IgnorePointer(
              child: ValueListenableBuilder<Duration?>(
                valueListenable: _playhead,
                builder: (context, pos, _) =>
                    _HudPill(text: formatClipTime(pos ?? Duration.zero)),
              ),
            ),
          ),
        // HUD resolusi · fps (kanan bawah).
        if (tech.isNotEmpty)
          Positioned(
            right: AppSpacing.md,
            bottom: AppSpacing.md,
            child: IgnorePointer(child: _HudPill(text: tech)),
          ),
        // Konfirmasi simpan klip / audio (kiri bawah, di atas HUD).
        Positioned(
          left: AppSpacing.md,
          bottom: AppSpacing.md + 36,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: _savedPreview != null
                ? Container(
                    key: ValueKey(_savedPreview),
                    width: 60,
                    height: 60,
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
                  )
                : _savedAudioBadge
                ? Container(
                    key: const ValueKey('audio_saved'),
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.8),
                      border: Border.all(color: Colors.white, width: 2),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Symbols.audiotrack_rounded,
                          color: Colors.white,
                          size: 24,
                        ),
                        SizedBox(height: 2),
                        Text(
                          'M4A',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }

  List<Widget> _buildTimelineSection(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = _ready && !_busy;
    final playing = _player.state.playing;
    final cinematicSegments =
        CinematicScope.maybeOf(context)?.segmentsOf(widget.asset.id) ??
        widget.initialEffects?.cinematicSegments ??
        const <CinematicSegment>[];

    return [
      // Ringkasan rentang & kontrol zoom timeline.
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: enabled
                    ? () => _selectHandle(
                        _active == _Handle.start ? _Handle.end : _Handle.start,
                      )
                    : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.xs,
                    vertical: 4,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${formatClipTime(_start)} – ${formatClipTime(_end)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.white,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        'Durasi ${formatGifLength(_end - _start)}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Perkecil timeline',
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              iconSize: 20,
              icon: const Icon(Symbols.zoom_out_rounded),
              onPressed: enabled && _zoomIndex > 0
                  ? () => _changeZoom(-1)
                  : null,
            ),
            Tooltip(
              message: _zoomIndex > 0 ? 'Reset zoom ke 1×' : 'Zoom timeline',
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: enabled && _zoomIndex > 0
                    ? () {
                        HapticFeedback.selectionClick();
                        setState(() => _zoomIndex = 0);
                      }
                    : null,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 48,
                  ),
                  child: Center(
                    child: Text(
                      '${_zoom.round()}×',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: _zoomIndex > 0 ? scheme.primary : Colors.white70,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Perbesar timeline',
              constraints: const BoxConstraints.tightFor(width: 48, height: 48),
              iconSize: 20,
              icon: const Icon(Symbols.zoom_in_rounded),
              onPressed: enabled && _zoomIndex < kTimelineZoomLevels.length - 1
                  ? () => _changeZoom(1)
                  : null,
            ),
          ],
        ),
      ),
      const SizedBox(height: 4),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        child: _ready
            ? Builder(
                builder: (context) {
                  final entries = _visibleMarkerEntries;
                  final visibleMarkers = [for (final e in entries) e.marker];
                  final selectedVisibleIdx = _selectedMarkerIndex == null
                      ? null
                      : entries.indexWhere(
                          (e) => e.allIndex == _selectedMarkerIndex,
                        );
                  return ZoomableTimeline(
                    total: _total,
                    start: _start,
                    end: _end,
                    minLength: _minLength,
                    zoom: _zoom,
                    frames: _strip,
                    playhead: _playhead,
                    cinematicSegments: cinematicSegments,
                    waveform: _waveform,
                    momentMarkers: visibleMarkers,
                    selectedMarkerIndex:
                        selectedVisibleIdx != null && selectedVisibleIdx >= 0
                        ? selectedVisibleIdx
                        : null,
                    snapToMarkers: _snapToMarkers && _showMarkers,
                    onSelectMarker: (visIdx) {
                      setState(() {
                        _selectedMarkerIndex =
                            (visIdx != null &&
                                visIdx >= 0 &&
                                visIdx < entries.length)
                            ? entries[visIdx].allIndex
                            : null;
                      });
                    },
                    onMoveMarker: (visIdx, nextMs) =>
                        _onMoveVisibleMarker(visIdx, nextMs, commit: false),
                    onMoveMarkerEnd: (visIdx, nextMs) =>
                        _onMoveVisibleMarker(visIdx, nextMs, commit: true),
                    enabled: enabled,
                    onTrimChanged: _onTrimChanged,
                    onTrimEnd: _onTrimEnd,
                    onPlayheadChanged: _onPlayheadChanged,
                    onPlayheadEnd: _onPlayheadEnd,
                  );
                },
              )
            : const SizedBox(height: 86),
      ),
      const SizedBox(height: 4),
      _buildMomentControls(context, enabled),
      const SizedBox(height: 2),
      // Baris presisi: Awal di sini · ‹ · Play · › · Akhir di sini.
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        child: Row(
          children: [
            TextButton.icon(
              onPressed: enabled ? _setStartAtPlayhead : null,
              icon: const Icon(Symbols.first_page_rounded, size: 18),
              label: const Text('Awal'),
            ),
            const Spacer(),
            IconButton(
              tooltip: 'Mundur 1 frame',
              icon: const Icon(Symbols.chevron_left_rounded),
              onPressed: enabled ? () => _nudge(-1) : null,
            ),
            IconButton(
              tooltip: playing ? 'Jeda' : 'Putar rentang',
              iconSize: 32,
              icon: Icon(
                playing
                    ? Symbols.pause_circle_rounded
                    : Symbols.play_circle_rounded,
                fill: 1,
                color: Colors.white,
              ),
              onPressed: enabled ? _togglePlay : null,
            ),
            IconButton(
              tooltip: 'Maju 1 frame',
              icon: const Icon(Symbols.chevron_right_rounded),
              onPressed: enabled ? () => _nudge(1) : null,
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: enabled ? _setEndAtPlayhead : null,
              icon: const Icon(Symbols.last_page_rounded, size: 18),
              label: const Text('Akhir'),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _buildTabPanel(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final job = _job;
    final hasCinematic = _hasCinematicOption(context);

    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 164),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        child: switch (_tab) {
          _EditorTab.trim => Padding(
            key: const ValueKey('tab_trim'),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.xs,
            ),
            child: job != null
                ? Row(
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
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: SegmentedButton<ClipMode>(
                          segments: [
                            const ButtonSegment(
                              value: ClipMode.precise,
                              label: Text('Presisi'),
                            ),
                            ButtonSegment(
                              value: ClipMode.fast,
                              enabled: !_burningEffects,
                              label: const Text('Cepat'),
                            ),
                          ],
                          selected: {_mode},
                          showSelectedIcon: false,
                          onSelectionChanged: _busy
                              ? null
                              : (value) {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _mode = value.first;
                                    _autoSwitchedFromFast = false;
                                  });
                                },
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        _autoSwitchedFromFast || _burningEffects
                            ? 'Mode Cepat dimatikan karena efek dibakar ke video'
                            : _mode == ClipMode.precise
                            ? 'Tepat di frame yang dipilih · kualitas tinggi'
                            : 'Tanpa render · bisa meleset ±1–2 detik',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: _autoSwitchedFromFast
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            Text(
                              'Sertakan efek:',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm),
                            FilterChip(
                              avatar: const Icon(
                                Symbols.palette_rounded,
                                size: 18,
                              ),
                              label: const Text('Filter warna'),
                              selected: _burnColor,
                              onSelected: _busy || !_hasColorFilter
                                  ? null
                                  : (value) =>
                                        _setBurnOptions(burnColor: value),
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            FilterChip(
                              avatar: const Icon(
                                Symbols.theaters_rounded,
                                size: 18,
                              ),
                              label: const Text('Bar sinematik'),
                              selected: _burnCinematic,
                              onSelected: _busy || !hasCinematic
                                  ? null
                                  : (value) =>
                                        _setBurnOptions(burnCinematic: value),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
          _EditorTab.cinematic => Padding(
            key: const ValueKey('tab_cinematic'),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.xs,
            ),
            child: Builder(
              builder: (context) {
                final overlapping = _overlappingCinematicSegments(context);
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            overlapping.isNotEmpty
                                ? '${overlapping.length} momen sinematik di rentang ini'
                                : (widget.initialEffects?.manualCinematic ??
                                      false)
                                ? 'Mode Sinematik aktif dari pemutar'
                                : 'Belum ada momen sinematik di rentang ini',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: _busy ? null : _openCinematicEditor,
                          icon: const Icon(Symbols.theaters_rounded, size: 18),
                          label: const Text('Atur momen'),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilterChip(
                        avatar: const Icon(Symbols.theaters_rounded, size: 18),
                        label: const Text('Bakar bar sinematik saat ekspor'),
                        selected: _burnCinematic,
                        onSelected: _busy || !hasCinematic
                            ? null
                            : (value) => _setBurnOptions(burnCinematic: value),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          _EditorTab.audio => Padding(
            key: const ValueKey('tab_audio'),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.xs,
            ),
            child: _audioBusy
                ? Row(
                    children: [
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _audioProgress > 0
                                  ? 'Mengambil audio… ${(_audioProgress * 100).round()}%'
                                  : 'Menyiapkan trek audio…',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            LinearProgressIndicator(
                              value: _audioProgress > 0 ? _audioProgress : null,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.lg),
                      OutlinedButton(
                        onPressed: () => _audioJob?.cancel(),
                        child: const Text('Batal'),
                      ),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: !_ready || _busy ? null : _extractAudio,
                        icon: const Icon(Symbols.audiotrack_rounded, size: 20),
                        label: const Text('Ambil audio (.m4a)'),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'Disimpan ke Music/Galliera/',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
          ),
        },
      ),
    );
  }

  Widget _buildTabBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: SizedBox(
        height: 64,
        child: Row(
          children: [
            _ToolTabButton(
              icon: Symbols.content_cut_rounded,
              label: 'Potong',
              selected: _tab == _EditorTab.trim,
              onTap: () => setState(() => _tab = _EditorTab.trim),
            ),
            _ToolTabButton(
              icon: Symbols.theaters_rounded,
              label: 'Sinematik',
              selected: _tab == _EditorTab.cinematic,
              onTap: () => setState(() => _tab = _EditorTab.cinematic),
            ),
            _ToolTabButton(
              icon: Symbols.audiotrack_rounded,
              label: 'Audio',
              selected: _tab == _EditorTab.audio,
              onTap: () => setState(() => _tab = _EditorTab.audio),
            ),
          ],
        ),
      ),
    );
  }
}

class _HudPill extends StatelessWidget {
  const _HudPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: Colors.white,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _ToolTabButton extends StatelessWidget {
  const _ToolTabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        excludeSemantics: true,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (selected)
                Positioned(
                  top: 0,
                  width: 36,
                  height: 3,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: const BorderRadius.vertical(
                        bottom: Radius.circular(2),
                      ),
                    ),
                  ),
                ),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: color, fill: selected ? 1 : 0, size: 22),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    style: Theme.of(
                      context,
                    ).textTheme.labelSmall?.copyWith(color: color),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
