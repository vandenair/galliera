import 'color_matrix.dart';

/// Preset filter warna editor foto (5a). Satu matriks per preset; intensitas
/// mencampur preset dengan foto asli ([ColorMatrixMath.lerp]). Preset yang
/// sama nanti bisa dipakai filter tampilan pemutar (backlog PRD).
class PhotoFilter {
  const PhotoFilter(this.id, this.name, this.matrix);

  final String id;
  final String name;
  final List<double> matrix;

  bool get isNone => id == none.id;

  static final none = PhotoFilter('asli', 'Asli', ColorMatrixMath.identity);

  static final all = <PhotoFilter>[
    none,
    PhotoFilter('mono', 'Mono', ColorMatrixMath.saturation(0)),
    PhotoFilter(
      'noir',
      'Noir',
      ColorMatrixMath.chain([
        ColorMatrixMath.saturation(0),
        ColorMatrixMath.contrast(1.35),
        ColorMatrixMath.brightness(-8),
      ]),
    ),
    PhotoFilter('sepia', 'Sepia', ColorMatrixMath.sepia),
    PhotoFilter(
      'hangat',
      'Hangat',
      ColorMatrixMath.chain([
        ColorMatrixMath.warmth(0.7),
        ColorMatrixMath.saturation(1.1),
      ]),
    ),
    PhotoFilter(
      'sejuk',
      'Sejuk',
      ColorMatrixMath.chain([
        ColorMatrixMath.warmth(-0.7),
        ColorMatrixMath.saturation(0.95),
      ]),
    ),
    PhotoFilter(
      'pudar',
      'Pudar',
      ColorMatrixMath.chain([
        ColorMatrixMath.saturation(0.75),
        ColorMatrixMath.contrast(0.8),
        ColorMatrixMath.brightness(14),
      ]),
    ),
    PhotoFilter(
      'vivid',
      'Vivid',
      ColorMatrixMath.chain([
        ColorMatrixMath.saturation(1.45),
        ColorMatrixMath.contrast(1.1),
      ]),
    ),
    PhotoFilter(
      'retro',
      'Retro',
      ColorMatrixMath.chain([
        ColorMatrixMath.lerp(ColorMatrixMath.sepia, 0.45),
        ColorMatrixMath.contrast(0.88),
        ColorMatrixMath.brightness(10),
      ]),
    ),
    PhotoFilter(
      'dramatis',
      'Dramatis',
      ColorMatrixMath.chain([
        ColorMatrixMath.saturation(0.8),
        ColorMatrixMath.contrast(1.3),
        ColorMatrixMath.brightness(-10),
      ]),
    ),
  ];

  static PhotoFilter byId(String id) =>
      all.firstWhere((f) => f.id == id, orElse: () => none);
}
