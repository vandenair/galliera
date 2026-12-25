import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Kategori Pembersih Pintar (`F10b-lib` — Swipe-to-Clean).
enum CleanCategory {
  largeVideos,
  oldScreenshots,
  similarAndBlurry;

  String get title => switch (this) {
    CleanCategory.largeVideos => 'Video besar',
    CleanCategory.oldScreenshots => 'Screenshot lama',
    CleanCategory.similarAndBlurry => 'Foto mirip & buram',
  };

  String get subtitle => switch (this) {
    CleanCategory.largeVideos => 'Video mentah lebih dari 200 MB',
    CleanCategory.oldScreenshots => 'Tangkapan layar lebih dari 30 hari',
    CleanCategory.similarAndBlurry => 'Dipindai di perangkat dengan Rust',
  };
}

/// Batas ukuran default untuk kategori Video Besar (200 MiB).
const int kLargeVideoMinBytes = 200 * 1024 * 1024;

/// Batas umur default untuk kategori Screenshot Lama (30 hari).
const Duration kOldScreenshotMinAge = Duration(days: 30);

/// Metadata ringan untuk filter murni (mudah diuji tanpa plugin platform).
@immutable
class CleanMediaMeta {
  const CleanMediaMeta({
    required this.id,
    required this.isVideo,
    required this.sizeBytes,
    required this.createdAt,
    this.relativePath,
    this.title,
  });

  final String id;
  final bool isVideo;
  final int sizeBytes;
  final DateTime createdAt;
  final String? relativePath;
  final String? title;
}

/// Deteksi apakah item merupakan screenshot berdasarkan path folder atau nama
/// file (dipakai untuk kategori Screenshot Lama dan mengecualikan screenshot
/// dari kandidat Foto Buram).
bool isScreenshotPathOrName({String? relativePath, String? title}) {
  final path = (relativePath ?? '').toLowerCase();
  if (path.contains('screenshot')) return true;
  final name = (title ?? '').trim().toLowerCase();
  return name.startsWith('screenshot');
}

/// True bila item adalah video berukuran >= [minBytes] (default 200 MB).
bool isLargeVideo(CleanMediaMeta meta, {int minBytes = kLargeVideoMinBytes}) =>
    meta.isVideo && meta.sizeBytes >= minBytes;

/// True bila item adalah gambar screenshot berumur >= [minAge] (default 30 hari).
bool isOldScreenshot(
  CleanMediaMeta meta, {
  required DateTime now,
  Duration minAge = kOldScreenshotMinAge,
}) =>
    !meta.isVideo &&
    isScreenshotPathOrName(
      relativePath: meta.relativePath,
      title: meta.title,
    ) &&
    now.difference(meta.createdAt) >= minAge;

/// Urutkan video besar dari ukuran terbesar ke terkecil.
List<T> sortLargeVideos<T>(List<T> items, int Function(T item) sizeOf) {
  final copy = List<T>.from(items);
  copy.sort((a, b) => sizeOf(b).compareTo(sizeOf(a)));
  return copy;
}

/// Urutkan screenshot lama dari tanggal terlama ke terbaru.
List<T> sortOldScreenshots<T>(
  List<T> items,
  DateTime Function(T item) createdAtOf,
) {
  final copy = List<T>.from(items);
  copy.sort((a, b) => createdAtOf(a).compareTo(createdAtOf(b)));
  return copy;
}

/// Format ukuran byte bergaya Indonesia (mis. `245,8 MB`, `1,2 GB`).
String formatCleanBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const kb = 1024.0;
  const mb = kb * 1024.0;
  const gb = mb * 1024.0;
  String fmt(double value, int decimals) =>
      value.toStringAsFixed(decimals).replaceAll('.', ',');

  if (bytes >= gb) return '${fmt(bytes / gb, 2)} GB';
  if (bytes >= mb) {
    final v = bytes / mb;
    return '${fmt(v, v >= 100 ? 0 : 1)} MB';
  }
  if (bytes >= kb) return '${fmt(bytes / kb, 0)} KB';
  return '$bytes B';
}

/// Satu kandidat media untuk kartu *Swipe-to-Clean*.
@immutable
class CleanCandidate {
  const CleanCandidate({
    this.asset,
    required this.id,
    required this.isVideo,
    required this.sizeBytes,
    required this.createdAt,
    required this.width,
    required this.height,
    required this.durationSeconds,
    this.title,
    this.relativePath,
    this.clusterIndex,
    this.clusterSize,
    this.isSharpestInCluster = false,
    this.isBlurry = false,
    this.blurScore,
  });

