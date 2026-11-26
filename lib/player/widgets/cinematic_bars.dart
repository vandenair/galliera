import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../data/cinematic_store.dart';

/// Tiga status tombol & perilaku Mode Sinematik.
enum CinematicButtonState {
  /// MATI: ukuran tampilan pilihan pengguna. Ikon outlined.
  off,

  /// AKTIF: menyala & orientasi cocok dengan video → cover + bar 10%.
  /// Ikon filled.
  active,

  /// DITANGGUHKAN: menyala tapi orientasi tidak cocok → ukuran tampilan
  /// pilihan pengguna (tanpa zoom, tanpa ambient khusus). Ikon outlined +
  /// badge titik.
  suspended,

  /// Video punya segmen otomatis dan belum di-override manual (outlined +
  /// badge titik).
  auto,
}

/// Jenis animasi transisi Mode Sinematik berdasarkan pemicunya.
enum CinematicTransitionKind {
  /// Tap tombol (MATI ↔ AKTIF): koreografi penuh staggered —
  /// masuk 500 ms (zoom 0..0.9, bar 0.24..1.0 `emphasizedDecelerate`),
  /// keluar 350 ms (bar 0..0.7, zoom 0.15..1.0 `emphasizedAccelerate`).
  toggle,

  /// Rotasi → AKTIF lagi (dari DITANGGUHKAN): zoom instan ke cover, bar
  /// hanya fade-in 150 ms.
  resumeFade,

  /// Rotasi → DITANGGUHKAN (atau "Hapus animasi" aktif): langsung tanpa
  /// animasi.
  instant,
}

/// Keadaan visual Mode Sinematik untuk satu sesi video.
@immutable
class CinematicVisualState {
  const CinematicVisualState({
    this.active = false,
    this.barPct = kCinematicBarPct,
    this.transitionMs = kCinematicEnterMs,
    this.transition = CinematicTransitionKind.toggle,
    this.buttonState = CinematicButtonState.off,
  });

  /// true hanya saat status AKTIF (menyala & orientasi layar cocok).
  final bool active;

  /// Persentase tinggi layar untuk masing-masing bar hitam atas & bawah.
  final double barPct;

  /// Durasi transisi (ms).
  final int transitionMs;

  /// Pemicu animasi untuk perubahan [active] terakhir.
  final CinematicTransitionKind transition;

  /// Status ikon tombol di kontrol pemutar.
  final CinematicButtonState buttonState;

  @override
  bool operator ==(Object other) =>
      other is CinematicVisualState &&
      other.active == active &&
      other.barPct == barPct &&
      other.transitionMs == transitionMs &&
      other.transition == transition &&
      other.buttonState == buttonState;

  @override
  int get hashCode =>
      Object.hash(active, barPct, transitionMs, transition, buttonState);
}

/// Panggung video terpadu untuk Mode Sinematik (Fase 6a).
///
/// Koreografi memakai SATU `AnimationController`:
/// - **MASUK (`kCinematicEnterMs = 500`):**
///   - Zoom (`Transform.scale`): `Interval(0.0, 0.9)` · `Easing.emphasizedDecelerate`
///   - Bar (`Transform.translate` dari luar tepi layar, tinggi tetap):
///     `Interval(0.24, 1.0)` · `Easing.emphasizedDecelerate`
/// - **KELUAR (`kCinematicExitMs = 350`):**
///   - Bar keluar ke tepi duluan: `Interval(0.0, 0.7)` · `Easing.emphasizedAccelerate`
///   - Zoom keluar menyusul: `Interval(0.15, 1.0)` · `Easing.emphasizedAccelerate`
/// - **Rotasi → AKTIF (`resumeFade`, 150 ms):** zoom langsung ke posisi akhir,
///   bar hanya fade-in 150 ms.
///
/// Performa: `Video` dibungkus `RepaintBoundary` dan dioper lewat parameter
/// `child:` pada `AnimatedBuilder` (tidak di-rebuild selama animasi); bar atas
/// dan bawah berada di `RepaintBoundary` tersendiri.
class CinematicVideoStage extends StatefulWidget {
  const CinematicVideoStage({
    super.key,
    required this.active,
    required this.barPct,
    required this.transitionMs,
    required this.transition,
    required this.userFit,
    required this.videoSize,
    required this.videoBuilder,
  });

  final bool active;
  final double barPct;
  final int transitionMs;
  final CinematicTransitionKind transition;

  /// Ukuran tampilan pilihan pengguna saat sinematik tidak aktif / ditangguhkan.
  final BoxFit userFit;

  /// Ukuran asli video (sudah memperhitungkan rotasi) untuk menghitung skala
  /// tepat dari `contain` ke `cover` tanpa mengubah `BoxFit`.
  final Size videoSize;

  /// Membangun widget `Video` dengan `BoxFit` yang dibutuhkan.
  final Widget Function(BoxFit fit) videoBuilder;

  @override
  State<CinematicVideoStage> createState() => _CinematicVideoStageState();
}

