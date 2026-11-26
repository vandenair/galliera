import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:media_kit/media_kit.dart';

import '../../data/media_saver.dart';
import '../../data/media_tools.dart';
import '../../features/gif/gif_editor_page.dart';
import 'ambient_backdrop.dart';
import 'cinematic_bars.dart';
import 'video_gesture_layer.dart';

/// Kontrol video layar penuh.
///
/// Tampil/tersembunyi dikendalikan [visible] (milik viewer, yang juga
/// mengatur mode imersif). Ukuran tampilan dikendalikan [fit].
class CustomVideoControls extends StatefulWidget {
  final Player player;
  final String videoPath;
  final String title;
  final ValueNotifier<bool> visible;
  final ValueNotifier<BoxFit> fit;

  /// Mode ambient; bagian dari siklus ukuran tampilan (Pas + Ambient).
  final ValueNotifier<bool> ambient;

  /// Mode sinematik: status visual + tombol (Fase 6a).
  final ValueListenable<CinematicVisualState> cinematic;

  /// Orientasi asli video (untuk tooltip saat status DITANGGUHKAN).
  final bool portraitVideo;

  /// Chip sekali pakai 2 detik "Layar diputar mengikuti video" (poin 10).
  final ValueListenable<String?> rotateHint;

  /// Saran putar layar (~3 dtk) saat HP diputar berlawanan selama sinematik.
  final ValueListenable<Orientation?> rotateSuggestion;

  /// Toggle "Kunci orientasi" di menu ⋮ (poin 14).
  final bool orientationLocked;

  final VoidCallback onToggleCinematic;
  final VoidCallback onOverrideCinematicByFit;
  final VoidCallback onToggleOrientationLock;
  final VoidCallback onManualRotateScreen;
  final VoidCallback onApplyRotateSuggestion;

  /// Jarak aman yang stabil dari viewer (tidak menyusut saat imersif),
  /// dipakai sebagai ganti SafeArea agar kontrol tidak melompat.
  final EdgeInsets safePadding;

  /// Kecerahan & volume (milik viewer).
  final VideoAdjustController adjust;

  /// RepaintBoundary yang hanya berisi lapisan video (tanpa kontrol), untuk
  /// thumbnail screenshot instan dari layar.
  final GlobalKey frameKey;

  /// Ukuran video (dari VideoController) untuk memotong bar hitam
  /// letterbox dari tangkapan layar.
  final ValueListenable<Rect?> videoRect;

  /// Menu ⋮ "Potong dari sini": buka Potong klip mulai dari posisi ini.
  final ValueChanged<Duration>? onTrimFrom;

  const CustomVideoControls({
    super.key,
    required this.player,
    required this.videoPath,
    required this.title,
    required this.visible,
    required this.fit,
    required this.ambient,
    required this.cinematic,
    this.portraitVideo = false,
    required this.rotateHint,
    required this.rotateSuggestion,
    required this.orientationLocked,
    required this.onToggleCinematic,
    required this.onOverrideCinematicByFit,
    required this.onToggleOrientationLock,
    required this.onManualRotateScreen,
    required this.onApplyRotateSuggestion,
    required this.safePadding,
    required this.adjust,
    required this.frameKey,
    required this.videoRect,
    this.onTrimFrom,
  });

  @override
  State<CustomVideoControls> createState() => _CustomVideoControlsState();
}

/// Mode ukuran tampilan: urutan siklus tombol, ikon, dan nama.
/// "Pas + Ambient" = ukuran Pas dengan cahaya ambient di bar hitam.
class _FitMode {
  const _FitMode(this.fit, this.icon, this.label, {this.ambient = false});

  final BoxFit fit;
  final IconData icon;
  final String label;
  final bool ambient;

  static const all = [
    _FitMode(BoxFit.contain, Symbols.fit_screen_rounded, 'Pas'),
    _FitMode(
      BoxFit.contain,
      Symbols.blur_on_rounded,
      'Pas + Ambient',
      ambient: true,
    ),
    _FitMode(BoxFit.cover, Symbols.zoom_out_map_rounded, 'Isi layar'),
    _FitMode(BoxFit.fill, Symbols.settings_overscan_rounded, 'Regangkan'),
  ];

  static _FitMode of(BoxFit fit, bool ambient) => all.firstWhere(
    (m) => m.fit == fit && (fit != BoxFit.contain || m.ambient == ambient),
    orElse: () => all.first,
  );

  _FitMode get next => all[(all.indexOf(this) + 1) % all.length];
}

