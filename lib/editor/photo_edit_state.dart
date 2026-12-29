import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart';

import 'color_filters.dart';
import 'color_matrix.dart';
import 'photo_advanced_models.dart';

/// Alat di tab Atur. Empat pertama (`brightness`..`warmth`) disinkronkan
/// dengan Personal Preset Sync (`F9d-xmf`); empat terakhir lokal Editor Foto
/// (`F13c-tsf`).
enum AdjustTool {
  brightness('Kecerahan'),
  contrast('Kontras'),
  saturation('Saturasi'),
  warmth('Kehangatan'),
  highlights('Sorotan'),
  shadows('Bayangan'),
  sharpen('Ketajaman'),
  tint('Rona');

  const AdjustTool(this.label);

  final String label;

  double get min => this == AdjustTool.sharpen ? 0 : -100;
  double get max => 100;
}

/// Rasio potong. [ratio] = lebar/tinggi piksel hasil; null = bebas;
/// [original] = rasio bingkai foto (setelah putar 90°).
enum CropRatio {
  free('Bebas', null),
  original('Asli', null),
  square('1:1', 1),
  r4x5('4:5', 4 / 5),
  r3x4('3:4', 3 / 4),
  r9x16('9:16', 9 / 16),
  r16x9('16:9', 16 / 9);

  const CropRatio(this.label, this.ratio);

  final String label;
  final double? ratio;

  /// Rasio piksel hasil untuk bingkai [frame]; null = bebas.
  double? pixelRatio(Size frame) =>
      this == original ? frame.width / frame.height : ratio;
}

/// Geometri: putar 90° ([quarterTurns], searah jarum jam), flip horizontal,
/// luruskan ([angle] derajat, −45..45; foto otomatis diperbesar agar tidak
/// ada sudut kosong), lalu potong ([crop], 0..1 terhadap bingkai setelah
/// putar). Urutan sama persis dengan render native.
@immutable
class PhotoGeometry {
  const PhotoGeometry({
    this.quarterTurns = 0,
    this.flipH = false,
    this.angle = 0,
    this.crop = const Rect.fromLTRB(0, 0, 1, 1),
    this.ratio = CropRatio.free,
  });

  final int quarterTurns;
  final bool flipH;
  final double angle;
  final Rect crop;
  final CropRatio ratio;

  static const none = PhotoGeometry();

  static const _full = Rect.fromLTRB(0, 0, 1, 1);

  bool get isIdentity =>
      quarterTurns == 0 && !flipH && angle == 0 && _same(crop, _full);

  static bool _same(Rect a, Rect b) =>
      (a.left - b.left).abs() < 1e-4 &&
      (a.top - b.top).abs() < 1e-4 &&
      (a.right - b.right).abs() < 1e-4 &&
      (a.bottom - b.bottom).abs() < 1e-4;

  /// Ukuran bingkai (foto tegak [base] setelah putar 90°).
  Size frameOf(Size base) => quarterTurns.isOdd ? base.flipped : base;

  /// Faktor perbesaran agar foto yang diluruskan menutup seluruh bingkai.
  static double coverScale(Size frame, double degrees) {
    final t = degrees.abs() * math.pi / 180;
    final c = math.cos(t), s = math.sin(t);
    final w = frame.width, h = frame.height;
    return math.max((w * c + h * s) / w, (w * s + h * c) / h);
  }

  PhotoGeometry copyWith({
    int? quarterTurns,
    bool? flipH,
    double? angle,
    Rect? crop,
    CropRatio? ratio,
  }) => PhotoGeometry(
    quarterTurns: quarterTurns ?? this.quarterTurns,
    flipH: flipH ?? this.flipH,
    angle: angle ?? this.angle,
    crop: crop ?? this.crop,
    ratio: ratio ?? this.ratio,
  );

  /// Putar 90° searah jarum jam; kotak potong ikut berputar. Rasio terkunci
  /// selain 1:1 / Asli jadi bebas (orientasinya tertukar).
  PhotoGeometry rotated() {
    final c = crop;
    return copyWith(
      quarterTurns: (quarterTurns + 1) % 4,
      crop: Rect.fromLTRB(1 - c.bottom, c.left, 1 - c.top, c.right),
      ratio: ratio == CropRatio.square || ratio == CropRatio.original
          ? ratio
          : CropRatio.free,
    );
  }

  /// Flip horizontal; kotak potong ikut dicerminkan.
  PhotoGeometry flipped() => copyWith(
    flipH: !flipH,
    crop: Rect.fromLTRB(1 - crop.right, crop.top, 1 - crop.left, crop.bottom),
  );

  /// Kunci rasio [r] untuk bingkai [frame]: kotak terbesar di tengah.
  PhotoGeometry withRatio(CropRatio r, Size frame) {
    final px = r.pixelRatio(frame);
    if (px == null) return copyWith(ratio: r);
    // Rasio dalam satuan 0..1 bingkai.
    final norm = px * frame.height / frame.width;
    var w = 1.0, h = 1 / norm;
    if (h > 1) {
      h = 1;
      w = norm;
    }
    return copyWith(
      ratio: r,
      crop: Rect.fromCenter(
        center: const Offset(0.5, 0.5),
        width: w,
        height: h,
      ),
    );
  }

