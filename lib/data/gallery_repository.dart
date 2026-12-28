import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

class GalleryRepository {
  static const pageSize = 240;

  /// Path "semua" per jenis media: `common` (foto + video), `image`, `video`.
  /// Dikosongkan setiap [loadAlbums] agar mengikuti isi galeri terbaru.
  final Map<RequestType, AssetPathEntity?> _paths = {};

  /// Urutan = tanggal yang ditampilkan (DATE_TAKEN, fallback DATE_ADDED),
  /// sama seperti `AssetEntity.createDateTime` di Android 10+. Dengan begitu
  /// urutan grid cocok dengan pengelompokan tanggal, dan item yang tanggalnya
  /// diubah lewat panel Info ikut pindah posisi. `OrderOptionType.createDate`
  /// bawaan mengurutkan DATE_ADDED (tanggal file masuk perangkat).
  static const _takenOrder =
      'COALESCE(NULLIF(datetaken, 0), date_added * 1000)';

  /// false bila MediaProvider menolak ekspresi urutan di atas → kembali ke
  /// urutan DATE_ADDED bawaan. Diuji sekali di [loadAlbums].
  static bool _useTakenOrder = true;
  static bool _orderChecked = false;

  /// Jika `true`, file `< 1 KB` (biasanya ikon kecil / sisa unduhan rusak)
  /// disaring di kueri MediaStore (`_size >= 1024`).
  bool _hideSmallFiles = true;

  bool get hideSmallFiles => _hideSmallFiles;

  /// Perbarui filter ukuran file `< 1 KB` dan bersihkan cache path kueri.
  void setHideSmallFiles(bool value) {
    if (_hideSmallFiles == value) return;
    _hideSmallFiles = value;
    _paths.clear();
    _searchPathKey = null;
    _searchPath = null;
  }

  /// Syarat SQL per jenis media.
  ///
  /// `CustomFilter.sql` hanya menambahkan syarat jenis media (foto/video)
  /// sendiri bila `where` kosong; begitu `where` diisi, syarat itu hilang dan
  /// file audio (mp3, nada dering) ikut terambil. Karena itu jenis media
  /// ditulis di sini (`media_type` 1 = foto, 3 = video).
  ///
  /// File 0 byte selalu disembunyikan: sisa unduhan gagal meninggalkan baris
  /// MediaStore tanpa isi. Saat [_hideSmallFiles] aktif, ambang dinaikkan ke
  /// `>= 1024` byte (`F13a-lib`).
  String _where(RequestType type) {
    final types = [
      if (type.containsImage()) 'media_type = 1',
      if (type.containsVideo()) 'media_type = 3',
    ].join(' OR ');
    final sizeClause = _hideSmallFiles ? '_size >= 1024' : '_size > 0';
    return '( $types ) AND $sizeClause';
  }

  PMFilter _filter(RequestType type) {
    if (_useTakenOrder) {
      return CustomFilter.sql(
        where: _where(type),
        orderBy: const [OrderByItem.desc(_takenOrder), OrderByItem.desc('_id')],
      )..needTitle = true;
    }
    return FilterOptionGroup(
      imageOption: const FilterOption(needTitle: true),
      videoOption: const FilterOption(needTitle: true),
      orders: [const OrderOption(type: OrderOptionType.createDate, asc: false)],
    );
  }

  Future<List<AssetPathEntity>> _queryAlbums() => PhotoManager.getAssetPathList(
    type: RequestType.common,
    hasAll: true,
    onlyAll: false,
    filterOption: _filter(RequestType.common),
  );

  void Function(MethodCall call)? _changeCallback;

  static const _permissionOption = PermissionRequestOption(
    androidPermission: AndroidPermission(
      type: RequestType.common,
      mediaLocation: false,
    ),
  );

  Future<PermissionState> requestAccess() {
    return PhotoManager.requestPermissionExtend(
      requestOption: _permissionOption,
    );
  }

