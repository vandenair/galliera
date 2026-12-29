import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/media_edit.dart';
import '../../data/media_kit_init.dart';
import '../../data/media_playback_bridge.dart';
import '../../data/media_print.dart';
import '../../data/media_saver.dart';
import '../../data/media_share.dart';
import '../../data/media_tools.dart';
import '../../data/original_backup_store.dart';
import '../../data/cinematic_store.dart';
import '../../data/clip_basket_store.dart';
import '../../data/episode_intro_store.dart';
import '../../data/favorites_store.dart';
import '../../data/marathon_prefs_store.dart';
import '../../data/moment_detector_service.dart';
import '../../data/rust_bridge.dart';
import '../../data/subtitle_picker.dart';
import '../../data/video_export_effects.dart';
import '../../data/video_thumbs.dart';
import '../../data/watch_progress_store.dart';
import '../../editor/photo_edit_state.dart';
import '../../player/intro_skip_helper.dart';
import '../../player/mini_player_controller.dart';
import '../../player/moment_marker_helper.dart';
import '../../player/player_playback_controls_helper.dart';
import '../../player/player_prefs.dart';
import '../../player/video_tracks_helper.dart';
import '../../player/widgets/ambient_backdrop.dart';
import '../../player/widgets/audio_subtitle_sheet.dart';
import '../../player/widgets/cinematic_bars.dart';
import '../../player/widgets/ctd_sheet.dart';
import '../../player/widgets/custom_video_control.dart';
import '../../player/widgets/moment_detection_sheet.dart';
import '../../player/widgets/video_coach_mark.dart';
import '../../player/widgets/video_cover_picker_sheet.dart';
import '../albums/add_to_album_flow.dart';
import '../cinematic/cinematic_editor_page.dart';
import '../clip/clip_editor_page.dart';
import '../photo_editor/photo_editor_page.dart';
import '../info/info_sheet.dart';
import '../tags/tag_sheet.dart';
import '../trash/trash_flow.dart';
import '../vault/move_to_vault_flow.dart';
import '../virtual_albums/virtual_album_scope.dart';
import '../../player/widgets/video_gesture_layer.dart';
import '../../widgets/asset_tile.dart' show ThumbnailCache;
import '../../widgets/favorite_button.dart';
import 'photo_preview_helper.dart';
import 'widgets/photo_filmstrip.dart';

class MediaViewerPage extends StatefulWidget {
  const MediaViewerPage({
    super.key,
    required this.assets,
    required this.initialIndex,
    required this.favorites,
    this.onLoadMore,
    this.fromAlbum = false,
    this.albumKey,
    this.autoPlay = false,
    this.isPrivateVault = false,
    this.initialHandoff,
  });

  final List<AssetEntity> assets;
  final int initialIndex;
  final FavoritesStore favorites;

  /// True bila dibuka dari album/grup → aktifkan "Putar otomatis berikutnya" (Fase 8).
  final bool fromAlbum;

  /// Kunci album asal (`valbum:<id>`, `folder:<id>`, dll.) untuk pengaturan
  /// Maraton (`F11b-lib`: Lewati Intro & bahasa audio/subtitle bawaan).
  final String? albumKey;

  /// True bila dibuka langsung untuk memutar (mis. dari kartu Lanjut Tonton).
  final bool autoPlay;

  /// Guard keamanan **Private Vault (`F10a-lib`)**: menonaktifkan Background
  /// Play, notifikasi media, serta Picture-in-Picture.
  final bool isPrivateVault;

  /// Sesi `Player` aktif yang diperbesar dari **In-App Floating Mini-Player**
  /// (`F11c-gvf`) tanpa memuat ulang file video.
  final MiniPlayerHandoff? initialHandoff;

  /// Muat halaman berikutnya dari daftar asal (mis. grid Gambar yang
  /// dipaging) lalu kembalikan daftar lengkap terbaru; null = tidak ada.
  /// Dipanggil saat swipe mendekati ujung, agar cakupan swipe = seluruh
  /// daftar asal, bukan hanya yang sudah termuat saat viewer dibuka.
  final Future<List<AssetEntity>?> Function()? onLoadMore;

  @override
  State<MediaViewerPage> createState() => _MediaViewerPageState();
}

