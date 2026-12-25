import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'rust_bridge.dart';

/// Utilitas kriptografi ringan untuk pembungkusan (*wrapping*) Master Key
/// Brankas Pribadi (`F10a-lib`) tanpa dependensi package eksternal.
///
/// - Di Android, derivasi KEK dari PIN memakai `RustBridge.vaultDerivePinKey`
///   (`PBKDF2-HMAC-SHA256` di Rust `I3c-core`).
/// - Di host non-Android (mis. unit test), otomatis memakai implementasi
///   `PBKDF2-HMAC-SHA256` murni Dart dengan keluaran byte identik.
abstract final class VaultCryptoHelper {
  static const int keyLength = 32;
  static const int saltLength = 16;
  static const int nonceLength = 16;
  static const int defaultIterations = 100000;

  static final List<int> _wrapLabel = utf8.encode('galliera-vault-wrap-v1');
  static final List<int> _authLabel = utf8.encode('galliera-vault-auth-v1');

  /// Hasilkan byte acak kriptografis.
  static Uint8List randomBytes(int length) {
    final rng = Random.secure();
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = rng.nextInt(256);
    }
    return out;
  }

  /// Nolkan isi buffer sensitif di RAM.
  static void zeroize(Uint8List? bytes) {
    if (bytes == null || bytes.isEmpty) return;
    bytes.fillRange(0, bytes.length, 0);
  }

  /// Perbandingan *constant-time* agar tahan *timing attack*.
  static bool constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Bungkus [masterKey] 32-byte memakai KEK 32-byte (Encrypt-then-MAC).
  static ({Uint8List wrappedKey, Uint8List macTag}) wrapMasterKey({
    required Uint8List masterKey,
    required Uint8List kek,
    required Uint8List nonce16,
  }) {
    assert(masterKey.length == keyLength);
    assert(kek.length == keyLength);
    assert(nonce16.length == nonceLength);

    final maskInput = Uint8List(_wrapLabel.length + nonce16.length)
      ..setAll(0, _wrapLabel)
      ..setAll(_wrapLabel.length, nonce16);
    final mask = hmacSha256(kek, maskInput);
    final wrapped = Uint8List(keyLength);
    for (var i = 0; i < keyLength; i++) {
      wrapped[i] = masterKey[i] ^ mask[i];
    }
    zeroize(mask);

    final macInput =
        Uint8List(_authLabel.length + nonce16.length + wrapped.length)
          ..setAll(0, _authLabel)
          ..setAll(_authLabel.length, nonce16)
          ..setAll(_authLabel.length + nonce16.length, wrapped);
    final macTag = hmacSha256(kek, macInput);
    return (wrappedKey: wrapped, macTag: macTag);
  }

  /// Buka bungkus Master Key 32-byte; mengembalikan `null` bila MAC tidak cocok.
  static Uint8List? unwrapMasterKey({
    required Uint8List wrappedKey,
    required Uint8List macTag,
    required Uint8List kek,
    required Uint8List nonce16,
  }) {
    if (wrappedKey.length != keyLength ||
        macTag.length != keyLength ||
        kek.length != keyLength ||
        nonce16.length != nonceLength) {
      return null;
    }

    final macInput =
        Uint8List(_authLabel.length + nonce16.length + wrappedKey.length)
          ..setAll(0, _authLabel)
          ..setAll(_authLabel.length, nonce16)
          ..setAll(_authLabel.length + nonce16.length, wrappedKey);
    final expectedTag = hmacSha256(kek, macInput);
    if (!constantTimeEquals(expectedTag, macTag)) {
      return null;
    }

    final maskInput = Uint8List(_wrapLabel.length + nonce16.length)
      ..setAll(0, _wrapLabel)
      ..setAll(_wrapLabel.length, nonce16);
    final mask = hmacSha256(kek, maskInput);
    final masterKey = Uint8List(keyLength);
    for (var i = 0; i < keyLength; i++) {
      masterKey[i] = wrappedKey[i] ^ mask[i];
    }
    zeroize(mask);
    return masterKey;
  }

  /// Derivasi kunci 32-byte dari PIN memakai Rust (`I3c-core`) bila tersedia,
  /// atau fallback PBKDF2-HMAC-SHA256 murni Dart di host non-Android.
  static Future<Uint8List> deriveKeyFromPin({
    required String pin,
    required Uint8List salt,
    int iterations = defaultIterations,
  }) async {
    if (RustBridge.instance.supportsVaultCrypto) {
      final rustKey = await RustBridge.instance.vaultDerivePinKey(
        pin: pin,
        salt: salt,
        iterations: iterations,
      );
      if (rustKey != null && rustKey.length == keyLength) return rustKey;
    }
    final pinBytes = Uint8List.fromList(utf8.encode(pin));
    try {
      return pbkdf2HmacSha256(
        password: pinBytes,
        salt: salt,
        iterations: iterations,
        dkLen: keyLength,
      );
    } finally {
      zeroize(pinBytes);
    }
  }

  /// PBKDF2-HMAC-SHA256 (RFC 2898) murni Dart untuk fallback & unit test.
  static Uint8List pbkdf2HmacSha256({
    required Uint8List password,
    required Uint8List salt,
    required int iterations,
    int dkLen = 32,
  }) {
    final blocks = (dkLen + 31) ~/ 32;
    final out = Uint8List(blocks * 32);
    final blockSalt = Uint8List(salt.length + 4)..setAll(0, salt);

    for (var blockIndex = 1; blockIndex <= blocks; blockIndex++) {
      blockSalt[salt.length] = (blockIndex >> 24) & 0xff;
      blockSalt[salt.length + 1] = (blockIndex >> 16) & 0xff;
      blockSalt[salt.length + 2] = (blockIndex >> 8) & 0xff;
      blockSalt[salt.length + 3] = blockIndex & 0xff;

      var u = hmacSha256(password, blockSalt);
      final t = Uint8List.fromList(u);
      for (var i = 1; i < iterations; i++) {
        u = hmacSha256(password, u);
        for (var j = 0; j < 32; j++) {
          t[j] ^= u[j];
        }
      }
      out.setAll((blockIndex - 1) * 32, t);
    }
    return Uint8List.sublistView(out, 0, dkLen);
  }

  /// HMAC-SHA256 (RFC 2104) murni Dart.
  static Uint8List hmacSha256(Uint8List key, Uint8List message) {
    const blockSize = 64;
    final keyBlock = Uint8List(blockSize);
    if (key.length > blockSize) {
      final hashed = sha256(key);
      keyBlock.setAll(0, hashed);
    } else {
      keyBlock.setAll(0, key);
    }

    final inner = Uint8List(blockSize + message.length);
    for (var i = 0; i < blockSize; i++) {
      inner[i] = keyBlock[i] ^ 0x36;
    }
    inner.setAll(blockSize, message);
    final innerHash = sha256(inner);

    final outer = Uint8List(blockSize + 32);
    for (var i = 0; i < blockSize; i++) {
      outer[i] = keyBlock[i] ^ 0x5c;
    }
    outer.setAll(blockSize, innerHash);
    zeroize(keyBlock);
    return sha256(outer);
  }

  static const List<int> _k = <int>[
    0x428a2f98,
    0x71374491,
    0xb5c0fbcf,
    0xe9b5dba5,
    0x3956c25b,
    0x59f111f1,
    0x923f82a4,
    0xab1c5ed5,
    0xd807aa98,
    0x12835b01,
    0x243185be,
    0x550c7dc3,
    0x72be5d74,
    0x80deb1fe,
    0x9bdc06a7,
    0xc19bf174,
    0xe49b69c1,
    0xefbe4786,
    0x0fc19dc6,
    0x240ca1cc,
    0x2de92c6f,
    0x4a7484aa,
    0x5cb0a9dc,
    0x76f988da,
    0x983e5152,
    0xa831c66d,
    0xb00327c8,
    0xbf597fc7,
    0xc6e00bf3,
    0xd5a79147,
    0x06ca6351,
    0x14292967,
    0x27b70a85,
    0x2e1b2138,
    0x4d2c6dfc,
    0x53380d13,
    0x650a7354,
    0x766a0abb,
    0x81c2c92e,
    0x92722c85,
    0xa2bfe8a1,
    0xa81a664b,
    0xc24b8b70,
    0xc76c51a3,
    0xd192e819,
    0xd6990624,
    0xf40e3585,
    0x106aa070,
    0x19a4c116,
    0x1e376c08,
    0x2748774c,
    0x34b0bcb5,
    0x391c0cb3,
    0x4ed8aa4a,
    0x5b9cca4f,
    0x682e6ff3,
    0x748f82ee,
    0x78a5636f,
    0x84c87814,
    0x8cc70208,
    0x90befffa,
    0xa4506ceb,
    0xbef9a3f7,
    0xc67178f2,
  ];

  static int _rotr(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xffffffff;

  /// SHA-256 (FIPS 180-4) murni Dart.
  static Uint8List sha256(Uint8List data) {
    var h0 = 0x6a09e667;
    var h1 = 0xbb67ae85;
    var h2 = 0x3c6ef372;
    var h3 = 0xa54ff53a;
    var h4 = 0x510e527f;
    var h5 = 0x9b05688c;
    var h6 = 0x1f83d9ab;
    var h7 = 0x5be0cd19;

    final bitLen = data.length * 8;
    final rem = (data.length + 9) % 64;
    final padLen = rem == 0 ? 0 : 64 - rem;
    final padded = Uint8List(data.length + 9 + padLen)
      ..setAll(0, data)
      ..[data.length] = 0x80;
    final bd = ByteData.sublistView(padded);
    bd.setUint64(padded.length - 8, bitLen, Endian.big);

    final w = Uint32List(64);
    for (var offset = 0; offset < padded.length; offset += 64) {
      for (var i = 0; i < 16; i++) {
        w[i] = bd.getUint32(offset + i * 4, Endian.big);
      }
      for (var i = 16; i < 64; i++) {
        final s0 =
            _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
        final s1 =
            _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }

      var a = h0;
      var b = h1;
      var c = h2;
      var d = h3;
      var e = h4;
      var f = h5;
      var g = h6;
      var h = h7;

      for (var i = 0; i < 64; i++) {
        final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
        final ch = (e & f) ^ ((~e & 0xffffffff) & g);
        final temp1 = (h + s1 + ch + _k[i] + w[i]) & 0xffffffff;
        final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (s0 + maj) & 0xffffffff;

        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }

      h0 = (h0 + a) & 0xffffffff;
      h1 = (h1 + b) & 0xffffffff;
      h2 = (h2 + c) & 0xffffffff;
      h3 = (h3 + d) & 0xffffffff;
      h4 = (h4 + e) & 0xffffffff;
      h5 = (h5 + f) & 0xffffffff;
      h6 = (h6 + g) & 0xffffffff;
      h7 = (h7 + h) & 0xffffffff;
    }

    final digest = Uint8List(32);
    final out = ByteData.sublistView(digest);
    out
      ..setUint32(0, h0, Endian.big)
      ..setUint32(4, h1, Endian.big)
      ..setUint32(8, h2, Endian.big)
      ..setUint32(12, h3, Endian.big)
      ..setUint32(16, h4, Endian.big)
      ..setUint32(20, h5, Endian.big)
      ..setUint32(24, h6, Endian.big)
      ..setUint32(28, h7, Endian.big);
    return digest;
  }
}

