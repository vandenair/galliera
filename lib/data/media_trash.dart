import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gallery_controller.dart';

/// Hasil aksi Sampah / hapus.
enum TrashResult {
  ok,

  /// Sebagian item berhasil (sisanya sudah tidak ada atau ditolak).
  partial,

  /// Pengguna menolak dialog sistem. Bukan error: diam saja.
  denied,

  /// Item sudah tidak ada.
  notFound,

  failed;

  bool get success => this == ok || this == partial;

  static TrashResult parse(String? value) => TrashResult.values.firstWhere(
    (r) => r.name == value,
    orElse: () => TrashResult.failed,
  );
}

/// Kemampuan perangkat untuk Sampah.
@immutable
class TrashSupport {
  const TrashSupport({
    required this.sdk,
    required this.trash,
    required this.manageMediaSupported,
    required this.canManageMedia,
  });

  static const unknown = TrashSupport(
    sdk: 0,
    trash: false,
    manageMediaSupported: false,
    canManageMedia: false,
  );

  final int sdk;

  /// Android 11+: Sampah sistem. false → hapus permanen tanpa Urungkan.
  final bool trash;

  /// Android 12+: izin "Pengelola media" bisa diberikan.
  final bool manageMediaSupported;

  /// Izin "Pengelola media" sudah diberikan → tanpa dialog sistem.
  final bool canManageMedia;
}

/// Satu item di Sampah (bukan [AssetEntity]: photo_manager tidak bisa
/// mengambil item yang sedang di Sampah).
@immutable
class TrashItem {
  const TrashItem({
    required this.id,
    required this.isVideo,
    required this.name,
    required this.expiresAt,
    required this.duration,
  });

  factory TrashItem.fromMap(Map<Object?, Object?> map) {
    final expires = (map['expires'] as num?)?.toInt() ?? 0;
    return TrashItem(
      id: map['id'] as String,
      isVideo: map['video'] as bool? ?? false,
      name: displayName(map['name'] as String?),
      expiresAt: expires > 0
          ? DateTime.fromMillisecondsSinceEpoch(expires * 1000)
          : null,
      duration: Duration(milliseconds: (map['duration'] as num?)?.toInt() ?? 0),
    );
  }

  final String id;
  final bool isVideo;
  final String name;

  /// Kapan sistem menghapusnya permanen (`DATE_EXPIRES`).
  final DateTime? expiresAt;
  final Duration duration;

  /// Sisa hari (dibulatkan ke atas), minimal 0.
  int daysLeft(DateTime now) {
    final expires = expiresAt;
    if (expires == null) return 0;
    final hours = expires.difference(now).inHours;
    if (hours <= 0) return 0;
    return (hours + 23) ~/ 24;
  }

  /// Android 11 mengganti nama file di Sampah menjadi
  /// `.trashed-<kedaluwarsa>-<nama asli>`.
  static String displayName(String? raw) =>
      (raw ?? '').replaceFirst(RegExp(r'^\.trashed-\d+-'), '');
}

/// Servis channel `galliera/media_trash` (lihat `MediaTrashHandler.kt`).
abstract final class MediaTrash {
  static const _channel = MethodChannel('galliera/media_trash');

  /// Id yang (menurut aplikasi ini) sedang di Sampah: dibuang lewat
  /// Galliera atau terlihat di daftar Sampah terakhir. Dipakai agar
  /// entitas lama di cache tidak tampil lagi sebelum dimuat ulang.
  static final Set<String> trashedIds = {};

  /// Naik setiap isi Sampah berubah lewat Galliera (buang, pulihkan, hapus
  /// permanen). Daftar yang memakai cache entitas (Favorit, Tag, album
  /// virtual) memuat ulang saat ini berubah.
  static final ValueNotifier<int> changes = ValueNotifier(0);

