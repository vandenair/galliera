import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/favorites_store.dart';
import '../../player/widgets/ambient_backdrop.dart';
import '../../player/widgets/custom_video_control.dart';
import '../../player/widgets/video_coach_mark.dart';
import '../../player/widgets/video_gesture_layer.dart';
import '../../widgets/favorite_button.dart';

class MediaViewerPage extends StatefulWidget {
  const MediaViewerPage({
    super.key,
    required this.assets,
    required this.initialIndex,
    required this.favorites,
  });

  final List<AssetEntity> assets;
  final int initialIndex;
  final FavoritesStore favorites;

  @override
  State<MediaViewerPage> createState() => _MediaViewerPageState();
}

class _MediaViewerPageState extends State<MediaViewerPage> {
  late final PageController _pages;
  late int _index;

  /// Kontrol video tampil/tersembunyi. Satu sumber untuk semua halaman video;
  /// juga menentukan mode imersif (status & navigation bar disembunyikan).
  /// Awalnya tersembunyi: video baru dibuka tanpa kontrol.
  final ValueNotifier<bool> _controlsVisible = ValueNotifier(false);

  /// Ukuran tampilan video (Pas / Isi layar / Regangkan), berlaku selama
  /// viewer terbuka.
  final ValueNotifier<BoxFit> _videoFit = ValueNotifier(BoxFit.contain);

  /// Mode ambient (hanya berlaku di ukuran "Pas"); diingat antar sesi.
  final ValueNotifier<bool> _ambient = ValueNotifier(false);

  bool? _immersive;

  /// Kecerahan & volume; kecerahan dikembalikan saat viewer ditutup.
  final VideoAdjustController _adjust = VideoAdjustController();

  // Coach mark gestur: sekali saat video pertama kali dibuka.
  bool _coachChecked = false;
  bool _coachVisible = false;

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
    _index = widget.initialIndex;
    _pages = PageController(initialPage: widget.initialIndex);
    _controlsVisible.addListener(_syncSystemUi);
    _syncSystemUi();
    _adjust.init();
    AmbientPrefs.load().then((value) {
      if (mounted) _ambient.value = value;
    });
    _maybeShowCoach();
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
    _controlsVisible.removeListener(_syncSystemUi);
    _controlsVisible.dispose();
    _videoFit.dispose();
    _ambient.dispose();
    _adjust.dispose();
    _pages.dispose();
    // Kembalikan system bar & orientasi seperti semula.
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    SystemChrome.setPreferredOrientations(const []);
    super.dispose();
  }

  AssetEntity get _current => widget.assets[_index];
  bool get _isVideo => _current.type == AssetType.video;

  void _syncSystemUi() {
    final immersive = _isVideo && !_controlsVisible.value;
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

  void _onPageChanged(int value) {
    setState(() => _index = value);
    // Video yang baru di-swipe mulai tanpa kontrol.
    if (_isVideo) _controlsVisible.value = false;
    _syncSystemUi();
    _maybeShowCoach();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _overlayStyle,
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final safePadding = _resolveStablePadding(context);
    return Scaffold(
      backgroundColor: Colors.black,
      // Video memakai seluruh layar; AppBar hanya untuk foto (menimpa foto).
      // Untuk video, tombol kembali & judul ada di bilah atas kontrol.
      extendBodyBehindAppBar: true,
      appBar: _isVideo
          ? null
          : AppBar(
              backgroundColor: Colors.black.withValues(alpha: 0.4),
              foregroundColor: Colors.white,
              title: Text(
                _current.title ?? 'Media',
                overflow: TextOverflow.ellipsis,
              ),
              actions: [
                FavoriteButton(
                  key: ValueKey(_current.id),
                  favorites: widget.favorites,
                  assetId: _current.id,
                ),
              ],
            ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            controller: _pages,
            itemCount: widget.assets.length,
            onPageChanged: _onPageChanged,
            itemBuilder: (context, index) {
              final asset = widget.assets[index];
              if (asset.type == AssetType.video) {
                return _VideoView(
                  asset: asset,
                  active: index == _index,
                  controlsVisible: _controlsVisible,
                  fit: _videoFit,
                  ambient: _ambient,
                  safePadding: safePadding,
                  adjust: _adjust,
                  favorites: widget.favorites,
                );
              }
              return _ImageView(asset: asset);
            },
          ),
          // Indikator kecerahan/volume (gestur & tombol volume fisik),
          // di atas semua halaman agar juga tampil di halaman foto.
          Align(
            alignment: const Alignment(0, -0.55),
            child: VideoAdjustIndicator(adjust: _adjust),
          ),
          if (_coachVisible)
            Positioned.fill(child: VideoCoachMark(onDismiss: _dismissCoach)),
        ],
      ),
    );
  }
}