/// Konfigurasi kunci Brankas Pribadi yang disimpan privat di
/// `<app_support>/vault/vault_key_meta.json` (TIDAK masuk Backup JSON `I1`).
@immutable
class VaultKeyConfig {
  const VaultKeyConfig({
    this.version = 1,
    required this.pinLength,
    required this.saltBase64,
    required this.nonceBase64,
    required this.iterations,
    required this.wrappedKeyBase64,
    required this.macTagBase64,
    this.biometricEnabled = false,
    this.bioCiphertextBase64,
    this.bioIvBase64,
  });

  factory VaultKeyConfig.fromJson(Map<String, dynamic> map) => VaultKeyConfig(
    version: (map['version'] as num?)?.toInt() ?? 1,
    pinLength: (map['pinLength'] as num?)?.toInt() ?? 4,
    saltBase64: (map['saltBase64'] as String?) ?? '',
    nonceBase64: (map['nonceBase64'] as String?) ?? '',
    iterations:
        (map['iterations'] as num?)?.toInt() ??
        VaultCryptoHelper.defaultIterations,
    wrappedKeyBase64: (map['wrappedKeyBase64'] as String?) ?? '',
    macTagBase64: (map['macTagBase64'] as String?) ?? '',
    biometricEnabled: map['biometricEnabled'] as bool? ?? false,
    bioCiphertextBase64: map['bioCiphertextBase64'] as String?,
    bioIvBase64: map['bioIvBase64'] as String?,
  );

