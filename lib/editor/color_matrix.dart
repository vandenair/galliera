/// Matriks warna 4×5 (format `ColorFilter.matrix` Flutter dan
/// `android.graphics.ColorMatrix`): baris R, G, B, A; kolom R, G, B, A,
/// offset (skala 0–255).
///
/// Dipakai editor foto (5a) untuk pratinjau GPU (`ColorFiltered`) dan render
/// resolusi penuh di native dengan matriks yang sama persis.
abstract final class ColorMatrixMath {
  static const List<double> identity = [
    1, 0, 0, 0, 0, //
    0, 1, 0, 0, 0, //
    0, 0, 1, 0, 0, //
    0, 0, 0, 1, 0, //
  ];

  /// Bobot luminans (Rec. 709).
  static const _lr = 0.2126, _lg = 0.7152, _lb = 0.0722;

  static bool isIdentity(List<double> m) {
    for (var i = 0; i < 20; i++) {
      if ((m[i] - identity[i]).abs() > 1e-6) return false;
    }
    return true;
  }

  /// Terapkan [a] lalu [b] (hasil = b ∘ a).
  static List<double> then(List<double> a, List<double> b) {
    final out = List<double>.filled(20, 0);
    for (var r = 0; r < 4; r++) {
      for (var c = 0; c < 5; c++) {
        var v = c == 4 ? b[r * 5 + 4] : 0.0;
        for (var k = 0; k < 4; k++) {
          v += b[r * 5 + k] * a[k * 5 + c];
        }
        out[r * 5 + c] = v;
      }
    }
    return out;
  }

  /// Gabungan berurutan: [ms] pertama diterapkan lebih dulu.
  static List<double> chain(Iterable<List<double>> ms) =>
      ms.fold(identity, then);

  /// Campuran identitas → [m] sebesar [t] (0 = asli, 1 = penuh).
  static List<double> lerp(List<double> m, double t) => [
    for (var i = 0; i < 20; i++) identity[i] + (m[i] - identity[i]) * t,
  ];

  /// Geser terang semua kanal ([offset] dalam skala 0–255).
  static List<double> brightness(double offset) => [
    1, 0, 0, 0, offset, //
    0, 1, 0, 0, offset, //
    0, 0, 1, 0, offset, //
    0, 0, 0, 1, 0, //
  ];

  /// Kontras di sekitar abu-abu tengah ([c] = 1 tanpa perubahan).
  static List<double> contrast(double c) {
    final t = 128 * (1 - c);
    return [
      c, 0, 0, 0, t, //
      0, c, 0, 0, t, //
      0, 0, c, 0, t, //
      0, 0, 0, 1, 0, //
    ];
  }

  /// Saturasi ([s] = 1 tanpa perubahan, 0 = abu-abu).
  static List<double> saturation(double s) {
    final r = (1 - s) * _lr, g = (1 - s) * _lg, b = (1 - s) * _lb;
    return [
      r + s, g, b, 0, 0, //
      r, g + s, b, 0, 0, //
      r, g, b + s, 0, 0, //
      0, 0, 0, 1, 0, //
    ];
  }

  /// Kehangatan ([w] −1..1): positif = lebih jingga, negatif = lebih biru.
  static List<double> warmth(double w) => [
    1 + 0.10 * w, 0, 0, 0, 10 * w, //
    0, 1 + 0.02 * w, 0, 0, 0, //
    0, 0, 1 - 0.10 * w, 0, -10 * w, //
    0, 0, 0, 1, 0, //
  ];

  /// Rona / Tint ([t] −1..1): positif = magenta, negatif = hijau (`F13c-tsf`).
  static List<double> tint(double t) => [
    1 + 0.06 * t, 0, 0, 0, 8 * t, //
    0, 1 - 0.08 * t, 0, 0, -10 * t, //
    0, 0, 1 + 0.06 * t, 0, 8 * t, //
    0, 0, 0, 1, 0, //
  ];

  /// Sepia klasik.
  static const List<double> sepia = [
    0.393, 0.769, 0.189, 0, 0, //
    0.349, 0.686, 0.168, 0, 0, //
    0.272, 0.534, 0.131, 0, 0, //
    0, 0, 0, 1, 0, //
  ];
}