  factory CleanCandidate.fromAsset(
    AssetEntity asset, {
    required int sizeBytes,
    int? clusterIndex,
    int? clusterSize,
    bool isSharpestInCluster = false,
    bool isBlurry = false,
    double? blurScore,
  }) => CleanCandidate(
    asset: asset,
    id: asset.id,
    isVideo: asset.type == AssetType.video,
    sizeBytes: sizeBytes,
    createdAt: asset.createDateTime,
    width: asset.width,
    height: asset.height,
    durationSeconds: asset.duration,
    title: asset.title,
    relativePath: asset.relativePath,
    clusterIndex: clusterIndex,
    clusterSize: clusterSize,
    isSharpestInCluster: isSharpestInCluster,
    isBlurry: isBlurry,
    blurScore: blurScore,
  );

  final AssetEntity? asset;
  final String id;
  final bool isVideo;
  final int sizeBytes;
  final DateTime createdAt;
  final int width;
  final int height;
  final int durationSeconds;
  final String? title;
  final String? relativePath;

  /// Posisi 1-based dalam klaster foto mirip (mis. `1` dari `"Mirip 1/3"`).
  final int? clusterIndex;

  /// Jumlah anggota dalam klaster foto mirip.
  final int? clusterSize;

  /// True bila foto ini memiliki `blurScore` tertinggi di klasternya.
  final bool isSharpestInCluster;

  /// True bila foto masuk kandidat buram (bukan screenshot).
  final bool isBlurry;

  final double? blurScore;

  bool get isPartOfCluster => clusterSize != null && clusterSize! >= 2;
}

/// Penyimpanan ringan ID media yang dipilih **"Pertahankan"** (abaikan) di
/// `SharedPreferences` tanpa mengubah skema `galliera.db` (`v12`).
///
/// Menggunakan antrean FIFO terbatas ([maxKeptIds]) agar ukuran pref selalu aman.
class CleanerKeptStore extends ChangeNotifier {
  static const String _prefsKey = 'cleaner_kept_ids_v1';
  static const int maxKeptIds = 2000;

  final LinkedHashSet<String> _ids = LinkedHashSet<String>();
  bool _loaded = false;

  bool get isLoaded => _loaded;
  int get count => _ids.length;
  Set<String> get ids => Set.unmodifiable(_ids);

  bool contains(String id) => _ids.contains(id);

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_prefsKey) ?? const [];
      _ids
        ..clear()
        ..addAll(saved.where((e) => e.isNotEmpty));
      _trimToLimit();
    } catch (e) {
      debugPrint('[Cleaner] gagal memuat daftar dipertahankan: $e');
    } finally {
      _loaded = true;
      notifyListeners();
    }
  }

  Future<void> add(String id) async {
    if (id.isEmpty) return;
    _ids.remove(id);
    _ids.add(id);
    _trimToLimit();
    notifyListeners();
    await _persist();
  }

  Future<void> remove(String id) async {
    if (!_ids.remove(id)) return;
    notifyListeners();
    await _persist();
  }

  Future<void> reset() async {
    if (_ids.isEmpty) return;
    _ids.clear();
    notifyListeners();
    await _persist();
  }

  void _trimToLimit() {
    while (_ids.length > maxKeptIds) {
      _ids.remove(_ids.first);
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_prefsKey, _ids.toList(growable: false));
    } catch (e) {
      debugPrint('[Cleaner] gagal menyimpan daftar dipertahankan: $e');
    }
  }
}

/// Jenis aksi pada satu kartu *Swipe-to-Clean*.
enum CleanAction { stageTrash, keep, addVirtualAlbum }

/// Catatan satu aksi untuk tombol **Urungkan** (*Undo*).
@immutable
class CleanHistoryEntry {
  const CleanHistoryEntry({
    required this.candidate,
    required this.action,
    required this.addedToStaged,
    this.virtualAlbumId,
    this.virtualAlbumPrevious,
  });

  final CleanCandidate candidate;
  final CleanAction action;

  /// True bila aksi `stageTrash` benar-benar menambahkan item baru ke antrean.
  final bool addedToStaged;
  final int? virtualAlbumId;
  final Map<String, int?>? virtualAlbumPrevious;
}

