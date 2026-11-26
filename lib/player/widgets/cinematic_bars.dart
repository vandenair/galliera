import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../data/cinematic_store.dart';

/// Kurva MD3 Emphasized Decelerate (standar transisi masuk/keluar elemen penuh).
const Curve kEmphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1.0);

/// Status tombol Mode Sinematik (poin 17).
enum CinematicButtonState {
  /// Mati dan tidak ada segmen otomatis aktif (outlined).
  off,

  /// Dinyalakan secara manual oleh pengguna (filled).
  manualOn,

  /// Video punya segmen otomatis dan belum di-override manual (outlined +
  /// badge titik).
  auto,
}

/// Keadaan visual Mode Sinematik yang sedang berjalan untuk satu sesi video.
@immutable
class CinematicVisualState {
  const CinematicVisualState({
    this.active = false,
    this.barPct = kCinematicBarPct,
    this.transitionMs = kCinematicTransitionMs,
    this.buttonState = CinematicButtonState.off,
  });

  /// Apakah tampilan sinematik (zoom cover + bar hitam) sedang aktif.
  final bool active;

  /// Persentase tinggi layar untuk masing-masing bar atas & bawah.
  final double barPct;

  /// Durasi transisi (ms).
  final int transitionMs;

  /// Status ikon tombol di kontrol pemutar.
  final CinematicButtonState buttonState;

  CinematicVisualState copyWith({
    bool? active,
    double? barPct,
    int? transitionMs,
    CinematicButtonState? buttonState,
  }) => CinematicVisualState(
    active: active ?? this.active,
    barPct: barPct ?? this.barPct,
    transitionMs: transitionMs ?? this.transitionMs,
    buttonState: buttonState ?? this.buttonState,
  );

  @override
  bool operator ==(Object other) =>
      other is CinematicVisualState &&
      other.active == active &&
      other.barPct == barPct &&
      other.transitionMs == transitionMs &&
      other.buttonState == buttonState;

  @override
  int get hashCode => Object.hash(active, barPct, transitionMs, buttonState);
}

/// Panggung video terpadu untuk Mode Sinematik (Fase 6a).
///
/// Menggerakkan **zoom ke `BoxFit.cover`** dan **bar hitam `#000000` atas/bawah
/// (`barPct` dari tinggi layar)** dalam SATU `AnimationController` 350 ms
/// dengan kurva MD3 emphasized decelerate. Bila `MediaQuery.disableAnimations`
/// aktif ("Hapus animasi" Android), transisi berlangsung instan tanpa animasi.
class CinematicVideoStage extends StatefulWidget {
  const CinematicVideoStage({
    super.key,
    required this.active,
    required this.barPct,
    required this.transitionMs,
    required this.userFit,
    required this.videoSize,
    required this.videoBuilder,
  });

  final bool active;
  final double barPct;
  final int transitionMs;

  /// Ukuran tampilan pilihan pengguna saat sinematik tidak aktif.
  final BoxFit userFit;

  /// Ukuran asli video (sudah memperhitungkan rotasi) untuk menghitung skala
  /// tepat dari `contain` ke `cover` tanpa rebuild texture video.
  final Size videoSize;

  /// Membangun widget `Video` dengan `BoxFit` yang dibutuhkan.
  final Widget Function(BoxFit fit) videoBuilder;

  @override
  State<CinematicVideoStage> createState() => _CinematicVideoStageState();
}

class _CinematicVideoStageState extends State<CinematicVideoStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: widget.active ? 1.0 : 0.0,
    duration: Duration(milliseconds: widget.transitionMs),
  );

  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _controller,
    curve: kEmphasizedDecelerate,
    reverseCurve: kEmphasizedDecelerate.flipped,
  );

  @override
  void didUpdateWidget(covariant CinematicVideoStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      final disableAnim = MediaQuery.disableAnimationsOf(context);
      if (disableAnim || widget.transitionMs <= 0) {
        _controller.value = widget.active ? 1.0 : 0.0;
      } else {
        _controller.duration = Duration(milliseconds: widget.transitionMs);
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
    _curve.dispose();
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
        final coverScale = _coverScaleFor(viewport);
        final barFraction = widget.barPct.clamp(0.0, 0.45);

        return AnimatedBuilder(
          animation: _curve,
          builder: (context, _) {
            final t = _curve.value;
            final barHeight = viewport.height * barFraction * t;

            // Jika pilihan pengguna `contain`, animasikan skala 1.0 → coverScale
            // secara halus tanpa mengubah `fit` mpv (nol frame drop / lompat).
            // Jika pilihan pengguna `cover`, sudah penuh (skala tetap 1.0).
            // Jika pilihan pengguna `fill`, beralih ke `cover` selama t > 0.
            final BoxFit renderFit;
            final double scale;
            if (widget.userFit == BoxFit.contain) {
              renderFit = BoxFit.contain;
              scale = lerpDouble(1.0, coverScale, t) ?? 1.0;
            } else if (widget.userFit == BoxFit.cover) {
              renderFit = BoxFit.cover;
              scale = 1.0;
            } else {
              renderFit = t > 0 ? BoxFit.cover : widget.userFit;
              scale = 1.0;
            }

            return Stack(
              fit: StackFit.expand,
              children: [
                ClipRect(
                  child: Transform.scale(
                    scale: scale,
                    child: widget.videoBuilder(renderFit),
                  ),
                ),
                if (barHeight > 0.0) ...[
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: barHeight,
                    child: const IgnorePointer(
                      child: ColoredBox(color: Color(0xFF000000)),
                    ),
                  ),
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    height: barHeight,
                    child: const IgnorePointer(
                      child: ColoredBox(color: Color(0xFF000000)),
                    ),
                  ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}
