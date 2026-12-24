import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

/// Hasil ganti nama / ganti tanggal.
enum MediaEditResult {
  ok,

  /// Pengguna menolak dialog izin sistem. Bukan error: diam saja.
  denied,

  /// Nama sudah dipakai file lain di folder yang sama.
  conflict,

  /// Nama tidak valid.
  invalid,

  /// File sudah tidak ada.
  notFound,

  /// Format file tidak mendukung perubahan ini (mis. tanggal GIF, atau HEIC
  /// tanpa tag tanggal/zona waktu).
  unsupported,

  failed;

  static MediaEditResult parse(String? value) => MediaEditResult.values
      .firstWhere((r) => r.name == value, orElse: () => MediaEditResult.failed);
}

/// Info file yang tidak tersedia di [AssetEntity] tanpa membaca file.
class MediaFileInfo {
  const MediaFileInfo({
    required this.name,
    required this.size,
    required this.folder,
    required this.path,
    required this.canSetDate,
  });

  final String? name;

  /// Byte; 0 = tidak diketahui.
  final int size;

  /// Folder relatif, mis. `DCIM/Camera`.
  final String? folder;
  final String? path;

  /// Tanggal format ini bisa diubah di perangkat ini (Android 11+: JPEG,
  /// PNG, WebP, HEIC/HEIF, video MP4/3GP/MOV). false → ✎ Tanggal disembunyikan.
  final bool canSetDate;
}

/// Pemisahan nama file: [base] boleh diubah, [extension] (dengan titik)
/// tetap.
@immutable
class FileNameParts {
  const FileNameParts(this.base, this.extension);

  factory FileNameParts.of(String fileName) {
    final dot = fileName.lastIndexOf('.');
    // Titik di awal (".nomedia") bukan pemisah ekstensi.
    if (dot <= 0) return FileNameParts(fileName, '');
    return FileNameParts(fileName.substring(0, dot), fileName.substring(dot));
  }

  final String base;
  final String extension;

  String join(String newBase) => '$newBase$extension';
}

/// Servis channel `galliera/media_edit` (lihat `MediaEditHandler.kt`).
abstract final class MediaEdit {
  static const _channel = MethodChannel('galliera/media_edit');

  static const _illegal = r'\/:*?"<>|';

  /// Naik setiap nama/tanggal berhasil diubah lewat Galliera. Galeri
  /// memuat ulang langsung (tidak menunggu notifikasi MediaStore, yang untuk
  /// ganti tanggal video bisa tidak datang), sehingga isi album ikut
  /// berubah tanpa keluar-masuk album.
  static final ValueNotifier<int> changes = ValueNotifier(0);

  /// Pesan error untuk nama baru (tanpa ekstensi), atau null bila valid.
  static String? validateBaseName(String base, {String extension = ''}) {
    final name = base.trim();
    if (name.isEmpty) return 'Nama tidak boleh kosong';
    if (name.startsWith('.')) return 'Nama tidak boleh diawali titik';
    for (final c in name.split('')) {
      if (_illegal.contains(c) || c.codeUnitAt(0) < 0x20) {
        return 'Tidak boleh memakai karakter \\ / : * ? " < > |';
      }
    }
    if (utf8.encode('$name$extension').length > 255) {
      return 'Nama terlalu panjang';
    }
    return null;
  }

  static Map<String, Object?> _args(AssetEntity asset) => {
    'id': asset.id,
    'video': asset.type == AssetType.video,
  };

  static Future<MediaFileInfo?> info(AssetEntity asset) async {
    try {
      final map = await _channel.invokeMapMethod<String, Object?>(
        'getInfo',
        _args(asset),
      );
      if (map == null) return null;
      final relative = map['relativePath'] as String?;
      return MediaFileInfo(
        name: map['name'] as String?,
        size: (map['size'] as num?)?.toInt() ?? 0,
        folder: (relative == null || relative.isEmpty)
            ? map['bucket'] as String?
            : relative,
        path: map['path'] as String?,
        canSetDate: map['canSetDate'] as bool? ?? false,
      );
    } catch (e) {
      debugPrint('[MediaEdit] info gagal: $e');
      return null;
    }
  }