class _MediaViewerPageState extends State<MediaViewerPage>
    with WidgetsBindingObserver {
  late final PageController _pages;
  late int _index;
  late List<AssetEntity> _assets;
  bool _loadingMore = false;

  /// Halaman aktif (video) sedang di pemutar. false = mode preview.
  bool _playerMode = false;

  /// Foto aktif sedang di-zoom (> 1×): kunci swipe PageView agar geser jari
  /// menggeser area foto, bukan berpindah ke foto sebelah (R4).
  bool _photoZoomed = false;

  // --- F13b-gpf: Tayangan Slide & Orientasi Preview Foto ---
  bool _slideshowActive = false;
  bool _slideshowPaused = false;
  bool _slideshowEnded = false;
  bool _slideshowControlsVisible = false;
  int _slideshowIntervalSeconds = kDefaultSlideshowIntervalSeconds;
  Timer? _slideshowTimer;
  Timer? _slideshowControlsTimer;
  PhotoPreviewOrientation _photoOrientation = PhotoPreviewOrientation.system;

  /// Bar atas/bawah mode preview tampil/tersembunyi (tap gambar).
  final ValueNotifier<bool> _barsVisible = ValueNotifier(true);

  /// Kontrol video tampil/tersembunyi (mode pemutar). Awalnya tersembunyi:
  /// setelah ▶ diketuk video berputar tanpa kontrol.
  final ValueNotifier<bool> _controlsVisible = ValueNotifier(false);

  /// Ukuran tampilan video (Pas / Isi layar / Regangkan), berlaku selama
  /// viewer terbuka.
  final ValueNotifier<BoxFit> _videoFit = ValueNotifier(BoxFit.contain);

  /// Mode ambient (hanya berlaku di ukuran "Pas"); diingat antar sesi.
  final ValueNotifier<bool> _ambient = ValueNotifier(false);

  /// Mode sinematik (pita 10% + zoom cover + status tombol).
  final ValueNotifier<CinematicVisualState> _cinematic = ValueNotifier(
    const CinematicVisualState(),
  );

  /// Mode Kunci Video (Tahap 6B): blokir gestur, swipe, dan tombol kembali.
  final ValueNotifier<bool> _videoLocked = ValueNotifier(false);
  final ValueNotifier<int> _unlockPromptTrigger = ValueNotifier(0);

  /// Status jendela Picture-in-Picture aktif (`F11c-gvf`).
  final ValueNotifier<bool> _inPipMode = ValueNotifier(false);
  bool _pipSupported = false;
  bool _backgroundPlayEnabled = false;
  bool _handoffConsumed = false;

  bool? _immersive;

  /// Foto ukuran layar/zoom yang di-decode viewer ini. Masuk image cache
  /// (swipe balik instan) dan dibuang saat viewer ditutup, agar memori
  /// kembali seperti sebelum viewer dibuka.
  final Set<ImageProvider> _decodedImages = {};

  /// Kecerahan & volume; kecerahan dikembalikan saat viewer ditutup.
  final VideoAdjustController _adjust = VideoAdjustController();

  /// Coach mark gestur: sekali saat pemutar video pertama kali dibuka.
  bool _coachChecked = false;
  bool _coachVisible = false;

  // --- Putar otomatis berikutnya (Fase 8) ---
  bool _autoPlayNext = true;
  bool _enteringNextVideo = false;
  Timer? _countdownTimer;
  int? _nextCountdown;
  (int, AssetEntity)? _nextVideoTarget;

  // Jarak aman stabil untuk kontrol video. Dalam mode imersif inset system
  // bar menjadi 0, lalu kembali saat bar muncul; memakai nilai terbesar yang
  // pernah terlihat (per orientasi) agar kontrol tidak melompat. Viewer
  // dibangun sejak frame pertama (bar masih tampil), jadi nilai awalnya benar.
  EdgeInsets _stablePadding = EdgeInsets.zero;
  Orientation? _paddingOrientation;

  EdgeInsets _resolveStablePadding(BuildContext context) {
    final current = MediaQuery.paddingOf(context);
    final orientation = MediaQuery.orientationOf(context);
    if (orientation != _paddingOrientation) {
      _paddingOrientation = orientation;
      // Status bar pemutar bergantung orientasi (lihat _syncSystemUi).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncSystemUi();
      });
      // Orientasi berubah: mulai dari nilai sekarang (bisa 0 bila imersif)
      // dan bertambah begitu bar muncul.
      _stablePadding = current;
    } else {
      _stablePadding = EdgeInsets.fromLTRB(
        current.left > _stablePadding.left ? current.left : _stablePadding.left,
        current.top > _stablePadding.top ? current.top : _stablePadding.top,
        current.right > _stablePadding.right
            ? current.right
            : _stablePadding.right,
        current.bottom > _stablePadding.bottom
            ? current.bottom
            : _stablePadding.bottom,
      );
    }
    return _stablePadding;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _assets = widget.assets;
    _index = widget.initialIndex;
    _pages = PageController(initialPage: widget.initialIndex);
    _controlsVisible.addListener(_syncSystemUi);
    _barsVisible.addListener(_syncSystemUi);
    _cinematic.addListener(_syncSystemUi);
    _videoLocked.addListener(_onVideoLockedChanged);
    if (widget.autoPlay && _assets[_index].type == AssetType.video) {
      _playerMode = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeShowCoach();
      });
    }
    if (widget.fromAlbum) {
      unawaited(_loadAutoPlayPref());
    }
    if (!widget.isPrivateVault) {
      unawaited(_loadPlaybackExtras());
    }
    unawaited(
      PlayerPrefs.loadSlideshowIntervalSeconds().then((sec) {
        if (mounted) _slideshowIntervalSeconds = sec;
      }),
    );
    _syncSystemUi();
    _adjust.init();
    AmbientPrefs.load().then((value) {
      if (mounted) _ambient.value = value;
    });
    _maybeLoadMore();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.inactive) &&
        _slideshowActive) {
      _stopSlideshow();
    }
  }

  Future<void> _loadAutoPlayPref() async {
    final saved = await PlayerPrefs.loadAutoPlayNext();
    if (mounted) {
      setState(() => _autoPlayNext = saved);
    }
  }

  Future<void> _loadPlaybackExtras() async {
    final results = await Future.wait<bool>([
      PlayerPrefs.loadBackgroundPlay(),
      MediaPlaybackBridge.instance.isPipSupported(),
    ]);
    if (!mounted) return;
    setState(() {
      _backgroundPlayEnabled = results[0];
      _pipSupported = results[1];
    });
  }

  void _toggleBackgroundPlay() {
    if (!BackgroundPlaybackPolicy.canEnableBackgroundPlay(
      isPrivateVault: widget.isPrivateVault,
    )) {
      return;
    }
    final next = !_backgroundPlayEnabled;
    setState(() => _backgroundPlayEnabled = next);
    unawaited(PlayerPrefs.saveBackgroundPlay(next));
    if (next) {
      unawaited(
        MediaPlaybackBridge.instance.hasNotificationPermission().then<void>((
          granted,
        ) async {
          if (!granted && mounted) {
            await MediaPlaybackBridge.instance.requestNotificationPermission();
          }
        }),
      );
    } else {
      unawaited(MediaPlaybackBridge.instance.stopBackgroundNotification());
    }
  }

  void _toggleAutoPlayNext() {
    final next = !_autoPlayNext;
    setState(() => _autoPlayNext = next);
    if (!next) _cancelAutoPlayCountdown();
    unawaited(PlayerPrefs.saveAutoPlayNext(next));
  }

  int? _prevVideoIndex() {
    for (var i = _index - 1; i >= 0; i--) {
      if (_assets[i].type == AssetType.video) return i;
    }
    return null;
  }

  int? _nextVideoIndex() {
    for (var i = _index + 1; i < _assets.length; i++) {
      if (_assets[i].type == AssetType.video) return i;
    }
    return null;
  }

  void _skipAdjacentVideo(int delta) {
    if (!mounted || !widget.fromAlbum) return;
    final target = delta < 0 ? _prevVideoIndex() : _nextVideoIndex();
    if (target == null) return;
    _cancelAutoPlayCountdown();
    _enteringNextVideo = true;
    _pages.jumpToPage(target);
  }

  MiniPlayerHandoff? _takeInitialHandoffFor(String assetId) {
    if (_handoffConsumed) return null;
    final h = widget.initialHandoff;
    if (h == null || h.assetId != assetId) return null;
    return h;
  }

  void _minimizeToMiniPlayer({
    required Player player,
    required VideoController controller,
    required AssetEntity asset,
    required String videoPath,
    required Size videoSize,
  }) {
    final miniPlayer = MiniPlayerScope.maybeOf(context);
    if (miniPlayer == null || widget.isPrivateVault || !mounted) return;
    _cancelAutoPlayCountdown();
    _inPipMode.value = false;
    unawaited(MediaPlaybackBridge.instance.stopBackgroundNotification());
    miniPlayer.start(
      MiniPlayerSession(
        player: player,
        controller: controller,
        asset: asset,
        assets: _assets,
        index: _index,
        favorites: widget.favorites,
        fromAlbum: widget.fromAlbum,
        albumKey: widget.albumKey,
        onLoadMore: widget.onLoadMore,
        videoPath: videoPath,
        videoSize: videoSize,
        backgroundPlayEnabled: _backgroundPlayEnabled,
      ),
      isPrivateVault: widget.isPrivateVault,
    );
    Navigator.of(context).pop();
  }

  void _onVideoLockedChanged() {
    if (!mounted) return;
    _syncSystemUi();
    setState(() {});
  }

  void _onVideoCompleted() {
    if (!mounted ||
        !widget.fromAlbum ||
        !_autoPlayNext ||
        !_playerMode ||
        _videoLocked.value) {
      return;
    }
    _maybeLoadMore();
    final nextIndex = _nextVideoIndex();
    if (nextIndex == null) return;
    _cancelAutoPlayCountdown();
    setState(() {
      _nextVideoTarget = (nextIndex, _assets[nextIndex]);
      _nextCountdown = 5;
    });
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final left = (_nextCountdown ?? 1) - 1;
      if (left <= 0) {
        timer.cancel();
        _playNextVideo();
      } else {
        setState(() => _nextCountdown = left);
      }
    });
  }

  void _cancelAutoPlayCountdown() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (_nextCountdown != null || _nextVideoTarget != null) {
      setState(() {
        _nextCountdown = null;
        _nextVideoTarget = null;
      });
    }
  }

  void _playNextVideo() {
    final target = _nextVideoTarget;
    _cancelAutoPlayCountdown();
    if (target == null || !mounted) return;
    _enteringNextVideo = true;
    _pages.jumpToPage(target.$1);
  }

  Future<void> _maybeShowCoach() async {
    if (_coachChecked || !_isVideo) return;
    _coachChecked = true;
    final seen = await VideoCoachMarkPrefs.seen();
    if (!seen && mounted) setState(() => _coachVisible = true);
  }

  void _dismissCoach() {
    setState(() => _coachVisible = false);
    VideoCoachMarkPrefs.markSeen();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopSlideshow(notify: false);
    _countdownTimer?.cancel();
    _savedThumbTimer?.cancel();
    _controlsVisible.removeListener(_syncSystemUi);
    _barsVisible.removeListener(_syncSystemUi);
    _cinematic.removeListener(_syncSystemUi);
    _videoLocked.removeListener(_onVideoLockedChanged);
    _controlsVisible.dispose();
    _barsVisible.dispose();
    _videoFit.dispose();
    _ambient.dispose();
    _cinematic.dispose();
    _videoLocked.dispose();
    _unlockPromptTrigger.dispose();
    _inPipMode.dispose();
    unawaited(MediaPlaybackBridge.instance.stopBackgroundNotification());
    _adjust.dispose();
    _pages.dispose();
    for (final image in _decodedImages) {
      unawaited(image.evict());
    }
    // Kembalikan system bar & orientasi ke portrait (poin 13: back ke galeri
    // selalu kembali portrait + pulihkan system UI; bila auto-rotate sistem
    // nyala, lepas kunci setelah transisi selesai agar sensor tetap bekerja).
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    unawaited(
      SystemRotationSettings.isAutoRotateEnabled().then((enabled) async {
        if (!enabled) return;
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await SystemChrome.setPreferredOrientations(const []);
      }),
    );
    super.dispose();
  }

  AssetEntity get _current => _assets[_index];
  bool get _isVideo => _current.type == AssetType.video;

  /// GIF tidak bisa diedit (animasi akan hilang).
  bool get _isEditablePhoto {
    final a = _current;
    if (a.type != AssetType.image) return false;
    final mime = a.mimeType?.toLowerCase();
    if (mime != null && mime.isNotEmpty) return mime != 'image/gif';
    return !(a.title?.toLowerCase().endsWith('.gif') ?? false);
  }

  /// Thumbnail konfirmasi simpan (kiri bawah, di atas bar bawah).
  Uint8List? _savedThumb;
  bool _savedAudioBadge = false;
  Timer? _savedThumbTimer;

  bool get _landscape => _paddingOrientation == Orientation.landscape;

  /// Imersif = pemutar dengan kontrol tersembunyi, di landscape, atau selama
  /// Mode Sinematik aktif (poin 7), atau preview dengan bar tersembunyi.
  void _syncSystemUi() {
    final immersive = _playerMode
        ? !_controlsVisible.value ||
              _landscape ||
              _cinematic.value.active ||
              _videoLocked.value
        : !_barsVisible.value;
    if (immersive == _immersive) return;
    _immersive = immersive;
    // edgeToEdge (bukan manual): bar transparan digambar DI ATAS konten,
    // ukuran jendela tetap → video tidak naik/turun saat bar muncul.
    SystemChrome.setEnabledSystemUIMode(
      immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  /// Bar sistem transparan dengan ikon terang di atas viewer yang gelap.
  static const _overlayStyle = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.light,
    systemNavigationBarContrastEnforced: false,
  );

  /// Ikon system bar gelap di atas latar preview terang.
  static const _overlayStyleLight = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness: Brightness.dark,
    systemNavigationBarContrastEnforced: false,
  );

  void _toggleBars() => _barsVisible.value = !_barsVisible.value;

  /// ▶ di preview: masuk pemutar (kontrol tersembunyi dulu).
  void _enterPlayer() {
    if (!_isVideo || _playerMode) return;
    _resetPhotoOrientationIfSet();
    _controlsVisible.value = false;
    setState(() => _playerMode = true);
    _syncSystemUi();
    _maybeShowCoach();
  }

  /// Kembali dari pemutar ke preview item yang sama (frame terakhir).
  void _exitPlayer() {
    if (!_playerMode) return;
    _cancelAutoPlayCountdown();
    _inPipMode.value = false;
    unawaited(MediaPlaybackBridge.instance.stopBackgroundNotification());
    _videoLocked.value = false;
    _controlsVisible.value = false;
    final wasCinematic = _cinematic.value.active;
    _cinematic.value = const CinematicVisualState();
    _barsVisible.value = true;
    setState(() => _playerMode = false);
    if (wasCinematic || _landscape) {
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
      ]);
      unawaited(
        SystemRotationSettings.isAutoRotateEnabled().then((enabled) async {
          if (!enabled) return;
          await Future<void>.delayed(const Duration(milliseconds: 500));
          await SystemChrome.setPreferredOrientations(const []);
        }),
      );
    }
    _syncSystemUi();
  }

  void _onPageChanged(int value) {
    final wasPlayer = _playerMode;
    final keepPlaying = _enteringNextVideo;
    _enteringNextVideo = false;
    _cancelAutoPlayCountdown();
    setState(() {
      _index = value;
      // Item tujuan swipe selalu tampil sebagai preview, kecuali lanjut otomatis.
      _playerMode = keepPlaying && _assets[value].type == AssetType.video;
      _photoZoomed = false;
    });
    _controlsVisible.value = false;
    _videoLocked.value = false;
    _cinematic.value = const CinematicVisualState();
    if (!keepPlaying) {
      _inPipMode.value = false;
      unawaited(MediaPlaybackBridge.instance.stopBackgroundNotification());
    }
    if (_assets[value].type == AssetType.video) {
      _resetPhotoOrientationIfSet();
    }
    if (wasPlayer && !_playerMode) _barsVisible.value = true;
    _syncSystemUi();
    _maybeLoadMore();
  }

  // ---------------------------------------------------------------------------
  // F13b-gpf: Tayangan Slide, Cetak / Simpan PDF, & Orientasi Preview Foto
  // ---------------------------------------------------------------------------

  void _resetPhotoOrientationIfSet() {
    if (_photoOrientation == PhotoPreviewOrientation.system) return;
    _photoOrientation = PhotoPreviewOrientation.system;
    unawaited(SystemChrome.setPreferredOrientations(const []));
  }

  Future<void> _showOrientationSheet() async {
    if (_isVideo) return;
    final picked = await showModalBottomSheet<PhotoPreviewOrientation>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        final theme = Theme.of(sheetCtx);
        final scheme = theme.colorScheme;
        return SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.lg),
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
                    'Orientasi preview foto',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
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
                    'Hanya berlaku sementara saat melihat foto tanpa mengubah file asli.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                for (final option in PhotoPreviewOrientation.values)
                  ListTile(
                    minTileHeight: 56,
                    leading: Icon(
                      switch (option) {
                        PhotoPreviewOrientation.system =>
                          Symbols.screen_rotation_rounded,
                        PhotoPreviewOrientation.portrait =>
                          Symbols.stay_current_portrait_rounded,
                        PhotoPreviewOrientation.landscape =>
                          Symbols.stay_current_landscape_rounded,
                      },
                      color: option == _photoOrientation
                          ? scheme.primary
                          : scheme.onSurface,
                    ),
                    title: Text(option.label),
                    trailing: option == _photoOrientation
                        ? Icon(Symbols.check_rounded, color: scheme.primary)
                        : null,
                    onTap: () => Navigator.of(sheetCtx).pop(option),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() => _photoOrientation = picked);
    unawaited(SystemChrome.setPreferredOrientations(picked.deviceOrientations));
  }

  Future<void> _printCurrentPhoto() async {
    if (!canPrintPhoto(
      isVideo: _isVideo,
      isPrivateVault: widget.isPrivateVault,
    )) {
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final margin = _snackBarMargin();
    File? file;
    try {
      file = await _current.file;
    } catch (_) {}
    if (!mounted) return;
    if (file == null || !file.existsSync()) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('File foto tidak ditemukan.'),
            behavior: SnackBarBehavior.floating,
            margin: margin,
          ),
        );
      return;
    }
    final res = await MediaPrint.printPhoto(
      filePath: file.path,
      jobName: _current.title ?? 'Galliera Foto',
    );
    if (!res.ok && mounted) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              res.errorMessage ?? 'Gagal mencetak atau menyimpan PDF.',
            ),
            behavior: SnackBarBehavior.floating,
            margin: margin,
          ),
        );
    }
  }

  Future<void> _startSlideshow() async {
    final totalPhotos = countSlideshowPhotos(
      _assets,
      isPhoto: (a) => a.type == AssetType.image,
    );
    if (totalPhotos == 0) return;

    final interval = await PlayerPrefs.loadSlideshowIntervalSeconds();
    if (!mounted) return;
    _slideshowIntervalSeconds = interval;

    var startIdx = _index;
    if (_assets[startIdx].type != AssetType.image) {
      startIdx =
          findNextSlideshowPhotoIndex(
            _assets,
            _index,
            isPhoto: (a) => a.type == AssetType.image,
            wrap: true,
          ) ??
          _index;
    }

    _photoZoomed = false;
    _barsVisible.value = false;
    setState(() {
      _index = startIdx;
      _slideshowActive = true;
      _slideshowPaused = false;
      _slideshowEnded = false;
      _slideshowControlsVisible = false;
    });
    if (_pages.hasClients && _pages.page?.round() != startIdx) {
      _pages.jumpToPage(startIdx);
    }
    unawaited(ScreenWakeLock.setKeepScreenOn(true));
    _syncSystemUi();
    _scheduleNextSlide();
  }

  void _scheduleNextSlide() {
    _slideshowTimer?.cancel();
    if (!_slideshowActive || _slideshowPaused || _slideshowEnded) return;
    _slideshowTimer = Timer(
      Duration(seconds: _slideshowIntervalSeconds),
      _advanceSlideshow,
    );
  }

  void _advanceSlideshow() {
    if (!mounted || !_slideshowActive || _slideshowPaused) return;
    _maybeLoadMore();
    final nextIdx = findNextSlideshowPhotoIndex(
      _assets,
      _index,
      isPhoto: (a) => a.type == AssetType.image,
      wrap: false,
    );
    if (nextIdx == null) {
      setState(() {
        _slideshowEnded = true;
        _slideshowPaused = true;
        _slideshowControlsVisible = true;
      });
      _slideshowControlsTimer?.cancel();
      return;
    }
    setState(() => _index = nextIdx);
    if (_pages.hasClients) {
      _pages.jumpToPage(nextIdx);
    }
    _scheduleNextSlide();
  }

  void _toggleSlideshowPause() {
    if (!_slideshowActive) return;
    if (_slideshowEnded) {
      _restartSlideshow();
      return;
    }
    setState(() {
      _slideshowPaused = !_slideshowPaused;
      _slideshowControlsVisible = true;
    });
    if (_slideshowPaused) {
      _slideshowTimer?.cancel();
      _slideshowControlsTimer?.cancel();
    } else {
      _scheduleNextSlide();
      _autoHideSlideshowControls();
    }
  }

  void _restartSlideshow() {
    final firstPhoto = findNextSlideshowPhotoIndex(
      _assets,
      -1,
      isPhoto: (a) => a.type == AssetType.image,
    );
    if (firstPhoto == null) {
      _stopSlideshow();
      return;
    }
    setState(() {
      _index = firstPhoto;
      _slideshowEnded = false;
      _slideshowPaused = false;
      _slideshowControlsVisible = false;
    });
    if (_pages.hasClients) {
      _pages.jumpToPage(firstPhoto);
    }
    _scheduleNextSlide();
  }

  void _autoHideSlideshowControls() {
    _slideshowControlsTimer?.cancel();
    _slideshowControlsTimer = Timer(const Duration(seconds: 2), () {
      if (mounted &&
          _slideshowActive &&
          !_slideshowPaused &&
          !_slideshowEnded) {
        setState(() => _slideshowControlsVisible = false);
      }
    });
  }

  void _stopSlideshow({bool notify = true}) {
    _slideshowTimer?.cancel();
    _slideshowTimer = null;
    _slideshowControlsTimer?.cancel();
    _slideshowControlsTimer = null;
    if (!_slideshowActive && !notify) return;
    unawaited(ScreenWakeLock.setKeepScreenOn(false));
    if (!notify) {
      _slideshowActive = false;
      _slideshowPaused = false;
      _slideshowEnded = false;
      _slideshowControlsVisible = false;
      return;
    }
    if (!mounted) return;
    setState(() {
      _slideshowActive = false;
      _slideshowPaused = false;
      _slideshowEnded = false;
      _slideshowControlsVisible = false;
    });
    _barsVisible.value = true;
    _syncSystemUi();
  }

  /// Mendekati ujung daftar → minta halaman berikutnya dari daftar asal.
  /// Hanya dipakai bila hasilnya kelanjutan daftar yang sama (urutan lama
  /// tetap), agar indeks halaman tidak bergeser.
  Future<void> _maybeLoadMore() async {
    final load = widget.onLoadMore;
    if (load == null || _loadingMore || _index < _assets.length - 5) return;
    _loadingMore = true;
    try {
      final next = await load();
      if (!mounted || next == null || next.length <= _assets.length) return;
      final last = _assets.length - 1;
      if (last >= 0 && next[last].id != _assets[last].id) return;
      setState(() => _assets = next);
    } catch (e) {
      debugPrint('Muat lanjutan viewer gagal: $e');
    } finally {
      _loadingMore = false;
    }
  }

  /// ⓘ: panel Info. Bila nama/tanggal diubah, item di viewer diganti
  /// entitas terbaru agar judul langsung berubah (grid menyusul lewat
  /// change listener).
  Future<void> _openInfo() async {
    final asset = _current;
    final updated = await showInfoSheet(
      context,
      asset: asset,
      isPrivateVault: widget.isPrivateVault,
      onOpenSource: _openSourceVideo,
    );
    if (updated == null || !mounted) return;
    final index = _assets.indexWhere((a) => a.id == asset.id);
    if (index < 0) return;
    // Salin: daftar ini bisa milik grid asal.
    setState(() => _assets = List.of(_assets)..[index] = updated);
  }

  /// Buka video asal dari baris "Dipotong dari" di panel Info klip (6C).
  void _openSourceVideo(AssetEntity source) {
    if (!mounted) return;
    final index = _assets.indexWhere((a) => a.id == source.id);
    if (index >= 0) {
      _showIndex(_assets, index);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MediaViewerPage(
          assets: [source],
          initialIndex: 0,
          favorites: widget.favorites,
        ),
      ),
    );
  }

  /// Ambil trek audio `.m4a` dari video yang tampil (6C), dengan dialog
  /// progres + tombol Batal; simpan ke `Music/Galliera/` tanpa snackbar sukses.
  Future<void> _extractAudio() async {
    if (!_isVideo) return;
    final asset = _current;
    final messenger = ScaffoldMessenger.of(context);
    final margin = _snackBarMargin();

    File? file;
    try {
      file = await asset.file;
    } catch (_) {}
    if (!mounted) return;
    if (file == null || !file.existsSync()) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('File video tidak ditemukan'),
            behavior: SnackBarBehavior.floating,
            margin: margin,
          ),
        );
      return;
    }

    final progress = ValueNotifier<double>(0);
    var cancelledByUser = false;
    final job = AudioExtractor.extract(
      inputPath: file.path,
      totalDuration: asset.videoDuration,
      onProgress: (v) => progress.value = v,
    );

    final navigator = Navigator.of(context);
    var dialogOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Mengambil audio…'),
          content: ValueListenableBuilder<double>(
            valueListenable: progress,
            builder: (_, value, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(value: value > 0 ? value : null),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  value > 0
                      ? '${(value * 100).round()}%'
                      : 'Menyiapkan trek audio…',
                  textAlign: TextAlign.end,
                  style: Theme.of(dialogContext).textTheme.labelMedium,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                cancelledByUser = true;
                unawaited(job.cancel());
                if (dialogOpen) {
                  dialogOpen = false;
                  navigator.pop();
                }
              },
              child: const Text('Batal'),
            ),
          ],
        ),
      ),
    );

    String? tempPath;
    try {
      tempPath = await job.result;
      if (tempPath == null || cancelledByUser) return;
      await MediaSaver.saveAudio(tempPath, sourceTitle: asset.title);
      if (!mounted) return;
      _savedThumbTimer?.cancel();
      setState(() {
        _savedThumb = null;
        _savedAudioBadge = true;
      });
      _savedThumbTimer = Timer(const Duration(milliseconds: 2500), () {
        if (mounted) setState(() => _savedAudioBadge = false);
      });
    } on AudioExtractException catch (e) {
      if (!mounted || cancelledByUser) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(e.message),
            behavior: SnackBarBehavior.floating,
            margin: margin,
          ),
        );
    } catch (e) {
      debugPrint('[Audio] simpan audio gagal: $e');
      if (!mounted || cancelledByUser) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('Gagal mengambil audio'),
            behavior: SnackBarBehavior.floating,
            margin: margin,
          ),
        );
    } finally {
      if (dialogOpen && mounted) {
        dialogOpen = false;
        navigator.pop();
      }
      progress.dispose();
      await GifRenderer.deleteTemp(tempPath);
    }
  }

  /// Margin snackbar: di atas bar bawah preview (64 dp).
  EdgeInsets _snackBarMargin() => EdgeInsets.fromLTRB(
    AppSpacing.lg,
    0,
    AppSpacing.lg,
    64 + MediaQuery.paddingOf(context).bottom + AppSpacing.sm,
  );

  /// Buka editor foto. Tersimpan → salinan disisipkan tepat sebelum foto
  /// asli dan langsung ditampilkan, plus thumbnail konfirmasi kiri bawah.
  Future<void> _openPhotoEditor() async {
    if (!_isEditablePhoto) return;
    final asset = _current;
    final result = await Navigator.of(context).push<PhotoEditorResult>(
      MaterialPageRoute(builder: (_) => PhotoEditorPage(asset: asset)),
    );
    if (!mounted) return;
    switch (result) {
      case null:
        return;
      case PhotoOverwritten():
        await _afterRewrite(asset);
        if (mounted) _showOverwrittenSnackBar(asset);
        return;
      case PhotoSavedCopy(asset: final saved):
        await _showSavedCopy(asset, saved);
    }
  }

  /// File [asset] ditulis ulang (timpa / kembalikan): buang gambar lama dari
  /// cache (path sama) dan pakai entitas terbaru.
  Future<void> _afterRewrite(AssetEntity asset) async {
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    final fresh = await asset.obtainForNewProperties();
    if (!mounted || fresh == null) return;
    final index = _assets.indexWhere((a) => a.id == asset.id);
    if (index < 0) return;
    setState(() => _assets = List.of(_assets)..[index] = fresh);
  }

  void _showOverwrittenSnackBar(AssetEntity asset) {
    final messenger = ScaffoldMessenger.of(context);
    final margin = _snackBarMargin();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Foto asli diganti'),
          behavior: SnackBarBehavior.floating,
          margin: margin,
          action: SnackBarAction(
            label: 'Urungkan',
            onPressed: () => _restoreOriginal(asset),
          ),
        ),
      );
  }

  /// Tulis kembali file asli dari cadangan (Urungkan / ⋮ Kembalikan ke
  /// asli).
  Future<void> _restoreOriginal(AssetEntity asset) async {
    final messenger = ScaffoldMessenger.of(context);
    final margin = _snackBarMargin();
    final result = await OriginalBackupScope.of(context).restore(asset);
    if (!mounted) return;
    if (result == MediaEditResult.ok) {
      await _afterRewrite(asset);
      return;
    }
    if (result == MediaEditResult.denied) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Gagal mengembalikan foto asli'),
          behavior: SnackBarBehavior.floating,
          margin: margin,
        ),
      );
  }

  Future<void> _confirmRestoreOriginal() async {
    final asset = _current;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Kembalikan ke asli?'),
        content: const Text(
          'Hasil edit diganti foto asli sebelum diedit. Cadangannya lalu '
          'dihapus.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Kembalikan'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await _restoreOriginal(asset);
  }

  /// "Simpan salinan": salinan disisipkan sebelum foto asli dan langsung
  /// ditampilkan, plus thumbnail konfirmasi kiri bawah.
  Future<void> _showSavedCopy(AssetEntity asset, AssetEntity saved) async {
    final index = _assets.indexWhere((a) => a.id == asset.id);
    setState(() {
      // Salin: daftar ini bisa milik grid asal.
      _assets = List.of(_assets)..insert(index < 0 ? _index : index, saved);
      if (index >= 0) _index = index;
    });
    if (_pages.hasClients) _pages.jumpToPage(_index);
    final thumb = await saved.thumbnailDataWithSize(
      const ThumbnailSize.square(200),
      quality: 85,
    );
    if (thumb == null || !mounted) return;
    _savedThumbTimer?.cancel();
    setState(() => _savedThumb = thumb);
    _savedThumbTimer = Timer(const Duration(milliseconds: 2500), () {
      if (mounted) setState(() => _savedThumb = null);
    });
  }

  /// Buka Potong klip untuk video yang tampil; [start] = awal rentang
  /// ("Potong dari sini" di pemutar). Kembali = item yang sama.
  Future<void> _openClipEditor([
    Duration? start,
    VideoExportEffects? effects,
  ]) async {
    if (!_isVideo) return;
    final asset = _current;
    final initialEffects =
        effects ??
        VideoExportEffects(
          cinematicSegments:
              CinematicScope.maybeOf(context)?.segmentsOf(asset.id) ??
              const <CinematicSegment>[],
        );
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ClipEditorPage(
          asset: asset,
          initialStart: start,
          initialEffects: initialEffects,
        ),
      ),
    );
  }

  /// Buka editor momen sinematik (Fase 6A-2) dari menu pemutar.
  Future<void> _openCinematicEditor([Duration? start]) async {
    if (!_isVideo) return;
    final asset = _current;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            CinematicEditorPage(asset: asset, initialPosition: start),
      ),
    );
  }

  /// Bagikan item yang tampil lewat share sheet Android.
  /// Tanpa konfirmasi sukses; snackbar hanya bila gagal.
  Future<void> _share() async {
    final messenger = ScaffoldMessenger.of(context);
    final margin = _snackBarMargin();
    final error = await MediaShare.share([_current.id]);
    if (error == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(error),
          behavior: SnackBarBehavior.floating,
          margin: margin,
        ),
      );
  }

  Future<void> _openWith() async {
    final messenger = ScaffoldMessenger.of(context);
    final margin = _snackBarMargin();
    final error = await MediaShare.openWith(_current.id);
    if (error == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(error),
          behavior: SnackBarBehavior.floating,
          margin: margin,
        ),
      );
  }

  Future<void> _copyImage() async {
    final messenger = ScaffoldMessenger.of(context);
    final margin = _snackBarMargin();
    final error = await MediaShare.copyImage(_current.id);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(error ?? 'Gambar disalin'),
          duration: error == null
              ? const Duration(seconds: 2)
              : const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
          margin: margin,
        ),
      );
  }

  Future<void> _setWallpaper() async {
    final messenger = ScaffoldMessenger.of(context);
    final margin = _snackBarMargin();
    final error = await MediaShare.setWallpaper(_current.id);
    if (error == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(error),
          behavior: SnackBarBehavior.floating,
          margin: margin,
        ),
      );
  }

  /// Pindahkan item yang tampil ke Brankas Pribadi (F10a-lib).
  Future<void> _moveToVault() async {
    final asset = _current;
    final moved = await moveAssetsToVaultFlow(context, assetIds: [asset.id]);
    if (!moved || !mounted) return;
    final index = _assets.indexWhere((a) => a.id == asset.id);
    if (index < 0) return;
    if (_assets.length == 1) {
      Navigator.of(context).maybePop();
      return;
    }
    final next = List.of(_assets)..removeAt(index);
    _showIndex(next, index.clamp(0, next.length - 1));
  }

  /// Hapus item yang tampil → pindah ke item berikutnya (atau sebelumnya
  /// bila yang terakhir); tutup viewer bila tidak ada item lagi.
  /// "Urungkan" memasukkannya kembali di posisi semula.
  Future<void> _delete() async {
    final asset = _current;
    final deleted = await deleteAssets(
      context,
      [asset.id],
      snackBarMargin: _snackBarMargin(),
      onUndone: () => _reinsert(asset),
    );
    if (!deleted || !mounted) return;
    final index = _assets.indexWhere((a) => a.id == asset.id);
    if (index < 0) return;
    if (_assets.length == 1) {
      Navigator.of(context).maybePop();
      return;
    }
    _removedAt[asset.id] = index;
    final next = List.of(_assets)..removeAt(index);
    _showIndex(next, index.clamp(0, next.length - 1));
  }

  /// Posisi semula item yang dihapus dari viewer (untuk Urungkan).
  final Map<String, int> _removedAt = {};

  void _reinsert(AssetEntity asset) {
    final index = _removedAt.remove(asset.id);
    if (!mounted || index == null || _assets.any((a) => a.id == asset.id)) {
      return;
    }
    final at = index.clamp(0, _assets.length);
    _showIndex(List.of(_assets)..insert(at, asset), at);
  }

  /// Ganti daftar lalu tampilkan halaman [index] sebagai preview.
  void _showIndex(List<AssetEntity> assets, int index) {
    setState(() {
      _assets = assets;
      _index = index;
      _playerMode = false;
      _photoZoomed = false;
    });
    _controlsVisible.value = false;
    _videoLocked.value = false;
    _cinematic.value = const CinematicVisualState();
    _barsVisible.value = true;
    if (_pages.hasClients && _pages.page?.round() != index) {
      _pages.jumpToPage(index);
    }
    _syncSystemUi();
    _maybeLoadMore();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Kembali dari pemutar = kembali ke preview, bukan keluar viewer.
      // Kembali dari tayangan slide = hentikan tayangan slide dulu.
      // Saat terkunci, tombol kembali memunculkan tombol "Buka kunci".
      canPop: !_playerMode && !_slideshowActive,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (_slideshowActive) {
            _stopSlideshow();
            return;
          }
          if (_playerMode && _videoLocked.value) {
            HapticFeedback.lightImpact();
            _unlockPromptTrigger.value++;
            return;
          }
          _exitPlayer();
        }
      },
      // Preview dengan bar tampil = latar & bar mengikuti tema (putih di tema
      // terang); bar disembunyikan atau pemutar video = gelap.
      child: ValueListenableBuilder<bool>(
        valueListenable: _barsVisible,
        builder: (context, barsVisible, _) {
          final scheme = Theme.of(context).colorScheme;
          final chrome = !_playerMode && barsVisible;
          final background = chrome ? scheme.surface : Colors.black;
          final foreground = chrome ? scheme.onSurface : Colors.white;
          final lightBackground =
              chrome && scheme.brightness == Brightness.light;
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: lightBackground ? _overlayStyleLight : _overlayStyle,
            child: _buildScaffold(
              context,
              chrome: chrome,
              background: background,
              foreground: foreground,
            ),
          );
        },
      ),
    );
  }

  Widget _buildScaffold(
    BuildContext context, {
    required bool chrome,
    required Color background,
    required Color foreground,
  }) {
    final stable = _resolveStablePadding(context);
    // Pemutar landscape tanpa status bar → bilah atas menempel di tepi atas.
    final safePadding = _landscape ? stable.copyWith(top: 0) : stable;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            color: background,
          ),
          // Warna teks/ikon status kosong/gagal di halaman ikut latar.
          IconTheme(
            data: IconThemeData(color: foreground),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: foreground),
              child: PageView.builder(
                controller: _pages,
                physics: (_photoZoomed || _videoLocked.value)
                    ? const NeverScrollableScrollPhysics()
                    : null,
                itemCount: _assets.length,
                onPageChanged: _onPageChanged,
                itemBuilder: (context, index) {
                  final asset = _assets[index];
                  final current = index == _index;
                  if (asset.type == AssetType.video) {
                    return _VideoPage(
                      key: ValueKey(asset.id),
                      asset: asset,
                      favorites: widget.favorites,
                      playing: current && _playerMode,
                      onPlay: _enterPlayer,
                      onTap: _toggleBars,
                      controlsVisible: _controlsVisible,
                      fit: _videoFit,
                      ambient: _ambient,
                      cinematic: _cinematic,
                      videoLocked: _videoLocked,
                      unlockPromptTrigger: _unlockPromptTrigger,
                      safePadding: safePadding,
                      adjust: _adjust,
                      onTrimFrom: _openClipEditor,
                      onEditCinematic: _openCinematicEditor,
                      onCompleted: _onVideoCompleted,
                      autoPlayNext: widget.fromAlbum ? _autoPlayNext : null,
                      onToggleAutoPlayNext: widget.fromAlbum
                          ? _toggleAutoPlayNext
                          : null,
                      albumKey: widget.albumKey,
                      autoPlayCountdownActive: _nextCountdown != null,
                      isPrivateVault: widget.isPrivateVault,
                      pipSupported: _pipSupported,
                      backgroundPlayEnabled: _backgroundPlayEnabled,
                      inPipMode: _inPipMode,
                      onToggleBackgroundPlay: widget.isPrivateVault
                          ? null
                          : _toggleBackgroundPlay,
                      canSkipPrev:
                          widget.fromAlbum && _prevVideoIndex() != null,
                      canSkipNext:
                          widget.fromAlbum && _nextVideoIndex() != null,
                      onSkipPrevVideo: widget.fromAlbum
                          ? () => _skipAdjacentVideo(-1)
                          : null,
                      onSkipNextVideo: widget.fromAlbum
                          ? () => _skipAdjacentVideo(1)
                          : null,
                      initialHandoff: _takeInitialHandoffFor(asset.id),
                      onHandoffConsumed: () => _handoffConsumed = true,
                      onMinimizeToMiniPlayer: widget.isPrivateVault
                          ? null
                          : _minimizeToMiniPlayer,
                    );
                  }
                  return _ImageView(
                    // Waktu ubah ikut kunci: file ditimpa (editor foto) →
                    // halaman dibuat ulang dan foto baru di-decode.
                    key: ValueKey('${asset.id}@${asset.modifiedDateSecond}'),
                    asset: asset,
                    active: current,
                    onImage: _decodedImages.add,
                    onTap: _toggleBars,
                    onZoomChanged: (zoomed) {
                      if (current && zoomed != _photoZoomed) {
                        setState(() => _photoZoomed = zoomed);
                      }
                    },
                  );
                },
                // Halaman ±1 dibangun di luar layar: file + decode foto
                // tetangga sudah berjalan sebelum di-swipe. Video tetangga
                // hanya memuat poster (pemutar baru dibuat saat ▶).
                allowImplicitScrolling: true,
              ),
            ),
          ),
          // Bar atas & bawah mode preview (solid, warna tema).
          if (!_playerMode)
            IgnorePointer(
              ignoring: !chrome,
              child: AnimatedOpacity(
                opacity: chrome ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    AppBar(
                      backgroundColor: scheme.surface,
                      foregroundColor: scheme.onSurface,
                      elevation: 0,
                      scrolledUnderElevation: 0,
                      // Nama file: titleMedium (16), bukan titleLarge (22).
                      titleTextStyle: theme.textTheme.titleMedium?.copyWith(
                        color: scheme.onSurface,
                      ),
                      title: Text(
                        _current.title ?? 'Media',
                        overflow: TextOverflow.ellipsis,
                      ),
                      actions: [
                        _PreviewMoreMenu(
                          assetId: _current.id,
                          isVideo: _isVideo,
                          isPrivateVault: widget.isPrivateVault,
                          photoOrientation: _photoOrientation,
                          snackBarMargin: _snackBarMargin(),
                          onOpenWith: _openWith,
                          onCopyImage: _copyImage,
                          onSetWallpaper: _setWallpaper,
                          onRestoreOriginal: _confirmRestoreOriginal,
                          onExtractAudio: _extractAudio,
                          onMoveToVault: _moveToVault,
                          onStartSlideshow: _startSlideshow,
                          onPrintPhoto: _printCurrentPhoto,
                          onPickOrientation: _showOrientationSheet,
                        ),
                      ],
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (shouldShowPhotoFilmstrip(
                          playerMode: _playerMode,
                          barsVisible: chrome,
                          photoZoomed: _photoZoomed,
                          slideshowActive: _slideshowActive,
                          itemCount: _assets.length,
                        ))
                          PhotoFilmstrip(
                            assets: _assets,
                            currentIndex: _index,
                            onSelect: (target) {
                              if (target == _index || !_pages.hasClients) {
                                return;
                              }
                              _pages.jumpToPage(target);
                            },
                          ),
                        _PreviewBottomBar(
                          children: [
                            IconButton(
                              tooltip: 'Bagikan',
                              icon: const Icon(Symbols.share_rounded),
                              onPressed: _share,
                            ),
                            FavoriteButton(
                              key: ValueKey(_current.id),
                              favorites: widget.favorites,
                              assetId: _current.id,
                            ),
                            IconButton(
                              tooltip: 'Info',
                              icon: const Icon(Symbols.info_rounded),
                              onPressed: _openInfo,
                            ),
                            // Video → Potong klip (5b); foto → editor foto
                            // (5a). GIF tidak bisa diedit.
                            IconButton(
                              tooltip: _isVideo ? 'Potong klip' : 'Edit',
                              icon: const Icon(Symbols.edit_rounded),
                              onPressed: _isVideo
                                  ? () => _openClipEditor()
                                  : _isEditablePhoto
                                  ? _openPhotoEditor
                                  : null,
                            ),
                            IconButton(
                              tooltip: 'Hapus',
                              icon: const Icon(Symbols.delete_rounded),
                              onPressed: _delete,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          // Overlay Tayangan Slide (F13b-gpf): transisi silang halus,
          // lewati video, FLAG_KEEP_SCREEN_ON aktif selama berjalan.
          if (_slideshowActive)
            _SlideshowOverlay(
              asset: _current,
              paused: _slideshowPaused,
              ended: _slideshowEnded,
              controlsVisible: _slideshowControlsVisible,
              onTogglePause: _toggleSlideshowPause,
              onRestart: _restartSlideshow,
              onStop: _stopSlideshow,
            ),
          // Overlay non-video (konfirmasi simpan, hitung mundur maraton,
          // indikator kecerahan/volume, & coach mark) disembunyikan selama PiP.
          ValueListenableBuilder<bool>(
            valueListenable: _inPipMode,
            builder: (context, inPip, _) {
              if (inPip) return const SizedBox.shrink();
              return Stack(
                fit: StackFit.expand,
                children: [
                  if (_savedThumb case final thumb?)
                    Positioned(
                      left: AppSpacing.lg,
                      bottom:
                          64 +
                          MediaQuery.paddingOf(context).bottom +
                          AppSpacing.md,
                      child: IgnorePointer(
                        child: Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.white, width: 2),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Image.memory(
                            thumb,
                            fit: BoxFit.cover,
                            semanticLabel: 'Salinan tersimpan',
                          ),
                        ),
                      ),
                    )
                  else if (_savedAudioBadge)
                    Positioned(
                      left: AppSpacing.lg,
                      bottom:
                          64 +
                          MediaQuery.paddingOf(context).bottom +
                          AppSpacing.md,
                      child: IgnorePointer(
                        child: Semantics(
                          label: 'Audio M4A tersimpan di Music/Galliera',
                          child: Container(
                            width: 64,
                            height: 64,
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
                                  size: 26,
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'M4A',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  // Hitung mundur putar otomatis video berikutnya (Fase 8).
                  if (_playerMode &&
                      _nextVideoTarget != null &&
                      _nextCountdown != null)
                    Positioned(
                      left: AppSpacing.lg + safePadding.left,
                      right: AppSpacing.lg + safePadding.right,
                      bottom: AppSpacing.xl + safePadding.bottom,
                      child: _NextVideoCountdownBanner(
                        title: _nextVideoTarget!.$2.title ?? 'Video berikutnya',
                        secondsLeft: _nextCountdown!,
                        onPlayNow: _playNextVideo,
                        onCancel: _cancelAutoPlayCountdown,
                      ),
                    ),
                  // Indikator kecerahan/volume (gestur & tombol volume fisik),
                  // di atas semua halaman agar juga tampil di halaman foto.
                  Align(
                    alignment: const Alignment(0, -0.55),
                    child: VideoAdjustIndicator(adjust: _adjust),
                  ),
                  if (_coachVisible)
                    Positioned.fill(
                      child: VideoCoachMark(onDismiss: _dismissCoach),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Menu ⋮ bar atas preview: aksi sekunder (Tag, Tambahkan ke ›). Ikon
/// terisi warna primer bila item sudah punya tag / sudah ada di album virtual.
class _PreviewMoreMenu extends StatelessWidget {
  const _PreviewMoreMenu({
    required this.assetId,
    required this.isVideo,
    required this.isPrivateVault,
    required this.photoOrientation,
    required this.snackBarMargin,
    required this.onOpenWith,
    required this.onCopyImage,
    required this.onSetWallpaper,
    required this.onRestoreOriginal,
    required this.onExtractAudio,
    required this.onMoveToVault,
    required this.onStartSlideshow,
    required this.onPrintPhoto,
    required this.onPickOrientation,
  });

  final String assetId;
  final bool isVideo;
  final bool isPrivateVault;
  final PhotoPreviewOrientation photoOrientation;
  final EdgeInsets snackBarMargin;

  final VoidCallback onOpenWith;
  final VoidCallback onCopyImage;
  final VoidCallback onSetWallpaper;

  /// "Kembalikan ke asli" (tampil selama cadangan Timpa asli masih ada).
  final VoidCallback onRestoreOriginal;

  /// "Ambil audio (.m4a)" untuk video (Tahap 6C).
  final VoidCallback onExtractAudio;

  /// "Pindahkan ke Brankas" (F10a-lib).
  final VoidCallback onMoveToVault;

  /// Aksi preview foto `F13b-gpf`.
  final VoidCallback onStartSlideshow;
  final VoidCallback onPrintPhoto;
  final VoidCallback onPickOrientation;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    PopupMenuItem<String> item(
      String value,
      IconData icon,
      String label,
      bool active, {
      bool hasSubmenu = false,
    }) => PopupMenuItem(
      value: value,
      child: Row(
        children: [
          Icon(
            icon,
            fill: active ? 1 : 0,
            color: active ? scheme.primary : scheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(child: Text(label)),
          if (hasSubmenu)
            Icon(
              Symbols.chevron_right_rounded,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
        ],
      ),
    );

    return PopupMenuButton<String>(
      tooltip: 'Lainnya',
      icon: const Icon(Symbols.more_vert_rounded),
      itemBuilder: (context) => [
        item(
          'tag',
          Symbols.sell_rounded,
          'Tag',
          TagScope.of(context).hasTags(assetId),
        ),
        item(
          'album',
          Symbols.library_add_rounded,
          'Tambahkan ke',
          VirtualAlbumScope.of(context).inAnyAlbum(assetId),
          hasSubmenu: true,
        ),
        const PopupMenuDivider(),
        item('open_with', Symbols.open_in_new_rounded, 'Buka dengan…', false),
        if (!isVideo) ...[
          item('copy', Symbols.content_copy_rounded, 'Salin gambar', false),
          item(
            'wallpaper',
            Symbols.wallpaper_rounded,
            'Jadikan wallpaper',
            false,
          ),
        ] else
          item(
            'audio',
            Symbols.audiotrack_rounded,
            'Ambil audio (.m4a)',
            false,
          ),
        item(
          'vault',
          Symbols.enhanced_encryption_rounded,
          'Pindahkan ke Brankas',
          false,
        ),
        if (!isVideo) ...[
          const PopupMenuDivider(),
          item('slideshow', Symbols.slideshow_rounded, 'Tayangan slide', false),
          if (canPrintPhoto(isVideo: isVideo, isPrivateVault: isPrivateVault))
            item('print', Symbols.print_rounded, 'Cetak / Simpan PDF', false),
          item(
            'orientation',
            Symbols.screen_rotation_rounded,
            'Orientasi layar',
            photoOrientation != PhotoPreviewOrientation.system,
          ),
        ],
        if (OriginalBackupScope.of(context).has(assetId)) ...[
          const PopupMenuDivider(),
          item(
            'restore',
            Symbols.restore_page_rounded,
            'Kembalikan ke asli',
            false,
          ),
        ],
      ],
      onSelected: (value) {
        switch (value) {
          case 'tag':
            showTagSheet(context, assetIds: [assetId]);
          case 'album':
            showAddToAlbumFlow(
              context,
              assetIds: [assetId],
              snackBarMargin: snackBarMargin,
            );
          case 'open_with':
            onOpenWith();
          case 'copy':
            onCopyImage();
          case 'wallpaper':
            onSetWallpaper();
          case 'audio':
            onExtractAudio();
          case 'vault':
            onMoveToVault();
          case 'slideshow':
            onStartSlideshow();
          case 'print':
            onPrintPhoto();
          case 'orientation':
            onPickOrientation();
          case 'restore':
            onRestoreOriginal();
        }
      },
    );
  }
}

/// Overlay **Tayangan Slide** (`F13b-gpf`): transisi silang halus, ketuk
/// untuk jeda/lanjut, geser horizontal untuk berhenti.
class _SlideshowOverlay extends StatelessWidget {
  const _SlideshowOverlay({
    required this.asset,
    required this.paused,
    required this.ended,
    required this.controlsVisible,
    required this.onTogglePause,
    required this.onRestart,
    required this.onStop,
  });

  final AssetEntity asset;
  final bool paused;
  final bool ended;
  final bool controlsVisible;
  final VoidCallback onTogglePause;
  final VoidCallback onRestart;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: Colors.black,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTogglePause,
        onHorizontalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0).abs() > 160) onStop();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 450),
              child: _SlideshowFrame(
                key: ValueKey('${asset.id}@${asset.modifiedDateSecond}'),
                asset: asset,
              ),
            ),
            if (controlsVisible || paused || ended)
              Positioned(
                left: 0,
                right: 0,
                bottom: MediaQuery.paddingOf(context).bottom + AppSpacing.xl,
                child: Center(
                  child: Material(
                    color: scheme.surfaceContainerHigh.withValues(alpha: 0.90),
                    borderRadius: BorderRadius.circular(999),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (ended)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                minimumSize: const Size(48, 48),
                              ),
                              onPressed: onRestart,
                              icon: const Icon(Symbols.replay_rounded),
                              label: const Text('Ulangi'),
                            )
                          else
                            IconButton(
                              tooltip: paused ? 'Lanjutkan' : 'Jeda',
                              constraints: const BoxConstraints.tightFor(
                                width: 48,
                                height: 48,
                              ),
                              icon: Icon(
                                paused
                                    ? Symbols.play_arrow_rounded
                                    : Symbols.pause_rounded,
                                fill: 1,
                              ),
                              onPressed: onTogglePause,
                            ),
                          IconButton(
                            tooltip: 'Tutup tayangan slide',
                            constraints: const BoxConstraints.tightFor(
                              width: 48,
                              height: 48,
                            ),
                            icon: const Icon(Symbols.close_rounded),
                            onPressed: onStop,
                          ),
                        ],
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
}

class _SlideshowFrame extends StatefulWidget {
  const _SlideshowFrame({super.key, required this.asset});

  final AssetEntity asset;

  @override
  State<_SlideshowFrame> createState() => _SlideshowFrameState();
}

class _SlideshowFrameState extends State<_SlideshowFrame> {
  File? _file;
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = ThumbnailCache.get(ThumbnailCache.keyOf(widget.asset));
    unawaited(_loadFile());
  }

  Future<void> _loadFile() async {
    try {
      final file = await widget.asset.file;
      if (mounted && file != null && file.existsSync()) {
        setState(() => _file = file);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final maxW = (size.width * dpr).round().clamp(480, 2048);
    if (_file != null) {
      return SizedBox.expand(
        child: Image.file(
          _file!,
          fit: BoxFit.contain,
          cacheWidth: maxW,
          gaplessPlayback: true,
        ),
      );
    }
    if (_bytes != null) {
      return SizedBox.expand(
        child: Image.memory(
          _bytes!,
          fit: BoxFit.contain,
          gaplessPlayback: true,
        ),
      );
    }
    return const SizedBox.expand();
  }
}

/// Bar bawah mode preview: Bagikan, Favorit, Info, Edit (Fase 5), Hapus.
class _PreviewBottomBar extends StatelessWidget {
  const _PreviewBottomBar({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Material(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Theme(
            data: theme.copyWith(
              iconButtonTheme: IconButtonThemeData(
                style: IconButton.styleFrom(foregroundColor: scheme.onSurface),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: children,
            ),
          ),
        ),
      ),
    );
  }
}

/// Thumbnail grid (±400 px, rasio asli) dari [ThumbnailCache] sebagai
/// placeholder seketika; null bila belum pernah tampil di grid.
Widget? _cachedThumb(AssetEntity asset) {
  final bytes = ThumbnailCache.get(ThumbnailCache.keyOf(asset));
  if (bytes == null) return null;
  return SizedBox.expand(
    child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true),
  );
}

/// Halaman foto di viewer.
///
/// Urutan tampil: thumbnail grid (seketika) → foto seukuran layar → saat
/// di-zoom > 1,5×, versi resolusi tinggi. Foto tidak pernah di-decode
/// resolusi penuh untuk tampilan 1× (aturan performa #4): foto 48 MP penuh
/// ±190 MB RGBA, seukuran layar ±11 MB.
class _ImageView extends StatefulWidget {
  const _ImageView({
    super.key,
    required this.asset,
    required this.active,
    required this.onImage,
    required this.onTap,
    required this.onZoomChanged,
  });

  final AssetEntity asset;

  /// Lapor gambar yang dipakai (untuk dibuang dari cache saat viewer
  /// ditutup).
  final ValueChanged<ImageProvider> onImage;

  /// Halaman sedang tampil; false = tetangga yang disiapkan di luar layar.
  final bool active;

  /// Ketuk tunggal: sembunyikan/tampilkan bar preview.
  final VoidCallback onTap;

  /// Berubah saat foto masuk/keluar zoom (> 1×) untuk mengunci swipe PageView.
  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ImageView> createState() => _ImageViewState();
}

class _ImageViewState extends State<_ImageView>
    with SingleTickerProviderStateMixin {
  /// Sisi panjang maksimal versi zoom (batas tekstur GPU umum).
  static const _hiResLongest = 4096;
  static const _zoomInScale = 1.4;
  static const _zoomOutScale = 1.05;
  static const _doubleTapScale = 1.5;
  static const _panLockScale = 1.02;

  late final Future<File?> _file = widget.asset.file;
  late final Widget? _thumb = _cachedThumb(widget.asset);
  final TransformationController _transform = TransformationController();
  late final AnimationController _zoomAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Animation<Matrix4>? _matrixAnim;
  Offset _doubleTapLocal = Offset.zero;

  bool _zoomed = false;
  bool _panLocked = false;

  /// Sudah pernah ada frame foto; setelah itu placeholder tidak dipakai lagi
  /// (saat ganti ke versi zoom, foto lama tetap tampil — gaplessPlayback).
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_onTransform);
    _zoomAnim.addListener(_onZoomAnimTick);
  }

  @override
  void didUpdateWidget(covariant _ImageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Halaman ditinggalkan (swipe): kembali ke 1×.
    if (!widget.active && oldWidget.active) {
      _zoomAnim.stop();
      _transform.value = Matrix4.identity();
    }
  }

  @override
  void dispose() {
    _zoomAnim.removeListener(_onZoomAnimTick);
    _zoomAnim.dispose();
    _transform.removeListener(_onTransform);
    _transform.dispose();
    super.dispose();
  }

  void _onZoomAnimTick() {
    final anim = _matrixAnim;
    if (anim != null) _transform.value = anim.value;
  }

  void _onTransform() {
    final scale = _transform.value.getMaxScaleOnAxis();
    // Histeresis: naik di > 1,5×, turun lagi baru di ±1×.
    final zoomed = _zoomed ? scale > _zoomOutScale : scale > _zoomInScale;
    if (zoomed != _zoomed) setState(() => _zoomed = zoomed);

    final locked = scale > _panLockScale;
    if (locked != _panLocked) {
      _panLocked = locked;
      widget.onZoomChanged(locked);
    }
  }

  /// Double-tap cepat (R4): saat 1× → zoom in ke titik sentuh; saat sedang
  /// zoom-in → kembali ke 1×.
  void _handleDoubleTap(Size viewport) {
    final currentScale = _transform.value.getMaxScaleOnAxis();
    final Matrix4 target;
    if (currentScale > _zoomOutScale) {
      target = Matrix4.identity();
    } else {
      const s = _doubleTapScale;
      final tx = ((1 - s) * _doubleTapLocal.dx).clamp(
        -(s - 1) * viewport.width,
        0.0,
      );
      final ty = ((1 - s) * _doubleTapLocal.dy).clamp(
        -(s - 1) * viewport.height,
        0.0,
      );
      target = Matrix4.identity()
        ..setEntry(0, 0, s)
        ..setEntry(1, 1, s)
        ..setEntry(0, 3, tx)
        ..setEntry(1, 3, ty);
    }
    _matrixAnim = Matrix4Tween(
      begin: _transform.value.clone(),
      end: target,
    ).animate(CurvedAnimation(parent: _zoomAnim, curve: Curves.easeOutCubic));
    _zoomAnim.forward(from: 0);
  }

  Widget _placeholder() =>
      _thumb ?? const Center(child: CircularProgressIndicator());

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: _file,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) {
          // Selesai tapi tanpa file = sudah dihapus (mis. oleh aplikasi lain
          // selagi Galliera di latar belakang).
          if (snapshot.connectionState == ConnectionState.done) {
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: const _MissingFileView(),
            );
          }
          return _placeholder();
        }
        // 1×: pas ukuran layar di orientasi sekarang (foto 4:3 di layar
        // potret 1152×2376 → 1152×864, ±4 MB). Zoom: kotak 4096 px.
        final media = MediaQuery.of(context);
        final screen = media.size * media.devicePixelRatio;
        final width = _zoomed ? _hiResLongest : screen.width.round();
        final height = _zoomed ? _hiResLongest : screen.height.round();
        final image = ResizeImage(
          FileImage(file),
          width: width,
          height: height,
          policy: ResizeImagePolicy.fit,
        );
        widget.onImage(image);
        return LayoutBuilder(
          builder: (context, constraints) => GestureDetector(
            onTap: widget.onTap,
            onDoubleTapDown: (details) =>
                _doubleTapLocal = details.localPosition,
            onDoubleTap: () => _handleDoubleTap(constraints.biggest),
            child: InteractiveViewer(
              transformationController: _transform,
              minScale: 1,
              maxScale: 5,
              onInteractionStart: (_) => _zoomAnim.stop(),
              child: SizedBox.expand(
                child: Image(
                  image: image,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  frameBuilder: (context, child, frame, _) {
                    if (frame != null) _shown = true;
                    return _shown ? child : _placeholder();
                  },
                  // Rusak / format tidak didukung decoder.
                  errorBuilder: (context, error, _) {
                    debugPrint('[Viewer] foto gagal: $error');
                    return const _MissingFileView(
                      message: 'Foto ini tidak bisa ditampilkan',
                    );
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Status gagal viewer (file hilang, foto tidak bisa di-decode, video tidak
/// bisa diputar). Satu aksi lanjut (Kembali). Warna mengikuti latar viewer.
class _MissingFileView extends StatelessWidget {
  const _MissingFileView({
    this.message = 'File ini sudah tidak ada di perangkat',
    this.icon = Symbols.broken_image_rounded,
  });

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    // Warna dari latar viewer (terang saat bar preview tampil, gelap saat
    // bar disembunyikan / pemutar).
    final foreground = IconTheme.of(context).color ?? Colors.white;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: foreground.withValues(alpha: 0.7)),
            const SizedBox(height: AppSpacing.lg),
            Text(
              message,
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: foreground),
            ),
            const SizedBox(height: AppSpacing.lg),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: foreground,
                side: BorderSide(color: foreground.withValues(alpha: 0.54)),
              ),
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Kembali'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Halaman video di viewer.
///
/// Preview (bawaan): gambar diam ukuran layar + tombol ▶. Pemutar mpv baru
/// dibuat saat ▶ diketuk ([playing] = true), jadi swipe melewati banyak video
/// tidak membuka pemutar untuk masing-masing. Setelah kembali ke preview,
/// pemutar dijeda dan videonya tetap tampil di frame posisi terakhir.
class _VideoPage extends StatefulWidget {
  const _VideoPage({
    super.key,
    required this.asset,
    this.favorites,
    required this.playing,
    required this.onPlay,
    required this.onTap,
    required this.controlsVisible,
    required this.fit,
    required this.ambient,
    required this.cinematic,
    required this.videoLocked,
    required this.unlockPromptTrigger,
    required this.safePadding,
    required this.adjust,
    required this.onTrimFrom,
    this.onEditCinematic,
    this.onCompleted,
    this.autoPlayNext,
    this.onToggleAutoPlayNext,
    this.albumKey,
    this.autoPlayCountdownActive = false,
    this.isPrivateVault = false,
    this.pipSupported = false,
    this.backgroundPlayEnabled = false,
    required this.inPipMode,
    this.onToggleBackgroundPlay,
    this.canSkipPrev = false,
    this.canSkipNext = false,
    this.onSkipPrevVideo,
    this.onSkipNextVideo,
    this.initialHandoff,
    this.onHandoffConsumed,
    this.onMinimizeToMiniPlayer,
  });

  final AssetEntity asset;
  final FavoritesStore? favorites;

  /// Menu ⋮ pemutar "Potong dari sini" (membawa snapshot efek aktif).
  final void Function(Duration start, VideoExportEffects effects) onTrimFrom;

  /// Menu ⋮ pemutar "Atur momen sinematik".
  final ValueChanged<Duration>? onEditCinematic;

  /// Callback saat pemutaran selesai tanpa loop (Fase 8).
  final VoidCallback? onCompleted;

  /// Toggle menu ⋮ "Putar otomatis berikutnya" saat dibuka dari album (Fase 8).
  final bool? autoPlayNext;
  final VoidCallback? onToggleAutoPlayNext;

  /// Kunci album asal untuk pengaturan Maraton `F11b-lib`.
  final String? albumKey;

  /// True bila hitungan mundur Putar Otomatis (F8) sedang tampil.
  final bool autoPlayCountdownActive;

  /// Guard Private Vault (`F10a-lib`), PiP, Background Play, & aksi Maraton.
  final bool isPrivateVault;
  final bool pipSupported;
  final bool backgroundPlayEnabled;
  final ValueNotifier<bool> inPipMode;
  final VoidCallback? onToggleBackgroundPlay;
  final bool canSkipPrev;
  final bool canSkipNext;
  final VoidCallback? onSkipPrevVideo;
  final VoidCallback? onSkipNextVideo;
  final MiniPlayerHandoff? initialHandoff;
  final VoidCallback? onHandoffConsumed;
  final void Function({
    required Player player,
    required VideoController controller,
    required AssetEntity asset,
    required String videoPath,
    required Size videoSize,
  })?
  onMinimizeToMiniPlayer;

  /// Halaman ini aktif dan sedang di mode pemutar.
  final bool playing;
  final VoidCallback onPlay;

  /// Tap di preview (sembunyikan/tampilkan bar).
  final VoidCallback onTap;
  final ValueNotifier<bool> controlsVisible;
  final ValueNotifier<BoxFit> fit;
  final ValueNotifier<bool> ambient;
  final ValueNotifier<CinematicVisualState> cinematic;
  final ValueNotifier<bool> videoLocked;
  final ValueNotifier<int> unlockPromptTrigger;
  final EdgeInsets safePadding;
  final VideoAdjustController adjust;

  @override
  State<_VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<_VideoPage> with WidgetsBindingObserver {
  Player? _player;
  VideoController? _controller;
  bool _ready = false;
  bool _missing = false;

  /// Video tidak bisa dibuka/diputar (codec tidak didukung, file rusak).
  bool _failed = false;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<bool>? _completedSub;
  Timer? _openTimeout;
  String? _videoPath;

  // --- Lanjut Tonton (Fase 8) ---
  DateTime? _lastProgressSavedAt;
  DateTime? _openedWithResumeAt;
  bool _resumeApplied = false;
  bool _wasPlaying = false;
  String? _resumeBannerLabel;
  Timer? _resumeBannerTimer;

  // --- Mode Sinematik per sesi video (MATI / AKTIF / DITANGGUHKAN) ---
  bool _manualCinematic = false;
  bool _manualOverride = false;
  bool _orientationLocked = false;
  bool _orientationLockedByVideoLock = false;
  bool _transitionBusy = false;
  Orientation? _lastOrientation;
  Orientation? _orientationBeforeCinematic;
  bool _rotatedOnEnter = false;
  bool _autoRotateAtEnter = false;
  bool _awaitingSensorRelease = false;
  Completer<void>? _rotationWaiter;
  Orientation? _waitingOrientation;
  Timer? _resumeAfterRotateTimer;

  /// Sensor rotasi fisik HP (hanya aktif selama Mode Sinematik menyala).
  StreamSubscription<Orientation>? _physicalOrientationSub;

  /// Tombol putar layar melayang (~3 dtk) saat auto-rotate sistem mati dan HP
  /// diputar berlawanan selama sinematik.
  final ValueNotifier<Orientation?> _rotateSuggestion = ValueNotifier(null);
  Timer? _rotateSuggestionTimer;

  /// Pesan chip 2 detik sekali pakai saat pertama kali rotasi otomatis.
  final ValueNotifier<String?> _rotateHint = ValueNotifier(null);
  Timer? _rotateHintTimer;

  /// Filter warna GPU sementara per sesi video (`F9b-gvf`).
  final ValueNotifier<PhotoEdit> _colorEdit = ValueNotifier<PhotoEdit>(
    PhotoEdit.original,
  );

  /// State sinkronisasi & subtitle eksternal per sesi video (`F11a-gvf`).
  final TrackSyncState _syncState = TrackSyncState();
  final ValueNotifier<int> _subDelayMs = ValueNotifier<int>(0);
  final ValueNotifier<int> _audioDelayMs = ValueNotifier<int>(0);
  final ValueNotifier<List<ExternalSubtitleFile>> _sidecarSubtitles =
      ValueNotifier<List<ExternalSubtitleFile>>(const []);
  final ValueNotifier<List<ExternalSubtitleFile>> _externalSubtitles =
      ValueNotifier<List<ExternalSubtitleFile>>(const []);
  final ValueNotifier<String?> _activeExternalSubPath = ValueNotifier<String?>(
    null,
  );
  final ValueNotifier<Tracks?> _nativeTracks = ValueNotifier<Tracks?>(null);
  final ValueNotifier<Track?> _nativeActiveTrack = ValueNotifier<Track?>(null);
  final Set<String> _pickedTempSubPaths = {};
  Timer? _trackRefreshTimer;
  StreamSubscription<Tracks>? _tracksSub;

  // --- Lewati Intro & auto-apply bahasa (`F11b-lib`) ---
  MpvChapter? _introChapter;
  bool _relativeSkipDismissed = false;
  bool _autoAudioApplied = false;
  bool _autoSubApplied = false;
  final ValueNotifier<IntroSkipAction?> _skipIntroAction = ValueNotifier(null);
  EpisodeIntroStore? _episodeIntroStore;

  // --- Background Play, PiP & CTD (`F11c-gvf`) ---
  StreamSubscription<MediaPlaybackEvent>? _playbackEventSub;
  StreamSubscription<PipEvent>? _pipEventSub;
  bool _enteringPip = false;
  Timer? _enteringPipTimer;
  bool _videoTrackDisabledForBg = false;
  bool _bgNotificationActive = false;
  AppLifecycleState? _lastLifecycleState;
  DateTime? _lastNotifSyncAt;

  // --- Deteksi Momen Auto-Beat & Scene (`F12a-gvf`) ---
  final ValueNotifier<List<MomentMarker>> _momentMarkers =
      ValueNotifier<List<MomentMarker>>(const []);
  final ValueNotifier<MomentDetectionProgress?> _momentProgress =
      ValueNotifier<MomentDetectionProgress?>(null);
  MomentDetectionMode _lastMomentMode = MomentDetectionMode.all;
  MomentDetectionHandle? _momentHandle;

  /// Gambar diam untuk preview (sebelum pemutar pernah dibuka).
  Future<Uint8List?>? _poster;
  late final Widget? _thumb = _cachedThumb(widget.asset);

  /// Batas lapisan video saja (tanpa kontrol) untuk thumbnail screenshot
  /// instan dari layar dan ambient.
  final GlobalKey _frameKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.videoLocked.addListener(_onVideoLockedChanged);
    VideoThumbs.instance.customCoverChanges.addListener(_onCustomCoverChanged);
    if (!widget.isPrivateVault) {
      _playbackEventSub = MediaPlaybackBridge.instance.playbackEvents.listen(
        _handleMediaPlaybackEvent,
      );
      _pipEventSub = MediaPlaybackBridge.instance.pipEvents.listen(
        _handlePipEvent,
      );
    }
    if (widget.playing) _startPlayback();
  }

  void _onEpisodeIntrosChanged() {
    if (!mounted) return;
    _updateSkipIntroAction();
  }

  void _onCustomCoverChanged() {
    if (!mounted) return;
    final change = VideoThumbs.instance.customCoverChanges.value;
    if (change.assetId != null && change.assetId != widget.asset.id) return;
    setState(() {
      _poster = _loadPoster();
    });
  }

  Future<void> _openCoverPicker(Duration position) async {
    final path = _videoPath;
    if (path == null || path.isEmpty || !mounted) return;
    final total =
        _player?.state.duration ?? Duration(seconds: widget.asset.duration);
    await showVideoCoverPickerSheet(
      context,
      asset: widget.asset,
      videoPath: path,
      currentPosition: position,
      totalDuration: total,
    );
  }

  Future<void> _setMpvProperty(Player player, String key, String value) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty(key, value);
      } catch (e) {
        debugPrint('[Viewer] setProperty $key=$value gagal: $e');
      }
    }
  }

  void _resetTrackDelays({Player? target}) {
    _syncState.resetAll();
    _subDelayMs.value = 0;
    _audioDelayMs.value = 0;
    final player = target ?? _player;
    if (player != null) {
      unawaited(_setMpvProperty(player, 'sub-delay', '0'));
      unawaited(_setMpvProperty(player, 'audio-delay', '0'));
    }
  }

  Future<void> _detectSidecarSubtitles(String videoPath) async {
    final found = await SubtitlePickerService.detectSidecarSubtitles(
      videoPath,
      relativePath: widget.asset.relativePath,
      title: widget.asset.title,
    );
    if (!mounted || _videoPath != videoPath) return;
    for (final file in found) {
      if (file.isTemp) _pickedTempSubPaths.add(file.path);
    }
    _sidecarSubtitles.value = found;
  }

  Future<void> _selectExternalSubtitle(ExternalSubtitleFile file) async {
    final player = _player;
    if (player == null) return;
    try {
      await player.setSubtitleTrack(
        SubtitleTrack.uri(file.path, title: file.name),
      );
      if (mounted) _activeExternalSubPath.value = file.path;
    } catch (e) {
      debugPrint('[Viewer] muat subtitle eksternal gagal: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Gagal memuat file subtitle.')),
        );
      }
    }
  }

  Future<void> _pickExternalSubtitle() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final res = await SubtitlePickerService.pickExternalSubtitle();
      if (!mounted) return;
      switch (res) {
        case CancelledSubtitlePick():
          return;
        case UnsupportedSubtitleFormat(:final name):
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                'Format "$name" belum didukung. Pilih .srt, .ass, .ssa, atau .vtt.',
              ),
            ),
          );
          return;
        case SubtitleFileTooLarge(:final name):
          messenger.showSnackBar(
            SnackBar(content: Text('File "$name" terlalu besar (> 25 MB).')),
          );
          return;
        case PickedSubtitle(:final file):
          _pickedTempSubPaths.add(file.path);
          final next = [
            for (final existing in _externalSubtitles.value)
              if (existing.path != file.path) existing,
            file,
          ];
          _externalSubtitles.value = next;
          await _selectExternalSubtitle(file);
      }
    } catch (e) {
      debugPrint('[Viewer] pilih subtitle gagal: $e');
      if (mounted) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Gagal membuka file subtitle.')),
        );
      }
    }
  }

  AlbumMarathonPrefs? _marathonPrefs() {
    final key = widget.albumKey;
    if (key == null || !mounted) return null;
    return MarathonPrefsScope.maybeOf(context)?.prefsOf(key);
  }

  void _updateSkipIntroAction() {
    final player = _player;
    if (player == null || !_ready || !widget.playing || !mounted) {
      if (_skipIntroAction.value != null) _skipIntroAction.value = null;
      return;
    }
    final prefs = _marathonPrefs();
    final durationMs = player.state.duration.inMilliseconds > 0
        ? player.state.duration.inMilliseconds
        : widget.asset.duration * 1000;
    final detectedIntro = _episodeIntroStore
        ?.introOf(widget.asset.id)
        ?.toChapter();
    final next = evaluateIntroSkip(
      positionMs: player.state.position.inMilliseconds,
      durationMs: durationMs,
      introSkipEnabled: prefs?.introSkipEnabled ?? false,
      introDurationMs:
          prefs?.introDurationMs ?? AlbumMarathonPrefs.defaultIntroDurationMs,
      useMkvChapters: prefs?.useMkvChapters ?? true,
      introChapter: _introChapter,
      detectedIntro: detectedIntro,
      relativeDismissed: _relativeSkipDismissed,
    );
    final prev = _skipIntroAction.value;
    if (prev?.kind != next?.kind ||
        prev?.label != next?.label ||
        prev?.targetMs != next?.targetMs) {
      _skipIntroAction.value = next;
    }
  }

  void _onSkipIntroTapped() {
    final player = _player;
    final action = _skipIntroAction.value;
    if (player == null || action == null) return;
    if (action.kind == IntroSkipKind.relative) {
      _relativeSkipDismissed = true;
    }
    _skipIntroAction.value = null;
    unawaited(player.seek(Duration(milliseconds: action.targetMs)));
  }

  void _maybeAutoApplyPreferredTracks(Player player) {
    if (!mounted || _player != player) return;
    final prefs = _marathonPrefs();
    if (prefs == null) return;
    final tracks = resolveEffectiveTracks(
      player.state.tracks,
      _nativeTracks.value,
    );

    if (!_autoAudioApplied &&
        prefs.preferredAudioLang != null &&
        prefs.preferredAudioLang!.isNotEmpty &&
        filterAudioTracks(tracks.audio).isNotEmpty) {
      final matched = matchPreferredAudioTrack(
        tracks.audio,
        prefs.preferredAudioLang,
      );
      _autoAudioApplied = true;
      if (matched != null && player.state.track.audio.id != matched.id) {
        unawaited(player.setAudioTrack(matched));
        final cur = _nativeActiveTrack.value ?? player.state.track;
        _nativeActiveTrack.value = cur.copyWith(audio: matched);
      }
    }

    if (!_autoSubApplied &&
        prefs.preferredSubLang != null &&
        prefs.preferredSubLang!.isNotEmpty) {
      final isOff =
          prefs.preferredSubLang!.trim().toLowerCase() ==
          AlbumMarathonPrefs.subOffValue;
      if (isOff || filterSubtitleTracks(tracks.subtitle).isNotEmpty) {
        final matched = matchPreferredSubtitleTrack(
          tracks.subtitle,
          prefs.preferredSubLang,
        );
        _autoSubApplied = true;
        if (matched != null && player.state.track.subtitle.id != matched.id) {
          unawaited(player.setSubtitleTrack(matched));
          final cur = _nativeActiveTrack.value ?? player.state.track;
          _nativeActiveTrack.value = cur.copyWith(subtitle: matched);
        }
      }
    }
  }

  Future<void> _refreshTracksFromMpv(Player player) async {
    if (!mounted || _player != player) return;
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      final results = await Future.wait<String>([
        platform.getProperty('track-list'),
        platform.getProperty('chapter-list').catchError((_) => ''),
      ]);
      final parsed = parseMpvTracksJson(results[0]);
      final durMs = player.state.duration.inMilliseconds > 0
          ? player.state.duration.inMilliseconds
          : widget.asset.duration * 1000;
      final chapters = parseMpvChaptersJson(
        results[1],
        videoDurationMs: durMs > 0 ? durMs : null,
      );
      if (!mounted || _player != player) return;
      if (parsed != null) {
        _nativeTracks.value = parsed.tracks;
        _nativeActiveTrack.value = parsed.active;
      }
      _introChapter = findIntroChapter(chapters);
      _maybeAutoApplyPreferredTracks(player);
      _updateSkipIntroAction();
    } catch (e) {
      debugPrint('[Viewer] baca track-list/chapter-list gagal: $e');
    }
  }

  void _scheduleTrackRefresh(Player player) {
    _trackRefreshTimer?.cancel();
    unawaited(_refreshTracksFromMpv(player));
    _trackRefreshTimer = Timer(const Duration(milliseconds: 650), () {
      if (!mounted || _player != player) return;
      final hasStreamTracks =
          filterAudioTracks(player.state.tracks.audio).isNotEmpty ||
          filterSubtitleTracks(player.state.tracks.subtitle).isNotEmpty;
      if (!hasStreamTracks || _nativeTracks.value == null) {
        unawaited(_refreshTracksFromMpv(player));
      }
    });
  }

  void _openAudioSubtitleSheet() {
    final player = _player;
    if (player == null || !_ready || !mounted) return;
    unawaited(_refreshTracksFromMpv(player));
    unawaited(
      showAudioSubtitleSheet(
        context,
        player: player,
        subDelayMs: _subDelayMs,
        audioDelayMs: _audioDelayMs,
        sidecarSubtitles: _sidecarSubtitles,
        externalSubtitles: _externalSubtitles,
        activeExternalSubPath: _activeExternalSubPath,
        fallbackTracks: _nativeTracks,
        fallbackActiveTrack: _nativeActiveTrack,
        onSelectAudioTrack: (track) async {
          _autoAudioApplied = true;
          await player.setAudioTrack(track);
          if (mounted) {
            final current = _nativeActiveTrack.value;
            _nativeActiveTrack.value = (current ?? player.state.track).copyWith(
              audio: track,
            );
          }
        },
        onSelectSubtitleTrack: (track) async {
          _autoSubApplied = true;
          _activeExternalSubPath.value = null;
          await player.setSubtitleTrack(track);
          if (mounted) {
            final current = _nativeActiveTrack.value;
            _nativeActiveTrack.value = (current ?? player.state.track).copyWith(
              subtitle: track,
            );
          }
        },
        onSelectExternalSubtitle: _selectExternalSubtitle,
        onPickExternalSubtitle: _pickExternalSubtitle,
        onStepSubDelay: (delta) async {
          final next = _syncState.stepSub(delta);
          _subDelayMs.value = next;
          await _setMpvProperty(
            player,
            'sub-delay',
            MediaSyncDelay.toMpvProperty(next),
          );
        },
        onResetSubDelay: () async {
          _syncState.subDelayMs = 0;
          _subDelayMs.value = 0;
          await _setMpvProperty(player, 'sub-delay', '0');
        },
        onStepAudioDelay: (delta) async {
          final next = _syncState.stepAudio(delta);
          _audioDelayMs.value = next;
          await _setMpvProperty(
            player,
            'audio-delay',
            MediaSyncDelay.toMpvProperty(next),
          );
        },
        onResetAudioDelay: () async {
          _syncState.audioDelayMs = 0;
          _audioDelayMs.value = 0;
          await _setMpvProperty(player, 'audio-delay', '0');
        },
      ),
    );
  }

  void _onVideoLockedChanged() {
    if (!mounted) return;
    if (widget.videoLocked.value && widget.playing) {
      _rotateSuggestionTimer?.cancel();
      if (_rotateSuggestion.value != null) _rotateSuggestion.value = null;
      if (!_orientationLocked) {
        final portrait =
            MediaQuery.orientationOf(context) == Orientation.portrait;
        _orientationLockedByVideoLock = true;
        unawaited(
          SystemChrome.setPreferredOrientations(
            portrait
                ? const [DeviceOrientation.portraitUp]
                : const [
                    DeviceOrientation.landscapeLeft,
                    DeviceOrientation.landscapeRight,
                  ],
          ),
        );
      }
      return;
    }

    if (!widget.videoLocked.value && _orientationLockedByVideoLock) {
      _orientationLockedByVideoLock = false;
      if (!_orientationLocked) {
        unawaited(
          SystemRotationSettings.isAutoRotateEnabled().then((enabled) {
            if (enabled && mounted) {
              SystemChrome.setPreferredOrientations(const []);
            }
          }),
        );
      }
    }
  }

  Future<void> _syncBackgroundNotification({required bool isPlaying}) async {
    final player = _player;
    if (player == null || widget.isPrivateVault) return;
    _lastNotifSyncAt = DateTime.now();
    final duration = player.state.duration > Duration.zero
        ? player.state.duration
        : Duration(seconds: widget.asset.duration);
    await MediaPlaybackBridge.instance.startOrUpdateBackgroundNotification(
      isPrivateVault: widget.isPrivateVault,
      title: widget.asset.title ?? 'Video',
      duration: duration,
      position: player.state.position,
      isPlaying: isPlaying,
      canSkipPrev: widget.canSkipPrev,
      canSkipNext: widget.canSkipNext,
    );
  }

  void _stopBackgroundNotificationAndRestoreVideo() {
    _enteringPip = false;
    _enteringPipTimer?.cancel();
    _enteringPipTimer = null;
    final player = _player;
    if (_videoTrackDisabledForBg && player != null) {
      _videoTrackDisabledForBg = false;
      unawaited(
        MediaPlaybackBridge.instance.setVideoTrackEnabled(
          player,
          enabled: true,
        ),
      );
    }
    if (_bgNotificationActive) {
      _bgNotificationActive = false;
      unawaited(MediaPlaybackBridge.instance.stopBackgroundNotification());
    }
  }

  void _handleMediaPlaybackEvent(MediaPlaybackEvent event) {
    final player = _player;
    if (!mounted || !widget.playing || player == null) return;
    switch (event) {
      case MediaPlayEvent():
        unawaited(player.play());
        if (_bgNotificationActive) {
          unawaited(_syncBackgroundNotification(isPlaying: true));
        }
      case MediaPauseEvent():
        unawaited(player.pause());
        if (_bgNotificationActive) {
          unawaited(_syncBackgroundNotification(isPlaying: false));
        }
      case MediaTogglePlayPauseEvent():
        final nextPlaying = !player.state.playing;
        unawaited(player.playOrPause());
        if (_bgNotificationActive) {
          unawaited(_syncBackgroundNotification(isPlaying: nextPlaying));
        }
      case MediaSeekByEvent(:final deltaMs):
        final dur = player.state.duration;
        var target = player.state.position + Duration(milliseconds: deltaMs);
        if (target < Duration.zero) target = Duration.zero;
        if (dur > Duration.zero && target > dur) target = dur;
        unawaited(player.seek(target));
        if (_bgNotificationActive) {
          unawaited(
            _syncBackgroundNotification(isPlaying: player.state.playing),
          );
        }
      case MediaSeekToEvent(:final positionMs):
        final dur = player.state.duration;
        var target = Duration(milliseconds: positionMs);
        if (target < Duration.zero) target = Duration.zero;
        if (dur > Duration.zero && target > dur) target = dur;
        unawaited(player.seek(target));
        if (_bgNotificationActive) {
          unawaited(
            _syncBackgroundNotification(isPlaying: player.state.playing),
          );
        }
      case MediaSkipNextEvent():
        widget.onSkipNextVideo?.call();
      case MediaSkipPreviousEvent():
        widget.onSkipPrevVideo?.call();
      case MediaStopEvent():
        unawaited(player.pause());
        _stopBackgroundNotificationAndRestoreVideo();
    }
  }

  void _handlePipEvent(PipEvent event) {
    final player = _player;
    if (!mounted || !widget.playing || player == null) return;
    switch (event) {
      case PipModeChangedEvent(:final inPip):
        _enteringPip = false;
        _enteringPipTimer?.cancel();
        _enteringPipTimer = null;
        widget.inPipMode.value = inPip;
        if (inPip) {
          widget.controlsVisible.value = false;
          unawaited(
            MediaPlaybackBridge.instance.updatePipActions(
              isPrivateVault: widget.isPrivateVault,
              isPlaying: player.state.playing,
            ),
          );
        } else if (_lastLifecycleState == AppLifecycleState.paused ||
            _lastLifecycleState == AppLifecycleState.hidden) {
          final action = evaluatePlayerBackgroundTransition(
            lifecycleState: _lastLifecycleState!,
            isPlaying: player.state.playing,
            backgroundPlayEnabled: widget.backgroundPlayEnabled,
            isPrivateVault: widget.isPrivateVault,
            inPipMode: false,
          );
          if (action.pausePlayer) {
            unawaited(player.pause());
          } else {
            if (action.disableVideoTrack) {
              _videoTrackDisabledForBg = true;
              unawaited(
                MediaPlaybackBridge.instance.setVideoTrackEnabled(
                  player,
                  enabled: false,
                ),
              );
            }
            if (action.startOrUpdateNotification) {
              _bgNotificationActive = true;
              unawaited(_syncBackgroundNotification(isPlaying: true));
            }
          }
        }
      case PipTogglePlayPauseEvent():
        unawaited(player.playOrPause());
    }
  }

  Future<void> _enterPip() async {
    final player = _player;
    final controller = _controller;
    if (player == null ||
        controller == null ||
        !_ready ||
        !mounted ||
        widget.isPrivateVault) {
      return;
    }
    final size = _videoSize(player, controller.rect.value);
    final minimize = widget.onMinimizeToMiniPlayer;
    if (minimize != null && MiniPlayerScope.maybeOf(context) != null) {
      // Serahkan kepemilikan Player ke In-App Floating Mini-Player lalu tutup
      // layar penuh viewer agar pengguna kembali ke tab Gambar/Album/Jelajah.
      _openTimeout?.cancel();
      _trackRefreshTimer?.cancel();
      _resumeBannerTimer?.cancel();
      _cancelMomentScan(clearMarkers: true);
      _stopBackgroundNotificationAndRestoreVideo();
      unawaited(_errorSub?.cancel());
      unawaited(_positionSub?.cancel());
      unawaited(_tracksSub?.cancel());
      unawaited(_playingSub?.cancel());
      unawaited(_completedSub?.cancel());
      unawaited(_playbackEventSub?.cancel());
      unawaited(_pipEventSub?.cancel());
      _errorSub = null;
      _positionSub = null;
      _tracksSub = null;
      _playingSub = null;
      _completedSub = null;
      _playbackEventSub = null;
      _pipEventSub = null;
      final transferredPath = _videoPath ?? '';
      _player = null;
      _controller = null;
      _ready = false;
      minimize(
        player: player,
        controller: controller,
        asset: widget.asset,
        videoPath: transferredPath,
        videoSize: size,
      );
      return;
    }

    final w = size.width > 0 ? size.width.round() : (player.state.width ?? 16);
    final h = size.height > 0
        ? size.height.round()
        : (player.state.height ?? 9);
    _enteringPip = true;
    _enteringPipTimer?.cancel();
    _enteringPipTimer = Timer(const Duration(seconds: 2), () {
      _enteringPip = false;
    });
    final ok = await MediaPlaybackBridge.instance.enterPip(
      isPrivateVault: widget.isPrivateVault,
      aspectWidth: w,
      aspectHeight: h,
      isPlaying: player.state.playing,
    );
    if (!ok) {
      _enteringPip = false;
      _enteringPipTimer?.cancel();
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text('Picture-in-Picture tidak tersedia.'),
            ),
          );
      }
    }
  }

  void _openCtd() {
    if (!mounted) return;
    unawaited(
      showCtdSheet(
        context,
        onOpenAudioOutput: () =>
            MediaPlaybackBridge.instance.openAudioOutputSwitcher(),
        onOpenCast: () => MediaPlaybackBridge.instance.openCastSettings(),
      ),
    );
  }

  void _cancelMomentScan({bool clearMarkers = false}) {
    final handle = _momentHandle;
    _momentHandle = null;
    handle?.cancel();
    if (_momentProgress.value != null) _momentProgress.value = null;
    if (clearMarkers && _momentMarkers.value.isNotEmpty) {
      _momentMarkers.value = const [];
    }
  }

  Future<void> _openMomentDetectionSheet() async {
    if (!mounted || !_ready) return;
    final action = await showMomentDetectionSheet(
      context,
      hasMarkers: _momentMarkers.value.isNotEmpty,
      currentMode: _lastMomentMode,
      markerCount: _momentMarkers.value.length,
      isScanning: _momentProgress.value != null,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case HideMomentMarkers():
        _cancelMomentScan(clearMarkers: true);
      case StartMomentScan(:final mode, :final forceRefresh):
        unawaited(_startMomentScan(mode, forceRefresh: forceRefresh));
    }
  }

  Future<void> _startMomentScan(
    MomentDetectionMode mode, {
    bool forceRefresh = false,
  }) async {
    final path = _videoPath;
    if (path == null || path.isEmpty || !mounted) return;
    _cancelMomentScan();
    final handle = MomentDetectionHandle();
    _momentHandle = handle;
    _lastMomentMode = mode;
    _momentProgress.value = const MomentDetectionProgress(
      fraction: 0.0,
      stageLabel: 'Menyiapkan…',
    );
    final player = _player;
    final durMs = (player != null && player.state.duration.inMilliseconds > 0)
        ? player.state.duration.inMilliseconds
        : widget.asset.duration * 1000;
    final result = await detectVideoMoments(
      videoPath: path,
      mode: mode,
      totalDurationMs: durMs,
      isPrivateVault: widget.isPrivateVault,
      forceRefresh: forceRefresh,
      handle: handle,
      onProgress: (p) {
        if (!mounted || _momentHandle != handle) return;
        _momentProgress.value = p;
      },
    );
    if (!mounted || _momentHandle != handle) return;
    if (result.status == MomentDetectionStatus.completed) {
      _momentProgress.value = const MomentDetectionProgress(
        fraction: 1.0,
        stageLabel: 'Selesai',
      );
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (!mounted || _momentHandle != handle) return;
    }
    _momentHandle = null;
    _momentProgress.value = null;

    switch (result.status) {
      case MomentDetectionStatus.completed:
        _momentMarkers.value = result.markers;
        if (result.markers.isEmpty) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(
                behavior: SnackBarBehavior.floating,
                content: Text(
                  'Tidak ada beat atau perubahan adegan yang terdeteksi.',
                ),
              ),
            );
        }
      case MomentDetectionStatus.cancelled:
        break;
      case MomentDetectionStatus.engineUnavailable ||
          MomentDetectionStatus.fileMissing ||
          MomentDetectionStatus.failed:
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text(result.errorMessage ?? 'Deteksi momen gagal.'),
            ),
          );
    }
  }

  void _jumpToMoment(int delta) {
    final player = _player;
    final markers = _momentMarkers.value;
    if (player == null || markers.isEmpty) return;
    final posMs = player.state.position.inMilliseconds;
    final target = delta < 0
        ? findPreviousMoment(markers, posMs)
        : findNextMoment(markers, posMs);
    if (target == null) return;
    unawaited(player.seek(Duration(milliseconds: target.timestampMs)));
  }

  ClipBasketItem? _addMomentClipToBasket() {
    final player = _player;
    final basket = ClipBasketScope.maybeOf(context);
    if (player == null || basket == null || !mounted) return null;
    final durMs = player.state.duration.inMilliseconds > 0
        ? player.state.duration.inMilliseconds
        : widget.asset.duration * 1000;
    final range = computeQuickMomentClipRange(
      markers: _momentMarkers.value,
      positionMs: player.state.position.inMilliseconds,
      durationMs: durMs,
    );
    if (range == null) return null;
    return basket.add(
      sourceAssetId: widget.asset.id,
      startMs: range.startMs,
      endMs: range.endMs,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _lastLifecycleState = state;
    final player = _player;
    if (!widget.playing || player == null) return;
    if (state == AppLifecycleState.resumed) {
      _enteringPip = false;
      _enteringPipTimer?.cancel();
      _enteringPipTimer = null;
      _stopBackgroundNotificationAndRestoreVideo();
      return;
    }
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _saveWatchProgress(force: true);
      final action = evaluatePlayerBackgroundTransition(
        lifecycleState: state,
        isPlaying: player.state.playing,
        backgroundPlayEnabled: widget.backgroundPlayEnabled,
        isPrivateVault: widget.isPrivateVault,
        inPipMode: widget.inPipMode.value || _enteringPip,
      );
      if (action.pausePlayer) {
        unawaited(player.pause());
      } else {
        if (action.disableVideoTrack) {
          _videoTrackDisabledForBg = true;
          unawaited(
            MediaPlaybackBridge.instance.setVideoTrackEnabled(
              player,
              enabled: false,
            ),
          );
        }
        if (action.startOrUpdateNotification) {
          _bgNotificationActive = true;
          unawaited(_syncBackgroundNotification(isPlaying: true));
        }
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _poster ??= _loadPoster();
    final nextIntroStore = EpisodeIntroScope.maybeOf(context);
    if (nextIntroStore != _episodeIntroStore) {
      _episodeIntroStore?.removeListener(_onEpisodeIntrosChanged);
      _episodeIntroStore = nextIntroStore;
      _episodeIntroStore?.addListener(_onEpisodeIntrosChanged);
    }
    final orientation = MediaQuery.orientationOf(context);
    final prevOrientation = _lastOrientation;
    _lastOrientation = orientation;

    // Cek apakah rotasi layar yang ditunggu sudah selesai.
    final waiter = _rotationWaiter;
    final target = _waitingOrientation;
    if (waiter != null && !waiter.isCompleted && target == orientation) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!waiter.isCompleted) waiter.complete();
      });
    }

    // Reaksi saat orientasi layar berubah (lewat sensor atau tombol putar).
    if (prevOrientation != null &&
        prevOrientation != orientation &&
        widget.playing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onScreenOrientationChanged(orientation);
      });
    }
  }

  /// Gambar diam seukuran layar (aturan performa #4: tidak decode resolusi
  /// penuh), rasio asli dipertahankan.
  Future<Uint8List?> _loadPoster() async {
    // Thumbnail pintar (sampul / frame terang) bila video ini memakainya.
    final smart = await VideoThumbs.instance.cachedLarge(widget.asset);
    if (smart != null) return smart;
    if (!mounted) return null;
    final media = MediaQuery.of(context);
    final longest = (media.size.longestSide * media.devicePixelRatio)
        .clamp(480.0, 1600.0)
        .round();
    try {
      return await widget.asset.thumbnailDataWithSize(
        ThumbnailSize(longest, longest),
        quality: 90,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  void didUpdateWidget(covariant _VideoPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoLocked != widget.videoLocked) {
      oldWidget.videoLocked.removeListener(_onVideoLockedChanged);
      widget.videoLocked.addListener(_onVideoLockedChanged);
    }
    if (widget.playing && !oldWidget.playing) {
      _startPlayback();
      _syncAutoCinematic(force: true);
    }
    // Keluar pemutar (kembali / swipe): jeda di frame terakhir & reset sesi
    // sinematik serta kecepatan putar ke 1×.
    if (!widget.playing && oldWidget.playing) {
      _saveWatchProgress(force: true);
      _hideResumeBanner();
      _cancelMomentScan(clearMarkers: true);
      _stopBackgroundNotificationAndRestoreVideo();
      _player?.pause();
      if (_player != null && _player!.state.rate != 1.0) {
        unawaited(_player!.setRate(1.0));
      }
      _resetTrackDelays();
      _skipIntroAction.value = null;
      _orientationLockedByVideoLock = false;
      _stopPhysicalOrientationWatch();
      _resumeAfterRotateTimer?.cancel();
      _manualCinematic = false;
      _manualOverride = false;
      _orientationBeforeCinematic = null;
      _rotatedOnEnter = false;
      _awaitingSensorRelease = false;
    }
  }

  void _attachPlayerListeners(Player player) {
    _errorSub = player.stream.error.listen(_onPlayerError);
    _positionSub = player.stream.position.listen((_) {
      _syncAutoCinematic();
      _saveWatchProgress();
      _updateSkipIntroAction();
      if (_bgNotificationActive &&
          (_lastNotifSyncAt == null ||
              DateTime.now().difference(_lastNotifSyncAt!) >=
                  const Duration(seconds: 1))) {
        unawaited(_syncBackgroundNotification(isPlaying: player.state.playing));
      }
    });
    _tracksSub = player.stream.tracks.listen((_) {
      _maybeAutoApplyPreferredTracks(player);
    });
    _playingSub = player.stream.playing.listen((playing) {
      if (_wasPlaying && !playing) {
        _saveWatchProgress(force: true);
      }
      _wasPlaying = playing;
      if (widget.inPipMode.value) {
        unawaited(
          MediaPlaybackBridge.instance.updatePipActions(
            isPrivateVault: widget.isPrivateVault,
            isPlaying: playing,
          ),
        );
      }
      if (_bgNotificationActive) {
        unawaited(_syncBackgroundNotification(isPlaying: playing));
      }
    });
    _completedSub = player.stream.completed.listen((done) {
      if (!done) return;
      if (player.state.playlistMode == PlaylistMode.single) return;
      if (mounted) {
        WatchProgressScope.maybeOf(context)?.clear(widget.asset.id);
      }
      widget.onCompleted?.call();
    });
  }

  void _startPlayback() {
    if (_failed) return;
    if (_player == null) {
      final handoff = widget.initialHandoff;
      if (handoff != null && handoff.assetId == widget.asset.id) {
        widget.onHandoffConsumed?.call();
        final player = handoff.player;
        _player = player;
        _controller = handoff.controller;
        _videoPath = handoff.videoPath;
        _ready = true;
        _resumeApplied = true;
        _wasPlaying = player.state.playing;
        _attachPlayerListeners(player);
        _scheduleTrackRefresh(player);
        if (_videoPath != null && _videoPath!.isNotEmpty) {
          unawaited(_detectSidecarSubtitles(_videoPath!));
        }
        if (mounted) setState(() {});
        return;
      }

      // Pastikan tidak ada mini-player lain yang tetap berputar di latar.
      final miniPlayer = MiniPlayerScope.maybeOf(context);
      if (miniPlayer != null && miniPlayer.isActive) {
        miniPlayer.close();
      }

      ensureMediaKitInitialized();
      final player = Player();
      _player = player;
      _controller = VideoController(player);
      _attachPlayerListeners(player);
      unawaited(
        PlayerPrefs.loadLoopDefault().then((loop) {
          if (loop && mounted && _player == player) {
            return player.setPlaylistMode(PlaylistMode.single);
          }
        }),
      );
      _open();
    } else if (_ready) {
      _player!.play();
    }
  }

  Future<void> _open() async {
    File? file;
    try {
      file = await widget.asset.file;
    } catch (_) {}
    if (!mounted) return;
    if (file == null || !file.existsSync()) {
      // Sudah dihapus (mis. oleh aplikasi lain selagi di latar belakang).
      setState(() => _missing = true);
      return;
    }
    _videoPath = file.path;
    _activeExternalSubPath.value = null;
    _sidecarSubtitles.value = const [];
    _externalSubtitles.value = const [];
    _nativeTracks.value = null;
    _nativeActiveTrack.value = null;
    _introChapter = null;
    _relativeSkipDismissed = false;
    _autoAudioApplied = false;
    _autoSubApplied = false;
    _skipIntroAction.value = null;
    unawaited(SubtitlePickerService.cleanupStaleCache());
    unawaited(_detectSidecarSubtitles(file.path));
    // Tidak ada video yang terbaca dalam 8 detik → anggap gagal.
    _openTimeout = Timer(const Duration(seconds: 8), () {
      if (!_hasVideo) _fail('timeout buka');
    });
    final resume = _resumeTarget();
    try {
      // Buka dalam keadaan jeda, lalu play() eksplisit. Dengan
      // open(play: true), event `pause` dari mpv bisa datang terlambat dan
      // membuat state.playing = false padahal video berputar.
      // Teruskan `start: resume` langsung ke libmpv agar posisi lanjut
      // diterapkan secara native tanpa race condition seek() setelah open().
      await _player!.open(Media(file.path, start: resume), play: false);
      _resetTrackDelays(target: _player);
    } catch (e) {
      _fail(e);
      return;
    }
    if (!mounted || _failed) return;
    setState(() => _ready = true);
    if (resume != null) {
      _resumeApplied = true;
      _openedWithResumeAt = DateTime.now();
      _lastProgressSavedAt = _openedWithResumeAt;
      _showResumeBanner(resume);
    }
    if (widget.playing && mounted && !_failed) await _player!.play();
    if (mounted && _player != null && !_failed) {
      _scheduleTrackRefresh(_player!);
    }
  }

  Duration? _resumeTarget() {
    if (_resumeApplied || !mounted) return null;
    final store = WatchProgressScope.maybeOf(context);
    final saved = store?.progressOf(widget.asset.id);
    if (saved == null || !saved.shouldResume) return null;
    return saved.position;
  }

  void _showResumeBanner(Duration position) {
    _resumeBannerTimer?.cancel();
    final m = position.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = position.inSeconds.remainder(60).toString().padLeft(2, '0');
    final label = position.inHours > 0 ? '${position.inHours}:$m:$s' : '$m:$s';
    setState(() => _resumeBannerLabel = label);
    _resumeBannerTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _resumeBannerLabel = null);
    });
  }

  void _hideResumeBanner() {
    _resumeBannerTimer?.cancel();
    _resumeBannerTimer = null;
    if (_resumeBannerLabel != null && mounted) {
      setState(() => _resumeBannerLabel = null);
    } else {
      _resumeBannerLabel = null;
    }
  }

  void _restartFromBeginning() {
    _hideResumeBanner();
    WatchProgressScope.maybeOf(context)?.clear(widget.asset.id);
    _player?.seek(Duration.zero);
  }

  void _saveWatchProgress({bool force = false}) {
    final player = _player;
    if (player == null || !_ready || !mounted) return;
    final duration = player.state.duration;
    if (duration.inMilliseconds < WatchProgress.minDurationMs) return;
    final posMs = player.state.position.inMilliseconds;
    // Abaikan posisi 0 ms sesaat setelah buka resume agar progres tersimpan
    // tidak terhapus sebelum libmpv selesai seek ke posisi `start`.
    if (_resumeApplied &&
        _openedWithResumeAt != null &&
        posMs == 0 &&
        DateTime.now().difference(_openedWithResumeAt!) <
            const Duration(seconds: 2)) {
      return;
    }
    final now = DateTime.now();
    if (!force &&
        _lastProgressSavedAt != null &&
        now.difference(_lastProgressSavedAt!) < const Duration(seconds: 5)) {
      return;
    }
    _lastProgressSavedAt = now;
    WatchProgressScope.maybeOf(
      context,
    )?.record(widget.asset.id, posMs, duration.inMilliseconds);
  }

  /// Dimensi atau durasi sudah terbaca = video bisa di-decode.
  bool get _hasVideo {
    final state = _player?.state;
    if (state == null) return false;
    return (state.width ?? 0) > 0 || state.duration > Duration.zero;
  }

  /// Error mpv. Peringatan saat video sudah berjalan diabaikan. Error
  /// sebelum video terbaca bisa juga tidak fatal (mis. decoder hardware
  /// gagal lalu mpv pindah ke decoder CPU), jadi dicek lagi sebentar
  /// kemudian.
  void _onPlayerError(String error) {
    debugPrint('[Viewer] mpv: $error');
    if (_hasVideo) return;
    Timer(const Duration(milliseconds: 1500), () {
      if (!_hasVideo) _fail(error);
    });
  }

  void _fail(Object reason) {
    if (!mounted || _failed) return;
    debugPrint('[Viewer] video gagal: $reason');
    _openTimeout?.cancel();
    _errorSub?.cancel();
    _player?.dispose();
    setState(() {
      _failed = true;
      _player = null;
      _controller = null;
      _ready = false;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.videoLocked.removeListener(_onVideoLockedChanged);
    VideoThumbs.instance.customCoverChanges.removeListener(
      _onCustomCoverChanged,
    );
    _episodeIntroStore?.removeListener(_onEpisodeIntrosChanged);
    _saveWatchProgress(force: true);
    _cancelMomentScan();
    _momentMarkers.dispose();
    _momentProgress.dispose();
    _stopBackgroundNotificationAndRestoreVideo();
    _playbackEventSub?.cancel();
    _pipEventSub?.cancel();
    _enteringPipTimer?.cancel();
    _resumeBannerTimer?.cancel();
    _openTimeout?.cancel();
    _rotateHintTimer?.cancel();
    _rotateHint.dispose();
    _colorEdit.dispose();
    _trackRefreshTimer?.cancel();
    _subDelayMs.dispose();
    _audioDelayMs.dispose();
    _sidecarSubtitles.dispose();
    _externalSubtitles.dispose();
    _activeExternalSubPath.dispose();
    _nativeTracks.dispose();
    _nativeActiveTrack.dispose();
    _skipIntroAction.dispose();
    _tracksSub?.cancel();
    if (_pickedTempSubPaths.isNotEmpty) {
      unawaited(
        SubtitlePickerService.deleteTempFiles(List.of(_pickedTempSubPaths)),
      );
      _pickedTempSubPaths.clear();
    }
    _resumeAfterRotateTimer?.cancel();
    _stopPhysicalOrientationWatch();
    _rotateSuggestion.dispose();
    _positionSub?.cancel();
    _playingSub?.cancel();
    _completedSub?.cancel();
    _errorSub?.cancel();
    _player?.dispose();
    super.dispose();
  }

  void _startPhysicalOrientationWatch() {
    if (_physicalOrientationSub != null) return;
    _physicalOrientationSub = SystemRotationSettings.physicalOrientationStream
        .listen(_onPhysicalOrientation, onError: (_) {});
  }

  void _stopPhysicalOrientationWatch() {
    _rotateSuggestionTimer?.cancel();
    _rotateSuggestionTimer = null;
    if (_rotateSuggestion.value != null) _rotateSuggestion.value = null;
    unawaited(_physicalOrientationSub?.cancel());
    _physicalOrientationSub = null;
  }

  void _onPhysicalOrientation(Orientation physical) {
    if (!mounted || !widget.playing || !_manualCinematic) return;
    if (_orientationLocked) {
      _rotateSuggestionTimer?.cancel();
      if (_rotateSuggestion.value != null) _rotateSuggestion.value = null;
      return;
    }
    final current = MediaQuery.orientationOf(context);

    // Saat auto-rotate sistem NYALA: jangan tampilkan tombol putar. Jika
    // sebelumnya layar diputar paksa saat masuk, lepas kunci begitu orientasi
    // fisik HP sudah selaras dengan layar sehingga sensor bebas bekerja.
    if (_autoRotateAtEnter) {
      if (_awaitingSensorRelease && physical == current) {
        _awaitingSensorRelease = false;
        unawaited(SystemChrome.setPreferredOrientations(const []));
      }
      return;
    }

    // Auto-rotate sistem MATI: tampilkan ikon putar 48dp ~3 dtk bila HP
    // diputar ke orientasi berlawanan.
    if (physical == current) {
      _rotateSuggestionTimer?.cancel();
      if (_rotateSuggestion.value != null) _rotateSuggestion.value = null;
      return;
    }
    _rotateSuggestionTimer?.cancel();
    _rotateSuggestion.value = physical;
    _rotateSuggestionTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) _rotateSuggestion.value = null;
    });
  }

  /// Menangani perpindahan otomatis AKTIF ↔ DITANGGUHKAN saat orientasi layar
  /// berubah (lewat sensor maupun tombol putar).
  void _onScreenOrientationChanged(Orientation orientation) {
    if (!_manualOverride) {
      _syncAutoCinematic(force: true);
    }
    if (!_manualCinematic || _transitionBusy) return;
    final player = _player;
    final videoPortrait = player != null
        ? _isPortraitVideo(player, _controller?.rect.value)
        : widget.asset.orientatedHeight > widget.asset.orientatedWidth;
    final matches = videoPortrait == (orientation == Orientation.portrait);
    _resumeAfterRotateTimer?.cancel();

    if (!matches) {
      // Rotasi → DITANGGUHKAN: tanpa animasi, langsung ke ukuran tampilan
      // pilihan pengguna.
      widget.cinematic.value = const CinematicVisualState(
        active: false,
        transitionMs: 0,
        transition: CinematicTransitionKind.instant,
        buttonState: CinematicButtonState.suspended,
      );
      return;
    }

    // Rotasi → AKTIF lagi (dari DITANGGUHKAN): tunggu rotasi selesai dulu,
    // lalu zoom langsung ke posisi akhir + bar fade-in 150 ms.
    if (widget.cinematic.value.buttonState == CinematicButtonState.suspended) {
      final disableAnim = MediaQuery.disableAnimationsOf(context);
      void activate() {
        if (!mounted || !_manualCinematic) return;
        widget.cinematic.value = CinematicVisualState(
          active: true,
          barPct: kCinematicBarPct,
          transitionMs: disableAnim ? 0 : kCinematicResumeFadeMs,
          transition: disableAnim
              ? CinematicTransitionKind.instant
              : CinematicTransitionKind.resumeFade,
          buttonState: CinematicButtonState.active,
        );
      }

      if (disableAnim) {
        activate();
      } else {
        _resumeAfterRotateTimer = Timer(
          const Duration(milliseconds: 320),
          activate,
        );
      }
    }
  }

  /// Ketuk tombol putar melayang (~3 dtk, saat auto-rotate mati): putar layar
  /// ke orientasi fisik; status otomatis pindah ke DITANGGUHKAN / AKTIF.
  Future<void> _applyRotateSuggestion() async {
    final target = _rotateSuggestion.value;
    if (target == null || _transitionBusy || !mounted) return;
    _rotateSuggestionTimer?.cancel();
    _rotateSuggestion.value = null;
    await SystemChrome.setPreferredOrientations(
      target == Orientation.portrait
          ? const [DeviceOrientation.portraitUp]
          : const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ],
    );
  }

  /// Ukuran asli video yang sudah memperhitungkan rotasi metadata MediaStore.
  Size _videoSize(Player player, Rect? rect) {
    final size = widget.asset.orientatedSize;
    if (size.width > 0 && size.height > 0) return size;
    if (rect != null && rect.width > 0 && rect.height > 0) return rect.size;
    final w = (player.state.width ?? 0).toDouble();
    final h = (player.state.height ?? 0).toDouble();
    return Size(w, h);
  }

  /// Deteksi apakah video berorientasi portrait (tinggi > lebar).
  bool _isPortraitVideo(Player player, Rect? rect) {
    final s = _videoSize(player, rect);
    return s.height > s.width;
  }

  VideoExportEffects _currentExportEffects() {
    final cState = widget.cinematic.value;
    final segments =
        CinematicScope.maybeOf(context)?.segmentsOf(widget.asset.id) ??
        const <CinematicSegment>[];
    return VideoExportEffects(
      colorEdit: _colorEdit.value,
      manualCinematic:
          _manualCinematic ||
          cState.active ||
          cState.buttonState == CinematicButtonState.suspended,
      manualBarPct: cState.barPct,
      cinematicSegments: segments,
    );
  }

  /// Evaluasi segmen sinematik otomatis saat pemutaran berjalan.
  /// Segmen otomatis TIDAK PERNAH memutar layar, dan hanya dijalankan saat
  /// orientasi layar cocok dengan video (jika tidak cocok, dilewati tanpa efek).
  void _syncAutoCinematic({bool force = false}) {
    if (!mounted || !widget.playing || _manualOverride) return;
    final store = CinematicScope.of(context);
    final hasSegments = store.hasSegments(widget.asset.id);
    if (!hasSegments) {
      if (force &&
          widget.cinematic.value.buttonState != CinematicButtonState.off) {
        widget.cinematic.value = const CinematicVisualState();
      }
      return;
    }
    final player = _player;
    final videoPortrait = player != null
        ? _isPortraitVideo(player, _controller?.rect.value)
        : widget.asset.orientatedHeight > widget.asset.orientatedWidth;
    final screenPortrait =
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final matches = videoPortrait == screenPortrait;
    final pos = player?.state.position ?? Duration.zero;
    final seg = matches ? store.segmentAt(widget.asset.id, pos) : null;
    final next = seg != null
        ? CinematicVisualState(
            active: true,
            barPct: seg.barPct,
            transitionMs: seg.transitionMs,
            transition: CinematicTransitionKind.toggle,
            buttonState: CinematicButtonState.auto,
          )
        : const CinematicVisualState(
            active: false,
            transitionMs: 0,
            transition: CinematicTransitionKind.instant,
            buttonState: CinematicButtonState.auto,
          );
    if (widget.cinematic.value != next) {
      widget.cinematic.value = next;
    }
  }

  void _showRotateHintOnce() {
    unawaited(
      CinematicPrefs.consumeFirstRotationHint().then((shouldShow) {
        if (!shouldShow || !mounted) return;
        _rotateHintTimer?.cancel();
        _rotateHint.value = 'Layar diputar mengikuti video';
        _rotateHintTimer = Timer(const Duration(seconds: 2), () {
          if (mounted) _rotateHint.value = null;
        });
      }),
    );
  }

  /// Toggle manual Mode Sinematik:
  /// - Dari MATI → putar ke orientasi video (bila perlu & tidak dikunci) → AKTIF
  /// - Dari AKTIF → animasi keluar 350 ms → MATI (+ pulihkan orientasi)
  /// - Dari DITANGGUHKAN → langsung MATI (tanpa memutar layar)
  Future<void> _toggleManualCinematic() async {
    if (_transitionBusy || !mounted) return;
    _transitionBusy = true;
    try {
      _manualOverride = true;
      if (!_manualCinematic) {
        await _enterManualCinematic();
      } else {
        await _exitManualCinematic();
      }
    } finally {
      _transitionBusy = false;
    }
  }

  Future<void> _enterManualCinematic() async {
    _manualCinematic = true;
    _resumeAfterRotateTimer?.cancel();
    // Langsung sembunyikan kontrol agar transisi sinematik tampil bersih.
    widget.controlsVisible.value = false;
    final player = _player;
    final videoPortrait = player != null
        ? _isPortraitVideo(player, _controller?.rect.value)
        : widget.asset.orientatedHeight > widget.asset.orientatedWidth;
    final screenOrientation = MediaQuery.orientationOf(context);
    final screenPortrait = screenOrientation == Orientation.portrait;
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final autoRotate = await SystemRotationSettings.isAutoRotateEnabled();
    if (!mounted) return;

    _autoRotateAtEnter = autoRotate;
    _orientationBeforeCinematic = screenOrientation;
    _rotatedOnEnter = false;
    _awaitingSensorRelease = false;

    if (!_orientationLocked && videoPortrait != screenPortrait) {
      _rotatedOnEnter = true;
      final target = videoPortrait
          ? Orientation.portrait
          : Orientation.landscape;
      final waiter = Completer<void>();
      _rotationWaiter = waiter;
      _waitingOrientation = target;
      await SystemChrome.setPreferredOrientations(
        videoPortrait
            ? const [DeviceOrientation.portraitUp]
            : const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ],
      );
      // Tunggu orientasi berubah + animasi rotasi jendela Android selesai
      // DULU, baru animasi zoom + bar berjalan.
      await waiter.future.timeout(
        const Duration(milliseconds: 600),
        onTimeout: () {},
      );
      _rotationWaiter = null;
      _waitingOrientation = null;
      if (!disableAnim) {
        await Future<void>.delayed(const Duration(milliseconds: 320));
      }
      if (!mounted) return;
      // Bila auto-rotate sistem NYALA, lepas kunci begitu orientasi fisik HP
      // sudah sesuai agar layar ikut sensor bebas.
      if (autoRotate) _awaitingSensorRelease = true;
    } else if (_orientationLocked) {
      // Kunci orientasi aktif: pertahankan orientasi saat ini.
      await SystemChrome.setPreferredOrientations(
        screenPortrait
            ? const [DeviceOrientation.portraitUp]
            : const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ],
      );
      if (!mounted) return;
      if (videoPortrait != screenPortrait) {
        widget.cinematic.value = const CinematicVisualState(
          active: false,
          transitionMs: 0,
          transition: CinematicTransitionKind.instant,
          buttonState: CinematicButtonState.suspended,
        );
        return;
      }
    } else if (autoRotate) {
      // Orientasi sudah cocok & auto-rotate NYALA: biarkan bebas ikut sensor.
      await SystemChrome.setPreferredOrientations(const []);
      if (!mounted) return;
    } else {
      // Orientasi sudah cocok & auto-rotate MATI: pertahankan orientasi.
      await SystemChrome.setPreferredOrientations(
        screenPortrait
            ? const [DeviceOrientation.portraitUp]
            : const [
                DeviceOrientation.landscapeLeft,
                DeviceOrientation.landscapeRight,
              ],
      );
      if (!mounted) return;
    }

    widget.cinematic.value = CinematicVisualState(
      active: true,
      barPct: kCinematicBarPct,
      transitionMs: disableAnim ? 0 : kCinematicEnterMs,
      transition: disableAnim
          ? CinematicTransitionKind.instant
          : CinematicTransitionKind.toggle,
      buttonState: CinematicButtonState.active,
    );
    _startPhysicalOrientationWatch();
    if (_rotatedOnEnter) _showRotateHintOnce();
  }

  Future<void> _exitManualCinematic({bool restoreOrientation = true}) async {
    final wasSuspended =
        widget.cinematic.value.buttonState == CinematicButtonState.suspended;
    _manualCinematic = false;
    _resumeAfterRotateTimer?.cancel();
    _stopPhysicalOrientationWatch();
    _awaitingSensorRelease = false;

    if (wasSuspended) {
      // Tap saat DITANGGUHKAN → langsung MATI tanpa memutar layar.
      widget.cinematic.value = const CinematicVisualState();
      _orientationBeforeCinematic = null;
      _rotatedOnEnter = false;
      return;
    }

    final disableAnim = mounted && MediaQuery.disableAnimationsOf(context);
    final waitMs = disableAnim ? 0 : kCinematicExitMs;
    // Animasi bar + zoom keluar DULU (350 ms)...
    widget.cinematic.value = CinematicVisualState(
      active: false,
      barPct: widget.cinematic.value.barPct,
      transitionMs: waitMs,
      transition: disableAnim
          ? CinematicTransitionKind.instant
          : CinematicTransitionKind.toggle,
      buttonState: CinematicButtonState.off,
    );
    if (restoreOrientation && !_orientationLocked && _rotatedOnEnter) {
      if (waitMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: waitMs));
      }
      if (!mounted) return;
      // ...BARU kembalikan orientasi berdasarkan ACCELEROMETER_ROTATION.
      final saved = _orientationBeforeCinematic;
      _orientationBeforeCinematic = null;
      _rotatedOnEnter = false;
      final autoRotate = await SystemRotationSettings.isAutoRotateEnabled();
      if (!mounted) return;
      if (autoRotate) {
        await SystemChrome.setPreferredOrientations(const []);
      } else if (saved != null) {
        await SystemChrome.setPreferredOrientations(
          saved == Orientation.portrait
              ? const [DeviceOrientation.portraitUp]
              : const [
                  DeviceOrientation.landscapeLeft,
                  DeviceOrientation.landscapeRight,
                ],
        );
      }
    } else {
      _orientationBeforeCinematic = null;
      _rotatedOnEnter = false;
    }
  }

  /// Dipanggil saat pengguna memilih ukuran tampilan lain: matikan sinematik
  /// & tandai override manual untuk sesi ini.
  void _overrideCinematicByFit() {
    _manualOverride = true;
    if (widget.cinematic.value.active || _manualCinematic) {
      unawaited(_exitManualCinematic());
    } else if (widget.cinematic.value.buttonState != CinematicButtonState.off) {
      widget.cinematic.value = const CinematicVisualState();
    }
  }

  /// Pengguna memutar layar secara manual → hapus catatan rotasi masuk
  /// sinematik agar tidak menimpa pilihan manual saat keluar.
  void _onManualRotateScreen() {
    _orientationBeforeCinematic = null;
    _rotatedOnEnter = false;
    _awaitingSensorRelease = false;
  }

  void _toggleOrientationLock() {
    final next = !_orientationLocked;
    setState(() => _orientationLocked = next);
    if (next) {
      _rotateSuggestionTimer?.cancel();
      _rotateSuggestion.value = null;
      _awaitingSensorRelease = false;
      final portrait =
          MediaQuery.orientationOf(context) == Orientation.portrait;
      unawaited(
        SystemChrome.setPreferredOrientations(
          portrait
              ? const [DeviceOrientation.portraitUp]
              : const [
                  DeviceOrientation.landscapeLeft,
                  DeviceOrientation.landscapeRight,
                ],
        ),
      );
    } else {
      unawaited(
        SystemRotationSettings.isAutoRotateEnabled().then((enabled) {
          if (enabled && mounted) {
            SystemChrome.setPreferredOrientations(const []);
          }
        }),
      );
    }
  }

  Widget _buildPoster() {
    return FutureBuilder<Uint8List?>(
      future: _poster,
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        // Selama poster besar dimuat: thumbnail grid (bila ada). Poster
        // gagal + tanpa thumbnail: ikon film redup, bukan area kosong.
        if (bytes == null) {
          if (_thumb != null) return _thumb;
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox.expand();
          }
          final color = IconTheme.of(context).color ?? Colors.white;
          return Center(
            child: Icon(
              Symbols.movie_rounded,
              size: 64,
              color: color.withValues(alpha: 0.38),
            ),
          );
        }
        return Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_missing) return const _MissingFileView();
    if (_failed) {
      return const _MissingFileView(
        message: 'Video ini tidak bisa diputar',
        icon: Symbols.videocam_off_rounded,
      );
    }

    final player = _player;
    final controller = _controller;
    final playing = widget.playing;

    return Stack(
      fit: StackFit.expand,
      children: [
        if (player != null && controller != null && _ready) ...[
          // Cahaya ambient di belakang video (hanya mode "Pas + Ambient",
          // nonaktif sementara saat Mode Sinematik AKTIF).
          ValueListenableBuilder<CinematicVisualState>(
            valueListenable: widget.cinematic,
            builder: (context, cState, _) => AmbientBackdrop(
              player: player,
              frameKey: _frameKey,
              videoRect: controller.rect,
              fit: widget.fit,
              ambient: widget.ambient,
              active: playing && !cState.active,
            ),
          ),
          RepaintBoundary(
            key: _frameKey,
            child: ListenableBuilder(
              listenable: Listenable.merge([
                widget.fit,
                widget.cinematic,
                controller.rect,
                _colorEdit,
              ]),
              builder: (context, _) {
                final cState = widget.cinematic.value;
                final active = playing && cState.active;
                final videoSize = _videoSize(player, controller.rect.value);
                final colorEdit = _colorEdit.value;
                return CinematicVideoStage(
                  active: active,
                  barPct: cState.barPct,
                  transitionMs: cState.transitionMs,
                  transition: cState.transition,
                  userFit: playing ? widget.fit.value : BoxFit.contain,
                  videoSize: videoSize,
                  videoBuilder: (fit) {
                    final video = Video(
                      controller: controller,
                      controls: NoVideoControls,
                      fit: fit,
                      // Bar letterbox transparan: latar viewer tetap hitam,
                      // dan ambient terlihat di baliknya bila aktif.
                      fill: Colors.transparent,
                      // Subtitle dirender lewat _VideoSubtitleOverlay agar
                      // selalu menempel di bawah frame video (bukan bar hitam)
                      // dan tidak ikut berubah warna oleh filter GPU.
                      subtitleViewConfiguration:
                          const SubtitleViewConfiguration(visible: false),
                    );
                    if (!colorEdit.hasColor) return video;
                    return ColorFiltered(
                      colorFilter: ColorFilter.matrix(colorEdit.matrix),
                      child: video,
                    );
                  },
                );
              },
            ),
          ),
        ] else
          _buildPoster(),
        if (playing && player != null && controller != null && _ready)
          _VideoSubtitleOverlay(
            player: player,
            videoRect: controller.rect,
            fit: widget.fit,
            cinematic: widget.cinematic,
            controlsVisible: widget.controlsVisible,
            inPipMode: widget.inPipMode,
            momentMarkers: _momentMarkers,
            autoPlayCountdownActive: widget.autoPlayCountdownActive,
            safePadding: widget.safePadding,
            resolveVideoSize: () => _videoSize(player, controller.rect.value),
          ),
        if (playing && player != null && controller != null && _ready)
          ValueListenableBuilder<bool>(
            valueListenable: widget.inPipMode,
            builder: (context, inPip, _) {
              if (inPip) return const SizedBox.shrink();
              return RepaintBoundary(
                child: CustomVideoControls(
                  assetId: widget.asset.id,
                  player: player,
                  favorites: widget.favorites,
                  videoPath: _videoPath ?? '',
                  title: widget.asset.title ?? 'Video',
                  visible: widget.controlsVisible,
                  fit: widget.fit,
                  ambient: widget.ambient,
                  cinematic: widget.cinematic,
                  portraitVideo: _isPortraitVideo(
                    player,
                    controller.rect.value,
                  ),
                  rotateHint: _rotateHint,
                  rotateSuggestion: _rotateSuggestion,
                  orientationLocked: _orientationLocked,
                  onToggleCinematic: _toggleManualCinematic,
                  onOverrideCinematicByFit: _overrideCinematicByFit,
                  onToggleOrientationLock: _toggleOrientationLock,
                  onManualRotateScreen: _onManualRotateScreen,
                  onApplyRotateSuggestion: _applyRotateSuggestion,
                  safePadding: widget.safePadding,
                  adjust: widget.adjust,
                  frameKey: _frameKey,
                  videoRect: controller.rect,
                  onTrimFrom: (pos) =>
                      widget.onTrimFrom(pos, _currentExportEffects()),
                  onEditCinematic: widget.onEditCinematic,
                  onPickCover: _openCoverPicker,
                  onOpenAudioSubtitle: _openAudioSubtitleSheet,
                  skipIntroAction: _skipIntroAction,
                  onSkipIntro: _onSkipIntroTapped,
                  autoPlayNext: widget.autoPlayNext,
                  onToggleAutoPlayNext: widget.onToggleAutoPlayNext,
                  locked: widget.videoLocked,
                  unlockPromptTrigger: widget.unlockPromptTrigger,
                  colorEdit: _colorEdit,
                  isPrivateVault: widget.isPrivateVault,
                  pipSupported: widget.pipSupported,
                  backgroundPlayEnabled: widget.backgroundPlayEnabled,
                  onEnterPip: widget.isPrivateVault ? null : _enterPip,
                  onOpenCtd: _openCtd,
                  onToggleBackgroundPlay: widget.onToggleBackgroundPlay,
                  momentMarkers: _momentMarkers,
                  momentProgress: _momentProgress,
                  autoPlayCountdownActive: widget.autoPlayCountdownActive,
                  onOpenMomentDetection: _openMomentDetectionSheet,
                  onCancelMomentScan: _cancelMomentScan,
                  onHideMomentMarkers: () =>
                      _cancelMomentScan(clearMarkers: true),
                  onJumpPrevMoment: () => _jumpToMoment(-1),
                  onJumpNextMoment: () => _jumpToMoment(1),
                  onAddMomentClip: ClipBasketScope.maybeOf(context) != null
                      ? _addMomentClipToBasket
                      : null,
                ),
              );
            },
          )
        else if (playing)
          // ▶ sudah diketuk, pemutar sedang membuka file.
          const Center(child: CircularProgressIndicator())
        else
          // Preview: tap = sembunyikan/tampilkan bar; ▶ = putar.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Center(child: _PlayButton(onPressed: widget.onPlay)),
          ),
        if (playing && _ready && _resumeBannerLabel != null)
          ValueListenableBuilder<bool>(
            valueListenable: widget.inPipMode,
            builder: (context, inPip, _) {
              if (inPip) return const SizedBox.shrink();
              return Positioned(
                left: AppSpacing.lg + widget.safePadding.left,
                right: AppSpacing.lg + widget.safePadding.right,
                bottom: 92 + widget.safePadding.bottom,
                child: Center(
                  child: _ResumeOverlayPill(
                    timeLabel: _resumeBannerLabel!,
                    onRestart: _restartFromBeginning,
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// Overlay subtitle kustom yang mengikuti tepi bawah frame video yang
/// tampil (termasuk video landscape dalam layar portrait & Mode Sinematik).
class _VideoSubtitleOverlay extends StatelessWidget {
  const _VideoSubtitleOverlay({
    required this.player,
    required this.videoRect,
    required this.fit,
    required this.cinematic,
    required this.controlsVisible,
    required this.inPipMode,
    required this.momentMarkers,
    required this.autoPlayCountdownActive,
    required this.safePadding,
    required this.resolveVideoSize,
  });

  final Player player;
  final ValueListenable<Rect?> videoRect;
  final ValueNotifier<BoxFit> fit;
  final ValueListenable<CinematicVisualState> cinematic;
  final ValueNotifier<bool> controlsVisible;
  final ValueListenable<bool> inPipMode;
  final ValueListenable<List<MomentMarker>> momentMarkers;
  final bool autoPlayCountdownActive;
  final EdgeInsets safePadding;
  final Size Function() resolveVideoSize;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: StreamBuilder<List<String>>(
        stream: player.stream.subtitle,
        initialData: player.state.subtitle,
        builder: (context, subSnap) {
          final lines = subSnap.data ?? player.state.subtitle;
          final text = [
            for (final line in lines)
              if (line.trim().isNotEmpty) line.trim(),
          ].join('\n');
          if (text.isEmpty) return const SizedBox.shrink();

          return LayoutBuilder(
            builder: (context, constraints) {
              final viewport = constraints.biggest;
              return ListenableBuilder(
                listenable: Listenable.merge([
                  fit,
                  cinematic,
                  videoRect,
                  controlsVisible,
                  inPipMode,
                  momentMarkers,
                ]),
                builder: (context, _) {
                  final inPip = inPipMode.value;
                  final cState = cinematic.value;
                  final hasMomentBar =
                      !inPip &&
                      !autoPlayCountdownActive &&
                      momentMarkers.value.isNotEmpty;
                  final metrics = computeSubtitleLayout(
                    viewport: viewport,
                    videoSize: resolveVideoSize(),
                    fit: fit.value,
                    cinematicActive: !inPip && cState.active,
                    cinematicBarPct: cState.barPct,
                    safeBottom: inPip ? 0.0 : safePadding.bottom,
                    safeHorizontal: inPip
                        ? 6.0
                        : 16.0 +
                              (safePadding.left > safePadding.right
                                  ? safePadding.left
                                  : safePadding.right),
                    controlsVisible: !inPip && controlsVisible.value,
                    frameMargin: inPip ? 4.0 : 12.0,
                    controlsBottomClearance: hasMomentBar ? 162.0 : 108.0,
                  );
                  final fontSize = inPip
                      ? (viewport.width * 0.045).clamp(9.0, 13.0)
                      : metrics.fontSize;

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        left: metrics.horizontalInset,
                        right: metrics.horizontalInset,
                        bottom: metrics.bottomInset,
                        child: Center(
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: inPip ? 5 : 8,
                              vertical: inPip ? 1.5 : 3,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0x99000000),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              text,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: fontSize,
                                height: inPip ? 1.2 : 1.32,
                                color: Colors.white,
                                fontWeight: FontWeight.w500,
                                shadows: const [
                                  Shadow(
                                    color: Color(0xCC000000),
                                    blurRadius: 4,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}

/// Tombol ▶ besar di tengah preview video.
class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: 'Putar video',
        iconSize: 44,
        padding: const EdgeInsets.all(14),
        color: Colors.white,
        icon: const Icon(Symbols.play_arrow_rounded, fill: 1),
        onPressed: onPressed,
      ),
    );
  }
}

class _NextVideoCountdownBanner extends StatelessWidget {
  const _NextVideoCountdownBanner({
    required this.title,
    required this.secondsLeft,
    required this.onPlayNow,
    required this.onCancel,
  });

  final String title;
  final int secondsLeft;
  final VoidCallback onPlayNow;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.black.withValues(alpha: 0.78),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md,
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Berikutnya dalam ${secondsLeft}d',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: Colors.white70,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Berikutnya: $title',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onCancel,
              style: TextButton.styleFrom(foregroundColor: Colors.white70),
              child: const Text('Batal'),
            ),
            const SizedBox(width: AppSpacing.xs),
            FilledButton.tonal(
              onPressed: onPlayNow,
              child: const Text('Putar'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResumeOverlayPill extends StatelessWidget {
  const _ResumeOverlayPill({required this.timeLabel, required this.onRestart});

  final String timeLabel;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: Colors.black.withValues(alpha: 0.78),
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 6, top: 4, bottom: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Diputar dari $timeLabel',
              style: theme.textTheme.bodySmall?.copyWith(color: Colors.white),
            ),
            const SizedBox(width: 6),
            TextButton(
              onPressed: onRestart,
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.inversePrimary,
                minimumSize: const Size(48, 36),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: const Text('Mulai dari awal'),
            ),
          ],
        ),
      ),
    );
  }
}
