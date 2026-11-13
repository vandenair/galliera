import 'dart:io';

import 'package:flutter/material.dart';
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

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _pages = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  AssetEntity get _current => widget.assets[_index];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(_current.title ?? 'Media', overflow: TextOverflow.ellipsis),
      ),
      body: PageView.builder(
        controller: _pages,
        itemCount: widget.assets.length,
        onPageChanged: (value) => setState(() => _index = value),
        itemBuilder: (context, index) {
          final asset = widget.assets[index];
          if (asset.type == AssetType.video) {
            return _VideoView(
              asset: asset,
              active: index == _index,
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
  });

  final AssetEntity asset;
  final bool active;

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
    return Center(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Video(
            controller: _controller,
            controls: NoVideoControls,
          ),
          CustomVideoControls(
            player: _player,
            videoPath: _videoPath ?? '',
          ),
        ],
      ),
    );
  }
}
