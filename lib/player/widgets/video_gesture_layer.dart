import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:screen_brightness/screen_brightness.dart';

/// Jenis penyesuaian yang sedang ditampilkan indikatornya.
enum AdjustKind { brightness, volume }

/// Kecerahan (khusus jendela aplikasi) dan volume media HP untuk viewer.
///
/// Dimiliki viewer: satu instance untuk semua halaman video, `init()` saat
/// viewer dibuka dan `dispose()` saat ditutup (kecerahan dikembalikan,
/// tombol volume fisik dilepas lagi ke sistem).
class VideoAdjustController extends ChangeNotifier {
  /// Kanal ke MainActivity untuk mencegat tombol volume fisik, agar yang
  /// tampil indikator aplikasi, bukan panel volume sistem.
  static const _volumeKeys = MethodChannel('galliera/volume_keys');

  static const _hideDelay = Duration(milliseconds: 600);

  double _brightness = 0.5;
  double _volume = 0.5;
  AdjustKind? _kind;
  bool _dragging = false;
  bool _disposed = false;
  Timer? _hideTimer;
  StreamSubscription<double>? _volumeSub;

  // Throttle pemanggilan platform channel saat drag.
  double? _lastSentVolume;

  double get brightness => _brightness;
  double get volume => _volume;

  /// Indikator yang sedang tampil; `null` bila tersembunyi.
  AdjustKind? get kind => _kind;

  Future<void> init() async {
    try {
      _brightness = await ScreenBrightness.instance.application;
    } catch (e) {
      debugPrint('Baca kecerahan gagal: $e');
    }
    try {
      _volume = await FlutterVolumeController.getVolume() ?? _volume;
      await FlutterVolumeController.updateShowSystemUI(false);
      _volumeSub = FlutterVolumeController.addListener(
        _onSystemVolumeChanged,
        emitOnStart: false,
      );
      await _volumeKeys.invokeMethod('setIntercept', true);
    } catch (e) {
      debugPrint('Inisialisasi volume gagal: $e');
    }
  }

  /// Volume berubah dari luar (tombol fisik yang dicegat MainActivity).
  void _onSystemVolumeChanged(double value) {
    if (_disposed || _dragging) return;
    _volume = value;
    _show(AdjustKind.volume);
    _scheduleHide();
  }

  void beginDrag(AdjustKind kind) {
    _dragging = true;
    _hideTimer?.cancel();
    _show(kind);
  }

  void setBrightness(double value) {
    final v = value.clamp(0.0, 1.0);
    if (v == _brightness) return;
    _brightness = v;
    unawaited(
      ScreenBrightness.instance
          .setApplicationScreenBrightness(v)
          .catchError((Object e) => debugPrint('Set kecerahan gagal: $e')),
    );
    notifyListeners();
  }

  void setVolume(double value) {
    final v = value.clamp(0.0, 1.0);
    if (v == _volume) return;
    _volume = v;
    final last = _lastSentVolume;
    if (last == null || (v - last).abs() >= 0.01 || v == 0 || v == 1) {
      _lastSentVolume = v;
      unawaited(
        FlutterVolumeController.setVolume(v)
            .catchError((Object e) => debugPrint('Set volume gagal: $e')),
      );
    }
    notifyListeners();
  }

  void endDrag() {
    _dragging = false;
    _lastSentVolume = null;
    _scheduleHide();
  }

  void _show(AdjustKind kind) {
    _kind = kind;
    notifyListeners();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_hideDelay, () {
      if (_disposed) return;
      _kind = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _hideTimer?.cancel();
    unawaited(_volumeSub?.cancel());
    FlutterVolumeController.removeListener();
    unawaited(
      FlutterVolumeController.updateShowSystemUI(true).catchError((_) {}),
    );
    unawaited(
      _volumeKeys.invokeMethod('setIntercept', false).catchError((_) => null),
    );
    unawaited(
      ScreenBrightness.instance
          .resetApplicationScreenBrightness()
          .catchError((_) {}),
    );
    super.dispose();
  }
}

/// Lapisan gestur video: tap, double-tap ±10 detik (sisi kiri/kanan),
/// geser vertikal — kiri = kecerahan, kanan = volume — dan tahan lalu geser
/// horizontal = scrub per frame.
///
/// Geser horizontal tanpa menahan dulu tidak ditangani di sini, jadi tetap
/// milik PageView (ganti video). Scrub hanya aktif setelah long-press menang
/// di gesture arena, sehingga tidak bentrok dengan swipe.
class VideoGestureLayer extends StatefulWidget {
  const VideoGestureLayer({
    super.key,
    required this.adjust,
    required this.onTap,
    required this.onDoubleTapLeft,
    required this.onDoubleTapRight,
    required this.onScrubStart,
    required this.onScrubUpdate,
    required this.onScrubEnd,
    this.locked = false,
    required this.child,
  });

  /// Lebar geser (dp) untuk berpindah satu frame.
  static const scrubDpPerFrame = 6.0;

  final VideoAdjustController adjust;
  final VoidCallback onTap;
  final VoidCallback onDoubleTapLeft;
  final VoidCallback onDoubleTapRight;

  /// Long-press diterima: mode scrub aktif.
  final VoidCallback onScrubStart;

  /// Selisih frame dari titik awal scrub (bisa negatif). Dipanggil hanya
  /// saat nilainya berubah.
  final ValueChanged<int> onScrubUpdate;
  final VoidCallback onScrubEnd;

  /// Saat `true` (Mode Kunci Video), double-tap ±10 detik dan geser vertikal
  /// kecerahan/volume diblokir; tap dan scrub tahan-lalu-geser tetap aktif.
  final bool locked;
  final Widget child;