class _CinematicVideoStageState extends State<CinematicVideoStage>
    with SingleTickerProviderStateMixin {
  // Kurva & interval koreografi masuk (forward: 0 → 1).
  static const Curve _enterZoomCurve = Interval(
    0.0,
    0.9,
    curve: Easing.emphasizedDecelerate,
  );
  static const Curve _enterBarCurve = Interval(
    0.24,
    1.0,
    curve: Easing.emphasizedDecelerate,
  );

  // Kurva & interval koreografi keluar (exitProgress = 1 - value: 0 → 1).
  static const Curve _exitBarCurve = Interval(
    0.0,
    0.7,
    curve: Easing.emphasizedAccelerate,
  );
  static const Curve _exitZoomCurve = Interval(
    0.15,
    1.0,
    curve: Easing.emphasizedAccelerate,
  );

  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.active ? 1.0 : 0.0,
    duration: const Duration(milliseconds: kCinematicEnterMs),
    reverseDuration: const Duration(milliseconds: kCinematicExitMs),
  );

  /// Jenis transisi yang sedang dijalankan.
  CinematicTransitionKind _runningKind = CinematicTransitionKind.toggle;

  /// Arah terakhir (`true` = keluar/reverse, `false` = masuk/forward).
  bool _reversing = false;

  @override
  void didUpdateWidget(covariant CinematicVideoStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      final disableAnim = MediaQuery.disableAnimationsOf(context);
      _runningKind = disableAnim
          ? CinematicTransitionKind.instant
          : widget.transition;

      if (_runningKind == CinematicTransitionKind.instant ||
          widget.transitionMs <= 0) {
        _reversing = !widget.active;
        _controller.value = widget.active ? 1.0 : 0.0;
      } else if (_runningKind == CinematicTransitionKind.resumeFade &&
          widget.active) {
        _reversing = false;
        _controller.duration = const Duration(
          milliseconds: kCinematicResumeFadeMs,
        );
        _controller.forward(from: 0.0);
      } else {
        _reversing = !widget.active;
        _controller.duration = const Duration(milliseconds: kCinematicEnterMs);
        _controller.reverseDuration = const Duration(
          milliseconds: kCinematicExitMs,
        );
        if (widget.active) {
          _controller.forward();
        } else {
          _controller.reverse();
        }
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Faktor skala untuk membesar persis dari `BoxFit.contain` ke `BoxFit.cover`
  /// di dalam [viewport].
  double _coverScaleFor(Size viewport) {
    final vs = widget.videoSize;
    if (vs.width <= 0 ||
        vs.height <= 0 ||
        viewport.width <= 0 ||
        viewport.height <= 0) {
      return 1.0;
    }
    final contain = applyBoxFit(BoxFit.contain, vs, viewport).destination;
    if (contain.width <= 0 || contain.height <= 0) return 1.0;
    return math.max(
      viewport.width / contain.width,
      viewport.height / contain.height,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = constraints.biggest;
        // Faktor skala Pas → cover dihitung sekali per ukuran layar/video.
        final coverScale = widget.userFit == BoxFit.contain
            ? _coverScaleFor(viewport)
            : 1.0;
        final barHeight = viewport.height * widget.barPct.clamp(0.0, 0.45);
        // Untuk `contain` & `cover`, BoxFit tetap konstan sepanjang animasi.
        // Untuk `fill`, pakai `cover` saat sinematik aktif.
        final videoFit = widget.userFit == BoxFit.fill && widget.active
            ? BoxFit.cover
            : widget.userFit;

        // Video widget di-cache sebagai `child` AnimatedBuilder +
        // RepaintBoundary sendiri agar TIDAK pernah di-rebuild tiap frame.
        final videoLayer = RepaintBoundary(child: widget.videoBuilder(videoFit));

        return AnimatedBuilder(
          animation: _controller,
          child: videoLayer,
          builder: (context, child) {
            final v = _controller.value;
            final isResumeFade =
                _runningKind == CinematicTransitionKind.resumeFade &&
                widget.active;

            final double zoomProgress;
            final double barProgress;
            final double barAlpha;

            if (isResumeFade) {
              // Kembali aktif karena rotasi: zoom langsung di posisi akhir,
              // bar fade-in 150 ms.
              zoomProgress = 1.0;
              barProgress = 1.0;
              barAlpha = v;
            } else if (_reversing) {
              // KELUAR (350 ms): bar keluar duluan (0..0.7), zoom menyusul
              // (0.15..1.0), keduanya `Easing.emphasizedAccelerate`.
              final exitP = (1.0 - v).clamp(0.0, 1.0);
              barProgress = 1.0 - _exitBarCurve.transform(exitP);
              zoomProgress = 1.0 - _exitZoomCurve.transform(exitP);
              barAlpha = 1.0;
            } else {
              // MASUK (500 ms): zoom (0..0.9) lalu bar masuk (0.24..1.0),
              // keduanya `Easing.emphasizedDecelerate`.
              zoomProgress = _enterZoomCurve.transform(v);
              barProgress = _enterBarCurve.transform(v);
              barAlpha = 1.0;
            }

            final scale = lerpDouble(1.0, coverScale, zoomProgress) ?? 1.0;
            final barOffset = barHeight * (1.0 - barProgress);

            return Stack(
              fit: StackFit.expand,
              children: [
                ClipRect(
                  child: Transform.scale(scale: scale, child: child),
                ),
                // Bar atas & bawah di RepaintBoundary sendiri, tinggi tetap,
                // masuk/keluar memakai Transform.translate dari luar tepi layar.
                if (barHeight > 0.0 && barProgress > 0.0 && barAlpha > 0.0)
                  RepaintBoundary(
                    child: IgnorePointer(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Positioned(
                            top: 0,
                            left: 0,
                            right: 0,
                            height: barHeight,
                            child: Transform.translate(
                              offset: Offset(0, -barOffset),
                              child: ColoredBox(
                                color: const Color(
                                  0xFF000000,
                                ).withValues(alpha: barAlpha),
                              ),
                            ),
                          ),
                          Positioned(
                            bottom: 0,
                            left: 0,
                            right: 0,
                            height: barHeight,
                            child: Transform.translate(
                              offset: Offset(0, barOffset),
                              child: ColoredBox(
                                color: const Color(
                                  0xFF000000,
                                ).withValues(alpha: barAlpha),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}
