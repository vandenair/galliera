import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import '../editor/color_filters.dart';
import '../editor/photo_edit_state.dart';
import 'local_db.dart';

/// Preset warna kustom yang disinkronkan antara Editor Foto (5a) dan Pemutar
/// Video (`F9b-gvf`) melalui `galliera.db` v12 (`F9d-xmf`).
@immutable
class ColorPreset {
  const ColorPreset({
    required this.id,
    required this.name,
    required this.filterId,
    required this.filterIntensity,
    required this.brightness,
    required this.contrast,
    required this.saturation,
    required this.warmth,
    required this.createdAt,
    required this.updatedAt,
  });

  final int id;
  final String name;
  final String filterId;
  final double filterIntensity;
  final double brightness;
  final double contrast;
  final double saturation;
  final double warmth;
  final int createdAt;
  final int updatedAt;

  /// Bentuk [PhotoEdit] dari nilai warna preset ini. [geometry] dipertahankan
  /// agar penerapan preset di Editor Foto tidak mereset potong/putar.
  PhotoEdit toPhotoEdit({PhotoGeometry geometry = PhotoGeometry.none}) {
    final safeFilterId = PhotoFilter.byId(filterId).id;
    final adjust = <AdjustTool, double>{
      if (brightness != 0) AdjustTool.brightness: brightness,
      if (contrast != 0) AdjustTool.contrast: contrast,
      if (saturation != 0) AdjustTool.saturation: saturation,
      if (warmth != 0) AdjustTool.warmth: warmth,
    };
    return PhotoEdit(
      filterId: safeFilterId,
      intensity: safeFilterId == PhotoFilter.none.id
          ? 1.0
          : filterIntensity.clamp(0.0, 1.0),
      adjust: adjust,
      geometry: geometry,
    );
  }

  /// True bila parameter warna [edit] cocok dengan preset ini (mengabaikan
  /// geometri potong/putar).
  bool matches(PhotoEdit edit) {
    final myFilter = PhotoFilter.byId(filterId).id;
    if (myFilter != edit.filter.id) return false;
    if (myFilter != PhotoFilter.none.id &&
        (filterIntensity.clamp(0.0, 1.0) - edit.intensity.clamp(0.0, 1.0))
                .abs() >=
            1e-3) {
      return false;
    }
    return (brightness - edit.valueOf(AdjustTool.brightness)).abs() < 1e-3 &&
        (contrast - edit.valueOf(AdjustTool.contrast)).abs() < 1e-3 &&
        (saturation - edit.valueOf(AdjustTool.saturation)).abs() < 1e-3 &&
        (warmth - edit.valueOf(AdjustTool.warmth)).abs() < 1e-3;
  }

  List<double> get matrix => toPhotoEdit().matrix;

  ColorPreset copyWith({
    int? id,
    String? name,
    String? filterId,
    double? filterIntensity,
    double? brightness,
    double? contrast,
    double? saturation,
    double? warmth,
    int? createdAt,
    int? updatedAt,
  }) => ColorPreset(
    id: id ?? this.id,
    name: name ?? this.name,
    filterId: filterId ?? this.filterId,
    filterIntensity: filterIntensity ?? this.filterIntensity,
    brightness: brightness ?? this.brightness,
    contrast: contrast ?? this.contrast,
    saturation: saturation ?? this.saturation,
    warmth: warmth ?? this.warmth,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, Object?> toDbRow() => {
    'id': id,
    'name': name,
    'filter_id': filterId,
    'filter_intensity': filterIntensity,
    'brightness': brightness,
    'contrast': contrast,
    'saturation': saturation,
    'warmth': warmth,
    'created_at': createdAt,
    'updated_at': updatedAt,
  };

  factory ColorPreset.fromDbRow(Map<String, Object?> row) => ColorPreset(
    id: (row['id'] as num).toInt(),
    name: (row['name'] as String?) ?? '',
    filterId: (row['filter_id'] as String?) ?? PhotoFilter.none.id,
    filterIntensity: (row['filter_intensity'] as num?)?.toDouble() ?? 1.0,
    brightness: (row['brightness'] as num?)?.toDouble() ?? 0.0,
    contrast: (row['contrast'] as num?)?.toDouble() ?? 0.0,
    saturation: (row['saturation'] as num?)?.toDouble() ?? 0.0,
    warmth: (row['warmth'] as num?)?.toDouble() ?? 0.0,
    createdAt: (row['created_at'] as num?)?.toInt() ?? 0,
    updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
  );

  @override
  bool operator ==(Object other) =>
      other is ColorPreset &&
      other.id == id &&
      other.name == name &&
      other.filterId == filterId &&
      other.filterIntensity == filterIntensity &&
      other.brightness == brightness &&
      other.contrast == contrast &&
      other.saturation == saturation &&
      other.warmth == warmth &&
      other.createdAt == createdAt &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    filterId,
    filterIntensity,
    brightness,
    contrast,
    saturation,
    warmth,
    createdAt,
    updatedAt,
  );
}

/// Penyimpanan preset warna kustom di memori + `galliera.db` (`color_presets`).
///
/// Perubahan tampil instan di UI (Editor Foto & Pemutar Video) sementara
/// penulisan SQLite berjalan berurutan di latar belakang.
class ColorPresetStore extends ChangeNotifier {
  ColorPresetStore(this._db);

  static const int maxNameLength = 30;

  final LocalDb _db;
  final List<ColorPreset> _presets = [];
  bool _loaded = false;
  bool _disposed = false;
  Future<void> _queue = Future.value();

  bool get isLoaded => _loaded;
  List<ColorPreset> get presets => List.unmodifiable(_presets);
  bool get isEmpty => _presets.isEmpty;
  int get count => _presets.length;

