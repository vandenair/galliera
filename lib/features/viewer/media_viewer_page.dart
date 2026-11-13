import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../player/widgets/custom_video_control.dart';

class MediaViewerPage extends StatefulWidget {
  const MediaViewerPage({
    super.key,
    required this.assets,
    required this.initialIndex,
  });

  final List<AssetEntity> assets;
  final int initialIndex;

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

  bool? _immersive;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _pages = PageController(initialPage: widget.initialIndex);
    _controlsVisible.addListener(_syncSystemUi);
    _syncSystemUi();
  }

  @override
  void dispose() {
    _controlsVisible.removeListener(_syncSystemUi);
    _controlsVisible.dispose();
    _videoFit.dispose();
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
    if (immersive) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      );
    }
  }

  void _onPageChanged(int value) {
    setState(() => _index = value);
    // Video yang baru di-swipe mulai tanpa kontrol.
    if (_isVideo) _controlsVisible.value = false;
    _syncSystemUi();
  }

  @override
  Widget build(BuildContext context) {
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
            ),
      body: PageView.builder(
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
            );
          }
          return _ImageView(asset: asset);
        },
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
          return const Center(child: CircularProgressIndicator());
        }
        return InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: Center(
            child: Image.file(file, fit: BoxFit.contain),
          ),
        );
      },
    );
  }
}

class _VideoView extends StatefulWidget {
  const _VideoView({
    required this.asset,
    required this.active,
    required this.controlsVisible,
    required this.fit,
  });

  final AssetEntity asset;
  final bool active;
  final ValueNotifier<bool> controlsVisible;
  final ValueNotifier<BoxFit> fit;

  @override
  State<_VideoView> createState() => _VideoViewState();
}

class _VideoViewState extends State<_VideoView> {
  late final Player _player = Player();
  late final VideoController _controller = VideoController(_player);
  bool _ready = false;
  String? _videoPath;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    final file = await widget.asset.file;
    if (!mounted || file == null) return;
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
    if (!_ready) {
      return const Center(child: CircularProgressIndicator());
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        ValueListenableBuilder<BoxFit>(
          valueListenable: widget.fit,
          builder: (context, fit, _) => Video(
            controller: _controller,
            controls: NoVideoControls,
            fit: fit,
          ),
        ),
        CustomVideoControls(
          player: _player,
          videoPath: _videoPath ?? '',
          title: widget.asset.title ?? 'Video',
          visible: widget.controlsVisible,
          fit: widget.fit,
        ),
      ],
    );
  }
}
