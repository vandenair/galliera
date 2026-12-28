import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Hasil pemanggilan dialog **Cetak / Simpan PDF** (`F13b-gpf`).
@immutable
class PrintPhotoResult {
  const PrintPhotoResult({required this.ok, this.errorMessage});

  final bool ok;
  final String? errorMessage;
}

/// Jembatan native Android `PrintManager` (`galliera/print`) tanpa dependensi
/// PDF berat (`F13b-gpf`).
abstract final class MediaPrint {
  static const _channel = MethodChannel('galliera/print');

  static Future<PrintPhotoResult> printPhoto({
    required String filePath,
    required String jobName,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('printPhoto', {
        'filePath': filePath,
        'jobName': jobName,
      });
      if (ok == true) return const PrintPhotoResult(ok: true);
      return const PrintPhotoResult(
        ok: false,
        errorMessage: 'Tidak dapat membuka layanan cetak sistem.',
      );
    } on PlatformException catch (e) {
      return PrintPhotoResult(
        ok: false,
        errorMessage: e.message ?? 'Gagal mencetak atau menyimpan PDF.',
      );
    } on MissingPluginException {
      return const PrintPhotoResult(
        ok: false,
        errorMessage: 'Fitur cetak belum didukung di perangkat ini.',
      );
    } catch (e) {
      debugPrint('[MediaPrint] gagal: $e');
      return const PrintPhotoResult(
        ok: false,
        errorMessage: 'Gagal memproses foto untuk dicetak.',
      );
    }
  }
}

/// Kontrol ringan `FLAG_KEEP_SCREEN_ON` Android via channel `galliera/system_settings`
/// (dipakai selama **Tayangan Slide** `F13b-gpf` berjalan).
abstract final class ScreenWakeLock {
  static const _channel = MethodChannel('galliera/system_settings');

  static Future<void> setKeepScreenOn(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', enabled);
    } on MissingPluginException {
      // Aman di host unit test.
    } on PlatformException catch (e) {
      debugPrint('[ScreenWakeLock] gagal: $e');
    }
  }
}
