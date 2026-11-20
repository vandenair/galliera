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
}
