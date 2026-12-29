import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:media_kit/media_kit.dart';

import '../../data/cinematic_store.dart';
import '../../data/clip_basket_store.dart';
import '../../data/favorites_store.dart';
import '../../data/gallery_controller_scope.dart';
import '../../data/media_playback_bridge.dart';
import '../../data/media_saver.dart';
import '../../data/media_tools.dart';
import '../../data/moment_detector_service.dart';
import '../../data/rust_bridge.dart';
import '../../data/video_export_effects.dart';
import '../../data/video_thumbs.dart';
import '../../editor/photo_edit_state.dart';
import '../../features/clip/clip_checkout_page.dart';
import '../../features/gif/gif_editor_page.dart';
import '../../features/gif/gif_trimmer.dart';
import '../intro_skip_helper.dart';
import '../moment_marker_helper.dart';
import '../playback_rate.dart';
import '../player_playback_controls_helper.dart';
import '../video_tracks_helper.dart';
import 'ambient_backdrop.dart';
import 'cinematic_bars.dart';
import 'video_color_filter_panel.dart';
import 'video_gesture_layer.dart';

/// Kontrol video layar penuh.
///
/// Tampil/tersembunyi dikendalikan [visible] (milik viewer, yang juga
/// mengatur mode imersif). Ukuran tampilan dikendalikan [fit].
class CustomVideoControls extends StatefulWidget {
  final String assetId;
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

  /// Menu ⋮ "Atur momen sinematik": buka editor segmen sinematik (Fase 6A-2).
  final ValueChanged<Duration>? onEditCinematic;

  /// Menu ⋮ "Pilih sampul video": buka pemilih frame sampul manual (`F10c-gvf`).
  final Future<void> Function(Duration position)? onPickCover;

  /// Menu ⋮ "Audio & Subtitle": buka pemilih track subtitle/audio & sinkronisasi (`F11a-gvf`).
  final VoidCallback? onOpenAudioSubtitle;

  /// Aksi tombol **Lewati Intro** (`F11b-lib`); tampil di kiri tombol `Tandai`
  /// hanya saat kontrol video terlihat.
  final ValueListenable<IntroSkipAction?>? skipIntroAction;
  final VoidCallback? onSkipIntro;

  /// Putar otomatis video berikutnya di album (Fase 8); null = bukan dari album.
  final bool? autoPlayNext;
  final VoidCallback? onToggleAutoPlayNext;

  /// Mode Kunci Video (Tahap 6B). Bila null, state dikelola secara internal.
  final ValueNotifier<bool>? locked;

  /// Pemicu (mis. tombol kembali Android saat terkunci) untuk memunculkan
  /// tombol "Buka kunci" selama ±3 detik.
  final ValueListenable<int>? unlockPromptTrigger;

  /// Filter warna GPU sementara untuk sesi video ini (`F9b-gvf`).
  final ValueNotifier<PhotoEdit>? colorEdit;

  /// Guard **Private Vault (`F10a-lib`)**: menonaktifkan Background Play & PiP.
  final bool isPrivateVault;

  /// Dukungan Picture-in-Picture perangkat (`F11c-core`).
  final bool pipSupported;

  /// Status aktif toggle **Putar di latar belakang** (`F11c-gvf`).
  final bool backgroundPlayEnabled;

  /// Callback masuk mode Picture-in-Picture (`F11c-gvf`).
  final VoidCallback? onEnterPip;

  /// Callback buka sheet Connect to Devices (`F11c-gvf`).
  final VoidCallback? onOpenCtd;

  /// Callback toggle **Putar di latar belakang** (`F11c-gvf`).
  final VoidCallback? onToggleBackgroundPlay;

  /// Penanda **Auto-Beat & Scene Marker** aktif pada video ini (`F12a-gvf`).
  final ValueListenable<List<MomentMarker>>? momentMarkers;

  /// Progres pemindaian momen non-blokir (`null` = tidak sedang memindai).
  final ValueListenable<MomentDetectionProgress?>? momentProgress;

  /// True bila hitungan mundur *Putar Otomatis* (`F8`) sedang tampil.
  final bool autoPlayCountdownActive;

  /// Callback menu ⋮ "Deteksi Momen", batal, sembunyi, lompat, & `+ Klip`.
  final VoidCallback? onOpenMomentDetection;
  final VoidCallback? onCancelMomentScan;
  final VoidCallback? onHideMomentMarkers;
  final VoidCallback? onJumpPrevMoment;
  final VoidCallback? onJumpNextMoment;
  final ClipBasketItem? Function()? onAddMomentClip;

  /// Diperlukan untuk aksi sekunder **Buka di Studio** dari Keranjang Klip.
  final FavoritesStore? favorites;

