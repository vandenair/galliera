import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../data/media_tools.dart';
import '../../features/gif/gif_editor_page.dart';

class CustomVideoControls extends StatefulWidget {
  final Player player;
  final String videoPath;

  const CustomVideoControls({
    super.key,
    required this.player,
    required this.videoPath,
  });

  @override
  State<CustomVideoControls> createState() => _CustomVideoControlsState();
}

class _CustomVideoControlsState extends State<CustomVideoControls>
    with TickerProviderStateMixin {
  bool _showControls = true;
  double _dragValue = 0.0;
  bool _isDragging = false;

  // Thumbnail konfirmasi simpan (screenshot / GIF), kiri bawah
  Uint8List? _savedPreview;
  Timer? _savedPreviewTimer;
  AnimationController? _previewAnimController;
  Animation<double>? _previewAnim;

  @override
  void initState() {
    super.initState();
    _hideControlsTimer();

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
  void dispose() {
    _savedPreviewTimer?.cancel();
    _previewAnimController?.dispose();
    super.dispose();
  }

  void _hideControlsTimer() {
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted && widget.player.state.playing) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _hideControlsTimer();
  }

  void _seekRelative(Duration offset) {
    final newPosition = widget.player.state.position + offset;
    widget.player.seek(newPosition);
  }

  // --- SCREENSHOT: One UI style preview, dioptimalkan agar minim jank ---
  Future<void> _takeScreenshot() async {
    try {
      // Minta frame dalam JPEG (encode native lebih cepat & ringan dari PNG)
      final bytes = await widget.player.screenshot(format: 'image/jpeg');
      if (bytes == null || !mounted) return;

      // Tampilkan preview DULU (prioritas UX), decode downscaled lewat cacheWidth
      _showSavedPreview(bytes);

      // Simpan ke galeri di background, tidak menahan UI thread
      unawaited(PhotoManager.editor.saveImage(
        bytes,
        filename: 'Screenshot_${DateTime.now().millisecondsSinceEpoch}.jpg',
      ));
    } catch (e) {
      debugPrint("Screenshot error: $e");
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
    final currentPosition = widget.player.state.position;
    final totalDuration = widget.player.state.duration;

    final gifPath = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => GifEditorPage(
          videoPath: widget.videoPath,
          totalDuration: totalDuration,
          currentPosition: currentPosition,
        ),
      ),
    );
    if (gifPath == null) return;

    try {
      // GIF hasil render kecil (beberapa MB); dimuat sekali untuk thumbnail.
      final bytes = await File(gifPath).readAsBytes();
      if (mounted) _showSavedPreview(bytes);
    } catch (e) {
      debugPrint('Baca GIF gagal: $e');
    }

    // Simpan ke galeri di background, lalu hapus file sementara.
    unawaited(_saveGif(gifPath));
  }

  Future<void> _saveGif(String path) async {
    try {
      await PhotoManager.editor.saveImageWithPath(
        path,
        title: 'GIF_${DateTime.now().millisecondsSinceEpoch}.gif',
      );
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

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _toggleControls,
      child: Container(
        color: Colors.transparent,
        child: Stack(
          children: [
            // Double-tap zones (kiri: -10s, kanan: +10s)
            Positioned(
              left: 0, top: 0, bottom: 0,
              width: MediaQuery.of(context).size.width / 2,
              child: GestureDetector(
                onDoubleTap: () {
                  _seekRelative(const Duration(seconds: -10));
                  setState(() => _showControls = true);
                },
                behavior: HitTestBehavior.translucent,
              ),
            ),
            Positioned(
              right: 0, top: 0, bottom: 0,
              width: MediaQuery.of(context).size.width / 2,
              child: GestureDetector(
                onDoubleTap: () {
                  _seekRelative(const Duration(seconds: 10));
                  setState(() => _showControls = true);
                },
                behavior: HitTestBehavior.translucent,
              ),
            ),

            // Kontrol overlay
            AnimatedOpacity(
              opacity: _showControls ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 300),
              child: IgnorePointer(
                ignoring: !_showControls,
                child: Container(
                  color: Colors.black.withValues(alpha: 0.4),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Top bar: GIF & Screenshot
                      Padding(
                        padding: const EdgeInsets.only(top: 40, left: 16, right: 16),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.gif_box, color: Colors.white, size: 30),
                              onPressed: _openGifEditor,
                            ),
                            const SizedBox(width: 10),
                            IconButton(
                              icon: const Icon(Icons.camera_alt, color: Colors.white, size: 28),
                              onPressed: _takeScreenshot,
                            ),
                          ],
                        ),
                      ),

                      // Center: seek -10s, play/pause, +10s
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.replay_10, color: Colors.white, size: 40),
                            onPressed: () => _seekRelative(const Duration(seconds: -10)),
                          ),
                          StreamBuilder<bool>(
                            stream: widget.player.stream.playing,
                            // Wajib initialData: event `playing` pertama sudah
                            // lewat sebelum kontrol dibangun.
                            initialData: widget.player.state.playing,
                            builder: (context, snapshot) {
                              final playing =
                                  snapshot.data ?? widget.player.state.playing;
                              return IconButton(
                                icon: Icon(
                                  playing ? Icons.pause_circle_filled : Icons.play_circle_fill,
                                  color: Colors.white,
                                  size: 70,
                                ),
                                tooltip: playing ? 'Jeda' : 'Putar',
                                // Pakai state player saat ditekan, bukan nilai
                                // snapshot yang bisa tertinggal.
                                onPressed: () => widget.player.playOrPause(),
                              );
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.forward_10, color: Colors.white, size: 40),
                            onPressed: () => _seekRelative(const Duration(seconds: 10)),
                          ),
                        ],
                      ),

                      // Bottom: seek slider
                      Padding(
                        padding: const EdgeInsets.only(bottom: 30, left: 16, right: 16),
                        child: StreamBuilder<Duration>(
                          stream: widget.player.stream.position,
                          initialData: widget.player.state.position,
                          builder: (context, positionSnapshot) {
                            final position = positionSnapshot.data ?? Duration.zero;
                            final duration = widget.player.state.duration;
                            return Row(
                              children: [
                                Text(_formatDuration(position), style: const TextStyle(color: Colors.white)),
                                Expanded(
                                  child: SliderTheme(
                                    data: SliderThemeData(
                                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                                      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                                      activeTrackColor: Colors.white,
                                      inactiveTrackColor: Colors.white.withValues(alpha: 0.3),
                                      thumbColor: Colors.white,
                                    ),
                                    child: Slider(
                                      value: _isDragging
                                          ? _dragValue
                                          : position.inMilliseconds.toDouble().clamp(0.0, duration.inMilliseconds.toDouble()),
                                      max: duration.inMilliseconds.toDouble() > 0 ? duration.inMilliseconds.toDouble() : 1.0,
                                      onChangeStart: (value) => setState(() => _isDragging = true),
                                      onChanged: (value) => setState(() => _dragValue = value),
                                      onChangeEnd: (value) {
                                        setState(() => _isDragging = false);
                                        widget.player.seek(Duration(milliseconds: value.toInt()));
                                      },
                                    ),
                                  ),
                                ),
                                Text(_formatDuration(duration), style: const TextStyle(color: Colors.white)),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Screenshot preview thumbnail (One UI style, kiri bawah)
            if (_savedPreview != null && _previewAnim != null)
              Positioned(
                left: 16,
                bottom: 100,
                child: FadeTransition(
                  opacity: _previewAnim!,
                  child: ScaleTransition(
                    scale: Tween<double>(begin: 0.5, end: 1.0).animate(_previewAnim!),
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

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    String twoDigitMinutes = twoDigits(duration.inMinutes.remainder(60));
    String twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));
    if (duration.inHours > 0) return "${twoDigits(duration.inHours)}:$twoDigitMinutes:$twoDigitSeconds";
    return "$twoDigitMinutes:$twoDigitSeconds";
  }
}
