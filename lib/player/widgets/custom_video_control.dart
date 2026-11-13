import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';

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

  // Screenshot preview state
  Uint8List? _screenshotPreview;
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
      setState(() => _screenshotPreview = bytes);
      _previewAnimController?.forward(from: 0.0);

      // Simpan ke galeri di background, tidak menahan UI thread
      unawaited(PhotoManager.editor.saveImage(
        bytes,
        filename: 'Screenshot_${DateTime.now().millisecondsSinceEpoch}.jpg',
      ));

      // Hilangkan preview setelah 2.5 detik
      Future.delayed(const Duration(milliseconds: 2500), () {
        if (mounted) {
          _previewAnimController?.reverse().then((_) {
            if (mounted) setState(() => _screenshotPreview = null);
          });
        }
      });
    } catch (e) {
      debugPrint("Screenshot error: $e");
    }
  }

  void _openGifEditor() {
    if (widget.videoPath.isEmpty) return;

    widget.player.pause();
    final currentPosition = widget.player.state.position;
    final totalDuration = widget.player.state.duration;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => GifEditorPage(
          videoPath: widget.videoPath,
          totalDuration: totalDuration,
          currentPosition: currentPosition,
        ),
      ),
    );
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
                            builder: (context, snapshot) {
                              final playing = snapshot.data ?? false;
                              return IconButton(
                                icon: Icon(
                                  playing ? Icons.pause_circle_filled : Icons.play_circle_fill,
                                  color: Colors.white,
                                  size: 70,
                                ),
                                onPressed: () => playing ? widget.player.pause() : widget.player.play(),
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
            if (_screenshotPreview != null && _previewAnim != null)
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
                          _screenshotPreview!,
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

// ===========================================================================
// GIF EDITOR PAGE — Full page trimmer ala One UI Gallery
// ===========================================================================

class GifEditorPage extends StatefulWidget {
  final String videoPath;
  final Duration totalDuration;
  final Duration currentPosition;

  const GifEditorPage({
    super.key,
    required this.videoPath,
    required this.totalDuration,
    required this.currentPosition,
  });

  @override
  State<GifEditorPage> createState() => _GifEditorPageState();
}

class _GifEditorPageState extends State<GifEditorPage> {
  late double _trimStart;
  late double _trimEnd;
  late double _maxDuration;
  final double _maxGifDuration = 10.0;

  bool _isGenerating = false;

  bool _draggingLeft = false;
  bool _draggingRight = false;

  @override
  void initState() {
    super.initState();
    _maxDuration = widget.totalDuration.inMilliseconds / 1000.0;
    final current = widget.currentPosition.inMilliseconds / 1000.0;

    _trimStart = current;
    _trimEnd = (current + 3.0).clamp(0.0, _maxDuration);

    if (_trimEnd - _trimStart < 1.0 && _maxDuration > 1.0) {
      _trimStart = (_trimEnd - 3.0).clamp(0.0, _maxDuration);
    }
  }

  String _formatTime(double seconds) {
    final dur = Duration(milliseconds: (seconds * 1000).toInt());
    final m = dur.inMinutes.toString().padLeft(2, '0');
    final s = (dur.inSeconds % 60).toString().padLeft(2, '0');
    return "$m:$s";
  }

  Future<void> _generateGif() async {
    setState(() => _isGenerating = true);

    try {
      final tempDir = await getTemporaryDirectory();
      final outputPath =
          '${tempDir.path}/output_${DateTime.now().millisecondsSinceEpoch}.gif';
      final duration = _trimEnd - _trimStart;

      final command =
          '-ss $_trimStart -t $duration -i "${widget.videoPath}" '
          '-vf "fps=10,scale=480:-1:flags=lanczos" -loop 0 "$outputPath"';

      final session = await FFmpegKit.execute(command);
      final returnCode = await session.getReturnCode();

      if (ReturnCode.isSuccess(returnCode)) {
        final bytes = await File(outputPath).readAsBytes();
        await PhotoManager.editor.saveImage(
          bytes,
          filename: 'GIF_${DateTime.now().millisecondsSinceEpoch}.gif',
        );

        if (mounted) {
          Navigator.pop(context);
        }
      } else {
        throw Exception('Proses FFmpeg gagal.');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _isGenerating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gifDuration = _trimEnd - _trimStart;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Buat GIF'),
        actions: [
          if (!_isGenerating)
            TextButton.icon(
              onPressed: _generateGif,
              icon: const Icon(Icons.check, color: Colors.white),
              label: const Text('Simpan', style: TextStyle(color: Colors.white)),
            ),
        ],
      ),
      body: Column(
        children: [
          const Spacer(),

          Column(
            children: [
              Text(
                '${_formatTime(_trimStart)} — ${_formatTime(_trimEnd)}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '${gifDuration.toStringAsFixed(1)} detik',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),

          const Spacer(),

          // === TRIMMER UI ===
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: LayoutBuilder(
              builder: (context, constraints) {
                return _buildTrimmer(constraints.maxWidth);
              },
            ),
          ),

          const SizedBox(height: 16),

          Text(
            'Maks ${_maxGifDuration.toInt()} detik',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.4),
              fontSize: 12,
            ),
          ),

          const SizedBox(height: 32),

          if (_isGenerating)
            const Padding(
              padding: EdgeInsets.only(bottom: 40),
              child: Column(
                children: [
                  SizedBox(
                    width: 48, height: 48,
                    child: CircularProgressIndicator(
                      color: Colors.blueAccent,
                      strokeWidth: 3,
                    ),
                  ),
                  SizedBox(height: 12),
                  Text('Membuat GIF...', style: TextStyle(color: Colors.white54)),
                ],
              ),
            )
          else
            const SizedBox(height: 40),
        ],
      ),
    );
  }

  Widget _buildTrimmer(double totalWidth) {
    if (_maxDuration <= 0) return const SizedBox.shrink();

    const handleWidth = 16.0;
    final trackWidth = totalWidth - handleWidth * 2;

    final leftFrac = _trimStart / _maxDuration;
    final rightFrac = _trimEnd / _maxDuration;

    final leftPos = leftFrac * trackWidth;
    final rightPos = rightFrac * trackWidth;
    final selectedWidth = rightPos - leftPos;

    return SizedBox(
      height: 56,
      child: GestureDetector(
        onHorizontalDragStart: (details) {
          final dx = details.localPosition.dx;
          final leftHandleCenter = handleWidth + leftPos;
          final rightHandleCenter = handleWidth + rightPos;

          if ((dx - leftHandleCenter).abs() < (dx - rightHandleCenter).abs()) {
            _draggingLeft = true;
            _draggingRight = false;
          } else {
            _draggingLeft = false;
            _draggingRight = true;
          }
        },
        onHorizontalDragUpdate: (details) {
          final secondsPerPixel = _maxDuration / trackWidth;
          final delta = details.delta.dx * secondsPerPixel;

          setState(() {
            if (_draggingLeft) {
              _trimStart = (_trimStart + delta).clamp(0.0, _trimEnd - 0.5);
              if (_trimEnd - _trimStart > _maxGifDuration) {
                _trimStart = _trimEnd - _maxGifDuration;
              }
            } else if (_draggingRight) {
              _trimEnd = (_trimEnd + delta).clamp(_trimStart + 0.5, _maxDuration);
              if (_trimEnd - _trimStart > _maxGifDuration) {
                _trimEnd = _trimStart + _maxGifDuration;
              }
            }
          });
        },
        onHorizontalDragEnd: (_) {
          _draggingLeft = false;
          _draggingRight = false;
        },
        child: Stack(
          children: [
            Positioned(
              left: handleWidth,
              right: handleWidth,
              top: 8,
              bottom: 8,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
            ),
            Positioned(
              left: handleWidth + leftPos,
              top: 8,
              bottom: 8,
              width: selectedWidth,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.blueAccent.withValues(alpha: 0.35),
                  border: const Border.symmetric(
                    horizontal: BorderSide(color: Colors.blueAccent, width: 2),
                  ),
                ),
              ),
            ),
            if (leftPos > 0)
              Positioned(
                left: handleWidth,
                top: 8,
                bottom: 8,
                width: leftPos,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.5),
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(6),
                      bottomLeft: Radius.circular(6),
                    ),
                  ),
                ),
              ),
            if (rightPos < trackWidth)
              Positioned(
                left: handleWidth + rightPos,
                top: 8,
                bottom: 8,
                width: trackWidth - rightPos,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.5),
                    borderRadius: const BorderRadius.only(
                      topRight: Radius.circular(6),
                      bottomRight: Radius.circular(6),
                    ),
                  ),
                ),
              ),
            Positioned(
              left: leftPos,
              top: 0,
              bottom: 0,
              width: handleWidth,
              child: const _TrimHandle(isLeft: true),
            ),
            Positioned(
              left: handleWidth + rightPos,
              top: 0,
              bottom: 0,
              width: handleWidth,
              child: const _TrimHandle(isLeft: false),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrimHandle extends StatelessWidget {
  final bool isLeft;
  const _TrimHandle({required this.isLeft});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.blueAccent,
        borderRadius: BorderRadius.horizontal(
          left: isLeft ? const Radius.circular(6) : Radius.zero,
          right: isLeft ? Radius.zero : const Radius.circular(6),
        ),
      ),
      child: Center(
        child: Container(
          width: 3,
          height: 20,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}