  /// Status izin sekarang tanpa menampilkan dialog.
  Future<PermissionState> permissionState() {
    return PhotoManager.getPermissionState(requestOption: _permissionOption);
  }

  Future<void> openSettings() => PhotoManager.openSetting();

  Future<void> openLimitedPicker() {
    return PhotoManager.presentLimited(type: RequestType.common);
  }

  /// Daftar album (folder) + path "semua" foto & video.
  Future<List<AssetPathEntity>> loadAlbums() async {
    var albums = await _queryAlbums();
    if (!_orderChecked) {
      _orderChecked = true;
      try {
        // Kueri uji 1 item: urutan ekspresi baru dipakai saat ambil item.
        await albums.firstOrNull?.getAssetListRange(start: 0, end: 1);
      } catch (e) {
        debugPrint('[Gallery] urutan DATE_TAKEN ditolak, pakai bawaan: $e');
        _useTakenOrder = false;
        albums = await _queryAlbums();
      }
    }
    _searchPathKey = null;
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
      filterOption: _filter(type),
    );
    return _paths[type] = paths.firstOrNull;
  }

  /// Path "semua video" lintas folder (album Video di halaman Album).
  Future<AssetPathEntity?> videoAlbum() => _pathFor(RequestType.video);

  /// Satu halaman ([pageSize]) dari path "semua" jenis [type].
  Future<List<AssetEntity>> loadPage(RequestType type, int page) async {
    final path = await _pathFor(type);
    if (path == null) return const [];
    return path.getAssetListPaged(page: page, size: pageSize);
  }

  /// [count] item pertama path "semua" jenis [type] dalam satu kueri.
  /// Dipakai refresh agar item yang sudah termuat (beberapa halaman) tetap
  /// utuh, bukan terpotong ke halaman pertama.
  Future<List<AssetEntity>> loadRange(RequestType type, int count) async {
    final path = await _pathFor(type);
    if (path == null) return const [];
    return path.getAssetListRange(start: 0, end: count);
  }

  // ------------------------------------------------------- cari nama file

  /// Path "semua" jenis [type] yang disaring nama file berisi [query].
  /// Satu path di-cache (kueri terakhir); dibuang saat [loadAlbums].
  AssetPathEntity? _searchPath;
  String? _searchPathKey;

  /// Pola `LIKE` aman: tanda kutip digandakan, `%` `_` `\` di-escape.
  static String likePattern(String query) {
    final escaped = query
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_')
        .replaceAll("'", "''");
    return "'%$escaped%'";
  }

  Future<AssetPathEntity?> _searchPathFor(
    RequestType type,
    String query,
  ) async {
    final key = '${type.value}|$query';
    if (key == _searchPathKey) return _searchPath;
    final where =
        "${_where(type)} AND _display_name LIKE ${likePattern(query)} "
        r"ESCAPE '\'";
    final paths = await PhotoManager.getAssetPathList(
      type: type,
      hasAll: true,
      onlyAll: true,
      filterOption: CustomFilter.sql(
        where: where,
        orderBy: _useTakenOrder
            ? const [OrderByItem.desc(_takenOrder), OrderByItem.desc('_id')]
            : const [OrderByItem.desc('date_added'), OrderByItem.desc('_id')],
      )..needTitle = true,
    );
    _searchPathKey = key;
    return _searchPath = paths.firstOrNull;
  }

  /// [count] hasil pertama pencarian nama (urutan sama dengan grid).
  Future<List<AssetEntity>> searchRange(
    RequestType type,
    String query,
    int count,
  ) async {
    final path = await _searchPathFor(type, query);
    if (path == null) return const [];
    return path.getAssetListRange(start: 0, end: count);
  }

  /// Halaman [page] hasil pencarian nama.
  Future<List<AssetEntity>> searchPage(
    RequestType type,
    String query,
    int page,
  ) async {
    final path = await _searchPathFor(type, query);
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
