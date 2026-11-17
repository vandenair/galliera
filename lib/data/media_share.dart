import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Share sheet Android untuk satu atau banyak item (channel
/// `galliera/media_share`). URI MediaStore dikirim langsung, tanpa menyalin
/// file.
class MediaShare {
  MediaShare._();

  static const _channel = MethodChannel('galliera/media_share');

  /// Batas sekali bagikan: daftar URI dikirim lewat Binder (batas ±1 MB per
  /// transaksi), dan aplikasi penerima umumnya membatasi jauh di bawah ini.
  static const maxItems = 500;

  /// Bagikan item berdasarkan id MediaStore (urutan dipertahankan).
  /// true bila share sheet terbuka.
  static Future<bool> share(List<String> ids) async {
    if (ids.isEmpty || ids.length > maxItems) return false;
    try {
      final result = await _channel.invokeMethod<String>('share', {'ids': ids});
      return result == 'ok';
    } on PlatformException catch (e) {
      debugPrint('MediaShare: $e');
      return false;
    }
  }
}