  final int version;
  final int pinLength;
  final String saltBase64;
  final String nonceBase64;
  final int iterations;
  final String wrappedKeyBase64;
  final String macTagBase64;
  final bool biometricEnabled;
  final String? bioCiphertextBase64;
  final String? bioIvBase64;

  bool get hasBiometricBlob =>
      biometricEnabled &&
      (bioCiphertextBase64?.isNotEmpty ?? false) &&
      (bioIvBase64?.isNotEmpty ?? false);

  VaultKeyConfig copyWith({
    int? pinLength,
    String? saltBase64,
    String? nonceBase64,
    int? iterations,
    String? wrappedKeyBase64,
    String? macTagBase64,
    bool? biometricEnabled,
    String? bioCiphertextBase64,
    String? bioIvBase64,
    bool clearBiometricBlob = false,
  }) => VaultKeyConfig(
    version: version,
    pinLength: pinLength ?? this.pinLength,
    saltBase64: saltBase64 ?? this.saltBase64,
    nonceBase64: nonceBase64 ?? this.nonceBase64,
    iterations: iterations ?? this.iterations,
    wrappedKeyBase64: wrappedKeyBase64 ?? this.wrappedKeyBase64,
    macTagBase64: macTagBase64 ?? this.macTagBase64,
    biometricEnabled: clearBiometricBlob
        ? false
        : (biometricEnabled ?? this.biometricEnabled),
    bioCiphertextBase64: clearBiometricBlob
        ? null
        : (bioCiphertextBase64 ?? this.bioCiphertextBase64),
    bioIvBase64: clearBiometricBlob ? null : (bioIvBase64 ?? this.bioIvBase64),
  );