class _ImageView extends StatelessWidget {
  const _ImageView({required this.asset});

  final AssetEntity asset;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File?>(
      future: asset.file,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) {
          // Selesai tapi tanpa file = sudah dihapus (mis. oleh aplikasi lain
          // selagi Galliera di latar belakang).
          if (snapshot.connectionState == ConnectionState.done) {
            return const _MissingFileView();
          }
          return const Center(child: CircularProgressIndicator());
        }
        return InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: Center(child: Image.file(file, fit: BoxFit.contain)),
        );
      },
    );
  }
}

/// Status gagal viewer: file sudah tidak ada di perangkat. Satu aksi lanjut
/// (Kembali). Selalu gelap seperti viewer.
class _MissingFileView extends StatelessWidget {
  const _MissingFileView();

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Symbols.broken_image_rounded,
              size: 48,
              color: Colors.white70,
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'File ini sudah tidak ada di perangkat',
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: Colors.white),
            ),
            const SizedBox(height: AppSpacing.lg),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white54),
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

class _VideoView extends StatefulWidget {
  const _VideoView({
    required this.asset,
    required this.active,
    required this.controlsVisible,
    required this.fit,
    required this.ambient,
    required this.safePadding,
    required this.adjust,
    required this.favorites,
  });

  final AssetEntity asset;
  final bool active;
  final ValueNotifier<bool> controlsVisible;
  final ValueNotifier<BoxFit> fit;
  final ValueNotifier<bool> ambient;
  final EdgeInsets safePadding;
  final VideoAdjustController adjust;
  final FavoritesStore favorites;

  @override
  State<_VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<_VideoView> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(_player);
  bool _ready = false;
  bool _missing = false;
  String? _videoPath;

  /// Batas lapisan video saja (tanpa kontrol) untuk thumbnail screenshot
  /// instan dari layar.
  final GlobalKey _frameKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _open();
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
    // Buka dalam keadaan jeda, lalu play() eksplisit (sama seperti jalur
    // swipe). Dengan open(play: true), event `pause` dari mpv bisa datang
    // terlambat dan membuat state.playing = false padahal video berputar,
    // sehingga ikon play/pause salah saat dibuka dari thumbnail.
    await _player.open(Media(file.path), play: false);
    if (!mounted) return;
    setState(() => _ready = true);
    if (widget.active) await _player.play();
  }

  @override
  void didUpdateWidget(covariant _VideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Pause video ketika halaman ini sudah tidak aktif (user swipe ke video lain)
    if (!widget.active && oldWidget.active) {
      _player.pause();
    }
    // Resume jika kembali aktif dan sudah ready
    if (widget.active && !oldWidget.active && _ready) {
      _player.play();
    }
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_missing) return const _MissingFileView();
    if (!_ready) {
      return const Center(child: CircularProgressIndicator());
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        // Cahaya ambient di belakang video (terlihat di area bar hitam).
        AmbientBackdrop(
          player: _player,
          frameKey: _frameKey,
          videoRect: _controller.rect,
          fit: widget.fit,
          ambient: widget.ambient,
          active: widget.active,
        ),
        RepaintBoundary(
          key: _frameKey,
          child: ValueListenableBuilder<BoxFit>(
            valueListenable: widget.fit,
            builder: (context, fit, _) => Video(
              controller: _controller,
              controls: NoVideoControls,
              fit: fit,
              // Bar letterbox transparan: latar viewer tetap hitam, dan
              // ambient terlihat di baliknya bila aktif.
              fill: Colors.transparent,
            ),
          ),
        ),
        CustomVideoControls(
          player: _player,
          videoPath: _videoPath ?? '',
          title: widget.asset.title ?? 'Video',
          visible: widget.controlsVisible,
          fit: widget.fit,
          ambient: widget.ambient,
          safePadding: widget.safePadding,
          adjust: widget.adjust,
          frameKey: _frameKey,
          videoRect: _controller.rect,
          favorites: widget.favorites,
          assetId: widget.asset.id,
        ),
      ],
    );
  }
}
