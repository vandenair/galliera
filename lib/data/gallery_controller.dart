import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'gallery_repository.dart';

enum GalleryStatus { unknown, denied, loading, ready, empty, error }

/// Cover + jumlah item sebuah album, dimuat sekali lalu dibaca langsung oleh
/// kartu album (tidak diminta ulang setiap kartu muncul saat scroll).
class AlbumSummary {
  const AlbumSummary({required this.cover, required this.count});

  final AssetEntity? cover;
  final int count;
}

class GalleryController extends ChangeNotifier {
  GalleryController({GalleryRepository? repository})
    : _repository = repository ?? GalleryRepository();

  final GalleryRepository _repository;

  GalleryStatus status = GalleryStatus.unknown;
  PermissionState? permission;
  String? errorMessage;
  String searchQuery = '';

  List<AssetEntity> recents = const [];
  List<AssetPathEntity> albums = const [];

  /// Ringkasan per album (kunci: `AssetPathEntity.id`). Saat refresh,
  /// ringkasan lama tetap dipakai sampai yang baru siap, agar tidak berkedip.
  Map<String, AlbumSummary> albumSummaries = const {};
  int _summaryGeneration = 0;

  int _page = 0;
  bool hasMore = false;
  bool isLoadingMore = false;

  /// Jumlah kolom grid foto (pinch 2 jari), diingat di preferensi lokal.
  static const minGridColumns = 3;
  static const maxGridColumns = 5;
  static const _gridColumnsKey = 'grid_columns_v1';
  int gridColumns = 4;

  // Debounce untuk perubahan galeri (mis. setelah simpan screenshot/GIF),
  // agar satu burst notifikasi tidak memicu banyak refresh beruntun.
  Timer? _changeDebounce;

  List<AssetEntity> get visibleRecents {
    final query = searchQuery.trim().toLowerCase();
    if (query.isEmpty) return recents;
    return recents.where((asset) {
      final title = asset.title?.toLowerCase() ?? '';
      return title.contains(query);
    }).toList();
  }

  Future<void> bootstrap() async {
    status = GalleryStatus.loading;
    notifyListeners();
    await _loadGridColumns();

    try {
      permission = await _repository.requestAccess();
      final granted = permission?.hasAccess ?? false;
      if (!granted) {
        status = GalleryStatus.denied;
        notifyListeners();
        return;
      }

      await refresh();
      _repository.addChangeListener(_onLibraryChanged);
    } catch (error) {
      status = GalleryStatus.error;
      errorMessage = error.toString();
      notifyListeners();
    }
  }

  // Dipanggil oleh PhotoManager tiap galeri berubah. Di-debounce supaya
  // simpan satu file tidak menyebabkan reload berkali-kali.
  void _onLibraryChanged() {
    _changeDebounce?.cancel();
    _changeDebounce = Timer(const Duration(milliseconds: 1000), () {
      // silent: jangan set status loading supaya grid tidak flicker,
      // list sudah terisi dan key pada tile menjaga thumbnail tetap.
      refresh(silent: true);
    });
  }

  /// Aplikasi kembali ke depan: selama di latar belakang file bisa dihapus
  /// atau ditambah aplikasi lain. Refresh langsung (silent) tanpa menunggu
  /// debounce, agar grid tidak sempat menampilkan item yang sudah tidak ada.
  /// Diabaikan saat bootstrap (dialog izin juga memicu resume).
  void refreshOnResume() {
    if (status != GalleryStatus.ready && status != GalleryStatus.empty) return;
    _changeDebounce?.cancel();
    unawaited(refresh(silent: true));
  }

  Future<void> refresh({bool silent = false}) async {
    if (!silent) {
      status = GalleryStatus.loading;
      notifyListeners();
    }

    try {
      final result = await _repository.loadInitial();
      recents = result.recents;
      albums = result.albums;
      hasMore = result.hasMore;
      _page = 0;
      status = recents.isEmpty ? GalleryStatus.empty : GalleryStatus.ready;
    } catch (error) {
      status = GalleryStatus.error;
      errorMessage = error.toString();
    }
    notifyListeners();
    unawaited(_loadAlbumSummaries());
  }

  /// Muat cover + jumlah semua album sekaligus (paralel), lalu satu
  /// notifyListeners. Hasil usang (refresh baru sudah dimulai) dibuang.
  Future<void> _loadAlbumSummaries() async {
    final generation = ++_summaryGeneration;
    final list = albums;
    try {
      final entries = await Future.wait(
        list.map((album) async {
          final results = await Future.wait<Object?>([
            album.getAssetListRange(start: 0, end: 1),
            album.assetCountAsync,
          ]);
          final covers = results[0] as List<AssetEntity>;
          return MapEntry(
            album.id,
            AlbumSummary(cover: covers.firstOrNull, count: results[1] as int),
          );
        }),
      );
      if (generation != _summaryGeneration) return;
      albumSummaries = Map.fromEntries(entries);
      notifyListeners();
    } catch (e) {
      debugPrint('Muat ringkasan album gagal: $e');
    }
  }

  Future<void> loadMore() async {
    if (!hasMore || isLoadingMore || searchQuery.isNotEmpty) return;
    isLoadingMore = true;
    notifyListeners();

    try {
      final nextPage = _page + 1;
      final extra = await _repository.loadPage(nextPage);
      recents = [...recents, ...extra];
      hasMore = extra.length >= GalleryRepository.pageSize;
      _page = nextPage;
    } finally {
      isLoadingMore = false;
      notifyListeners();
    }
  }

  Future<void> _loadGridColumns() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(_gridColumnsKey);
      if (saved != null) {
        gridColumns = saved.clamp(minGridColumns, maxGridColumns);
      }
    } catch (e) {
      debugPrint('Baca jumlah kolom gagal: $e');
    }
  }

  void setGridColumns(int value) {
    final next = value.clamp(minGridColumns, maxGridColumns);
    if (next == gridColumns) return;
    gridColumns = next;
    notifyListeners();
    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_gridColumnsKey, next);
      } catch (e) {
        debugPrint('Simpan jumlah kolom gagal: $e');
      }
    }());
  }

  void setSearch(String value) {
    searchQuery = value;
    notifyListeners();
  }

  Future<void> openLimitedPicker() => _repository.openLimitedPicker();

  Future<List<AssetEntity>> assetsForAlbum(AssetPathEntity album) {
    return _repository.assetsForAlbum(album);
  }

  @override
  void dispose() {
    _changeDebounce?.cancel();
    _repository.dispose();
    super.dispose();
  }
}