  Map<String, dynamic> toJson() => {
    'version': version,
    'pinLength': pinLength,
    'saltBase64': saltBase64,
    'nonceBase64': nonceBase64,
    'iterations': iterations,
    'wrappedKeyBase64': wrappedKeyBase64,
    'macTagBase64': macTagBase64,
    'biometricEnabled': biometricEnabled,
    if (bioCiphertextBase64 != null) 'bioCiphertextBase64': bioCiphertextBase64,
    if (bioIvBase64 != null) 'bioIvBase64': bioIvBase64,
  };
}

/// Pengelola setup PIN, verifikasi PIN, *re-wrap* Ganti PIN, dan metadata
/// pembungkus biometrik Brankas Pribadi.
class VaultKeyManager {
  VaultKeyManager(
    this._metaFile, {
    this.iterations = VaultCryptoHelper.defaultIterations,
  });

  final File _metaFile;
  final int iterations;

  static final RegExp _pinRegex = RegExp(r'^\d{4,6}$');

  static bool isValidPin(String pin) => _pinRegex.hasMatch(pin);

  Future<VaultKeyConfig?> loadConfig() async {
    try {
      if (!await _metaFile.exists()) return null;
      final raw = await _metaFile.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final cfg = VaultKeyConfig.fromJson(decoded);
      if (cfg.saltBase64.isEmpty ||
          cfg.nonceBase64.isEmpty ||
          cfg.wrappedKeyBase64.isEmpty ||
          cfg.macTagBase64.isEmpty) {
        return null;
      }
      return cfg;
    } catch (e) {
      debugPrint('[Vault] gagal membaca konfigurasi kunci: $e');
      return null;
    }
  }

