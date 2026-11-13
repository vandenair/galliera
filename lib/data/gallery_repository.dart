import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

class GalleryLoadResult {
  const GalleryLoadResult({
    required this.recents,
    required this.albums,
    required this.hasMore,
  });

  final List<AssetEntity> recents;
  final List<AssetPathEntity> albums;
  final bool hasMore;
}

class GalleryRepository {
  static const pageSize = 120;

  AssetPathEntity? _recentsPath;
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

  Future<GalleryLoadResult> loadInitial() async {
    final albums = await PhotoManager.getAssetPathList(
      type: RequestType.common,
      hasAll: true,
      onlyAll: false,
      filterOption: FilterOptionGroup(
        imageOption: const FilterOption(needTitle: true),
        videoOption: const FilterOption(needTitle: true),
        orders: [
          const OrderOption(type: OrderOptionType.createDate, asc: false),
        ],
      ),
    );

    _recentsPath = albums.where((album) => album.isAll).firstOrNull ??
        (albums.isEmpty ? null : albums.first);

    if (_recentsPath == null) {
      return const GalleryLoadResult(recents: [], albums: [], hasMore: false);
    }

    final recents = await _recentsPath!.getAssetListPaged(page: 0, size: pageSize);
    return GalleryLoadResult(
      recents: recents,
      albums: albums,
      hasMore: recents.length >= pageSize,
    );
  }

  Future<List<AssetEntity>> loadPage(int page) async {
    final path = _recentsPath;
    if (path == null) return const [];
    return path.getAssetListPaged(page: page, size: pageSize);
  }

  Future<List<AssetEntity>> assetsForAlbum(AssetPathEntity album, {int size = 200}) {
    return album.getAssetListPaged(page: 0, size: size);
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
