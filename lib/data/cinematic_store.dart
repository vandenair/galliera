import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_db.dart';

/// Persentase tinggi layar untuk masing-masing bar hitam atas & bawah pada
/// Mode Sinematik (satu konstanta agar mudah diganti saat uji).
const double kCinematicBarPct = 0.10;

/// Durasi animasi masuk saat tap tombol Mode Sinematik (MATI → AKTIF), ms.
const int kCinematicEnterMs = 500;

/// Durasi animasi keluar saat tap tombol Mode Sinematik (AKTIF → MATI), ms.
const int kCinematicExitMs = 350;

/// Durasi fade-in bar saat kembali AKTIF dari DITANGGUHKAN setelah rotasi, ms.
const int kCinematicResumeFadeMs = 150;

/// Durasi baku transisi untuk segmen otomatis di DB.
const int kCinematicTransitionMs = kCinematicEnterMs;

/// Satu segmen Mode Sinematik otomatis pada sebuah video (Fase 6a).
@immutable
class CinematicSegment {
  const CinematicSegment({
    this.id,
    required this.assetId,
    required this.startMs,
    required this.endMs,
    this.barPct = kCinematicBarPct,
    this.transitionMs = kCinematicTransitionMs,
  });

  final int? id;
  final String assetId;
  final int startMs;
  final int endMs;
  final double barPct;
  final int transitionMs;

  bool contains(Duration position) {
    final ms = position.inMilliseconds;
    return ms >= startMs && ms < endMs;
  }

  Map<String, Object?> toRow() => {
    'asset_id': assetId,
    'start_ms': startMs,
    'end_ms': endMs,
    'bar_pct': barPct,
    'transition_ms': transitionMs,
  };

  factory CinematicSegment.fromRow(Map<String, Object?> row) =>
      CinematicSegment(
        id: (row['id'] as num?)?.toInt(),
        assetId: row['asset_id'] as String,
        startMs: (row['start_ms'] as num).toInt(),
        endMs: (row['end_ms'] as num).toInt(),
        barPct: (row['bar_pct'] as num?)?.toDouble() ?? kCinematicBarPct,
        transitionMs:
            (row['transition_ms'] as num?)?.toInt() ?? kCinematicTransitionMs,
      );
}

/// Penyimpanan segmen Mode Sinematik lokal (tabel `cinematic_segments`).
///
/// Mengikuti pola store Galliera lain: cache di memori untuk baca instan di
/// pemutar, penulisan ke SQLite dilakukan berurutan di latar belakang.
class CinematicStore extends ChangeNotifier {
  CinematicStore(this._db);

  final LocalDb _db;
  final Map<String, List<CinematicSegment>> _byAsset = {};
  Future<void> _writes = Future.value();
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final db = await _db.database;
      final rows = await db.query(
        'cinematic_segments',
        orderBy: 'start_ms ASC',
      );
      _byAsset.clear();
      for (final row in rows) {
        final seg = CinematicSegment.fromRow(row);
        (_byAsset[seg.assetId] ??= []).add(seg);
      }
      notifyListeners();
    } catch (e) {
      debugPrint('Muat segmen sinematik gagal: $e');
    }
  }

  /// Daftar segmen terurut `startMs` untuk [assetId] (kosong bila belum ada).
  List<CinematicSegment> segmentsOf(String assetId) =>
      List.unmodifiable(_byAsset[assetId] ?? const []);

  bool hasSegments(String assetId) => (_byAsset[assetId]?.isNotEmpty) ?? false;

  bool get hasAny => _byAsset.isNotEmpty;

  /// Salinan seluruh segmen sinematik per video untuk ekspor cadangan.
  Map<String, List<CinematicSegment>> get allSegments => {
    for (final e in _byAsset.entries) e.key: List.unmodifiable(e.value),
  };

  /// Muat ulang seluruh segmen dari DB (dipakai setelah pemulihan cadangan).
  Future<void> reload() async {
    await _writes;
    _loaded = false;
    await load();
  }

  /// Segmen yang sedang mencakup [position], atau null bila di luar segmen.
  CinematicSegment? segmentAt(String assetId, Duration position) {
    final list = _byAsset[assetId];
    if (list == null || list.isEmpty) return null;
    for (final seg in list) {
      if (seg.contains(position)) return seg;
    }
    return null;
  }

  /// Ganti seluruh segmen milik [assetId] (disiapkan untuk editor timeline
  /// Fase 6 berikutnya).
  void replaceSegments(String assetId, List<CinematicSegment> segments) {
    final sorted = [
      for (final s in segments)
        if (s.endMs > s.startMs) s,
    ]..sort((a, b) => a.startMs.compareTo(b.startMs));

    if (sorted.isEmpty) {
      _byAsset.remove(assetId);
    } else {
      _byAsset[assetId] = sorted;
    }
    notifyListeners();

    _writes = _writes
        .then((_) async {
          final db = await _db.database;
          await db.transaction((txn) async {
            await txn.delete(
              'cinematic_segments',
              where: 'asset_id = ?',
              whereArgs: [assetId],
            );
            for (final seg in sorted) {
              await txn.insert('cinematic_segments', seg.toRow());
            }
          });
        })
        .catchError((Object e) {
          debugPrint('Tulis segmen sinematik gagal: $e');
        });
  }
}

/// Menyediakan [CinematicStore] ke subtree aplikasi tanpa oper konstruktor.
class CinematicScope extends InheritedWidget {
  const CinematicScope({
    super.key,
    required this.store,
    required super.child,
  });

  final CinematicStore store;

  static CinematicStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<CinematicScope>()?.store;

  static CinematicStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'CinematicScope tidak ditemukan di tree');
    return store!;
  }

  @override
  bool updateShouldNotify(CinematicScope oldWidget) => store != oldWidget.store;
}

/// Preferensi lokal Mode Sinematik (flag chip rotasi pertama kali).
abstract final class CinematicPrefs {
  static const _rotatedHintKey = 'cinematic_rotated_hint_shown_v1';

  /// Mengembalikan true jika chip "Layar diputar mengikuti video" belum pernah
  /// ditampilkan, lalu langsung menandainya sudah tampil.
  static Future<bool> consumeFirstRotationHint() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_rotatedHintKey) == true) return false;
      await prefs.setBool(_rotatedHintKey, true);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> resetFirstRotationHint() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_rotatedHintKey, false);
    } catch (_) {}
  }
}

/// Pembaca pengaturan sistem Android kecil untuk auto-rotate
/// (`Settings.System.ACCELEROMETER_ROTATION`) dan sensor orientasi fisik HP
/// (hanya aktif selama ada subscriber di Flutter).
abstract final class SystemRotationSettings {
  static const _channel = MethodChannel('galliera/system_settings');
  static const _orientationEvents = EventChannel(
    'galliera/physical_orientation',
  );

  static Future<bool> isAutoRotateEnabled() async {
    try {
      final result = await _channel.invokeMethod<bool>('isAutoRotateEnabled');
      return result ?? false;
    } catch (e) {
      debugPrint('Baca ACCELEROMETER_ROTATION gagal: $e');
      return false;
    }
  }

  /// Stream orientasi fisik perangkat (`portrait` / `landscape`) dari
  /// `OrientationEventListener` Android. Otomatis dimatikan saat subscription
  /// dibatalkan.
  static Stream<Orientation> get physicalOrientationStream =>
      _orientationEvents.receiveBroadcastStream().map(
        (event) =>
            event == 'landscape' ? Orientation.landscape : Orientation.portrait,
      );
}