  Map<String, Object> toArgs() => {
    'quarterTurns': quarterTurns,
    'flipH': flipH,
    'angle': angle,
    'crop': [crop.left, crop.top, crop.right, crop.bottom],
  };

  @override
  bool operator ==(Object other) =>
      other is PhotoGeometry &&
      other.quarterTurns == quarterTurns &&
      other.flipH == flipH &&
      other.angle == angle &&
      other.ratio == ratio &&
      _same(other.crop, crop);

  @override
  int get hashCode => Object.hash(quarterTurns, flipH, angle, ratio);
}

/// Keadaan edit foto (tidak berubah; setiap perubahan = objek baru, untuk
/// undo/redo). Nilai Atur −100..100 (0 = tanpa perubahan).
@immutable
class PhotoEdit {
  const PhotoEdit({
    this.filterId = 'asli',
    this.intensity = 1,
    this.adjust = const {},
    this.geometry = PhotoGeometry.none,
    this.mosaicStrokes = const [],
    this.doodleStrokes = const [],
    this.textLayers = const [],
    this.frame = PhotoFrameConfig.none,
  });

  final PhotoGeometry geometry;
  final String filterId;

  /// Kekuatan filter 0..1.
  final double intensity;
  final Map<AdjustTool, double> adjust;

  /// Lapisan lokal Editor Foto Lanjutan (`F13c-tsf`).
  final List<MosaicStroke> mosaicStrokes;
  final List<DoodleStroke> doodleStrokes;
  final List<PhotoTextLayer> textLayers;
  final PhotoFrameConfig frame;

  static const original = PhotoEdit();

  PhotoFilter get filter => PhotoFilter.byId(filterId);

  double valueOf(AdjustTool tool) => adjust[tool] ?? 0;

  bool get hasFilter => !filter.isNone && intensity > 0;
  bool get hasAdjust => adjust.values.any((v) => v != 0);
  bool get hasColor => hasFilter || hasAdjust;
  bool get hasAdvancedPixels =>
      valueOf(AdjustTool.highlights) != 0 ||
      valueOf(AdjustTool.shadows) != 0 ||
      valueOf(AdjustTool.sharpen) > 0;
  bool get hasOverlaysOrFrame =>
      mosaicStrokes.isNotEmpty ||
      doodleStrokes.isNotEmpty ||
      textLayers.isNotEmpty ||
      frame.enabled;
  bool get isOriginal =>
      !hasColor && geometry.isIdentity && !hasOverlaysOrFrame;

  PhotoEdit _copy({
    String? filterId,
    double? intensity,
    Map<AdjustTool, double>? adjust,
    PhotoGeometry? geometry,
    List<MosaicStroke>? mosaicStrokes,
    List<DoodleStroke>? doodleStrokes,
    List<PhotoTextLayer>? textLayers,
    PhotoFrameConfig? frame,
  }) => PhotoEdit(
    filterId: filterId ?? this.filterId,
    intensity: intensity ?? this.intensity,
    adjust: adjust ?? this.adjust,
    geometry: geometry ?? this.geometry,
    mosaicStrokes: mosaicStrokes ?? this.mosaicStrokes,
    doodleStrokes: doodleStrokes ?? this.doodleStrokes,
    textLayers: textLayers ?? this.textLayers,
    frame: frame ?? this.frame,
  );

  PhotoEdit withFilter(String id) => _copy(filterId: id, intensity: 1);

  PhotoEdit withIntensity(double value) => _copy(intensity: value);

  PhotoEdit withAdjust(AdjustTool tool, double value) =>
      _copy(adjust: {...adjust, tool: value});

  PhotoEdit withGeometry(PhotoGeometry value) => _copy(geometry: value);

  PhotoEdit withMosaicAdded(MosaicStroke stroke) =>
      _copy(mosaicStrokes: List.unmodifiable([...mosaicStrokes, stroke]));

  PhotoEdit withLastMosaicRemoved() => mosaicStrokes.isEmpty
      ? this
      : _copy(
          mosaicStrokes: List.unmodifiable(
            mosaicStrokes.sublist(0, mosaicStrokes.length - 1),
          ),
        );

  PhotoEdit withMosaicsCleared() =>
      mosaicStrokes.isEmpty ? this : _copy(mosaicStrokes: const []);

  PhotoEdit withDoodleAdded(DoodleStroke stroke) =>
      _copy(doodleStrokes: List.unmodifiable([...doodleStrokes, stroke]));

  PhotoEdit withLastDoodleRemoved() => doodleStrokes.isEmpty
      ? this
      : _copy(
          doodleStrokes: List.unmodifiable(
            doodleStrokes.sublist(0, doodleStrokes.length - 1),
          ),
        );