  /// Ganti nama file menjadi [fileName] (sudah termasuk ekstensi lama).
  static Future<MediaEditResult> rename(AssetEntity asset, String fileName) =>
      _invoke('rename', {..._args(asset), 'name': fileName});

  /// Ganti tanggal: metadata di dalam file (EXIF foto, EXIF HEIC di tempat,
  /// `mvhd` video di tempat), lalu pindai ulang dan baca balik DATE_TAKEN.
  static Future<MediaEditResult> setDate(AssetEntity asset, DateTime date) =>
      _invoke('setDate', {
        ..._args(asset),
        'millis': date.millisecondsSinceEpoch,
      });

  /// Operasi yang mengubah file di galeri (memicu muat ulang).
  static const _changesGallery = {'rename', 'setDate', 'writeFrom'};

  /// Salin isi file asli [asset] ke [dest] (cadangan Timpa asli).
  static Future<MediaEditResult> backup(AssetEntity asset, String dest) =>
      _invoke('backup', {..._args(asset), 'dest': dest});

  /// Tulis ulang isi file [asset] dari [source] (id tetap); dialog izin
  /// sistem bila perlu.
  static Future<MediaEditResult> writeFrom(AssetEntity asset, String source) =>
      _invoke('writeFrom', {..._args(asset), 'source': source});

  static Future<MediaEditResult> _invoke(
    String method,
    Map<String, Object?> args,
  ) async {
    try {
      final result = MediaEditResult.parse(
        await _channel.invokeMethod<String>(method, args),
      );
      debugPrint('[MediaEdit] $method: ${result.name}');
      if (result == MediaEditResult.ok && _changesGallery.contains(method)) {
        changes.value++;
      }
      return result;
    } catch (e) {
      debugPrint('[MediaEdit] $method gagal: $e');
      return MediaEditResult.failed;
    }
  }
}

/// Format tampilan panel Info.
abstract final class InfoFormat {
  static const _days = [
    'Senin',
    'Selasa',
    'Rabu',
    'Kamis',
    'Jumat',
    'Sabtu',
    'Minggu',
  ];
  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'Mei',
    'Jun',
    'Jul',
    'Agu',
    'Sep',
    'Okt',
    'Nov',
    'Des',
  ];

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// "Sabtu, 14 Nov 2026 · 09.05"
  static String date(DateTime d) =>
      '${_days[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]} ${d.year}'
      ' · ${_two(d.hour)}.${_two(d.minute)}';

  /// "3,4 MB", "812 KB", "1,25 GB".
  static String size(int bytes) {
    if (bytes <= 0) return '—';
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    final digits = unit == 0 || value >= 100 ? 0 : (value >= 10 ? 1 : 2);
    var text = value.toStringAsFixed(digits);
    if (digits > 0) {
      text = text.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    }
    return '${text.replaceAll('.', ',')} ${units[unit]}';
  }

  /// "4000 × 3000 · 12 MP" (foto) / "1920 × 1080" (video).
  static String resolution(int width, int height, {bool megapixel = true}) {
    if (width <= 0 || height <= 0) return '—';
    final base = '$width × $height';
    if (!megapixel) return base;
    final mp = width * height / 1000000;
    if (mp < 1) return base;
    final text = mp >= 10
        ? mp.round().toString()
        : mp.toStringAsFixed(1).replaceAll('.0', '').replaceAll('.', ',');
    return '$base · $text MP';
  }

  /// "0:07", "12:30", "1:02:03".
  static String duration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    return h > 0 ? '$h:${_two(m)}:${_two(s)}' : '$m:${_two(s)}';
  }

  /// "30 fps", "29,97 fps", "60 fps".
  static String fps(double value) {
    if (!value.isFinite || value <= 0) return '—';
    if ((value - value.round()).abs() < 0.01) return '${value.round()} fps';
    var text = value.toStringAsFixed(2);
    text = text.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    return '${text.replaceAll('.', ',')} fps';
  }

  /// "14,2 Mbps", "850 Kbps".
  static String bitrate(int bps) {
    if (bps <= 0) return '—';
    if (bps >= 1000000) {
      var text = (bps / 1000000).toStringAsFixed(1);
      text = text.replaceAll(RegExp(r'\.0$'), '');
      return '${text.replaceAll('.', ',')} Mbps';
    }
    return '${(bps / 1000).round()} Kbps';
  }
}
