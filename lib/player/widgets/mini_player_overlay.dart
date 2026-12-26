import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../features/viewer/media_viewer_page.dart';
import '../mini_player_controller.dart';

/// Overlay global untuk **In-App Floating Mini-Player** dan jendela bersih
/// **Android System PiP** (`F11c-gvf`).
///
/// Ketika pengguna mengetuk ikon PiP di pemutar video, kartu mengambang ini
/// tetap tampil di atas tab **Gambar**, **Album**, isi Album, maupun **Jelajah**.
/// Saat keluar ke Home, [MiniPlayerController.inSystemPip] menjadi `true` dan
/// lapisan ini merender frame video penuh yang bersih di jendela PiP sistem.
class MiniPlayerOverlay extends StatefulWidget {
  const MiniPlayerOverlay({
    super.key,
    required this.child,
    required this.navigatorKey,
  });

  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<MiniPlayerOverlay> createState() => _MiniPlayerOverlayState();
}

class _MiniPlayerOverlayState extends State<MiniPlayerOverlay> {
  Offset? _position;
  String? _lastAssetId;
  bool _controlsShown = false;
  Timer? _hideControlsTimer;

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    super.dispose();
  }

  void _showControlsTemporarily() {
    _hideControlsTimer?.cancel();
    setState(() => _controlsShown = true);
    _hideControlsTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controlsShown = false);
    });
  }

  void _toggleControls() {
    if (_controlsShown) {
      _hideControlsTimer?.cancel();
      setState(() => _controlsShown = false);
    } else {
      _showControlsTemporarily();
    }
  }

  void _expand(MiniPlayerController controller) {
    final session = controller.session;
    if (session == null) return;
    _hideControlsTimer?.cancel();
    _controlsShown = false;
    final handoff = controller.takeForExpand();
    if (handoff == null) return;
    widget.navigatorKey.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => MediaViewerPage(
          assets: session.assets,
          initialIndex: session.index,
          favorites: session.favorites,
          fromAlbum: session.fromAlbum,
          albumKey: session.albumKey,
          onLoadMore: session.onLoadMore,
          autoPlay: true,
          initialHandoff: handoff,
        ),
      ),
    );
  }

  void _reportSourceRect(
    MiniPlayerController controller,
    Offset offset,
    Size cardSize,
    double dpr,
  ) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !controller.isActive) return;
      controller.updateSourceRect(
        Rect.fromLTWH(
          offset.dx * dpr,
          offset.dy * dpr,
          cardSize.width * dpr,
          cardSize.height * dpr,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = MiniPlayerScope.maybeOf(context);
    final session = controller?.session;
    if (controller == null || session == null) {
      _lastAssetId = null;
      _position = null;
      return widget.child;
    }

    if (_lastAssetId != session.asset.id) {
      _lastAssetId = session.asset.id;
      _position = null;
      _controlsShown = false;
    }

    return ValueListenableBuilder<bool>(
      valueListenable: controller.inSystemPip,
      builder: (context, inPip, _) {
        if (inPip) {
          return Stack(
            fit: StackFit.expand,
            children: [
              widget.child,
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black,
                  child: Video(
                    controller: session.controller,
                    controls: NoVideoControls,
                    fit: BoxFit.contain,
                    fill: Colors.transparent,
                    subtitleViewConfiguration: const SubtitleViewConfiguration(
                      visible: false,
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        final media = MediaQuery.of(context);
        final viewport = media.size;
        final safe = media.padding;
        final cardSize = computeMiniPlayerSize(session.videoSize);
        const margin = 12.0;

        final defaultOffset = Offset(
          viewport.width - safe.right - cardSize.width - margin,
          viewport.height - safe.bottom - cardSize.height - 96.0,
        );
        final offset = clampMiniPlayerOffset(
          _position ?? defaultOffset,
          viewport: viewport,
          cardSize: cardSize,
          safePadding: safe,
          margin: margin,
        );
        _reportSourceRect(controller, offset, cardSize, media.devicePixelRatio);

        return Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            AnimatedPositioned(
              duration: _isDragging
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              left: offset.dx,
              top: offset.dy,
              width: cardSize.width,
              height: cardSize.height,
              child: GestureDetector(
                onTap: _toggleControls,
                onPanStart: (_) {
                  _isDragging = true;
                  _position = offset;
                },
                onPanUpdate: (details) {
                  final next = clampMiniPlayerOffset(
                    (_position ?? offset) + details.delta,
                    viewport: viewport,
                    cardSize: cardSize,
                    safePadding: safe,
                    margin: margin,
                  );
                  setState(() => _position = next);
                },
                onPanEnd: (_) {
                  _isDragging = false;
                  final snapped = snapMiniPlayerOffset(
                    _position ?? offset,
                    viewport: viewport,
                    cardSize: cardSize,
                    safePadding: safe,
                    margin: margin,
                  );
                  setState(() => _position = snapped);
                },
                onPanCancel: () {
                  _isDragging = false;
                  setState(() {});
                },
                child: Material(
                  elevation: 8,
                  color: Colors.black,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: Colors.white24),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Video(
                        controller: session.controller,
                        controls: NoVideoControls,
                        fit: BoxFit.cover,
                        fill: Colors.black,
                        subtitleViewConfiguration:
                            const SubtitleViewConfiguration(visible: false),
                      ),
                      // Overlay kontrol mini-player (muncul saat diketuk).
                      AnimatedOpacity(
                        opacity: _controlsShown ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 180),
                        child: IgnorePointer(
                          ignoring: !_controlsShown,
                          child: ColoredBox(
                            color: Colors.black.withValues(alpha: 0.38),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Positioned(
                                  left: 2,
                                  top: 2,
                                  child: IconButton(
                                    tooltip: 'Perbesar',
                                    constraints: const BoxConstraints.tightFor(
                                      width: 48,
                                      height: 48,
                                    ),
                                    iconSize: 22,
                                    color: Colors.white,
                                    icon: const Icon(
                                      Symbols.open_in_full_rounded,
                                    ),
                                    onPressed: () => _expand(controller),
                                  ),
                                ),
                                Positioned(
                                  right: 2,
                                  top: 2,
                                  child: IconButton(
                                    tooltip: 'Tutup mini-player',
                                    constraints: const BoxConstraints.tightFor(
                                      width: 48,
                                      height: 48,
                                    ),
                                    iconSize: 22,
                                    color: Colors.white,
                                    icon: const Icon(Symbols.close_rounded),
                                    onPressed: controller.close,
                                  ),
                                ),
                                Center(
                                  child: ValueListenableBuilder<bool>(
                                    valueListenable: controller.isPlaying,
                                    builder: (context, playing, _) =>
                                        IconButton(
                                          tooltip: playing ? 'Jeda' : 'Putar',
                                          constraints:
                                              const BoxConstraints.tightFor(
                                                width: 48,
                                                height: 48,
                                              ),
                                          iconSize: 34,
                                          color: Colors.white,
                                          icon: Icon(
                                            playing
                                                ? Symbols.pause_rounded
                                                : Symbols.play_arrow_rounded,
                                            fill: 1,
                                          ),
                                          onPressed: () {
                                            controller.togglePlayPause();
                                            _showControlsTemporarily();
                                          },
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // Bilah progres 3 dp di tepi bawah.
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 3,
                        child: StreamBuilder<Duration>(
                          stream: session.player.stream.position,
                          initialData: session.player.state.position,
                          builder: (context, snap) {
                            final posMs =
                                (snap.data ?? session.player.state.position)
                                    .inMilliseconds;
                            final durMs =
                                session.player.state.duration.inMilliseconds;
                            final value = durMs > 0
                                ? (posMs / durMs).clamp(0.0, 1.0)
                                : 0.0;
                            return LinearProgressIndicator(
                              value: value,
                              minHeight: 3,
                              backgroundColor: Colors.white24,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                Theme.of(context).colorScheme.primary,
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  bool _isDragging = false;
}
