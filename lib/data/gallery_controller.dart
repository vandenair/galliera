import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import 'gallery_repository.dart';

enum GalleryStatus { unknown, denied, loading, ready, empty, error }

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

  int _page = 0;
  bool hasMore = false;
  bool isLoadingMore = false;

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
