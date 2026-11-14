import 'package:flutter/foundation.dart';

/// State mode pilih banyak untuk satu grid (kunci `AssetEntity.id`).
///
/// Widget yang bergantung pada seleksi (tanda centang di tile, bilah atas,
/// toolbar) mendengarkan controller ini sendiri, sehingga memilih item tidak
/// membangun ulang seluruh grid.
class SelectionController extends ChangeNotifier {
  final Set<String> _selected = <String>{};
  bool _active = false;

  List<String> _universe = const [];
  Map<String, int>? _indexOf;

  /// Semua id yang tampil di grid, berurutan. Diisi halaman setiap build
  /// (tanpa notify); dipakai untuk Pilih semua, pilih berderet, dan urutan
  /// hasil.
  List<String> get universe => _universe;
  set universe(List<String> ids) {
    if (identical(ids, _universe)) return;
    _universe = ids;
    _indexOf = null;
  }

  int? indexOf(String id) => (_indexOf ??= {
    for (var i = 0; i < _universe.length; i++) _universe[i]: i,
  })[id];

  bool get active => _active;
  int get count => _selected.length;
  bool isSelected(String id) => _selected.contains(id);

  bool get allSelected =>
      _universe.isNotEmpty &&
      _selected.length >= _universe.length &&
      _universe.every(_selected.contains);

  /// Id terpilih mengikuti urutan grid.
  List<String> get selectedInOrder => [
    for (final id in _universe)
      if (_selected.contains(id)) id,
  ];

  Set<String> snapshot() => Set.of(_selected);

  /// Masuk mode pilih (opsional langsung memilih [id]).
  void start([String? id]) {
    _active = true;
    if (id != null) _selected.add(id);
    notifyListeners();
  }

  void toggle(String id) {
    if (!_selected.remove(id)) _selected.add(id);
    notifyListeners();
  }

  void selectAll() {
    _selected.addAll(_universe);
    notifyListeners();
  }

  void deselectAll() {
    _selected.clear();
    notifyListeners();
  }

  /// Ganti seluruh pilihan (dipakai pilih berderet).
  void replace(Set<String> ids) {
    if (setEquals(ids, _selected)) return;
    _selected
      ..clear()
      ..addAll(ids);
    notifyListeners();
  }

  void exit() {
    if (!_active && _selected.isEmpty) return;
    _active = false;
    _selected.clear();
    notifyListeners();
  }
}