class _CustomVideoControlsState extends State<CustomVideoControls>
    with TickerProviderStateMixin {
  static const _autoHideDelay = Duration(seconds: 3);

  double _dragValue = 0.0;
  bool _isDragging = false;

  /// Video berputar saat seek bar mulai digeser (diputar lagi setelahnya).
  bool _dragWasPlaying = false;
  Timer? _hideTimer;

  // Label singkat di tengah saat ukuran tampilan / Mode Sinematik diganti.
  (IconData, String)? _modeToast;
  Timer? _modeToastTimer;

  // Penanda lompat double-tap: -1 = mundur (kiri), 1 = maju (kanan).
  // Arah disimpan terpisah dari status tampil: selama memudar keluar,
  // penanda harus tetap di sisi & arah yang sama.
  int _seekFlashDirection = 1;
  bool _seekFlashVisible = false;
  int _seekFlashId = 0;
  Timer? _seekFlashTimer;

  // Thumbnail konfirmasi simpan (screenshot / GIF), kiri bawah
  Uint8List? _savedPreview;
  Timer? _savedPreviewTimer;
  AnimationController? _previewAnimController;
  Animation<double>? _previewAnim;

  // --- Scrub presisi (tahan lalu geser) ---
  bool _scrubbing = false;
  bool _scrubWasPlaying = false;
  Duration _scrubOrigin = Duration.zero;
  Duration _scrubTarget = Duration.zero;
  Duration _frameDuration = const Duration(microseconds: 33333);
  int _scrubFrames = 0;
  bool _scrubAtBound = false;
  bool _seekInFlight = false;
  Duration? _pendingSeek;

  bool get _visible => widget.visible.value;

  @override
  void initState() {
    super.initState();
    widget.visible.addListener(_onVisibilityChanged);
    // Panaskan jalur screenshot setelah video tampil (tidak mengganggu
    // pembukaan video).
    _warmUpTimer = Timer(const Duration(seconds: 1), _warmUpScreenshot);

    _previewAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _previewAnim = CurvedAnimation(
      parent: _previewAnimController!,
      curve: Curves.easeOut,
    );
  }

  @override
  void didUpdateWidget(covariant CustomVideoControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) {
      oldWidget.visible.removeListener(_onVisibilityChanged);
      widget.visible.addListener(_onVisibilityChanged);
    }
  }

  @override
  void dispose() {
    widget.visible.removeListener(_onVisibilityChanged);
    _warmUpTimer?.cancel();
    _hideTimer?.cancel();
    _modeToastTimer?.cancel();
    _seekFlashTimer?.cancel();
    _savedPreviewTimer?.cancel();
    _previewAnimController?.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Tampil / sembunyi
  // ---------------------------------------------------------------------------

  void _onVisibilityChanged() {
    if (!mounted) return;
    setState(() {});
    if (_visible) {
      _scheduleAutoHide();
    } else {
      _hideTimer?.cancel();
    }
  }

  void _scheduleAutoHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_autoHideDelay, () {
      if (mounted && widget.player.state.playing && !_isDragging) {
        widget.visible.value = false;
      }
    });
  }

  void _setVisible(bool value) {
    if (widget.visible.value == value) {
      if (value) _scheduleAutoHide();
      return;
    }
    widget.visible.value = value;
  }

  void _toggleControls() => _setVisible(!_visible);

  // ---------------------------------------------------------------------------
  // Aksi
  // ---------------------------------------------------------------------------

  /// Maju/mundur relatif, dibatasi 0..durasi. Wajib di-clamp: mpv
  /// mengartikan waktu negatif sebagai "dihitung dari akhir video", jadi
  /// mundur 10 detik di detik awal malah lompat ke akhir.
  void _seekRelative(Duration offset) {
    final state = widget.player.state;
    var newPosition = state.position + offset;
    if (newPosition < Duration.zero) newPosition = Duration.zero;
    if (state.duration > Duration.zero && newPosition > state.duration) {
      newPosition = state.duration;
    }
    widget.player.seek(newPosition);
  }

  // ---------------------------------------------------------------------------
  // Scrub presisi
  // ---------------------------------------------------------------------------

  /// fps dari track video (demux-fps); cadangan 30 fps.
  double _detectFps() {
    final state = widget.player.state;
    final selected = state.track.video.fps;
    if (selected != null && selected > 0) return selected;
    for (final track in state.tracks.video) {
      final fps = track.fps;
      if (fps != null && fps > 0) return fps;
    }
    return 30;
  }

  void _onScrubStart() {
    final state = widget.player.state;
    _scrubWasPlaying = state.playing;
    if (_scrubWasPlaying) widget.player.pause();
    _scrubOrigin = state.position;
    _scrubTarget = _scrubOrigin;
    _scrubFrames = 0;
    _scrubAtBound = false;
    _frameDuration = Duration(
      microseconds: (Duration.microsecondsPerSecond / _detectFps()).round(),
    );
    _setVisible(false);
    HapticFeedback.lightImpact();
    setState(() => _scrubbing = true);
  }

  void _onScrubUpdate(int frames) {
    final duration = widget.player.state.duration;
    var target = _scrubOrigin + _frameDuration * frames;
    var atBound = false;
    if (target <= Duration.zero) {
      target = Duration.zero;
      atBound = true;
    } else if (duration > Duration.zero && target >= duration) {
      target = duration;
      atBound = true;
    }

    if (atBound) {
      // Getar kuat sekali saat pertama menyentuh batas.
      if (!_scrubAtBound) HapticFeedback.heavyImpact();
    } else {
      HapticFeedback.selectionClick();
    }
    _scrubAtBound = atBound;

    if (target == _scrubTarget) return;
    setState(() {
      _scrubTarget = target;
      _scrubFrames =
          ((target - _scrubOrigin).inMicroseconds /
                  _frameDuration.inMicroseconds)
              .round();
    });
    _requestSeek(target);
  }

  /// Seek berantai: satu seek berjalan, sisanya hanya target terakhir
  /// (tidak menumpuk antrean seek saat jari bergerak cepat).
  Future<void> _requestSeek(Duration target) async {
    if (_seekInFlight) {
      _pendingSeek = target;
      return;
    }
    _seekInFlight = true;
    var next = target;
    while (true) {
      try {
        await widget.player.seek(next);
      } catch (e) {
        debugPrint('Seek scrub gagal: $e');
      }
      final pending = _pendingSeek;
      _pendingSeek = null;
      if (pending == null || pending == next) break;
      next = pending;
    }
    _seekInFlight = false;
  }

  Future<void> _onScrubEnd() async {
    // Tunggu seek terakhir selesai sebelum melanjutkan putar.
    while (_seekInFlight) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    if (_scrubWasPlaying) await widget.player.play();
    if (mounted) setState(() => _scrubbing = false);
  }

  /// Double-tap kiri/kanan = ±10 detik. Kontrol yang sedang tampil langsung
  /// disembunyikan agar penanda lompat dan videonya terlihat jelas.
  void _doubleTapSeek(int direction) {
    _seekRelative(Duration(seconds: 10 * direction));
    HapticFeedback.lightImpact();
    _seekFlashTimer?.cancel();
    setState(() {
      _seekFlashDirection = direction;
      _seekFlashVisible = true;
      _seekFlashId++;
    });
    _seekFlashTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _seekFlashVisible = false);
    });
    _setVisible(false);
  }

  void _showModeToast(IconData icon, String label) {
    _modeToastTimer?.cancel();
    setState(() => _modeToast = (icon, label));
    _modeToastTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _modeToast = null);
    });
  }

  void _cycleFit() {
    // Poin 3 & 16: pilih ukuran tampilan saat sinematik aktif → sinematik mati
    // (override manual untuk sesi ini), ukuran baru langsung dipakai.
    widget.onOverrideCinematicByFit();
    final next = _FitMode.of(widget.fit.value, widget.ambient.value).next;
    widget.fit.value = next.fit;
    // Pilihan ambient hanya berubah di dua mode "Pas"; diingat antar sesi.
    if (next.fit == BoxFit.contain && widget.ambient.value != next.ambient) {
      widget.ambient.value = next.ambient;
      AmbientPrefs.save(next.ambient);
    }
    _showModeToast(next.icon, next.label);
    _scheduleAutoHide();
  }

  void _toggleCinematic() {
    HapticFeedback.lightImpact();
    final state = widget.cinematic.value.buttonState;
    final entering =
        state == CinematicButtonState.off || state == CinematicButtonState.auto;
    if (entering) {
      _hideTimer?.cancel();
      widget.visible.value = false;
    } else {
      _scheduleAutoHide();
    }
    widget.onToggleCinematic();
  }

  /// Ganti portrait ↔ landscape atas permintaan pengguna (tidak otomatis).
  /// Viewer mengembalikan orientasi bebas saat ditutup.
  void _toggleOrientation() {
    widget.onManualRotateScreen();
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    SystemChrome.setPreferredOrientations(
      landscape
          ? const [DeviceOrientation.portraitUp]
          : const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ],
    );
    _scheduleAutoHide();
  }

  // ---------------------------------------------------------------------------
  // Screenshot frame
  // ---------------------------------------------------------------------------
  //
  // Seperti galeri Samsung/Huawei: saat diketuk, catat posisi frame yang
  // SEDANG TAMPIL + tangkap layar kecil untuk thumbnail (seketika, persis
  // yang dilihat). File resolusi penuh diekstrak FFmpeg dari file asli di
  // latar belakang, jadi video tidak membeku dan frame-nya tepat.

  Timer? _warmUpTimer;
  static bool _captureWarmedUp = false;

  /// Inisialisasi sekali-jalan yang membuat take pertama lambat: library
  /// FFmpegKit, pencarian folder Screenshots, dan jalur toImage GPU.
  Future<void> _warmUpScreenshot() async {
    if (!mounted) return;
    unawaited(FrameExtractor.warmUp());
    MediaSaver.warmUp();
    if (_captureWarmedUp) return;
    _captureWarmedUp = true;
    try {
      final boundary = widget.frameKey.currentContext?.findRenderObject();
      if (boundary is RenderRepaintBoundary && boundary.hasSize) {
        final image = await boundary.toImage(pixelRatio: 0.05);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        data?.lengthInBytes; // hanya pemanasan
      }
    } catch (_) {
      _captureWarmedUp = false;
    }
  }

  Future<void> _takeScreenshot() async {
    try {
      final results = await Future.wait<Object?>([
        _captureScreenPreview(),
        _displayedPosition(),
      ]);
      final preview = results[0] as Uint8List?;
      final position = results[1] as Duration;
      if (!mounted) return;

      if (preview != null) _showSavedPreview(preview);
      unawaited(_saveFrame(position, showPreview: preview == null));
    } catch (e) {
      debugPrint('Screenshot error: $e');
    }
  }

  /// Posisi frame yang sedang ditampilkan, langsung dari mpv (`time-pos`).
  /// Stream posisi media_kit bisa tertinggal beberapa ratus ms.
  Future<Duration> _displayedPosition() async {
    final platform = widget.player.platform;
    if (platform is NativePlayer) {
      try {
        final raw = await platform.getProperty('time-pos');
        final seconds = double.tryParse(raw);
        if (seconds != null && seconds >= 0) {
          return Duration(
            microseconds: (seconds * Duration.microsecondsPerSecond).round(),
          );
        }
      } catch (e) {
        debugPrint('Baca time-pos gagal: $e');
      }
    }
    return widget.player.state.position;
  }

  /// Tangkap lapisan video di layar (resolusi kecil) sebagai PNG, dipotong
  /// ke area video bila mode tampilan "Pas" (tanpa bar hitam).
  Future<Uint8List?> _captureScreenPreview() async {
    try {
      final boundary = widget.frameKey.currentContext?.findRenderObject();
      if (boundary is! RenderRepaintBoundary || !boundary.hasSize) return null;

      final box = boundary.size;
      var crop = Offset.zero & box;
      final video = widget.videoRect.value;
      if (!widget.cinematic.value.active &&
          widget.fit.value == BoxFit.contain &&
          video != null &&
          video.width > 0 &&
          video.height > 0) {
        final fitted = applyBoxFit(BoxFit.contain, video.size, box);
        crop = Alignment.center.inscribe(fitted.destination, Offset.zero & box);
      }

      // Cukup ±320 px untuk thumbnail 80dp.
      final ratio = 320 / crop.longestSide;
      final image = await boundary.toImage(pixelRatio: ratio);

      final recorder = ui.PictureRecorder();
      final outSize = crop.size * ratio;
      Canvas(recorder).drawImageRect(
        image,
        Rect.fromLTWH(
          crop.left * ratio,
          crop.top * ratio,
          outSize.width,
          outSize.height,
        ),
        Offset.zero & outSize,
        Paint()..filterQuality = FilterQuality.medium,
      );
      final cropped = await recorder.endRecording().toImage(
        outSize.width.round(),
        outSize.height.round(),
      );
      image.dispose();
      final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
      cropped.dispose();
      return data?.buffer.asUint8List();
    } catch (e) {
      debugPrint('Tangkap layar gagal: $e');
      return null;
    }
  }

  /// Ekstrak frame resolusi penuh lalu simpan ke folder Screenshots.
  /// Cadangan: `player.screenshot()` bila FFmpeg gagal.
  Future<void> _saveFrame(
    Duration position, {
    required bool showPreview,
  }) async {
    String? framePath;
    try {
      if (widget.videoPath.isNotEmpty) {
        framePath = await FrameExtractor.extract(
          inputPath: widget.videoPath,
          position: position,
        );
      }

      if (framePath != null) {
        if (showPreview && mounted) {
          _showSavedPreview(await File(framePath).readAsBytes());
        }
        await MediaSaver.saveScreenshotFile(framePath);
        return;
      }

      // Cadangan: cara lama.
      final bytes = await widget.player.screenshot(format: 'image/jpeg');
      if (bytes == null) throw Exception('screenshot player kosong');
      if (showPreview && mounted) _showSavedPreview(bytes);
      await MediaSaver.saveScreenshot(bytes);
    } catch (e) {
      debugPrint('Simpan screenshot gagal: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Screenshot gagal disimpan.')),
        );
      }
    } finally {
      await GifRenderer.deleteTemp(framePath);
    }
  }

  /// Thumbnail berborder putih di kiri bawah sebagai konfirmasi simpan
  /// (pengganti snackbar sukses). Hilang sendiri setelah 2,5 detik.
  void _showSavedPreview(Uint8List bytes) {
    _savedPreviewTimer?.cancel();
    setState(() => _savedPreview = bytes);
    _previewAnimController?.forward(from: 0.0);

    _savedPreviewTimer = Timer(const Duration(milliseconds: 2500), () {
      if (!mounted) return;
      _previewAnimController?.reverse().then((_) {
        if (mounted) setState(() => _savedPreview = null);
      });
    });
  }

  Future<void> _openGifEditor() async {
    if (widget.videoPath.isEmpty) return;

    widget.player.pause();
    _hideTimer?.cancel();
    final currentPosition = widget.player.state.position;
    final totalDuration = widget.player.state.duration;

    final result = await Navigator.of(context).push<GifEditorResult>(
      MaterialPageRoute(
        builder: (_) => GifEditorPage(
          videoPath: widget.videoPath,
          totalDuration: totalDuration,
          currentPosition: currentPosition,
        ),
      ),
    );
    if (result == null) return;

    // Thumbnail konfirmasi dari JPEG frame kecil (GIF-nya bisa puluhan MB).
    final thumbnail = result.thumbnail;
    if (thumbnail != null && mounted) _showSavedPreview(thumbnail);

    // Simpan ke galeri di background, lalu hapus file sementara.
    unawaited(_saveGif(result.path));
  }

  Future<void> _saveGif(String path) async {
    try {
      // Masuk folder GIF (folder yang sudah ada bila ada).
      await MediaSaver.saveGif(path);
    } catch (e) {
      debugPrint('Simpan GIF gagal: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('GIF gagal disimpan ke galeri.')),
        );
      }
    } finally {
      await GifRenderer.deleteTemp(path);
    }
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final safe = widget.safePadding;

    // Tap = tampil/sembunyi kontrol; double-tap kiri/kanan = ±10 detik;
    // geser vertikal kiri/kanan = kecerahan/volume.
    return VideoGestureLayer(
      adjust: widget.adjust,
      onTap: _toggleControls,
      // Double-tap tidak memunculkan kontrol (yang tampil malah disembunyikan);
      // umpan baliknya penanda "10 detik" di sisi yang diketuk.
      onDoubleTapLeft: () => _doubleTapSeek(-1),
      onDoubleTapRight: () => _doubleTapSeek(1),
      onScrubStart: _onScrubStart,
      onScrubUpdate: _onScrubUpdate,
      onScrubEnd: _onScrubEnd,
      child: Container(
        color: Colors.transparent,
        child: Stack(
          children: [
            // Kontrol overlay
            AnimatedOpacity(
              opacity: _visible ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 250),
              child: IgnorePointer(
                ignoring: !_visible,
                child: ValueListenableBuilder<CinematicVisualState>(
                  valueListenable: widget.cinematic,
                  builder: (context, cState, _) {
                    // Poin 6: saat Mode Sinematik aktif, bar atas & seek bar
                    // duduk di dalam area bar hitam tanpa padding status/nav
                    // yang mendorongnya masuk ke atas gambar.
                    final pad = cState.active
                        ? EdgeInsets.only(left: safe.left, right: safe.right)
                        : safe;
                    return Container(
                      color: Colors.black.withValues(
                        alpha: cState.active ? 0.25 : 0.4,
                      ),
                      child: Stack(
                        children: [
                          // Tengah layar penuh (= tengah video), bukan tengah
                          // ruang di antara bilah atas dan seek bar.
                          Center(child: _buildCenterControls()),
                          Padding(
                            padding: pad,
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _buildTopBar(context),
                                _buildSeekBar(compact: cState.active),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),

            // Chip 2 detik "Layar diputar mengikuti video" sekali pakai (poin 10)
            ValueListenableBuilder<String?>(
              valueListenable: widget.rotateHint,
              builder: (context, text, _) => Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: EdgeInsets.only(top: safe.top + 16),
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: text == null ? 0 : 1,
                      duration: const Duration(milliseconds: 180),
                      child: text == null
                          ? const SizedBox.shrink()
                          : _ModeToast(
                              icon: Symbols.screen_rotation_rounded,
                              label: text,
                            ),
                    ),
                  ),
                ),
              ),
            ),

            // Tombol putar layar melayang 48dp (~3 dtk) saat HP diputar
            // berlawanan selama Mode Sinematik terkunci.
            ValueListenableBuilder<Orientation?>(
              valueListenable: widget.rotateSuggestion,
              builder: (context, target, _) => Positioned(
                right: 16 + safe.right,
                bottom: 24 + safe.bottom,
                child: IgnorePointer(
                  ignoring: target == null,
                  child: AnimatedOpacity(
                    opacity: target == null ? 0 : 1,
                    duration: const Duration(milliseconds: 180),
                    child: Material(
                      color: Colors.black.withValues(alpha: 0.55),
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: IconButton(
                        tooltip: target == Orientation.landscape
                            ? 'Putar ke landscape'
                            : 'Putar ke portrait',
                        constraints: const BoxConstraints.tightFor(
                          width: 48,
                          height: 48,
                        ),
                        color: Colors.white,
                        icon: const Icon(Symbols.screen_rotation_rounded),
                        onPressed: widget.onApplyRotateSuggestion,
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Overlay scrub: waktu presisi ms + selisih frame
            if (_scrubbing)
              Center(
                child: IgnorePointer(
                  child: _ScrubOverlay(
                    time: _formatPrecise(_scrubTarget),
                    frames: _scrubFrames,
                  ),
                ),
              ),

            // Penanda lompat double-tap (kiri/kanan)
            Align(
              alignment: Alignment(_seekFlashDirection < 0 ? -0.65 : 0.65, 0),
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _seekFlashVisible ? 1 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: _SeekFlash(
                    key: ValueKey(_seekFlashId),
                    forward: _seekFlashDirection > 0,
                  ),
                ),
              ),
            ),

            // Label ukuran tampilan / Mode Sinematik (sebentar, di tengah)
            Center(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _modeToast == null ? 0 : 1,
                  duration: const Duration(milliseconds: 150),
                  child: _modeToast == null
                      ? const SizedBox.shrink()
                      : _ModeToast(icon: _modeToast!.$1, label: _modeToast!.$2),
                ),
              ),
            ),

            // Thumbnail konfirmasi simpan (kiri bawah)
            if (_savedPreview != null && _previewAnim != null)
              Positioned(
                left: 16,
                bottom: 100 + safe.bottom,
                child: FadeTransition(
                  opacity: _previewAnim!,
                  child: ScaleTransition(
                    scale: Tween<double>(
                      begin: 0.5,
                      end: 1.0,
                    ).animate(_previewAnim!),
                    alignment: Alignment.bottomLeft,
                    child: Container(
                      width: 80,
                      height: 80,
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.white, width: 2.5),
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.5),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Image.memory(
                          _savedPreview!,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          // Decode versi kecil saja untuk preview → tidak jank
                          cacheWidth: 300,
                          filterQuality: FilterQuality.low,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Bilah atas: kembali + judul, lalu ukuran tampilan, orientasi, GIF,
  /// screenshot, dan menu ⋮ di pojok kanan. Favorit hanya di bar preview
  /// (keputusan pemilik, P4).
  Widget _buildTopBar(BuildContext context) {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: IconTheme(
        data: const IconThemeData(color: Colors.white, size: 24),
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Symbols.arrow_back_rounded),
              tooltip: 'Kembali',
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(color: Colors.white),
              ),
            ),
            ListenableBuilder(
              listenable: Listenable.merge([widget.fit, widget.ambient]),
              builder: (context, _) {
                final mode = _FitMode.of(
                  widget.fit.value,
                  widget.ambient.value,
                );
                return IconButton(
                  icon: Icon(mode.icon),
                  tooltip: 'Ukuran tampilan: ${mode.label}',
                  onPressed: _cycleFit,
                );
              },
            ),
            IconButton(
              icon: const Icon(Symbols.screen_rotation_rounded),
              tooltip: landscape ? 'Putar ke portrait' : 'Putar ke landscape',
              onPressed: _toggleOrientation,
            ),
            if (landscape)
              ValueListenableBuilder<CinematicVisualState>(
                valueListenable: widget.cinematic,
                builder: (context, cState, _) => _CinematicIconButton(
                  state: cState.buttonState,
                  portraitVideo: widget.portraitVideo,
                  onPressed: _toggleCinematic,
                ),
              ),
            IconButton(
              icon: const Icon(Symbols.gif_box_rounded),
              tooltip: 'Buat GIF',
              onPressed: _openGifEditor,
            ),
            IconButton(
              icon: const Icon(Symbols.photo_camera_rounded),
              tooltip: 'Screenshot frame',
              onPressed: _takeScreenshot,
            ),
            _buildMoreMenu(landscape: landscape),
          ],
        ),
      ),
    );
  }

  /// Menu ⋮ pemutar: "Putar ulang", "Mode sinematik" (saat portrait; saat
  /// landscape tampil sebagai ikon di bilah atas), "Kunci orientasi" (poin 14)
  /// | "Potong dari sini".
  Widget _buildMoreMenu({required bool landscape}) {
    final loop = widget.player.state.playlistMode == PlaylistMode.single;
    final cState = widget.cinematic.value;
    final cinematicLabel = switch (cState.buttonState) {
      CinematicButtonState.suspended => widget.portraitVideo
          ? 'Mode sinematik (putar ke portrait)'
          : 'Mode sinematik (putar ke landscape)',
      CinematicButtonState.auto => 'Mode sinematik (otomatis)',
      _ => 'Mode sinematik',
    };
    return PopupMenuButton<String>(
      tooltip: 'Lainnya',
      icon: const Icon(Symbols.more_vert_rounded),
      // Kontrol tidak disembunyikan selama menu terbuka.
      onOpened: () => _hideTimer?.cancel(),
      onCanceled: _scheduleAutoHide,
      onSelected: (value) async {
        if (value == 'loop') {
          await widget.player.setPlaylistMode(
            loop ? PlaylistMode.none : PlaylistMode.single,
          );
          if (mounted) setState(() {});
        } else if (value == 'cinematic') {
          _toggleCinematic();
          return;
        } else if (value == 'lock_orientation') {
          widget.onToggleOrientationLock();
        } else if (value == 'trim') {
          await widget.player.pause();
          widget.onTrimFrom?.call(widget.player.state.position);
          return;
        }
        _scheduleAutoHide();
      },
      itemBuilder: (_) => [
        CheckedPopupMenuItem(
          value: 'loop',
          checked: loop,
          child: const Text('Putar ulang'),
        ),
        if (!landscape)
          CheckedPopupMenuItem(
            value: 'cinematic',
            checked: cState.active,
            child: Text(cinematicLabel),
          ),
        CheckedPopupMenuItem(
          value: 'lock_orientation',
          checked: widget.orientationLocked,
          child: const Text('Kunci orientasi'),
        ),
        if (widget.onTrimFrom != null) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: 'trim',
            child: Text('Potong dari sini'),
          ),
        ],
      ],
    );
  }

  Widget _buildCenterControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        IconButton(
          icon: const Icon(
            Symbols.replay_10_rounded,
            color: Colors.white,
            size: 40,
          ),
          tooltip: 'Mundur 10 detik',
          onPressed: () {
            _seekRelative(const Duration(seconds: -10));
            _scheduleAutoHide();
          },
        ),
        StreamBuilder<bool>(
          stream: widget.player.stream.playing,
          // Wajib initialData: event `playing` pertama sudah
          // lewat sebelum kontrol dibangun.
          initialData: widget.player.state.playing,
          builder: (context, snapshot) {
            final playing = snapshot.data ?? widget.player.state.playing;
            return IconButton(
              icon: Icon(
                playing
                    ? Symbols.pause_circle_rounded
                    : Symbols.play_circle_rounded,
                fill: 1,
                color: Colors.white,
                size: 70,
              ),
              tooltip: playing ? 'Jeda' : 'Putar',
              // Pakai state player saat ditekan, bukan nilai
              // snapshot yang bisa tertinggal.
              onPressed: () {
                widget.player.playOrPause();
                _scheduleAutoHide();
              },
            );
          },
        ),
        IconButton(
          icon: const Icon(
            Symbols.forward_10_rounded,
            color: Colors.white,
            size: 40,
          ),
          tooltip: 'Maju 10 detik',
          onPressed: () {
            _seekRelative(const Duration(seconds: 10));
            _scheduleAutoHide();
          },
        ),
      ],
    );
  }

  Widget _buildSeekBar({bool compact = false}) {
    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 0 : 16, left: 16, right: 16),
      child: StreamBuilder<Duration>(
        stream: widget.player.stream.position,
        initialData: widget.player.state.position,
        builder: (context, positionSnapshot) {
          final position = positionSnapshot.data ?? Duration.zero;
          final duration = widget.player.state.duration;
          // Selama digeser, label kiri = posisi yang sedang dituju.
          final shown = _isDragging
              ? Duration(milliseconds: _dragValue.round())
              : position;
          // Angka tabular: lebar tetap, label tidak bergoyang saat berubah.
          final label = Theme.of(context).textTheme.labelMedium?.copyWith(
            color: Colors.white,
            fontFeatures: const [ui.FontFeature.tabularFigures()],
          );
          return Row(
            children: [
              Text(_formatDuration(shown), style: label),
              Expanded(
                child: SliderTheme(
                  data: SliderThemeData(
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 6,
                    ),
                    // Radius 24 = tinggi slider 48 dp (target sentuh).
                    overlayShape: const RoundSliderOverlayShape(
                      overlayRadius: 24,
                    ),
                    overlayColor: Colors.white.withValues(alpha: 0.12),
                    activeTrackColor: Colors.white,
                    inactiveTrackColor: Colors.white.withValues(alpha: 0.3),
                    thumbColor: Colors.white,
                  ),
                  child: Slider(
                    value: _isDragging
                        ? _dragValue
                        : position.inMilliseconds.toDouble().clamp(
                            0.0,
                            duration.inMilliseconds.toDouble(),
                          ),
                    max: duration.inMilliseconds.toDouble() > 0
                        ? duration.inMilliseconds.toDouble()
                        : 1.0,
                    onChangeStart: _onSeekBarStart,
                    onChanged: _onSeekBarChanged,
                    onChangeEnd: _onSeekBarEnd,
                  ),
                ),
              ),
              Text(_formatDuration(duration), style: label),
            ],
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Seek bar: frame ikut berubah selama digeser (seek berantai seperti
  // scrub), video dijeda selama digeser lalu diputar lagi bila sebelumnya
  // berputar.
  // ---------------------------------------------------------------------------

  void _onSeekBarStart(double value) {
    _hideTimer?.cancel();
    _dragWasPlaying = widget.player.state.playing;
    if (_dragWasPlaying) widget.player.pause();
    setState(() {
      _isDragging = true;
      _dragValue = value;
    });
  }

  void _onSeekBarChanged(double value) {
    setState(() => _dragValue = value);
    _requestSeek(Duration(milliseconds: value.round()));
  }

  Future<void> _onSeekBarEnd(double value) async {
    final target = Duration(milliseconds: value.round());
    _requestSeek(target);
    // Tunggu seek terakhir selesai agar label/slider tidak melompat balik
    // ke posisi lama, lalu lanjut putar.
    while (_seekInFlight) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    if (!mounted) return;
    setState(() => _isDragging = false);
    if (_dragWasPlaying) await widget.player.play();
    _scheduleAutoHide();
  }

  /// `mm:ss.mmm` (atau `h:mm:ss.mmm`) untuk overlay scrub.
  String _formatPrecise(Duration d) {
    final ms = (d.inMilliseconds % 1000).toString().padLeft(3, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$m:$s.$ms' : '$m:$s.$ms';
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    String twoDigitMinutes = twoDigits(duration.inMinutes.remainder(60));
    String twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));
    if (duration.inHours > 0) {
      return "${twoDigits(duration.inHours)}:$twoDigitMinutes:$twoDigitSeconds";
    }
    return "$twoDigitMinutes:$twoDigitSeconds";
  }
}

/// Overlay scrub: waktu besar + selisih frame dari titik awal.
class _ScrubOverlay extends StatelessWidget {
  const _ScrubOverlay({required this.time, required this.frames});

  final String time;
  final int frames;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    const tabular = [FontFeature.tabularFigures()];
    final delta = frames == 0
        ? '0 frame'
        : '${frames > 0 ? '+' : '−'}${frames.abs()} frame';

    return Semantics(
      liveRegion: true,
      label: 'Posisi $time, $delta',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              time,
              style: text.headlineMedium?.copyWith(
                color: Colors.white,
                fontFeatures: tabular,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              delta,
              style: text.labelLarge?.copyWith(
                color: Colors.white.withValues(alpha: 0.75),
                fontFeatures: tabular,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Penanda double-tap: "‹‹ 10 detik" / "10 detik ››", sedikit membesar
/// saat muncul.
class _SeekFlash extends StatelessWidget {
  const _SeekFlash({super.key, required this.forward});

  final bool forward;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      forward ? Symbols.fast_forward_rounded : Symbols.fast_rewind_rounded,
      fill: 1,
      color: Colors.white,
      size: 28,
    );
    final label = Text(
      '10 detik',
      style: Theme.of(
        context,
      ).textTheme.labelLarge?.copyWith(color: Colors.white),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.85, end: 1),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      builder: (context, scale, child) =>
          Transform.scale(scale: scale, child: child),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: forward
              ? [label, const SizedBox(width: 6), icon]
              : [icon, const SizedBox(width: 6), label],
        ),
      ),
    );
  }
}