  Future<void> _saveConfigAtomic(VaultKeyConfig config) async {
    final parent = _metaFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    final tmp = File('${_metaFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(config.toJson()), flush: true);
    await tmp.rename(_metaFile.path);
  }

  /// Setup PIN awal (4–6 digit): buat Master Key 32-byte acak, bungkus dengan
  /// KEK hasil PBKDF2-HMAC-SHA256, simpan atomik, dan kembalikan Master Key.
  Future<Uint8List> setupPin(String pin) async {
    if (!isValidPin(pin)) {
      throw ArgumentError('PIN harus 4–6 digit angka');
    }
    final masterKey = VaultCryptoHelper.randomBytes(
      VaultCryptoHelper.keyLength,
    );
    final salt = VaultCryptoHelper.randomBytes(VaultCryptoHelper.saltLength);
    final nonce = VaultCryptoHelper.randomBytes(VaultCryptoHelper.nonceLength);
    Uint8List? kek;
    try {
      kek = await VaultCryptoHelper.deriveKeyFromPin(
        pin: pin,
        salt: salt,
        iterations: iterations,
      );
      final wrapped = VaultCryptoHelper.wrapMasterKey(
        masterKey: masterKey,
        kek: kek,
        nonce16: nonce,
      );
      final config = VaultKeyConfig(
        pinLength: pin.length,
        saltBase64: base64Encode(salt),
        nonceBase64: base64Encode(nonce),
        iterations: iterations,
        wrappedKeyBase64: base64Encode(wrapped.wrappedKey),
        macTagBase64: base64Encode(wrapped.macTag),
      );
      await _saveConfigAtomic(config);
      return masterKey;
    } catch (_) {
      VaultCryptoHelper.zeroize(masterKey);
      rethrow;
    } finally {
      VaultCryptoHelper.zeroize(kek);
    }
  }

  /// Verifikasi PIN & buka bungkus Master Key 32-byte (`null` bila PIN salah).
  Future<Uint8List?> verifyAndUnwrapPin(String pin) async {
    if (!isValidPin(pin)) return null;
    final config = await loadConfig();
    if (config == null) return null;
    Uint8List? kek;
    try {
      final salt = base64Decode(config.saltBase64);
      final nonce = base64Decode(config.nonceBase64);
      final wrappedKey = base64Decode(config.wrappedKeyBase64);
      final macTag = base64Decode(config.macTagBase64);
      kek = await VaultCryptoHelper.deriveKeyFromPin(
        pin: pin,
        salt: salt,
        iterations: config.iterations,
      );
      return VaultCryptoHelper.unwrapMasterKey(
        wrappedKey: wrappedKey,
        macTag: macTag,
        kek: kek,
        nonce16: nonce,
      );
    } catch (e) {
      debugPrint('[Vault] verifikasi PIN gagal: $e');
      return null;
    } finally {
      VaultCryptoHelper.zeroize(kek);
    }
  }

  /// Ganti PIN tanpa mengenkripsi ulang seluruh file media (cukup *re-wrap*
  /// Master Key 32-byte dengan *salt* dan *nonce* baru).
  Future<bool> changePin({
    required String oldPin,
    required String newPin,
  }) async {
    if (!isValidPin(oldPin) || !isValidPin(newPin)) return false;
    final existing = await loadConfig();
    if (existing == null) return false;
    final masterKey = await verifyAndUnwrapPin(oldPin);
    if (masterKey == null) return false;

    final newSalt = VaultCryptoHelper.randomBytes(VaultCryptoHelper.saltLength);
    final newNonce = VaultCryptoHelper.randomBytes(
      VaultCryptoHelper.nonceLength,
    );
    Uint8List? newKek;
    try {
      newKek = await VaultCryptoHelper.deriveKeyFromPin(
        pin: newPin,
        salt: newSalt,
        iterations: iterations,
      );
      final wrapped = VaultCryptoHelper.wrapMasterKey(
        masterKey: masterKey,
        kek: newKek,
        nonce16: newNonce,
      );
      final updated = existing.copyWith(
        pinLength: newPin.length,
        saltBase64: base64Encode(newSalt),
        nonceBase64: base64Encode(newNonce),
        iterations: iterations,
        wrappedKeyBase64: base64Encode(wrapped.wrappedKey),
        macTagBase64: base64Encode(wrapped.macTag),
      );
      await _saveConfigAtomic(updated);
      return true;
    } finally {
      VaultCryptoHelper.zeroize(newKek);
      VaultCryptoHelper.zeroize(masterKey);
    }
  }

  Future<bool> saveBiometricBlob({
    required String ciphertext,
    required String iv,
  }) async {
    final existing = await loadConfig();
    if (existing == null) return false;
    await _saveConfigAtomic(
      existing.copyWith(
        biometricEnabled: true,
        bioCiphertextBase64: ciphertext,
        bioIvBase64: iv,
      ),
    );
    return true;
  }

  Future<void> disableBiometric() async {
    final existing = await loadConfig();
    if (existing == null) return;
    await _saveConfigAtomic(existing.copyWith(clearBiometricBlob: true));
  }
}
