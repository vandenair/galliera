import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Preferensi mode ambient (diingat antar sesi).
abstract final class AmbientPrefs {
  static const _key = 'video_ambient_v1';

  static Future<bool> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_key) ?? false;
    } catch (_) {
      return false;
    }
  }

  static void save(bool value) {
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_key, value);
      } catch (e) {
        debugPrint('Simpan preferensi ambient gagal: $e');
      }
    }());
  }
}

/// Cahaya ambient di belakang video (seperti mode ambient bioskop/YouTube):
/// warna video "meluber" ke bar hitam.
///
/// Murah dan lembut: tiap ±0,5 detik diambil satu frame sangat kecil dari
/// lapisan video ([frameKey], jalur yang sama dengan screenshot instan) lalu
/// diringkas ke grid warna 6×4. Warna di layar bergerak pelan menuju sampel
/// terbaru (penghalusan eksponensial) dan digambar sebagai gradasi per-titik:
/// tanpa crossfade gambar (sumber kedip) dan tanpa blur per frame. Hanya
/// aktif di ukuran "Pas" dan bila memang ada bar hitam; pengambilan berhenti
/// saat video dijeda / halaman tidak aktif.
class AmbientBackdrop extends StatefulWidget {
  const AmbientBackdrop({
    super.key,
    required this.player,
    required this.frameKey,
    required this.videoRect,
    required this.fit,
    required this.ambient,
    required this.active,
  });

  final Player player;
  final GlobalKey frameKey;
  final ValueListenable<Rect?> videoRect;
  final ValueListenable<BoxFit> fit;
  final ValueListenable<bool> ambient;

  /// Halaman video ini sedang tampil di PageView.
  final bool active;

  @override
  State<AmbientBackdrop> createState() => _AmbientBackdropState();
}

