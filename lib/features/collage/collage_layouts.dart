import 'dart:ui';

/// Rasio kanvas kolase.
enum CollageRatio {
  square(1, 1),
  portrait45(4, 5),
  portrait34(3, 4),
  story(9, 16),
  landscape(16, 9);

  const CollageRatio(this.w, this.h);

  final int w;
  final int h;

  String get label => '$w:$h';
  double get aspect => w / h;
  CollageRatio get next => values[(index + 1) % values.length];

  /// Ukuran hasil render: sisi panjang [longest] px.
  Size outputSize([double longest = 2160]) => aspect >= 1
      ? Size(longest, (longest / aspect).roundToDouble())
      : Size((longest * aspect).roundToDouble(), longest);
}

/// Tata letak: foto disusun per baris (atau per kolom bila [vertical]),
/// tiap baris dibagi rata.
class CollageLayout {
  const CollageLayout(this.lines, {this.vertical = false});

  /// Jumlah foto per baris (per kolom bila [vertical]), urut atas → bawah
  /// (kiri → kanan).
  final List<int> lines;
  final bool vertical;

  int get count => lines.fold(0, (a, b) => a + b);

  /// Kotak tiap sel pada kanvas [size]; [gap] = celah antar sel dan tepi
  /// luar (0 = tanpa bingkai). Urutan = urutan foto.
  List<Rect> cells(Size size, double gap) {
    final rects = <Rect>[];
    final mainLength = vertical ? size.width : size.height;
    final crossLength = vertical ? size.height : size.width;
    final lineSize = (mainLength - gap * (lines.length + 1)) / lines.length;
    for (var i = 0; i < lines.length; i++) {
      final n = lines[i];
      final itemSize = (crossLength - gap * (n + 1)) / n;
      final mainStart = gap + i * (lineSize + gap);
      for (var j = 0; j < n; j++) {
        final crossStart = gap + j * (itemSize + gap);
        rects.add(
          vertical
              ? Rect.fromLTWH(mainStart, crossStart, lineSize, itemSize)
              : Rect.fromLTWH(crossStart, mainStart, itemSize, lineSize),
        );
      }
    }
    return rects;
  }

  static CollageLayout _r(List<int> lines) => CollageLayout(lines);
  static CollageLayout _c(List<int> lines) =>
      CollageLayout(lines, vertical: true);

  /// Template untuk [count] foto (2–12); yang pertama = bawaan.
  static List<CollageLayout> templatesFor(int count) {
    final list = switch (count) {
      2 => [
        _r([2]),
        _r([1, 1]),
      ],
      3 => [
        _c([1, 2]),
        _r([1, 2]),
        _r([2, 1]),
        _c([2, 1]),
        _r([3]),
        _r([1, 1, 1]),
      ],
      4 => [
        _r([2, 2]),
        _r([1, 3]),
        _c([1, 3]),
        _r([3, 1]),
        _c([3, 1]),
      ],
      5 => [
        _r([2, 3]),
        _r([3, 2]),
        _c([2, 3]),
        _c([3, 2]),
        _r([1, 2, 2]),
      ],
      6 => [
        _r([2, 2, 2]),
        _r([3, 3]),
        _c([2, 2, 2]),
        _r([1, 2, 3]),
      ],
      7 => [
        _r([2, 3, 2]),
        _r([3, 4]),
        _r([4, 3]),
        _c([2, 3, 2]),
        _r([1, 3, 3]),
      ],
      8 => [
        _r([2, 2, 2, 2]),
        _r([3, 2, 3]),
        _r([4, 4]),
        _c([3, 2, 3]),
      ],
      9 => [
        _r([3, 3, 3]),
        _r([2, 2, 2, 3]),
        _r([4, 1, 4]),
        _c([2, 2, 2, 3]),
      ],
      10 => [
        _r([3, 4, 3]),
        _r([2, 3, 3, 2]),
        _c([3, 4, 3]),
        _r([2, 2, 2, 2, 2]),
      ],
      11 => [
        _r([3, 4, 4]),
        _r([4, 3, 4]),
        _r([3, 3, 3, 2]),
        _c([4, 3, 4]),
      ],
      12 => [
        _r([3, 3, 3, 3]),
        _r([4, 4, 4]),
        _c([4, 4, 4]),
        _r([2, 3, 2, 3, 2]),
      ],
      _ => const <CollageLayout>[],
    };
    assert(list.every((l) => l.count == count));
    return list;
  }
}

/// Posisi foto di dalam selnya: zoom ([scale] ≥ 1, 1 = pas menutupi sel)
/// dan titik tengah yang tampil (koordinat 0–1 pada foto).
class CellTransform {
  const CellTransform({this.scale = 1, this.center = const Offset(0.5, 0.5)});

  static const maxScale = 5.0;

  final double scale;
  final Offset center;
}

/// Bagian foto (0–1, foto sudah tegak) yang tampil di sel berasio
/// [cellAspect]: menutupi sel penuh (cover), diperkecil [CellTransform.scale],
/// digeser ke [CellTransform.center] tanpa keluar dari foto.
Rect cropFor(double imageAspect, double cellAspect, CellTransform t) {
  var width = 1.0;
  var height = 1.0;
  if (imageAspect > cellAspect) {
    width = cellAspect / imageAspect;
  } else {
    height = imageAspect / cellAspect;
  }
  width /= t.scale;
  height /= t.scale;
  final cx = t.center.dx.clamp(width / 2, 1 - width / 2);
  final cy = t.center.dy.clamp(height / 2, 1 - height / 2);
  return Rect.fromCenter(center: Offset(cx, cy), width: width, height: height);
}
