import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Wrapper tipis channel `galliera/vault_security` (`VaultSecurityHandler.kt`)
/// untuk `FLAG_SECURE`, `BiometricPrompt`, dan *key-wrapping* Android Keystore.
abstract final class VaultSecurityChannel {
  static const MethodChannel _channel = MethodChannel(
    'galliera/vault_security',
  );

  static int _secureDepth = 0;

  /// Aktifkan `FLAG_SECURE` dengan *reference counting* agar halaman
  /// bertumpuk (`VaultPage` -> `VaultViewerPage`) tidak mematikan proteksi
  /// layar sebelum pengguna benar-benar keluar dari Brankas.
  static Future<void> pushSecureScreen() async {
    _secureDepth++;
    if (_secureDepth == 1) {
      await _setSecureScreen(true);
    }
  }

  /// Kurangi hitungan halaman aman; matikan `FLAG_SECURE` hanya saat 0.
  static Future<void> popSecureScreen() async {
    if (_secureDepth <= 0) return;
    _secureDepth--;
    if (_secureDepth == 0) {
      await _setSecureScreen(false);
    }
  }

  static Future<void> _setSecureScreen(bool enabled) async {
    try {
      await _channel.invokeMethod<void>('setSecureScreen', {
        'enabled': enabled,
      });
    } catch (e) {
      debugPrint('[Vault] setSecureScreen($enabled) gagal: $e');
    }
  }

  /// True bila perangkat memiliki biometrik siap pakai.
  static Future<bool> canAuthenticateBiometric() async {
    try {
      return await _channel.invokeMethod<bool>('canAuthenticateBiometric') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Minta konfirmasi biometrik lalu bungkus [masterKey] 32-byte di Android
  /// Keystore. Mengembalikan `{ciphertext, iv}` atau `null` bila batal/gagal.
  static Future<({String ciphertext, String iv})?> enrollBiometricKey(
    Uint8List masterKey,
  ) async {
    try {
      final map = await _channel.invokeMapMethod<String, String>(
        'enrollBiometricKey',
        {'masterKey': masterKey},
      );
      if (map == null) return null;
      final ct = map['ciphertext'];
      final iv = map['iv'];
      if (ct == null || ct.isEmpty || iv == null || iv.isEmpty) return null;
      return (ciphertext: ct, iv: iv);
    } catch (e) {
      debugPrint('[Vault] enrollBiometricKey gagal: $e');
      return null;
    }
  }

  /// Minta konfirmasi biometrik lalu buka bungkus Master Key 32-byte.
  static Future<Uint8List?> unlockWithBiometric({
    required String ciphertext,
    required String iv,
  }) async {
    try {
      final key = await _channel.invokeMethod<Uint8List>(
        'unlockWithBiometric',
        {'ciphertext': ciphertext, 'iv': iv},
      );
      if (key == null || key.length != 32) return null;
      return key;
    } catch (e) {
      debugPrint('[Vault] unlockWithBiometric gagal: $e');
      return null;
    }
  }

  /// Hapus kunci wrapper biometrik dari Android Keystore.
  static Future<void> clearBiometricKey() async {
    try {
      await _channel.invokeMethod<void>('clearBiometricKey');
    } catch (_) {}
  }
}
