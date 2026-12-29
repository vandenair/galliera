import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

/// Gaya sensor privasi (`F13c-tsf`).
enum MosaicStyle {
  pixelate('Mosaik'),
  blur('Buram');

  const MosaicStyle(this.label);

  final String label;
}

/// Bentuk aplikasi sensor privasi: kuas bebas atau kotak cepat screenshot.
enum MosaicShape {
  brush('Kuas'),
  rect('Kotak');

  const MosaicShape(this.label);

  final String label;
}

/// Satu goresan atau kotak **Mosaik / Buramkan** dalam koordinat normalisasi
/// `[0..1]` terhadap foto pasca *Potong & Putar*.
@immutable
class MosaicStroke {
  const MosaicStroke({
    required this.style,
    required this.shape,
    required this.points,
    this.radiusNorm = 0.045,
    this.strength = 0.65,
  });

  final MosaicStyle style;
  final MosaicShape shape;
  final List<Offset> points;

  /// Jari-jari kuas relatif terhadap `min(width, height)` (`0.015..0.12`).
  final double radiusNorm;

  /// Kekuatan pixelate/blur (`0.2..1.0`).
  final double strength;

  Map<String, Object> toArgs() => {
    'style': style.name,
    'shape': shape.name,
    'radius': radiusNorm,
    'strength': strength,
    'points': [
      for (final p in points) [p.dx, p.dy],
    ],
  };

  @override
  bool operator ==(Object other) =>
      other is MosaicStroke &&
      other.style == style &&
      other.shape == shape &&
      (other.radiusNorm - radiusNorm).abs() < 1e-5 &&
      (other.strength - strength).abs() < 1e-5 &&
      listEquals(other.points, points);

  @override
  int get hashCode => Object.hash(
    style,
    shape,
    radiusNorm.toStringAsFixed(4),
    strength.toStringAsFixed(4),
    Object.hashAll(points),
  );
}

/// Palet warna ringkas & kontras untuk **Coretan** dan **Teks/Label**.
const List<int> kEditorPaletteColors = [
  0xFFFFFFFF, // Putih
  0xFF141414, // Hitam
  0xFFFF4D4F, // Merah
  0xFFFFD60A, // Kuning
  0xFF34C759, // Hijau
  0xFF3B82F6, // Biru
];

/// Satu goresan **Coretan** halus dalam koordinat normalisasi `[0..1]`.
@immutable
class DoodleStroke {
  const DoodleStroke({
    required this.points,
    required this.colorValue,
    this.widthNorm = 0.012,
  });

  final List<Offset> points;
  final int colorValue;

  /// Tebal garis relatif terhadap `min(width, height)` (`0.004..0.04`).
  final double widthNorm;

  Map<String, Object> toArgs() => {
    'color': colorValue,
    'width': widthNorm,
    'points': [
      for (final p in points) [p.dx, p.dy],
    ],
  };

  @override
  bool operator ==(Object other) =>
      other is DoodleStroke &&
      other.colorValue == colorValue &&
      (other.widthNorm - widthNorm).abs() < 1e-5 &&
      listEquals(other.points, points);

  @override
  int get hashCode => Object.hash(
    colorValue,
    widthNorm.toStringAsFixed(4),
    Object.hashAll(points),
  );
}

/// Gaya latar belakang badge untuk lapisan **Teks / Label**.
enum TextBadgeStyle {
  none('Tanpa latar'),
  darkPill('Pill gelap'),
  lightPill('Pill terang');

  const TextBadgeStyle(this.label);

  final String label;
}

/// Satu lapisan **Teks / Label** dengan posisi normalisasi `[0..1]`.
@immutable
class PhotoTextLayer {
  const PhotoTextLayer({
    required this.id,
    required this.text,
    this.position = const Offset(0.5, 0.5),
    this.scale = 1.0,
    this.rotation = 0.0,
    this.colorValue = 0xFFFFFFFF,
    this.badgeStyle = TextBadgeStyle.darkPill,
  });

  final String id;
  final String text;
  final Offset position;
  final double scale;
  final double rotation;
  final int colorValue;
  final TextBadgeStyle badgeStyle;