  static Future<TrashSupport> support() async {
    try {
      final map = await _channel.invokeMapMethod<String, Object?>('info');
      if (map == null) return TrashSupport.unknown;
      return TrashSupport(
        sdk: (map['sdk'] as num?)?.toInt() ?? 0,
        trash: map['trash'] as bool? ?? false,
        manageMediaSupported: map['manageMediaSupported'] as bool? ?? false,
        canManageMedia: map['canManageMedia'] as bool? ?? false,
      );
    } catch (e) {
      debugPrint('[Trash] info gagal: $e');
      return TrashSupport.unknown;
    }
  }

  /// Buka layar izin "Pengelola media" (atau info aplikasi bila ROM tidak
  /// punya layar itu). false = tidak ada yang bisa dibuka.
  static Future<bool> openManageMediaSettings() async {
    try {
      final opened = await _channel.invokeMethod<String>('openManageMedia');
      debugPrint('[Trash] buka pengaturan: $opened');
      return opened != 'failed';
    } catch (e) {
      debugPrint('[Trash] buka pengaturan gagal: $e');
      return false;
    }
  }

  static Future<List<TrashItem>> list() async {
    final raw = await _channel.invokeListMethod<Object?>('list');
    if (raw == null) throw StateError('daftar Sampah gagal dimuat');
    return [
      for (final m in raw)
        if (m is Map) TrashItem.fromMap(m),
    ];
  }

  static Future<Uint8List?> thumbnail(TrashItem item, {int size = 256}) async {
    try {
      return await _channel.invokeMethod<Uint8List>('thumbnail', {
        'id': item.id,
        'video': item.isVideo,
        'size': size,
      });
    } catch (e) {
      debugPrint('[Trash] thumbnail gagal: $e');
      return null;
    }
  }

  /// [ids] yang benar-benar hilang (bukan sedang di Sampah). Dipakai
  /// sebelum membersihkan favorit/tag/isi album virtual milik file yang
  /// "tidak ditemukan": item di Sampah tidak boleh ikut dibersihkan, agar
  /// favorit dan tagnya kembali saat dipulihkan. Bila pengecekan gagal,
  /// tidak ada yang dianggap hilang (lebih aman daripada membersihkan).
  static Future<List<String>> withoutTrashed(List<String> ids) async {
    if (ids.isEmpty) return ids;
    try {
      final trashed = await _channel.invokeListMethod<String>('trashedAmong', {
        'ids': ids,
      });
      if (trashed == null) return const [];
      final set = trashed.toSet();
      return [
        for (final id in ids)
          if (!set.contains(id)) id,
      ];
    } catch (e) {
      debugPrint('[Trash] cek Sampah gagal: $e');
      return const [];
    }
  }

  /// Buang ke Sampah ([value] true) atau pulihkan ([value] false).
  static Future<TrashResult> setTrashed(List<String> ids, bool value) =>
      _invoke('trash', {'ids': ids, 'value': value});

  static Future<TrashResult> deletePermanently(List<String> ids) =>
      _invoke('delete', {'ids': ids});

  static Future<TrashResult> _invoke(
    String method,
    Map<String, Object?> args,
  ) async {
    try {
      final result = TrashResult.parse(
        await _channel.invokeMethod<String>(method, args),
      );
      debugPrint('[Trash] $method: ${result.name}');
      return result;
    } catch (e) {
      debugPrint('[Trash] $method gagal: $e');
      return TrashResult.failed;
    }
  }
}

/// Tawaran izin "Pengelola media" hanya sekali (bisa dibuka lagi dari
/// halaman Sampah).
abstract final class TrashPrefs {
  static const _offeredKey = 'trash_manage_media_offered';

  static Future<bool> offered() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_offeredKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> markOffered() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_offeredKey, true);
    } catch (_) {}
  }
}

/// Isi Sampah + aksi buang/pulihkan/hapus permanen. Setelah aksi berhasil,
/// grid langsung dimuat ulang (tanpa menunggu debounce change listener).
class TrashStore extends ChangeNotifier {
  TrashStore(this._controller) {
    _controller.libraryChanges.addListener(_onLibraryChanged);
  }

  final GalleryController _controller;

  TrashSupport _support = TrashSupport.unknown;
  bool _supportLoaded = false;