  const CustomVideoControls({
    super.key,
    required this.assetId,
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
    this.onEditCinematic,
    this.onPickCover,
    this.onOpenAudioSubtitle,
    this.skipIntroAction,
    this.onSkipIntro,
    this.autoPlayNext,
    this.onToggleAutoPlayNext,
    this.locked,
    this.unlockPromptTrigger,
    this.colorEdit,
    this.isPrivateVault = false,
    this.pipSupported = false,
    this.backgroundPlayEnabled = false,
    this.onEnterPip,
    this.onOpenCtd,
    this.onToggleBackgroundPlay,
    this.momentMarkers,
    this.momentProgress,
    this.autoPlayCountdownActive = false,
    this.onOpenMomentDetection,
    this.onCancelMomentScan,
    this.onHideMomentMarkers,
    this.onJumpPrevMoment,
    this.onJumpNextMoment,
    this.onAddMomentClip,
    this.favorites,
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

  // --- Quick Mark In/Out keranjang klip (Fase 7) ---
  Duration? _markIn;
  Duration? _lastScrubbedPosition;

  // --- Mode Kunci Video & Kecepatan Putar (Tahap 6B) ---
  late ValueNotifier<bool> _lockedNotifier;
  bool _ownsLockedNotifier = false;
  bool _unlockPromptVisible = false;
  Timer? _unlockPromptTimer;
  bool _speedPickerOpen = false;
  bool _colorPanelOpen = false;

  // --- R5 poin 1: judul video hanya tampil sesaat di awal ---
  static const _briefTitleDuration = Duration(milliseconds: 2500);
  bool _showBriefTitle = true;
  Timer? _briefTitleTimer;

  bool get _visible => widget.visible.value;
  bool get _isLocked => _lockedNotifier.value;

  void _startBriefTitleTimer() {
    _briefTitleTimer?.cancel();
    _showBriefTitle = true;
    _briefTitleTimer = Timer(_briefTitleDuration, () {
      if (mounted) setState(() => _showBriefTitle = false);
    });
  }

  @override
  void initState() {
    super.initState();
    widget.visible.addListener(_onVisibilityChanged);
    if (widget.locked != null) {
      _lockedNotifier = widget.locked!;
    } else {
      _lockedNotifier = ValueNotifier(false);
      _ownsLockedNotifier = true;
    }
    _lockedNotifier.addListener(_onLockedChanged);
    widget.unlockPromptTrigger?.addListener(_onUnlockPromptTriggered);
    _startBriefTitleTimer();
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
    if (oldWidget.locked != widget.locked) {
      _lockedNotifier.removeListener(_onLockedChanged);
      if (_ownsLockedNotifier) {
        _lockedNotifier.dispose();
        _ownsLockedNotifier = false;
      }
      if (widget.locked != null) {
        _lockedNotifier = widget.locked!;
      } else {
        _lockedNotifier = ValueNotifier(false);
        _ownsLockedNotifier = true;
      }
      _lockedNotifier.addListener(_onLockedChanged);
    }
    if (oldWidget.unlockPromptTrigger != widget.unlockPromptTrigger) {
      oldWidget.unlockPromptTrigger?.removeListener(_onUnlockPromptTriggered);
      widget.unlockPromptTrigger?.addListener(_onUnlockPromptTriggered);
    }
    if (oldWidget.assetId != widget.assetId ||
        oldWidget.player != widget.player) {
      _markIn = null;
      _lastScrubbedPosition = null;
      _speedPickerOpen = false;
      _colorPanelOpen = false;
      _unlockPromptVisible = false;
      _unlockPromptTimer?.cancel();
    }
    if (oldWidget.assetId != widget.assetId ||
        oldWidget.title != widget.title) {
      _startBriefTitleTimer();
    }
  }

  @override
  void dispose() {
    widget.visible.removeListener(_onVisibilityChanged);
    _lockedNotifier.removeListener(_onLockedChanged);
    if (_ownsLockedNotifier) _lockedNotifier.dispose();
    widget.unlockPromptTrigger?.removeListener(_onUnlockPromptTriggered);
    _unlockPromptTimer?.cancel();
    _briefTitleTimer?.cancel();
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
    if (!_visible && _speedPickerOpen) {
      _speedPickerOpen = false;
    }
    setState(() {});
    if (_visible && !_isLocked) {
      _scheduleAutoHide();
    } else {
      _hideTimer?.cancel();
    }
  }

  void _onLockedChanged() {
    if (!mounted) return;
    if (!_isLocked) {
      _unlockPromptTimer?.cancel();
      _unlockPromptVisible = false;
    } else {
      _hideTimer?.cancel();
      _speedPickerOpen = false;
      _colorPanelOpen = false;
    }
    setState(() {});
  }

  void _onUnlockPromptTriggered() {
    if (!mounted || !_isLocked) return;
    _showUnlockPrompt();
  }

  void _onScreenTap() {
    if (_isLocked) {
      _showUnlockPrompt();
    } else if (_colorPanelOpen) {
      _closeColorFilterPanel();
    } else {
      _toggleControls();
    }
  }

  void _openColorFilterPanel() {
    if (widget.colorEdit == null || _isLocked) return;
    _hideTimer?.cancel();
    setState(() {
      _colorPanelOpen = true;
      _speedPickerOpen = false;
    });
    widget.visible.value = false;
  }

  void _closeColorFilterPanel() {
    if (!_colorPanelOpen) return;
    setState(() => _colorPanelOpen = false);
  }

  void _showUnlockPrompt() {
    _unlockPromptTimer?.cancel();
    setState(() => _unlockPromptVisible = true);
    _unlockPromptTimer = Timer(_autoHideDelay, () {
      if (mounted) setState(() => _unlockPromptVisible = false);
    });
  }

  void _enterLockMode() {
    HapticFeedback.mediumImpact();
    _hideTimer?.cancel();
    setState(() {
      _speedPickerOpen = false;
      _colorPanelOpen = false;
      _unlockPromptVisible = false;
    });
    widget.visible.value = false;
    _lockedNotifier.value = true;
    _showModeToast(Symbols.lock_rounded, 'Layar terkunci');
  }

  void _exitLockMode() {
    HapticFeedback.lightImpact();
    _unlockPromptTimer?.cancel();
    setState(() => _unlockPromptVisible = false);
    _lockedNotifier.value = false;
    _setVisible(true);
  }

  void _selectPlaybackRate(double rate) {
    HapticFeedback.selectionClick();
    unawaited(
      widget.player.setRate(rate).catchError((Object e) {
        debugPrint('Atur kecepatan putar gagal: $e');
      }),
    );
    setState(() => _speedPickerOpen = false);
    _showModeToast(Symbols.speed_rounded, formatPlaybackRate(rate));
    _scheduleAutoHide();
  }

  void _scheduleAutoHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_autoHideDelay, () {
      if (mounted &&
          widget.player.state.playing &&
          !_isDragging &&
          !_speedPickerOpen) {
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
    _lastScrubbedPosition = null;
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
    _lastScrubbedPosition = target;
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
    final resumePlay = shouldResumeAfterScrub(
      wasPlaying: _scrubWasPlaying,
      isLocked: _isLocked,
    );
    _lastScrubbedPosition = resumePlay ? null : _scrubTarget;
    if (resumePlay) await widget.player.play();
    if (mounted) setState(() => _scrubbing = false);
  }

  // ---------------------------------------------------------------------------
  // Quick Mark In/Out & Keranjang Klip (Fase 7)
  // ---------------------------------------------------------------------------

  Future<Duration> _resolveMarkPosition() async {
    if (_scrubbing) return _scrubTarget;
    final scrubbed = _lastScrubbedPosition;
    if (scrubbed != null && !widget.player.state.playing) return scrubbed;
    return _displayedPosition();
  }

  Future<void> _onQuickMarkTap() async {
    final basket = ClipBasketScope.maybeOf(context);
    if (basket == null) return;
    final pos = await _resolveMarkPosition();
    if (!mounted) return;

    final markIn = _markIn;
    if (markIn == null) {
      HapticFeedback.mediumImpact();
      setState(() => _markIn = pos);
      _scheduleAutoHide();
      return;
    }

    final startMs = markIn.inMilliseconds < pos.inMilliseconds
        ? markIn.inMilliseconds
        : pos.inMilliseconds;
    final endMs = markIn.inMilliseconds < pos.inMilliseconds
        ? pos.inMilliseconds
        : markIn.inMilliseconds;
    if (endMs - startMs < ClipBasketStore.minClipMs) {
      HapticFeedback.heavyImpact();
      _showModeToast(Symbols.content_cut_rounded, 'Klip minimal 0,5 detik');
      _scheduleAutoHide();
      return;
    }

    final added = basket.add(
      sourceAssetId: widget.assetId,
      startMs: startMs,
      endMs: endMs,
    );
    if (added == null) return;
    HapticFeedback.heavyImpact();
    setState(() => _markIn = null);
    _showModeToast(
      Symbols.content_cut_rounded,
      'Masuk keranjang · ${formatGifLength(added.duration)}',
    );
    _scheduleAutoHide();
  }

  void _cancelMarkIn() {
    if (_markIn == null) return;
    HapticFeedback.selectionClick();
    setState(() => _markIn = null);
    _scheduleAutoHide();
  }

  Future<void> _openCheckout() async {
    _hideTimer?.cancel();
    await widget.player.pause();
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ClipCheckoutPage(
          controller: GalleryControllerScope.maybeOf(context),
          favorites: widget.favorites,
        ),
      ),
    );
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
  /// FFmpegKit, probe decoder hardware video, folder Screenshots, dan jalur toImage GPU.
  Future<void> _warmUpScreenshot() async {
    if (!mounted) return;
    unawaited(FrameExtractor.warmUp());
    if (widget.videoPath.isNotEmpty) {
      unawaited(HwDecoder.forFile(widget.videoPath));
    }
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
  Future<Uint8List?> _captureScreenPreview({int maxLongSide = 320}) async {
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

      // Skala ringan untuk thumbnail konfirmasi (320 px) / poster instan GIF (480 px).
      final ratio = maxLongSide / crop.longestSide;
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
    final cState = widget.cinematic.value;
    final segments =
        CinematicScope.maybeOf(context)?.segmentsOf(widget.assetId) ??
        const <CinematicSegment>[];
    final exportEffects = VideoExportEffects(
      colorEdit: widget.colorEdit?.value,
      manualCinematic:
          cState.active || cState.buttonState == CinematicButtonState.suspended,
      manualBarPct: cState.barPct,
      cinematicSegments: segments,
    );

    final initialPreview = await _captureScreenPreview(
      maxLongSide: 480,
    ).timeout(const Duration(milliseconds: 120), onTimeout: () => null);
    if (!mounted) return;

    final result = await Navigator.of(context).push<GifEditorResult>(
      MaterialPageRoute(
        builder: (_) => GifEditorPage(
          videoPath: widget.videoPath,
          totalDuration: totalDuration,
          currentPosition: currentPosition,
          exportEffects: exportEffects,
          initialPreviewBytes: initialPreview,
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
    final locked = _isLocked;
    final showControls = _visible && !locked && !_colorPanelOpen;

    // Tap = tampil/sembunyi kontrol (atau tampilkan tombol Buka kunci saat
    // terkunci); double-tap kiri/kanan = ±10 detik; geser vertikal kiri/kanan
    // = kecerahan/volume (diblokir saat terkunci).
    return VideoGestureLayer(
      adjust: widget.adjust,
      locked: locked,
      onTap: _onScreenTap,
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
              opacity: showControls ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 250),
              child: IgnorePointer(
                ignoring: !showControls,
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
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (!widget.autoPlayCountdownActive &&
                                        widget.momentMarkers != null)
                                      _buildMomentNavBar(
                                        compact: cState.active,
                                      ),
                                    _buildBottomActionRow(
                                      compact: cState.active,
                                    ),
                                    _buildSeekBar(compact: cState.active),
                                  ],
                                ),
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

            // Pill progres non-blokir saat pemindaian Deteksi Momen (`F12a-gvf`).
            if (!locked &&
                !widget.autoPlayCountdownActive &&
                widget.momentProgress != null)
              ValueListenableBuilder<MomentDetectionProgress?>(
                valueListenable: widget.momentProgress!,
                builder: (context, prog, _) {
                  if (prog == null) return const SizedBox.shrink();
                  final topOffset = (showControls ? 62.0 : 14.0) + safe.top;
                  return Positioned(
                    top: topOffset,
                    left: 16 + safe.left,
                    right: 16 + safe.right,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: _MomentScanProgressPill(
                        progress: prog,
                        onCancel: widget.onCancelMomentScan,
                      ),
                    ),
                  );
                },
              ),

            // R5 poin 1: judul video tampil sesaat di awal saat kontrol
            // tersembunyi (tidak mengganggu sentuhan), lalu memudar hilang.
            if (!showControls && !locked && !_colorPanelOpen)
              Positioned(
                left: 16 + safe.left,
                right: 16 + safe.right,
                top: 12 + safe.top,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: _showBriefTitle ? 1.0 : 0.0,
                    duration: const Duration(milliseconds: 250),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(
                            context,
                          ).textTheme.titleSmall?.copyWith(color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

            // Indikator kecil saat titik In aktif meski kontrol tersembunyi.
            if (_markIn != null && !_visible && !locked)
              Positioned(
                left: 16 + safe.left,
                top: 12 + safe.top,
                child: IgnorePointer(
                  child: StreamBuilder<Duration>(
                    stream: widget.player.stream.position,
                    initialData: widget.player.state.position,
                    builder: (context, snap) {
                      final pos = snap.data ?? Duration.zero;
                      final elapsed = (pos - _markIn!).abs();
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'IN ${_formatDuration(_markIn!)} · ${formatGifLength(elapsed)}',
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: Colors.white,
                                    fontFeatures: const [
                                      ui.FontFeature.tabularFigures(),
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

            // Badge mengambang jumlah keranjang saat kontrol tersembunyi.
            if (!_visible && !locked)
              _FloatingBasketBadge(
                left: 16 + safe.left,
                bottom: (_savedPreview != null ? 116 : 24) + safe.bottom,
                onTap: _openCheckout,
              ),

            // Tombol tepi semi-transparan saat Mode Kunci Video aktif:
            // Play/Pause, Screenshot, dan GIF tetap aktif.
            if (locked)
              Positioned(
                right: 12 + safe.right,
                top: 0,
                bottom: 0,
                child: Center(
                  child: IgnorePointer(
                    ignoring: _scrubbing,
                    child: AnimatedOpacity(
                      opacity: _scrubbing ? 0 : 1,
                      duration: const Duration(milliseconds: 150),
                      child: _LockedEdgeToolbar(
                        player: widget.player,
                        onTogglePlay: () {
                          if (!widget.player.state.playing) {
                            _lastScrubbedPosition = null;
                          }
                          widget.player.playOrPause();
                        },
                        onScreenshot: _takeScreenshot,
                        onOpenGif: _openGifEditor,
                      ),
                    ),
                  ),
                ),
              ),

            // Tombol Buka kunci dua langkah (muncul ±3 detik setelah layar
            // di-tap atau tombol kembali ditekan saat terkunci).
            if (locked)
              Positioned(
                left: 0,
                right: 0,
                bottom: 28 + safe.bottom,
                child: Center(
                  child: IgnorePointer(
                    ignoring: !_unlockPromptVisible,
                    child: AnimatedOpacity(
                      opacity: _unlockPromptVisible ? 1 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Tooltip(
                        message: 'Buka kunci layar',
                        child: Material(
                          color: Colors.black.withValues(alpha: 0.72),
                          shape: const StadiumBorder(
                            side: BorderSide(color: Colors.white24),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: _exitLockMode,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 12,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Symbols.lock_open_rounded,
                                      size: 20,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Buka kunci',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge
                                          ?.copyWith(color: Colors.white),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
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
            if (!locked)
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
            // Panel Filter Warna GPU non-blokir (`F9b-gvf`)
            if (_colorPanelOpen && !locked && widget.colorEdit != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: VideoColorFilterPanel(
                  colorEdit: widget.colorEdit!,
                  safePadding: safe,
                  onClose: _closeColorFilterPanel,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Bilah atas:
  /// - Kiri (dekat kembali): judul video sesaat (2,5 dtk); setelah memudar,
  ///   kosong di portrait; di landscape berisi hingga 4 slot fitur terkelompok
  ///   (Tampilan: Sinematik & Filter Warna | Output: PiP & CTD) dengan
  ///   *responsive fallback* ke menu `⋮` saat lebar `< 600 dp` (*split-screen*).
  /// - Kanan (konsisten portrait & landscape): ukuran tampilan, orientasi,
  ///   GIF, screenshot, dan menu ⋮ di pojok kanan.
  Widget _buildTopBar(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final topLeft = computeTopLeftSlots(
      landscape: landscape,
      availableWidth: size.width,
      hasColorFilter: widget.colorEdit != null,
      isPrivateVault: widget.isPrivateVault,
      pipSupported: widget.pipSupported && widget.onEnterPip != null,
      hasCtd: widget.onOpenCtd != null,
    );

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
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: _showBriefTitle
                    ? Align(
                        key: ValueKey('brief_title_${widget.assetId}'),
                        alignment: Alignment.centerLeft,
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(color: Colors.white),
                        ),
                      )
                    : (landscape && topLeft.hasAnyInBar)
                    ? Align(
                        key: const ValueKey('top_left_landscape_tools'),
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(width: 12),
                            if (topLeft.showCinematicInBar)
                              ValueListenableBuilder<CinematicVisualState>(
                                valueListenable: widget.cinematic,
                                builder: (context, cState, _) =>
                                    _CinematicIconButton(
                                      state: cState.buttonState,
                                      portraitVideo: widget.portraitVideo,
                                      onPressed: _toggleCinematic,
                                    ),
                              ),
                            if (topLeft.showColorFilterInBar &&
                                widget.colorEdit != null)
                              ValueListenableBuilder<PhotoEdit>(
                                valueListenable: widget.colorEdit!,
                                builder: (context, edit, _) =>
                                    _ColorFilterIconButton(
                                      active: edit.hasColor,
                                      onPressed: _openColorFilterPanel,
                                    ),
                              ),
                            if (topLeft.hasDisplayGroupInBar &&
                                topLeft.hasOutputGroupInBar)
                              Container(
                                width: 1,
                                height: 18,
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                color: Colors.white24,
                              ),
                            if (topLeft.showPipInBar)
                              IconButton(
                                tooltip: 'Picture-in-Picture',
                                icon: const Icon(
                                  Symbols.picture_in_picture_alt_rounded,
                                ),
                                onPressed: widget.onEnterPip,
                              ),
                            if (topLeft.showCtdInBar)
                              IconButton(
                                tooltip: 'Hubungkan ke perangkat',
                                icon: const Icon(Symbols.cast_rounded),
                                onPressed: widget.onOpenCtd,
                              ),
                          ],
                        ),
                      )
                    : const SizedBox.shrink(key: ValueKey('brief_title_empty')),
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
            _buildMoreMenu(topLeft: topLeft),
          ],
        ),
      ),
    );
  }

  /// Menu ⋮ pemutar: "Putar ulang", "Putar otomatis berikutnya",
  /// "Putar di latar belakang" (`F11c-gvf`, nonaktif di Vault),
  /// "Audio & Subtitle", fallback responsif 4 slot kiri atas (Sinematik,
  /// Filter warna, PiP, CTD), "Kunci orientasi", & alat editor.
  Widget _buildMoreMenu({required TopLeftBarLayout topLeft}) {
    final loop = widget.player.state.playlistMode == PlaylistMode.single;
    final cState = widget.cinematic.value;
    final canBackgroundPlay =
        BackgroundPlaybackPolicy.canEnableBackgroundPlay(
          isPrivateVault: widget.isPrivateVault,
        ) &&
        widget.onToggleBackgroundPlay != null;
    final bgActive = canBackgroundPlay && widget.backgroundPlayEnabled;
    final cinematicLabel = switch (cState.buttonState) {
      CinematicButtonState.suspended =>
        widget.portraitVideo
            ? 'Mode sinematik (putar ke portrait)'
            : 'Mode sinematik (putar ke landscape)',
      CinematicButtonState.auto => 'Mode sinematik (otomatis)',
      _ => 'Mode sinematik',
    };
    return ListenableBuilder(
      listenable: Listenable.merge([
        if (widget.momentMarkers != null) widget.momentMarkers!,
        if (widget.momentProgress != null) widget.momentProgress!,
      ]),
      builder: (context, _) {
        final momentCount = widget.momentMarkers?.value.length ?? 0;
        final momentScanning = widget.momentProgress?.value != null;
        return StreamBuilder<Track>(
          stream: widget.player.stream.track,
          initialData: widget.player.state.track,
          builder: (context, trackSnap) {
            final activeTrack = trackSnap.data ?? widget.player.state.track;
            final subActive = isSubtitleIndicatorActive(
              activeTrack.subtitle,
              visibleLines: widget.player.state.subtitle,
            );
            final showDot =
                subActive || bgActive || momentCount > 0 || momentScanning;
            return PopupMenuButton<String>(
              tooltip: 'Lainnya',
              icon: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(Symbols.more_vert_rounded),
                  if (showDot)
                    Positioned(
                      right: -1,
                      top: -1,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.black54, width: 1),
                        ),
                      ),
                    ),
                ],
              ),
              // Kontrol tidak disembunyikan selama menu terbuka.
              onOpened: () => _hideTimer?.cancel(),
              onCanceled: _scheduleAutoHide,
              onSelected: (value) async {
                if (value == 'loop') {
                  await widget.player.setPlaylistMode(
                    loop ? PlaylistMode.none : PlaylistMode.single,
                  );
                  if (mounted) setState(() {});
                } else if (value == 'auto_next') {
                  widget.onToggleAutoPlayNext?.call();
                } else if (value == 'background_play') {
                  widget.onToggleBackgroundPlay?.call();
                } else if (value == 'cinematic') {
                  _toggleCinematic();
                  return;
                } else if (value == 'color_filter') {
                  _openColorFilterPanel();
                  return;
                } else if (value == 'pip') {
                  widget.onEnterPip?.call();
                  return;
                } else if (value == 'ctd') {
                  widget.onOpenCtd?.call();
                  return;
                } else if (value == 'audio_subtitle') {
                  widget.onOpenAudioSubtitle?.call();
                  if (mounted) _scheduleAutoHide();
                  return;
                } else if (value == 'moment_detection') {
                  widget.onOpenMomentDetection?.call();
                  if (mounted) _scheduleAutoHide();
                  return;
                } else if (value == 'lock_orientation') {
                  widget.onToggleOrientationLock();
                } else if (value == 'trim') {
                  await widget.player.pause();
                  widget.onTrimFrom?.call(widget.player.state.position);
                  return;
                } else if (value == 'edit_cinematic') {
                  await widget.player.pause();
                  widget.onEditCinematic?.call(widget.player.state.position);
                  return;
                } else if (value == 'pick_cover') {
                  await widget.player.pause();
                  await widget.onPickCover?.call(widget.player.state.position);
                  if (mounted) _scheduleAutoHide();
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
                if (widget.autoPlayNext != null &&
                    widget.onToggleAutoPlayNext != null)
                  CheckedPopupMenuItem(
                    value: 'auto_next',
                    checked: widget.autoPlayNext!,
                    child: const Text('Putar otomatis berikutnya'),
                  ),
                if (canBackgroundPlay)
                  CheckedPopupMenuItem(
                    value: 'background_play',
                    checked: widget.backgroundPlayEnabled,
                    child: const Text('Putar di latar belakang'),
                  ),
                if (widget.onOpenAudioSubtitle != null)
                  PopupMenuItem(
                    value: 'audio_subtitle',
                    child: Text(
                      subActive
                          ? 'Audio & Subtitle (sub aktif)'
                          : 'Audio & Subtitle',
                    ),
                  ),
                if (widget.onOpenMomentDetection != null)
                  PopupMenuItem(
                    value: 'moment_detection',
                    child: Text(
                      momentScanning
                          ? 'Deteksi Momen (memindai…)'
                          : momentCount > 0
                          ? 'Deteksi Momen ($momentCount aktif)'
                          : 'Deteksi Momen',
                    ),
                  ),
                if (topLeft.showCinematicInMenu)
                  CheckedPopupMenuItem(
                    value: 'cinematic',
                    checked: cState.active,
                    child: Text(cinematicLabel),
                  ),
                if (topLeft.showColorFilterInMenu && widget.colorEdit != null)
                  CheckedPopupMenuItem(
                    value: 'color_filter',
                    checked: widget.colorEdit!.value.hasColor,
                    child: Text(
                      widget.colorEdit!.value.hasColor
                          ? 'Filter warna (aktif)'
                          : 'Filter warna',
                    ),
                  ),
                if (topLeft.showPipInMenu)
                  const PopupMenuItem(
                    value: 'pip',
                    child: Text('Picture-in-Picture'),
                  ),
                if (topLeft.showCtdInMenu)
                  const PopupMenuItem(
                    value: 'ctd',
                    child: Text('Hubungkan ke perangkat'),
                  ),
                CheckedPopupMenuItem(
                  value: 'lock_orientation',
                  checked: widget.orientationLocked,
                  child: const Text('Kunci orientasi'),
                ),
                if (widget.onTrimFrom != null ||
                    widget.onEditCinematic != null ||
                    widget.onPickCover != null) ...[
                  const PopupMenuDivider(),
                  if (widget.onPickCover != null)
                    PopupMenuItem(
                      value: 'pick_cover',
                      child: Text(
                        VideoThumbs.instance.hasCustomCover(widget.assetId)
                            ? 'Pilih sampul video (kustom)'
                            : 'Pilih sampul video',
                      ),
                    ),
                  if (widget.onEditCinematic != null)
                    const PopupMenuItem(
                      value: 'edit_cinematic',
                      child: Text('Atur momen sinematik'),
                    ),
                  if (widget.onTrimFrom != null)
                    const PopupMenuItem(
                      value: 'trim',
                      child: Text('Potong dari sini'),
                    ),
                ],
              ],
            );
          },
        );
      },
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
                if (!widget.player.state.playing) {
                  _lastScrubbedPosition = null;
                }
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

  Widget _buildMomentNavBar({bool compact = false}) {
    final notifier = widget.momentMarkers;
    if (notifier == null) return const SizedBox.shrink();
    return ValueListenableBuilder<List<MomentMarker>>(
      valueListenable: notifier,
      builder: (context, markers, _) {
        if (markers.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            bottom: compact ? 4 : 6,
          ),
          child: StreamBuilder<Duration>(
            stream: widget.player.stream.position,
            initialData: widget.player.state.position,
            builder: (context, posSnap) {
              final posMs =
                  (posSnap.data ?? widget.player.state.position).inMilliseconds;
              final hasPrev = findPreviousMoment(markers, posMs) != null;
              final hasNext = findNextMoment(markers, posMs) != null;
              final primary = Theme.of(context).colorScheme.primary;
              return Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Material(
                    color: Colors.black.withValues(alpha: 0.65),
                    shape: const StadiumBorder(
                      side: BorderSide(color: Colors.white24),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Semantics(
                          button: true,
                          enabled: hasPrev,
                          label: 'Lompat ke momen sebelumnya',
                          child: InkWell(
                            onTap: hasPrev
                                ? () {
                                    HapticFeedback.selectionClick();
                                    widget.onJumpPrevMoment?.call();
                                    _scheduleAutoHide();
                                  }
                                : null,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Symbols.chevron_left_rounded,
                                      size: 20,
                                      color: hasPrev
                                          ? Colors.white
                                          : Colors.white38,
                                    ),
                                    Text(
                                      'Momen',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge
                                          ?.copyWith(
                                            color: hasPrev
                                                ? Colors.white
                                                : Colors.white38,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        Container(width: 1, height: 22, color: Colors.white24),
                        if (widget.onAddMomentClip != null) ...[
                          Semantics(
                            button: true,
                            label: 'Tambah rentang momen ke keranjang klip',
                            child: InkWell(
                              onTap: () {
                                final added = widget.onAddMomentClip!.call();
                                if (added != null) {
                                  HapticFeedback.mediumImpact();
                                  _showModeToast(
                                    Symbols.content_cut_rounded,
                                    'Masuk keranjang · ${formatGifLength(added.duration)}',
                                  );
                                }
                                _scheduleAutoHide();
                              },
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Symbols.add_rounded,
                                        size: 18,
                                        color: primary,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        'Klip',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelLarge
                                            ?.copyWith(color: Colors.white),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 22,
                            color: Colors.white24,
                          ),
                        ],
                        Semantics(
                          button: true,
                          enabled: hasNext,
                          label: 'Lompat ke momen berikutnya',
                          child: InkWell(
                            onTap: hasNext
                                ? () {
                                    HapticFeedback.selectionClick();
                                    widget.onJumpNextMoment?.call();
                                    _scheduleAutoHide();
                                  }
                                : null,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'Momen',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge
                                          ?.copyWith(
                                            color: hasNext
                                                ? Colors.white
                                                : Colors.white38,
                                          ),
                                    ),
                                    Icon(
                                      Symbols.chevron_right_rounded,
                                      size: 20,
                                      color: hasNext
                                          ? Colors.white
                                          : Colors.white38,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Sembunyikan penanda momen',
                          constraints: const BoxConstraints.tightFor(
                            width: 48,
                            height: 48,
                          ),
                          iconSize: 18,
                          color: Colors.white70,
                          icon: const Icon(Symbols.close_rounded),
                          onPressed: () {
                            widget.onHideMomentMarkers?.call();
                            _scheduleAutoHide();
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildBottomActionRow({bool compact = false}) {
    final basket = ClipBasketScope.maybeOf(context);
    final primary = Theme.of(context).colorScheme.primary;
    final onPrimary = Theme.of(context).colorScheme.onPrimary;
    final markIn = _markIn;

    return Padding(
      padding: EdgeInsets.only(left: 16, right: 16, bottom: compact ? 2 : 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (_speedPickerOpen)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: StreamBuilder<double>(
                stream: widget.player.stream.rate,
                initialData: widget.player.state.rate,
                builder: (context, snap) {
                  final active = normalizePlaybackRate(
                    snap.data ?? widget.player.state.rate,
                  );
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final rate in kPlaybackRates)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                              ),
                              child: Material(
                                color: (rate - active).abs() < 0.01
                                    ? primary
                                    : Colors.transparent,
                                shape: const StadiumBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () => _selectPlaybackRate(rate),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minWidth: 48,
                                      minHeight: 48,
                                    ),
                                    child: Center(
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                        child: Text(
                                          formatPlaybackRate(rate),
                                          maxLines: 1,
                                          softWrap: false,
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelLarge
                                              ?.copyWith(
                                                color:
                                                    (rate - active).abs() < 0.01
                                                    ? onPrimary
                                                    : Colors.white,
                                                fontFeatures: const [
                                                  ui.FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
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
                },
              ),
            ),
          Row(
            children: [
              Expanded(
                child: (basket == null && widget.skipIntroAction == null)
                    ? const SizedBox.shrink()
                    : SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.skipIntroAction != null &&
                                widget.onSkipIntro != null)
                              ValueListenableBuilder<IntroSkipAction?>(
                                valueListenable: widget.skipIntroAction!,
                                builder: (context, skipAction, _) {
                                  if (skipAction == null) {
                                    return const SizedBox.shrink();
                                  }
                                  return Padding(
                                    padding: EdgeInsets.only(
                                      right: basket != null ? 8 : 0,
                                    ),
                                    child: _QuickMarkPill(
                                      icon: Symbols.skip_next_rounded,
                                      label: skipAction.label,
                                      background: Colors.black.withValues(
                                        alpha: 0.55,
                                      ),
                                      foreground: Colors.white,
                                      onTap: () {
                                        widget.onSkipIntro!.call();
                                        _scheduleAutoHide();
                                      },
                                    ),
                                  );
                                },
                              ),
                            if (basket != null)
                              markIn == null
                                  ? _QuickMarkPill(
                                      icon: Symbols.content_cut_rounded,
                                      label: 'Tandai',
                                      background: Colors.black.withValues(
                                        alpha: 0.55,
                                      ),
                                      foreground: Colors.white,
                                      onTap: _onQuickMarkTap,
                                    )
                                  : StreamBuilder<Duration>(
                                      stream: widget.player.stream.position,
                                      initialData: widget.player.state.position,
                                      builder: (context, snap) {
                                        final cur = _scrubbing
                                            ? _scrubTarget
                                            : (!_isDragging &&
                                                  _lastScrubbedPosition !=
                                                      null &&
                                                  !widget.player.state.playing)
                                            ? _lastScrubbedPosition!
                                            : (snap.data ??
                                                  widget.player.state.position);
                                        final span = (cur - markIn).abs();
                                        return Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _QuickMarkPill(
                                              icon: Symbols.flag_rounded,
                                              label:
                                                  'Set Out · ${formatGifLength(span)}',
                                              background: primary,
                                              foreground: onPrimary,
                                              onTap: _onQuickMarkTap,
                                            ),
                                            const SizedBox(width: 6),
                                            Material(
                                              color: Colors.black.withValues(
                                                alpha: 0.6,
                                              ),
                                              shape: const CircleBorder(),
                                              clipBehavior: Clip.antiAlias,
                                              child: IconButton(
                                                tooltip: 'Batalkan titik In',
                                                constraints:
                                                    const BoxConstraints.tightFor(
                                                      width: 40,
                                                      height: 40,
                                                    ),
                                                iconSize: 18,
                                                color: Colors.white,
                                                icon: const Icon(
                                                  Symbols.close_rounded,
                                                ),
                                                onPressed: _cancelMarkIn,
                                              ),
                                            ),
                                          ],
                                        );
                                      },
                                    ),
                          ],
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              if (basket != null)
                ListenableBuilder(
                  listenable: basket,
                  builder: (context, _) {
                    if (basket.count == 0) return const SizedBox.shrink();
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: _QuickMarkPill(
                        icon: Symbols.shopping_bag_rounded,
                        label: '${basket.count} klip',
                        background: Colors.black.withValues(alpha: 0.65),
                        foreground: Colors.white,
                        borderColor: primary.withValues(alpha: 0.8),
                        onTap: _openCheckout,
                      ),
                    );
                  },
                ),
              StreamBuilder<double>(
                stream: widget.player.stream.rate,
                initialData: widget.player.state.rate,
                builder: (context, snap) {
                  final rate = normalizePlaybackRate(
                    snap.data ?? widget.player.state.rate,
                  );
                  final modified = (rate - kDefaultPlaybackRate).abs() > 0.01;
                  return Tooltip(
                    message: 'Kecepatan putar',
                    child: Semantics(
                      button: true,
                      label: 'Kecepatan putar ${formatPlaybackRate(rate)}',
                      child: _QuickMarkPill(
                        icon: Symbols.speed_rounded,
                        label: formatPlaybackRate(rate),
                        background: Colors.black.withValues(
                          alpha: _speedPickerOpen ? 0.78 : 0.55,
                        ),
                        foreground: Colors.white,
                        borderColor: (modified || _speedPickerOpen)
                            ? primary
                            : null,
                        onTap: () {
                          setState(() => _speedPickerOpen = !_speedPickerOpen);
                          if (_speedPickerOpen) {
                            _hideTimer?.cancel();
                          } else {
                            _scheduleAutoHide();
                          }
                        },
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(width: 6),
              Material(
                color: Colors.black.withValues(alpha: 0.55),
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: IconButton(
                  tooltip: 'Kunci layar',
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  iconSize: 22,
                  color: Colors.white,
                  icon: const Icon(Symbols.lock_open_rounded),
                  onPressed: _enterLockMode,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSeekBar({bool compact = false}) {
    final basket = ClipBasketScope.maybeOf(context);
    final primary = Theme.of(context).colorScheme.primary;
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
          final maxMs = duration.inMilliseconds;
          final assetClips = basket?.itemsForAsset(widget.assetId) ?? const [];
          return Row(
            children: [
              Text(_formatDuration(shown), style: label),
              Expanded(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (maxMs > 0 && (assetClips.isNotEmpty || _markIn != null))
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _SeekClipMarkersPainter(
                              durationMs: maxMs,
                              clips: assetClips,
                              markInMs: _markIn?.inMilliseconds,
                              currentMs: shown.inMilliseconds,
                              markerColor: primary,
                            ),
                          ),
                        ),
                      ),
                    if (maxMs > 0 &&
                        !widget.autoPlayCountdownActive &&
                        widget.momentMarkers != null)
                      ValueListenableBuilder<List<MomentMarker>>(
                        valueListenable: widget.momentMarkers!,
                        builder: (context, markers, _) {
                          if (markers.isEmpty) return const SizedBox.shrink();
                          return Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(
                                painter: _SeekMomentMarkersPainter(
                                  durationMs: maxMs,
                                  markers: markers,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    SliderTheme(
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
                        max: maxMs > 0 ? maxMs.toDouble() : 1.0,
                        onChangeStart: _onSeekBarStart,
                        onChanged: _onSeekBarChanged,
                        onChangeEnd: _onSeekBarEnd,
                      ),
                    ),
                  ],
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
    _lastScrubbedPosition = null;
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

/// Tombol ikon Filter Warna GPU di bilah atas kiri landscape (`F9b-gvf`).
class _ColorFilterIconButton extends StatelessWidget {
  const _ColorFilterIconButton({required this.active, required this.onPressed});

  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final icon = Icon(
      Symbols.palette_rounded,
      fill: active ? 1 : 0,
      color: active ? primary : Colors.white,
    );
    return IconButton(
      tooltip: active ? 'Filter warna (aktif)' : 'Filter warna',
      isSelected: active,
      onPressed: onPressed,
      icon: active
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

class _QuickMarkPill extends StatelessWidget {
  const _QuickMarkPill({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
    this.borderColor,
  });

  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;
  final Color? borderColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      shape: StadiumBorder(
        side: borderColor != null
            ? BorderSide(color: borderColor!, width: 1.2)
            : BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: foreground),
                const SizedBox(width: 6),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: foreground,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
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

class _LockedEdgeToolbar extends StatelessWidget {
  const _LockedEdgeToolbar({
    required this.player,
    required this.onTogglePlay,
    required this.onScreenshot,
    required this.onOpenGif,
  });

  final Player player;
  final VoidCallback onTogglePlay;
  final VoidCallback onScreenshot;
  final VoidCallback onOpenGif;

  Widget _edgeButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    double fill = 0,
  }) => Material(
    color: Colors.black.withValues(alpha: 0.42),
    shape: const CircleBorder(),
    clipBehavior: Clip.antiAlias,
    child: IconButton(
      tooltip: tooltip,
      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      color: Colors.white,
      icon: Icon(icon, fill: fill),
      onPressed: onPressed,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        StreamBuilder<bool>(
          stream: player.stream.playing,
          initialData: player.state.playing,
          builder: (context, snapshot) {
            final playing = snapshot.data ?? player.state.playing;
            return _edgeButton(
              icon: playing
                  ? Symbols.pause_rounded
                  : Symbols.play_arrow_rounded,
              fill: 1,
              tooltip: playing ? 'Jeda' : 'Putar',
              onPressed: onTogglePlay,
            );
          },
        ),
        const SizedBox(height: 12),
        _edgeButton(
          icon: Symbols.photo_camera_rounded,
          tooltip: 'Screenshot frame',
          onPressed: onScreenshot,
        ),
        const SizedBox(height: 12),
        _edgeButton(
          icon: Symbols.gif_box_rounded,
          tooltip: 'Buat GIF',
          onPressed: onOpenGif,
        ),
      ],
    );
  }
}

class _FloatingBasketBadge extends StatelessWidget {
  const _FloatingBasketBadge({
    required this.left,
    required this.bottom,
    required this.onTap,
  });

  final double left;
  final double bottom;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final basket = ClipBasketScope.maybeOf(context);
    if (basket == null) return const SizedBox.shrink();
    final primary = Theme.of(context).colorScheme.primary;
    return ListenableBuilder(
      listenable: basket,
      builder: (context, _) {
        if (basket.count == 0) return const SizedBox.shrink();
        return Positioned(
          left: left,
          bottom: bottom,
          child: _QuickMarkPill(
            icon: Symbols.shopping_bag_rounded,
            label: '${basket.count} klip',
            background: Colors.black.withValues(alpha: 0.6),
            foreground: Colors.white,
            borderColor: primary.withValues(alpha: 0.8),
            onTap: onTap,
          ),
        );
      },
    );
  }
}

class _SeekClipMarkersPainter extends CustomPainter {
  const _SeekClipMarkersPainter({
    required this.durationMs,
    required this.clips,
    required this.markInMs,
    required this.currentMs,
    required this.markerColor,
  });

  final int durationMs;
  final List<ClipBasketItem> clips;
  final int? markInMs;
  final int currentMs;
  final Color markerColor;

  static const double _trackInset = 24.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (durationMs <= 0) return;
    final trackWidth = size.width - _trackInset * 2;
    if (trackWidth <= 0) return;
    final centerY = size.height / 2;

    double xForMs(int ms) =>
        _trackInset + (ms / durationMs).clamp(0.0, 1.0) * trackWidth;

    final savedPaint = Paint()
      ..color = markerColor.withValues(alpha: 0.55)
      ..style = PaintingStyle.fill;
    for (final clip in clips) {
      final left = xForMs(clip.startMs);
      final right = xForMs(clip.endMs);
      final w = (right - left).clamp(3.0, trackWidth);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, centerY - 5, w, 10),
          const Radius.circular(3),
        ),
        savedPaint,
      );
    }

    if (markInMs != null) {
      final inX = xForMs(markInMs!);
      final curX = xForMs(currentMs);
      final left = inX < curX ? inX : curX;
      final right = inX < curX ? curX : inX;
      final activePaint = Paint()
        ..color = markerColor.withValues(alpha: 0.85)
        ..style = PaintingStyle.fill;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            left,
            centerY - 6,
            (right - left).clamp(3.0, trackWidth),
            12,
          ),
          const Radius.circular(3),
        ),
        activePaint,
      );
      final tickPaint = Paint()
        ..color = Colors.white
        ..strokeWidth = 2.0;
      canvas.drawLine(
        Offset(inX, centerY - 9),
        Offset(inX, centerY + 9),
        tickPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SeekClipMarkersPainter oldDelegate) =>
      durationMs != oldDelegate.durationMs ||
      markInMs != oldDelegate.markInMs ||
      currentMs != oldDelegate.currentMs ||
      markerColor != oldDelegate.markerColor ||
      !listEquals(clips, oldDelegate.clips);
}

class _MomentScanProgressPill extends StatelessWidget {
  const _MomentScanProgressPill({required this.progress, this.onCancel});

  final MomentDetectionProgress progress;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final pct = (progress.fraction.clamp(0.0, 1.0) * 100).round();
    final primary = Theme.of(context).colorScheme.primary;
    return Material(
      color: Colors.black.withValues(alpha: 0.78),
      shape: const StadiumBorder(side: BorderSide(color: Colors.white24)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.only(left: 14, right: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                value: progress.fraction > 0 ? progress.fraction : null,
                strokeWidth: 2.2,
                color: primary,
                backgroundColor: Colors.white24,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                pct > 0 ? '${progress.stageLabel} $pct%' : progress.stageLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: Colors.white,
                  fontFeatures: const [ui.FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (onCancel != null)
              TextButton(
                onPressed: onCancel,
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: const Text('Batal'),
              ),
          ],
        ),
      ),
    );
  }
}

class _SeekMomentMarkersPainter extends CustomPainter {
  const _SeekMomentMarkersPainter({
    required this.durationMs,
    required this.markers,
  });

  final int durationMs;
  final List<MomentMarker> markers;

  static const double _trackInset = 24.0;
  static const Color _beatColor = Color(0xFFFFCA28);
  static const Color _sceneColor = Color(0xFF4DD0E1);

  @override
  void paint(Canvas canvas, Size size) {
    if (durationMs <= 0 || markers.isEmpty) return;
    final trackWidth = size.width - _trackInset * 2;
    if (trackWidth <= 0) return;
    final centerY = size.height / 2;

    final beatPaint = Paint()
      ..color = _beatColor.withValues(alpha: 0.9)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    final scenePaint = Paint()
      ..color = _sceneColor.withValues(alpha: 0.95)
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;

    for (final m in markers) {
      final x =
          _trackInset +
          (m.timestampMs / durationMs).clamp(0.0, 1.0) * trackWidth;
      if (m.kind == MomentKind.scene) {
        canvas.drawLine(
          Offset(x, centerY - 11),
          Offset(x, centerY - 2),
          scenePaint,
        );
      } else {
        canvas.drawLine(
          Offset(x, centerY + 3),
          Offset(x, centerY + 10),
          beatPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SeekMomentMarkersPainter oldDelegate) =>
      durationMs != oldDelegate.durationMs ||
      !listEquals(markers, oldDelegate.markers);
}
