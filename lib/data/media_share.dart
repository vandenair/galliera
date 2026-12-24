import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Share sheet sistem (channel `galliera/media_share`). Aplikasi
/// rekomendasi yang terpasang (WhatsApp, CapCut, aplikasi Meta, dll.)
/// ditaruh paling depan. URI MediaStore dikirim langsung, tanpa menyalin
/// file. Urutan [ids] = urutan kirim.
class MediaShare {
  MediaShare._();

  static const _channel = MethodChannel('galliera/media_share');

  /// Batas sekali bagikan: daftar URI dikirim lewat Binder (batas ±1 MB per
  /// transaksi), dan aplikasi penerima umumnya membatasi jauh di bawah ini.
  static const maxItems = 500;

  /// Bagikan item; pesan error untuk snackbar, atau null bila share sheet
  /// terbuka (tanpa konfirmasi sukses).
  static Future<String?> share(List<String> ids) async {
    if (ids.isEmpty) return null;
    if (ids.length > maxItems) {
      return 'Maksimal $maxItems item sekali bagikan';
    }
    try {
      final result = await _channel.invokeMethod<String>('share', {'ids': ids});
      if (result == 'ok') return null;
    } on PlatformException catch (e) {
      debugPrint('MediaShare: $e');
    }
    return 'Gagal membagikan';
  }

  /// Buka item dengan aplikasi eksternal (`ACTION_VIEW` + chooser).
  /// Mengembalikan pesan error, atau null bila chooser berhasil dibuka.
  static Future<String?> openWith(String assetId) async {
    if (assetId.isEmpty) return null;
    try {
      final result = await _channel.invokeMethod<String>('openWith', {
        'id': assetId,
      });
      if (result == 'ok') return null;
      if (result == 'no_app') {
        return 'Tidak ada aplikasi yang bisa membuka file ini';
      }
    } on PlatformException catch (e) {
      debugPrint('MediaShare.openWith: $e');
    }
    return 'Gagal membuka file';
  }

  /// Salin URI gambar ke clipboard sistem (`ClipData.newUri`).
  /// Mengembalikan pesan error, atau null bila berhasil disalin.
  static Future<String?> copyImage(String assetId) async {
    if (assetId.isEmpty) return null;
    try {
      final result = await _channel.invokeMethod<String>('copyImage', {
        'id': assetId,
      });
      if (result == 'ok') return null;
    } on PlatformException catch (e) {
      debugPrint('MediaShare.copyImage: $e');
    }
    return 'Gagal menyalin gambar';
  }

  /// Buka pemilih cropper sistem untuk menjadikan gambar sebagai wallpaper.
  /// Mengembalikan pesan error, atau null bila chooser berhasil dibuka.
  static Future<String?> setWallpaper(String assetId) async {
    if (assetId.isEmpty) return null;
    try {
      final result = await _channel.invokeMethod<String>('setWallpaper', {
        'id': assetId,
      });
      if (result == 'ok') return null;
      if (result == 'no_app') {
        return 'Tidak ada aplikasi untuk mengatur wallpaper';
      }
    } on PlatformException catch (e) {
      debugPrint('MediaShare.setWallpaper: $e');
    }
    return 'Gagal memasang wallpaper';
  }
}