/// State machine murni untuk antrean *staging* hapus & sesi kartu
/// *Swipe-to-Clean* lintas kategori.
class SwipeCleanSession extends ChangeNotifier {
  final List<CleanCandidate> _queue = [];
  int _cursor = 0;

  final LinkedHashMap<String, CleanCandidate> _staged =
      LinkedHashMap<String, CleanCandidate>();
  final List<CleanHistoryEntry> _history = [];

  List<CleanCandidate> get queue => List.unmodifiable(_queue);
  int get cursor => _cursor;
  int get totalCount => _queue.length;
  bool get isDone => _cursor >= _queue.length;
  CleanCandidate? get current => isDone ? null : _queue[_cursor];
  CleanCandidate? get nextCard =>
      (_cursor + 1) < _queue.length ? _queue[_cursor + 1] : null;

  bool get canUndo => _history.isNotEmpty;
  int get stagedCount => _staged.length;
  List<CleanCandidate> get stagedForTrash =>
      List.unmodifiable(_staged.values.toList(growable: false));

  int get stagedBytes {
    var total = 0;
    for (final item in _staged.values) {
      total += item.sizeBytes;
    }
    return total;
  }

  bool isStaged(String id) => _staged.containsKey(id);

  /// Muat antrean kartu kategori baru (antrean hapus *staging* dipertahankan
  /// agar pengguna bisa meninjau & menghapus lintas kategori sekaligus).
  void startDeck(List<CleanCandidate> candidates) {
    _queue
      ..clear()
      ..addAll(candidates.where((c) => !_staged.containsKey(c.id)));
    _cursor = 0;
    _history.clear();
    notifyListeners();
  }

  /// Geser kiri: masukkan kartu aktif ke antrean hapus *staging*.
  CleanCandidate? stageCurrentForTrash() {
    final item = current;
    if (item == null) return null;
    final added = !_staged.containsKey(item.id);
    if (added) _staged[item.id] = item;
    _history.add(
      CleanHistoryEntry(
        candidate: item,
        action: CleanAction.stageTrash,
        addedToStaged: added,
      ),
    );
    _cursor++;
    notifyListeners();
    return item;
  }

  /// Geser kanan: pertahankan kartu aktif (pemanggil menyimpan ke [CleanerKeptStore]).
  CleanCandidate? keepCurrent() {
    final item = current;
    if (item == null) return null;
    _history.add(
      CleanHistoryEntry(
        candidate: item,
        action: CleanAction.keep,
        addedToStaged: false,
      ),
    );
    _cursor++;
    notifyListeners();
    return item;
  }

  /// Geser atas: catat penambahan kartu aktif ke Album Virtual lalu lanjut.
  CleanCandidate? recordVirtualAlbumForCurrent({
    int? albumId,
    Map<String, int?>? previous,
  }) {
    final item = current;
    if (item == null) return null;
    _history.add(
      CleanHistoryEntry(
        candidate: item,
        action: CleanAction.addVirtualAlbum,
        addedToStaged: false,
        virtualAlbumId: albumId,
        virtualAlbumPrevious: previous,
      ),
    );
    _cursor++;
    notifyListeners();
    return item;
  }

  /// Batalkan aksi kartu terakhir dan kembalikan posisi deck ke kartu itu.
  CleanHistoryEntry? undoLast() {
    if (_history.isEmpty) return null;
    final entry = _history.removeLast();
    if (_cursor > 0) _cursor--;
    if (entry.action == CleanAction.stageTrash && entry.addedToStaged) {
      _staged.remove(entry.candidate.id);
    }
    notifyListeners();
    return entry;
  }

  /// Hapus satu item dari antrean hapus (batal centang di sheet tinjau).
  void removeFromStaged(String id) {
    if (_staged.remove(id) == null) return;
    notifyListeners();
  }

  /// Bersihkan item yang sudah berhasil dipindah ke Sampah sistem (`F4a`).
  /// Mengembalikan jumlah byte yang berhasil dibebaskan.
  int clearStagedByIds(Set<String> removedIds) {
    if (removedIds.isEmpty) return 0;
    var freed = 0;
    for (final id in removedIds) {
      final removed = _staged.remove(id);
      if (removed != null) freed += removed.sizeBytes;
    }
    _queue.removeWhere((c) => removedIds.contains(c.id));
    _history.removeWhere((h) => removedIds.contains(h.candidate.id));
    if (_cursor > _queue.length) _cursor = _queue.length;
    notifyListeners();
    return freed;
  }
}