  /// Validasi nama preset sebelum simpan atau ganti nama.
  /// Mengembalikan pesan error berbahasa Indonesia atau `null` bila valid.
  String? validateName(String raw, {int? ignoreId}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'Nama preset wajib diisi';
    if (trimmed.length > maxNameLength) {
      return 'Maksimal $maxNameLength karakter';
    }
    final lower = trimmed.toLowerCase();
    for (final builtIn in PhotoFilter.all) {
      if (builtIn.name.toLowerCase() == lower) {
        return 'Nama sudah dipakai preset bawaan';
      }
    }
    for (final existing in _presets) {
      if (ignoreId != null && existing.id == ignoreId) continue;
      if (existing.name.toLowerCase() == lower) {
        return 'Nama preset sudah digunakan';
      }
    }
    return null;
  }

  /// Cari preset kustom pertama yang cocok dengan parameter warna [edit].
  ColorPreset? matchFor(PhotoEdit edit) {
    for (final preset in _presets) {
      if (preset.matches(edit)) return preset;
    }
    return null;
  }

  /// Muat ulang daftar preset dari DB (dipakai saat startup & setelah restore).
  Future<void> load() => reload();

  Future<void> reload() async {
    try {
      final db = await _db.database;
      final rows = await db.query(
        'color_presets',
        orderBy: 'created_at DESC, id DESC',
      );
      if (_disposed) return;
      _presets
        ..clear()
        ..addAll(rows.map(ColorPreset.fromDbRow));
      _sortInMemory();
    } catch (e) {
      debugPrint('Muat color_presets gagal: $e');
    } finally {
      _loaded = true;
      if (!_disposed) notifyListeners();
    }
  }

  /// Simpan preset kustom baru dari parameter warna [edit].
  /// Mengembalikan `null` bila nama tidak valid.
  ColorPreset? create({required String name, required PhotoEdit edit}) {
    final trimmed = name.trim();
    if (validateName(trimmed) != null) return null;

    final now = DateTime.now().millisecondsSinceEpoch;
    var nextId = now;
    for (final p in _presets) {
      if (p.id >= nextId) nextId = p.id + 1;
    }

    final safeFilterId = edit.filter.id;
    final preset = ColorPreset(
      id: nextId,
      name: trimmed,
      filterId: safeFilterId,
      filterIntensity: safeFilterId == PhotoFilter.none.id
          ? 1.0
          : edit.intensity.clamp(0.0, 1.0),
      brightness: edit.valueOf(AdjustTool.brightness),
      contrast: edit.valueOf(AdjustTool.contrast),
      saturation: edit.valueOf(AdjustTool.saturation),
      warmth: edit.valueOf(AdjustTool.warmth),
      createdAt: now,
      updatedAt: now,
    );

    _presets.insert(0, preset);
    _sortInMemory();
    notifyListeners();
    _enqueue(
      (db) => db.insert(
        'color_presets',
        preset.toDbRow(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      ),
    );
    return preset;
  }

  /// Ganti nama preset yang sudah ada. Mengembalikan `true` bila berhasil.
  bool rename(int id, String newName) {
    final trimmed = newName.trim();
    if (validateName(trimmed, ignoreId: id) != null) return false;
    final index = _presets.indexWhere((p) => p.id == id);
    if (index < 0) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = _presets[index].copyWith(name: trimmed, updatedAt: now);
    _presets[index] = updated;
    notifyListeners();
    _enqueue(
      (db) => db.update(
        'color_presets',
        {'name': updated.name, 'updated_at': updated.updatedAt},
        where: 'id = ?',
        whereArgs: [id],
      ),
    );
    return true;
  }

  /// Hapus preset dari memori & DB. Mengembalikan preset yang dihapus agar
  /// UI bisa menawarkan aksi `"Urungkan"`.
  ColorPreset? delete(int id) {
    final index = _presets.indexWhere((p) => p.id == id);
    if (index < 0) return null;
    final removed = _presets.removeAt(index);
    notifyListeners();
    _enqueue(
      (db) => db.delete('color_presets', where: 'id = ?', whereArgs: [id]),
    );
    return removed;
  }

  /// Kembalikan preset yang baru dihapus (aksi `"Urungkan"`).
  bool restore(ColorPreset preset) {
    if (_presets.any((p) => p.id == preset.id)) return false;
    if (validateName(preset.name) != null) return false;
    _presets.add(preset);
    _sortInMemory();
    notifyListeners();
    _enqueue(
      (db) => db.insert(
        'color_presets',
        preset.toDbRow(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      ),
    );
    return true;
  }

  void _sortInMemory() {
    _presets.sort((a, b) {
      final byTime = b.createdAt.compareTo(a.createdAt);
      return byTime != 0 ? byTime : b.id.compareTo(a.id);
    });
  }

  void _enqueue(Future<void> Function(Database db) action) {
    _queue = _queue.then((_) async {
      try {
        await action(await _db.database);
      } catch (e) {
        debugPrint('Simpan color_presets gagal: $e');
      }
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Menyediakan [ColorPresetStore] ke seluruh subtree aplikasi.
class ColorPresetScope extends InheritedWidget {
  const ColorPresetScope({
    super.key,
    required this.store,
    required super.child,
  });

  final ColorPresetStore store;

  static ColorPresetStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ColorPresetScope>()?.store;

  static ColorPresetStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'ColorPresetScope tidak ditemukan di tree');
    return store!;
  }

  @override
  bool updateShouldNotify(ColorPresetScope oldWidget) =>
      store != oldWidget.store;
}