  PhotoEdit withDoodlesCleared() =>
      doodleStrokes.isEmpty ? this : _copy(doodleStrokes: const []);

  PhotoEdit withTextAdded(PhotoTextLayer layer) =>
      _copy(textLayers: List.unmodifiable([...textLayers, layer]));

  PhotoEdit withTextUpdated(PhotoTextLayer updated) => _copy(
    textLayers: List.unmodifiable([
      for (final l in textLayers)
        if (l.id == updated.id) updated else l,
    ]),
  );

  PhotoEdit withTextRemoved(String id) => _copy(
    textLayers: List.unmodifiable([
      for (final l in textLayers)
        if (l.id != id) l,
    ]),
  );

  PhotoEdit withFrame(PhotoFrameConfig value) => _copy(frame: value);

  /// Argumen native opsional untuk `PhotoRenderHandler.kt` (`F13c-tsf`).
  /// Mengembalikan `null` jika tidak ada efek lanjutan agar render sederhana
  /// tetap tanpa overhead.
  Map<String, Object>? advancedRenderArgs() {
    if (!hasAdvancedPixels && !hasOverlaysOrFrame) return null;
    return {
      'highlights': valueOf(AdjustTool.highlights),
      'shadows': valueOf(AdjustTool.shadows),
      'sharpen': valueOf(AdjustTool.sharpen),
      if (mosaicStrokes.isNotEmpty)
        'mosaics': [for (final s in mosaicStrokes) s.toArgs()],
      if (doodleStrokes.isNotEmpty)
        'doodles': [for (final s in doodleStrokes) s.toArgs()],
      if (textLayers.isNotEmpty)
        'texts': [for (final t in textLayers) t.toArgs()],
      if (frame.enabled) 'frame': frame.toArgs(),
    };
  }

  /// Satu matriks warna gabungan: filter (sesuai intensitas) lalu Atur + Rona.
  List<double> get matrix {
    final steps = <List<double>>[];
    if (hasFilter) {
      steps.add(ColorMatrixMath.lerp(filter.matrix, intensity));
    }
    final b = valueOf(AdjustTool.brightness);
    final c = valueOf(AdjustTool.contrast);
    final s = valueOf(AdjustTool.saturation);
    final w = valueOf(AdjustTool.warmth);
    final t = valueOf(AdjustTool.tint);
    if (b != 0) steps.add(ColorMatrixMath.brightness(b / 100 * 80));
    if (c != 0) {
      steps.add(ColorMatrixMath.contrast(1 + c / 100 * (c > 0 ? 0.7 : 0.5)));
    }
    if (s != 0) steps.add(ColorMatrixMath.saturation(1 + s / 100));
    if (w != 0) steps.add(ColorMatrixMath.warmth(w / 100));
    if (t != 0) steps.add(ColorMatrixMath.tint(t / 100));
    return ColorMatrixMath.chain(steps);
  }

  @override
  bool operator ==(Object other) =>
      other is PhotoEdit &&
      other.filterId == filterId &&
      other.intensity == intensity &&
      other.geometry == geometry &&
      other.frame == frame &&
      AdjustTool.values.every((t) => other.valueOf(t) == valueOf(t)) &&
      listEquals(other.mosaicStrokes, mosaicStrokes) &&
      listEquals(other.doodleStrokes, doodleStrokes) &&
      listEquals(other.textLayers, textLayers);

  @override
  int get hashCode => Object.hash(
    filterId,
    intensity,
    geometry,
    frame,
    Object.hashAll(AdjustTool.values.map(valueOf)),
    Object.hashAll(mosaicStrokes),
    Object.hashAll(doodleStrokes),
    Object.hashAll(textLayers),
  );
}

/// Riwayat edit untuk undo/redo. [current] = keadaan yang tampil.
class PhotoEditHistory extends ChangeNotifier {
  static const int maxHistory = 50;

  final List<PhotoEdit> _states = [PhotoEdit.original];
  int _index = 0;

  /// Keadaan sementara saat slider digeser (belum masuk riwayat).
  PhotoEdit? _live;

  PhotoEdit get current => _live ?? _states[_index];
  bool get canUndo => _index > 0;
  bool get canRedo => _index < _states.length - 1;

  /// Pratinjau tanpa menambah riwayat (slider sedang digeser).
  void preview(PhotoEdit edit) {
    _live = edit;
    notifyListeners();
  }

  /// Tambahkan ke riwayat (membuang langkah redo).
  void commit(PhotoEdit edit) {
    _live = null;
    if (edit == _states[_index]) {
      notifyListeners();
      return;
    }
    _states
      ..removeRange(_index + 1, _states.length)
      ..add(edit);
    if (_states.length > maxHistory) {
      _states.removeRange(0, _states.length - maxHistory);
    }
    _index = _states.length - 1;
    notifyListeners();
  }

  void undo() {
    if (!canUndo) return;
    _live = null;
    _index--;
    notifyListeners();
  }

  void redo() {
    if (!canRedo) return;
    _live = null;
    _index++;
    notifyListeners();
  }
}