  PhotoTextLayer copyWith({
    String? text,
    Offset? position,
    double? scale,
    double? rotation,
    int? colorValue,
    TextBadgeStyle? badgeStyle,
  }) => PhotoTextLayer(
    id: id,
    text: text ?? this.text,
    position: position ?? this.position,
    scale: (scale ?? this.scale).clamp(0.4, 3.5),
    rotation: rotation ?? this.rotation,
    colorValue: colorValue ?? this.colorValue,
    badgeStyle: badgeStyle ?? this.badgeStyle,
  );

  Map<String, Object> toArgs() => {
    'id': id,
    'text': text,
    'x': position.dx,
    'y': position.dy,
    'scale': scale,
    'rotation': rotation,
    'color': colorValue,
    'badge': badgeStyle.name,
  };

  @override
  bool operator ==(Object other) =>
      other is PhotoTextLayer &&
      other.id == id &&
      other.text == text &&
      (other.position.dx - position.dx).abs() < 1e-5 &&
      (other.position.dy - position.dy).abs() < 1e-5 &&
      (other.scale - scale).abs() < 1e-4 &&
      (other.rotation - rotation).abs() < 1e-4 &&
      other.colorValue == colorValue &&
      other.badgeStyle == badgeStyle;

  @override
  int get hashCode => Object.hash(
    id,
    text,
    position.dx.toStringAsFixed(4),
    position.dy.toStringAsFixed(4),
    scale.toStringAsFixed(3),
    rotation.toStringAsFixed(3),
    colorValue,
    badgeStyle,
  );
}

/// Rasio kanvas saat **Bingkai** aktif (siap unggah media sosial).
enum FrameAspect {
  original('Ikuti foto', null),
  square('1:1', 1.0),
  r4x5('4:5', 4 / 5),
  r9x16('9:16', 9 / 16);

  const FrameAspect(this.label, this.ratio);

  final String label;
  final double? ratio;
}

/// Preset warna bingkai bersih & pastel lembut.
const List<({String label, int colorValue})> kFrameColorPresets = [
  (label: 'Putih bersih', colorValue: 0xFFFFFFFF),
  (label: 'Hitam galeri', colorValue: 0xFF121212),
  (label: 'Krem lembut', colorValue: 0xFFF5EFE6),
  (label: 'Biru kabut', colorValue: 0xFFE3ECF5),
  (label: 'Sage lembut', colorValue: 0xFFE2ECE4),
  (label: 'Mawar lembut', colorValue: 0xFFF6E4E8),
];

/// Konfigurasi **Bingkai** foto (`F13c-tsf`).
@immutable
class PhotoFrameConfig {
  const PhotoFrameConfig({
    this.enabled = false,
    this.colorValue = 0xFFFFFFFF,
    this.thickness = 0.05,
    this.aspect = FrameAspect.original,
  });

  final bool enabled;
  final int colorValue;

  /// Ketebalan bingkai relatif terhadap `min(width, height)` (`0.0..0.22`).
  final double thickness;
  final FrameAspect aspect;

  static const none = PhotoFrameConfig();

  PhotoFrameConfig copyWith({
    bool? enabled,
    int? colorValue,
    double? thickness,
    FrameAspect? aspect,
  }) => PhotoFrameConfig(
    enabled: enabled ?? this.enabled,
    colorValue: colorValue ?? this.colorValue,
    thickness: (thickness ?? this.thickness).clamp(0.0, 0.22),
    aspect: aspect ?? this.aspect,
  );

  Map<String, Object> toArgs() => {
    'enabled': enabled,
    'color': colorValue,
    'thickness': thickness,
    'aspect': aspect.name,
  };

  @override
  bool operator ==(Object other) =>
      other is PhotoFrameConfig &&
      other.enabled == enabled &&
      other.colorValue == colorValue &&
      (other.thickness - thickness).abs() < 1e-4 &&
      other.aspect == aspect;

  @override
  int get hashCode =>
      Object.hash(enabled, colorValue, thickness.toStringAsFixed(4), aspect);
}
