import 'package:flutter/foundation.dart';

import 'color_filters.dart';
import 'color_matrix.dart';

/// Alat di tab Atur.
enum AdjustTool {
  brightness('Kecerahan'),
  contrast('Kontras'),
  saturation('Saturasi'),
  warmth('Kehangatan');

  const AdjustTool(this.label);

  final String label;
}

/// Keadaan edit foto (tidak berubah; setiap perubahan = objek baru, untuk
/// undo/redo). Nilai Atur −100..100 (0 = tanpa perubahan).
@immutable
class PhotoEdit {
  const PhotoEdit({
    this.filterId = 'asli',
    this.intensity = 1,
    this.adjust = const {},
  });

  final String filterId;

  /// Kekuatan filter 0..1.
  final double intensity;
  final Map<AdjustTool, double> adjust;

  static const original = PhotoEdit();

  PhotoFilter get filter => PhotoFilter.byId(filterId);

  double valueOf(AdjustTool tool) => adjust[tool] ?? 0;

  bool get hasFilter => !filter.isNone && intensity > 0;
  bool get hasAdjust => adjust.values.any((v) => v != 0);
  bool get isOriginal => !hasFilter && !hasAdjust;

  PhotoEdit withFilter(String id) =>
      PhotoEdit(filterId: id, intensity: 1, adjust: adjust);

  PhotoEdit withIntensity(double value) =>
      PhotoEdit(filterId: filterId, intensity: value, adjust: adjust);

  PhotoEdit withAdjust(AdjustTool tool, double value) => PhotoEdit(
    filterId: filterId,
    intensity: intensity,
    adjust: {...adjust, tool: value},
  );

  PhotoEdit withoutFilter() => PhotoEdit(adjust: adjust);

  PhotoEdit withoutAdjust() =>
      PhotoEdit(filterId: filterId, intensity: intensity);

  /// Satu matriks warna gabungan: filter (sesuai intensitas) lalu Atur.
  List<double> get matrix {
    final steps = <List<double>>[];
    if (hasFilter) {
      steps.add(ColorMatrixMath.lerp(filter.matrix, intensity));
    }
    final b = valueOf(AdjustTool.brightness);
    final c = valueOf(AdjustTool.contrast);
    final s = valueOf(AdjustTool.saturation);
    final w = valueOf(AdjustTool.warmth);
    if (b != 0) steps.add(ColorMatrixMath.brightness(b / 100 * 80));
    if (c != 0) {
      steps.add(ColorMatrixMath.contrast(1 + c / 100 * (c > 0 ? 0.7 : 0.5)));
    }
    if (s != 0) steps.add(ColorMatrixMath.saturation(1 + s / 100));
    if (w != 0) steps.add(ColorMatrixMath.warmth(w / 100));
    return ColorMatrixMath.chain(steps);
  }

  @override
  bool operator ==(Object other) =>
      other is PhotoEdit &&
      other.filterId == filterId &&
      other.intensity == intensity &&
      AdjustTool.values.every((t) => other.valueOf(t) == valueOf(t));

  @override
  int get hashCode => Object.hash(
    filterId,
    intensity,
    Object.hashAll(AdjustTool.values.map(valueOf)),
  );
}

/// Riwayat edit untuk undo/redo. [current] = keadaan yang tampil.
class PhotoEditHistory extends ChangeNotifier {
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