  @override
  State<VideoGestureLayer> createState() => _VideoGestureLayerState();
}

class _VideoGestureLayerState extends State<VideoGestureLayer> {
  /// Geser sejauh fraksi tinggi layar ini = 0 → 100%.
  static const _fullRangeFraction = 0.6;

  /// Zona tepi atas/bawah yang diabaikan (tarikan notifikasi & gesture
  /// navigasi sistem).
  static const _edgeGuard = 48.0;

  AdjustKind? _dragKind;
  double _dragStartValue = 0;
  double _dragDy = 0;
  Offset? _doubleTapPosition;
  bool _scrubbing = false;
  int _scrubFrames = 0;

  @override
  void didUpdateWidget(covariant VideoGestureLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.locked && widget.locked) {
      _onVerticalDragEnd();
    }
  }

  void _onScrubStart() {
    _scrubbing = true;
    _scrubFrames = 0;
    widget.onScrubStart();
  }

  void _onScrubMove(LongPressMoveUpdateDetails details) {
    if (!_scrubbing) return;
    final frames =
        (details.offsetFromOrigin.dx / VideoGestureLayer.scrubDpPerFrame)
            .round();
    if (frames == _scrubFrames) return;
    _scrubFrames = frames;
    widget.onScrubUpdate(frames);
  }

  void _onScrubEnd() {
    if (!_scrubbing) return;
    _scrubbing = false;
    widget.onScrubEnd();
  }

  void _onVerticalDragStart(DragStartDetails details, Size size) {
    final y = details.localPosition.dy;
    if (y < _edgeGuard || y > size.height - _edgeGuard) {
      _dragKind = null;
      return;
    }
    final kind = details.localPosition.dx < size.width / 2
        ? AdjustKind.brightness
        : AdjustKind.volume;
    _dragKind = kind;
    _dragDy = 0;
    _dragStartValue = kind == AdjustKind.brightness
        ? widget.adjust.brightness
        : widget.adjust.volume;
    widget.adjust.beginDrag(kind);
  }

  void _onVerticalDragUpdate(DragUpdateDetails details, Size size) {
    final kind = _dragKind;
    if (kind == null) return;
    _dragDy += details.delta.dy;
    // Geser ke atas (dy negatif) = naik.
    final value = _dragStartValue - _dragDy / (size.height * _fullRangeFraction);
    if (kind == AdjustKind.brightness) {
      widget.adjust.setBrightness(value);
    } else {
      widget.adjust.setVolume(value);
    }
  }

  void _onVerticalDragEnd() {
    if (_dragKind == null) return;
    _dragKind = null;
    widget.adjust.endDrag();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final locked = widget.locked;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: widget.onTap,
          onDoubleTapDown: locked
              ? null
              : (d) => _doubleTapPosition = d.localPosition,
          onDoubleTap: locked
              ? null
              : () {
                  final x = _doubleTapPosition?.dx ?? size.width / 2;
                  if (x < size.width / 2) {
                    widget.onDoubleTapLeft();
                  } else {
                    widget.onDoubleTapRight();
                  }
                },
          onVerticalDragStart: locked
              ? null
              : (d) => _onVerticalDragStart(d, size),
          onVerticalDragUpdate: locked
              ? null
              : (d) => _onVerticalDragUpdate(d, size),
          onVerticalDragEnd: locked ? null : (_) => _onVerticalDragEnd(),
          onVerticalDragCancel: locked ? null : _onVerticalDragEnd,
          onLongPressStart: (_) => _onScrubStart(),
          onLongPressMoveUpdate: _onScrubMove,
          onLongPressEnd: (_) => _onScrubEnd(),
          onLongPressCancel: _onScrubEnd,
          child: widget.child,
        );
      },
    );
  }
}

/// Indikator kecerahan/volume: kapsul gelap dengan ikon, bar, dan persen.
class VideoAdjustIndicator extends StatelessWidget {
  const VideoAdjustIndicator({super.key, required this.adjust});

  final VideoAdjustController adjust;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: adjust,
      builder: (context, _) {
        final kind = adjust.kind;
        return IgnorePointer(
          child: AnimatedOpacity(
            opacity: kind == null ? 0 : 1,
            duration: const Duration(milliseconds: 150),
            child: kind == null ? const SizedBox.shrink() : _pill(context, kind),
          ),
        );
      },
    );
  }

  Widget _pill(BuildContext context, AdjustKind kind) {
    final value =
        kind == AdjustKind.brightness ? adjust.brightness : adjust.volume;
    final percent = (value * 100).round();
    final icon = switch (kind) {
      AdjustKind.brightness => value < 0.34
          ? Symbols.brightness_low_rounded
          : value < 0.67
              ? Symbols.brightness_medium_rounded
              : Symbols.brightness_high_rounded,
      AdjustKind.volume => value == 0
          ? Symbols.volume_off_rounded
          : value < 0.5
              ? Symbols.volume_down_rounded
              : Symbols.volume_up_rounded,
    };
    final label = kind == AdjustKind.brightness ? 'Kecerahan' : 'Volume';

    return Semantics(
      liveRegion: true,
      label: '$label $percent persen',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 22, fill: 1),
            const SizedBox(width: 12),
            SizedBox(
              width: 120,
              child: LinearProgressIndicator(
                value: value,
                minHeight: 4,
                borderRadius: BorderRadius.circular(2),
                color: Colors.white,
                backgroundColor: Colors.white.withValues(alpha: 0.25),
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 40,
              child: Text(
                '$percent%',
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: Colors.white,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