  TrashSupport get support => _support;

  List<TrashItem>? _items;
  bool _failed = false;
  int _generation = 0;

  /// null = belum dimuat.
  List<TrashItem>? get items => _items;
  bool get failed => _failed;

  /// Thumbnail item Sampah (LRU kecil, ±15 KB per item).
  final LinkedHashMap<String, Uint8List> _thumbs = LinkedHashMap();
  static const _thumbLimit = 300;

  Uint8List? cachedThumb(String id) {
    final bytes = _thumbs.remove(id);
    if (bytes != null) _thumbs[id] = bytes;
    return bytes;
  }

  Future<Uint8List?> thumbnail(TrashItem item) async {
    final cached = cachedThumb(item.id);
    if (cached != null) return cached;
    final bytes = await MediaTrash.thumbnail(item);
    if (bytes != null) {
      _thumbs[item.id] = bytes;
      while (_thumbs.length > _thumbLimit) {
        _thumbs.remove(_thumbs.keys.first);
      }
    }
    return bytes;
  }

  /// Kemampuan perangkat; [refresh] = cek ulang izin (mis. setelah kembali
  /// dari Pengaturan).
  Future<TrashSupport> loadSupport({bool refresh = false}) async {
    if (_supportLoaded && !refresh) return _support;
    final next = await MediaTrash.support();
    final changed =
        next.trash != _support.trash ||
        next.canManageMedia != _support.canManageMedia ||
        next.manageMediaSupported != _support.manageMediaSupported;
    _support = next;
    _supportLoaded = true;
    if (changed) notifyListeners();
    return next;
  }

  /// Muat (ulang) isi Sampah. Isi lama tetap tampil sampai hasil baru siap.
  Future<void> load() async {
    final support = await loadSupport();
    if (!support.trash) {
      _items = const [];
      notifyListeners();
      return;
    }
    final generation = ++_generation;
    try {
      final items = await MediaTrash.list();
      if (generation != _generation) return;
      _items = items;
      _failed = false;
      MediaTrash.trashedIds
        ..clear()
        ..addAll(items.map((i) => i.id));
    } catch (e) {
      debugPrint('[Trash] muat gagal: $e');
      if (generation != _generation) return;
      _failed = _items == null;
    }
    notifyListeners();
  }

  /// Galeri berubah (mis. aplikasi lain membuang/memulihkan file): muat
  /// ulang bila Sampah sudah pernah dimuat.
  void _onLibraryChanged() {
    if (_items != null) unawaited(load());
  }

  void _afterChange(List<String> ids, {required bool trashed}) {
    if (trashed) {
      MediaTrash.trashedIds.addAll(ids);
    } else {
      MediaTrash.trashedIds.removeAll(ids);
    }
    MediaTrash.changes.value++;
    _controller.refreshNow();
    // Tidak ditunggu: snackbar "Urungkan" / keluar mode pilih tampil
    // langsung, daftar Sampah menyusul.
    unawaited(load());
  }

  /// Buang ke Sampah (Android 11+).
  Future<TrashResult> moveToTrash(List<String> ids) async {
    final result = await MediaTrash.setTrashed(ids, true);
    if (result.success) _afterChange(ids, trashed: true);
    return result;
  }

  /// Keluarkan dari Sampah (Pulihkan / Urungkan).
  Future<TrashResult> restore(List<String> ids) async {
    final result = await MediaTrash.setTrashed(ids, false);
    if (result.success) _afterChange(ids, trashed: false);
    return result;
  }

  /// Hapus permanen (dari Sampah, atau langsung di Android ≤ 10).
  Future<TrashResult> deletePermanently(List<String> ids) async {
    final result = await MediaTrash.deletePermanently(ids);
    if (result.success) {
      for (final id in ids) {
        _thumbs.remove(id);
      }
      _afterChange(ids, trashed: false);
    }
    return result;
  }

  @override
  void dispose() {
    _controller.libraryChanges.removeListener(_onLibraryChanged);
    super.dispose();
  }
}