class _AmbientBackdropState extends State<AmbientBackdrop>
    with SingleTickerProviderStateMixin {
  /// Jarak antar-sampel frame. Penghalusan ([_tau]) yang membuat gerak
  /// warnanya mulus, bukan frekuensi sampel.
  static const _interval = Duration(milliseconds: 500);

  /// Waktu (detik) warna bergerak ±63% menuju sampel terbaru.
  static const _tau = 0.7;

  /// Grid warna yang diambil dari frame (titik gradasi).
  static const _cols = 6;
  static const _rows = 4;

  /// Penguat saturasi warna sampel (lihat [_capture]).
  static const _saturationBoost = 1.5;

  /// Sisi terpanjang frame yang ditangkap (px) sebelum diringkas ke grid.
  static const _captureSide = 32.0;

  /// Warna yang sedang tampil & target (RGB 0..1, per titik grid).
  final _current = List<double>.filled(_cols * _rows * 3, 0);
  final _target = List<double>.filled(_cols * _rows * 3, 0);
  bool _hasColors = false;

  /// Memicu repaint tanpa membangun ulang widget.
  final _repaint = ValueNotifier<int>(0);
  late final Ticker _ticker = createTicker(_onTick);
  Duration _lastTick = Duration.zero;

  Timer? _timer;
  StreamSubscription<bool>? _playingSub;
  bool _capturing = false;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    widget.fit.addListener(_sync);
    widget.ambient.addListener(_sync);
    widget.videoRect.addListener(_sync);
    _playingSub = widget.player.stream.playing.listen((_) => _sync());
  }

  /// Juga saat ukuran layar berubah (putar layar → bar hitam bisa
  /// muncul/hilang).
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void didUpdateWidget(covariant AmbientBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) _sync();
  }

  @override
  void dispose() {
    widget.fit.removeListener(_sync);
    widget.ambient.removeListener(_sync);
    widget.videoRect.removeListener(_sync);
    unawaited(_playingSub?.cancel());
    _timer?.cancel();
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  /// Rasio video berbeda dari layar → ada bar hitam di mode "Pas".
  bool _hasBars(Size screen) {
    final video = widget.videoRect.value;
    if (video == null || video.width <= 0 || video.height <= 0) return false;
    if (screen.width <= 0 || screen.height <= 0) return false;
    final videoAspect = video.width / video.height;
    final screenAspect = screen.width / screen.height;
    return (videoAspect - screenAspect).abs() / screenAspect > 0.02;
  }

  bool get _enabled {
    if (!mounted || !widget.active) return false;
    if (!widget.ambient.value || widget.fit.value != BoxFit.contain) {
      return false;
    }
    return _hasBars(MediaQuery.sizeOf(context));
  }

  void _sync() {
    if (!mounted) return;
    final enabled = _enabled;
    final playing = widget.player.state.playing;
    if (enabled && playing) {
      _timer ??= Timer.periodic(_interval, (_) => _capture());
      _capture();
    } else {
      _timer?.cancel();
      _timer = null;
      // Dijeda: ambil sekali agar warna sesuai frame yang berhenti.
      if (enabled) _capture();
    }
    final visible = enabled && _hasColors;
    if (visible != _visible) setState(() => _visible = visible);
  }

  Future<void> _capture() async {
    if (_capturing || !_enabled) return;
    _capturing = true;
    try {
      final boundary = widget.frameKey.currentContext?.findRenderObject();
      final video = widget.videoRect.value;
      if (boundary is! RenderRepaintBoundary ||
          !boundary.hasSize ||
          video == null ||
          video.width <= 0 ||
          video.height <= 0) {
        return;
      }

      // Area video (tanpa bar) di dalam lapisan video.
      final box = boundary.size;
      final fitted = applyBoxFit(BoxFit.contain, video.size, box);
      final crop = Alignment.center.inscribe(
        fitted.destination,
        Offset.zero & box,
      );
      final ratio = _captureSide / crop.longestSide;
      final frame = await boundary.toImage(pixelRatio: ratio);

      // Ringkas area video ke grid _cols × _rows (rata-rata per sel).
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawImageRect(
        frame,
        Rect.fromLTWH(
          crop.left * ratio,
          crop.top * ratio,
          crop.width * ratio,
          crop.height * ratio,
        ),
        const Rect.fromLTWH(0, 0, _cols * 1.0, _rows * 1.0),
        Paint()..filterQuality = FilterQuality.medium,
      );
      final grid = await recorder.endRecording().toImage(_cols, _rows);
      frame.dispose();
      final data = await grid.toByteData(format: ui.ImageByteFormat.rawRgba);
      grid.dispose();
      if (!mounted || data == null) return;

      // Tangkapan gagal (lapisan video belum tergambar) = transparan:
      // abaikan, jangan sampai warna jatuh ke hitam lalu naik lagi.
      var opaque = 0;
      for (var i = 0; i < _cols * _rows; i++) {
        if (data.getUint8(i * 4 + 3) > 200) opaque++;
      }
      if (opaque < _cols * _rows ~/ 2) return;

      for (var i = 0; i < _cols * _rows; i++) {
        // Rata-rata area besar membuat warna pudar ke abu-abu: perkuat
        // saturasi agar warna dominan video tetap terasa.
        final hsv = HSVColor.fromColor(
          Color.fromARGB(
            255,
            data.getUint8(i * 4),
            data.getUint8(i * 4 + 1),
            data.getUint8(i * 4 + 2),
          ),
        );
        final boosted = hsv
            .withSaturation((hsv.saturation * _saturationBoost).clamp(0.0, 1.0))
            .toColor();
        _target[i * 3] = boosted.r;
        _target[i * 3 + 1] = boosted.g;
        _target[i * 3 + 2] = boosted.b;
      }
      if (!_hasColors) {
        // Sampel pertama langsung dipakai; tampil lewat fade masuk.
        _current.setAll(0, _target);
        _hasColors = true;
        _repaint.value++;
        _sync();
      } else if (!_ticker.isActive) {
        _lastTick = Duration.zero;
        _ticker.start();
      }
    } catch (e) {
      debugPrint('Tangkap ambient gagal: $e');
    } finally {
      _capturing = false;
    }
  }

  /// Gerakkan warna menuju target (penghalusan eksponensial); ticker
  /// berhenti sendiri begitu warna sudah sampai.
  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dt <= 0) return;
    final k = 1 - math.exp(-dt / _tau);
    var maxDiff = 0.0;
    for (var i = 0; i < _current.length; i++) {
      final diff = _target[i] - _current[i];
      _current[i] += diff * k;
      if (diff.abs() > maxDiff) maxDiff = diff.abs();
    }
    _repaint.value++;
    if (maxDiff < 1 / 255) _ticker.stop();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _visible ? 0.55 : 0,
        duration: const Duration(milliseconds: 600),
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: _AmbientPainter(
              colors: _current,
              cols: _cols,
              rows: _rows,
              repaint: _repaint,
            ),
          ),
        ),
      ),
    );
  }
}

/// Gradasi halus dari grid warna: satu mesh segitiga dengan warna per
/// titik (interpolasi GPU), tanpa blur dan tanpa membuat gambar baru.
/// Baris atas grid = tepi atas video → mengisi bar atas, dst.
class _AmbientPainter extends CustomPainter {
  _AmbientPainter({
    required this.colors,
    required this.cols,
    required this.rows,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final List<double> colors;
  final int cols;
  final int rows;

  @override
  void paint(Canvas canvas, Size size) {
    final positions = <Offset>[];
    final vertexColors = <Color>[];
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        positions.add(
          Offset(size.width * c / (cols - 1), size.height * r / (rows - 1)),
        );
        final i = (r * cols + c) * 3;
        vertexColors.add(
          Color.from(
            alpha: 1,
            red: colors[i].clamp(0.0, 1.0),
            green: colors[i + 1].clamp(0.0, 1.0),
            blue: colors[i + 2].clamp(0.0, 1.0),
          ),
        );
      }
    }
    final indices = <int>[];
    for (var r = 0; r < rows - 1; r++) {
      for (var c = 0; c < cols - 1; c++) {
        final a = r * cols + c;
        final b = a + 1;
        final d = a + cols;
        final e = d + 1;
        indices.addAll([a, b, d, b, e, d]);
      }
    }
    canvas.drawVertices(
      ui.Vertices(
        ui.VertexMode.triangles,
        positions,
        colors: vertexColors,
        indices: indices,
      ),
      BlendMode.dst,
      Paint(),
    );
  }

  @override
  bool shouldRepaint(covariant _AmbientPainter oldDelegate) => false;
}
