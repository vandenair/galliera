import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

class GalleryRepository {
  static const pageSize = 120;

  /// Path "semua" per jenis media: `common` (foto + video), `image`, `video`.
  /// Dikosongkan setiap [loadAlbums] agar mengikuti isi galeri terbaru.
  final Map<RequestType, AssetPathEntity?> _paths = {};

  static FilterOptionGroup get _filter => FilterOptionGroup(
    imageOption: const FilterOption(needTitle: true),
    videoOption: const FilterOption(needTitle: true),
    orders: [const OrderOption(type: OrderOptionType.createDate, asc: false)],
  );

  void Function(MethodCall call)? _changeCallback;

  Future<PermissionState> requestAccess() {
    return PhotoManager.requestPermissionExtend(
      requestOption: const PermissionRequestOption(
        androidPermission: AndroidPermission(
          type: RequestType.common,
          mediaLocation: false,
        ),
      ),
    );
  }

  Future<void> openLimitedPicker() {
    return PhotoManager.presentLimited(type: RequestType.common);
  }

  /// Daftar album (folder) + path "semua" foto & video.
  Future<List<AssetPathEntity>> loadAlbums() async {
    final albums = await PhotoManager.getAssetPathList(
      type: RequestType.common,
      hasAll: true,
      onlyAll: false,
      filterOption: _filter,
    );
    _paths
      ..clear()
      ..[RequestType.common] =
          albums.where((album) => album.isAll).firstOrNull ??
          albums.firstOrNull;
    return albums;
  }

  Future<AssetPathEntity?> _pathFor(RequestType type) async {
    if (_paths.containsKey(type)) return _paths[type];
    final paths = await PhotoManager.getAssetPathList(
      type: type,
      hasAll: true,
      onlyAll: true,
      filterOption: _filter,
    );
    return _paths[type] = paths.firstOrNull;
  }

  /// Satu halaman ([pageSize]) dari path "semua" jenis [type].
  Future<List<AssetEntity>> loadPage(RequestType type, int page) async {
    final path = await _pathFor(type);
    if (path == null) return const [];
    return path.getAssetListPaged(page: page, size: pageSize);
  }

  /// Satu halaman ([pageSize]) isi album.
  Future<List<AssetEntity>> assetsForAlbum(
    AssetPathEntity album, {
    int page = 0,
  }) {
    return album.getAssetListPaged(page: page, size: pageSize);
  }

  void addChangeListener(void Function() onChanged) {
    _changeCallback = (_) => onChanged();
    PhotoManager.addChangeCallback(_changeCallback!);
    PhotoManager.startChangeNotify();
  }

  void dispose() {
    final callback = _changeCallback;
    if (callback != null) {
      PhotoManager.removeChangeCallback(callback);
    }
    PhotoManager.stopChangeNotify();
    PhotoManager.clearFileCache();
  }
}