/// Tombol ikon Mode Sinematik 3 status:
/// - `off` (MATI): outlined putih
/// - `active` (AKTIF): filled warna primer
/// - `suspended` (DITANGGUHKAN): outlined putih + badge titik primer + tooltip
///   arahan rotasi
/// - `auto`: outlined putih + badge titik primer
class _CinematicIconButton extends StatelessWidget {
  const _CinematicIconButton({
    required this.state,
    required this.portraitVideo,
    required this.onPressed,
  });

  final CinematicButtonState state;
  final bool portraitVideo;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final active = state == CinematicButtonState.active;
    final hasBadge =
        state == CinematicButtonState.suspended ||
        state == CinematicButtonState.auto;
    final tooltip = switch (state) {
      CinematicButtonState.active => 'Matikan mode sinematik',
      CinematicButtonState.suspended =>
        portraitVideo
            ? 'Putar ke portrait untuk sinematik'
            : 'Putar ke landscape untuk sinematik',
      CinematicButtonState.auto => 'Mode sinematik (otomatis)',
      CinematicButtonState.off => 'Mode sinematik',
    };
    final icon = Icon(
      Symbols.theaters_rounded,
      fill: active ? 1 : 0,
      color: active ? primary : Colors.white,
    );
    return IconButton(
      tooltip: tooltip,
      isSelected: active,
      onPressed: onPressed,
      icon: hasBadge
          ? Stack(
              clipBehavior: Clip.none,
              children: [
                icon,
                Positioned(
                  right: -2,
                  top: -2,
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: primary,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ],
            )
          : icon,
    );
  }
}

/// Label singkat "ikon + nama mode" saat ukuran tampilan / Mode Sinematik
/// diganti.
class _ModeToast extends StatelessWidget {
  const _ModeToast({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 20),
          const SizedBox(width: 8),
          Text(
            label,
            style: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(color: Colors.white),
          ),
        ],
      ),
    );
  }
}
