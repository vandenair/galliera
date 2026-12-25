import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:sqflite/sqflite.dart';

import 'local_db.dart';
import 'media_saver.dart';
import 'media_trash.dart';
import 'rust_bridge.dart';
import 'vault_crypto_helper.dart';
import 'vault_security_channel.dart';

/// Konstanta jenis media di tabel `vault_items` (sejalan dengan MediaStore).
abstract final class VaultMediaType {
  static const int image = 1;
  static const int video = 3;
}

/// Satu item media terenkripsi di dalam Brankas Pribadi (`F10a-lib`).
@immutable
class VaultItem {
  const VaultItem({
    required this.id,
    required this.originalFilename,
    required this.originalRelPath,
    required this.mimeType,
    required this.mediaType,
    required this.width,
    required this.height,
    required this.durationMs,
    required this.fileSize,
    required this.dateTakenMs,
    required this.encFileName,
    this.thumbEncName,
    required this.addedAt,
  });

  factory VaultItem.fromMap(Map<String, Object?> map) => VaultItem(
    id: map['id'] as String,
    originalFilename: (map['original_filename'] as String?) ?? 'media',
    originalRelPath: (map['original_rel_path'] as String?) ?? '',
    mimeType: map['mime_type'] as String?,
    mediaType: (map['media_type'] as num?)?.toInt() ?? VaultMediaType.image,
    width: (map['width'] as num?)?.toInt() ?? 0,
    height: (map['height'] as num?)?.toInt() ?? 0,
    durationMs: (map['duration_ms'] as num?)?.toInt() ?? 0,
    fileSize: (map['file_size'] as num?)?.toInt() ?? 0,
    dateTakenMs: (map['date_taken_ms'] as num?)?.toInt() ?? 0,
    encFileName: map['enc_file_name'] as String,
    thumbEncName: map['thumb_enc_name'] as String?,
    addedAt: (map['added_at'] as num?)?.toInt() ?? 0,
  );

  final String id;
  final String originalFilename;
  final String originalRelPath;
  final String? mimeType;
  final int mediaType;
  final int width;
  final int height;
  final int durationMs;
  final int fileSize;
  final int dateTakenMs;
  final String encFileName;
  final String? thumbEncName;
  final int addedAt;

  bool get isVideo => mediaType == VaultMediaType.video;

  Map<String, Object?> toMap() => {
    'id': id,
    'original_filename': originalFilename,
    'original_rel_path': originalRelPath,
    'mime_type': mimeType,
    'media_type': mediaType,
    'width': width,
    'height': height,
    'duration_ms': durationMs,
    'file_size': fileSize,
    'date_taken_ms': dateTakenMs,
    'enc_file_name': encFileName,
    'thumb_enc_name': thumbEncName,
    'added_at': addedAt,
  };
}

/// Hasil pemindahan batch media ke Brankas Pribadi.
@immutable
class MoveToVaultResult {
  const MoveToVaultResult({
    required this.moved,
    required this.total,
    this.cancelled = false,
    this.error,
  });

  final int moved;
  final int total;
  final bool cancelled;
  final String? error;
}

/// Store pengelola Brankas Pribadi (`F10a-lib`, `galliera.db` `v13`).
///
/// - Semua file terenkripsi disimpan di `<app_support>/vault/` + `.nomedia`.
/// - File sementara dekripsi berada di `<cache>/vault_tmp/` dan **selalu**
///   dibersihkan saat preview ditutup, saat [lock], saat app background, dan
///   saat startup ([load]).
/// - Master Key 32-byte hanya ada di RAM saat [isUnlocked] dan langsung
///   dinolkan (`zeroize`) pada [lock].
class VaultStore extends ChangeNotifier {
  VaultStore(
    this._db, {
    Directory? vaultDirOverride,
    Directory? tempDirOverride,
    int keyIterations = VaultCryptoHelper.defaultIterations,
  }) : _vaultDirOverride = vaultDirOverride,
       _tempDirOverride = tempDirOverride,
       _keyIterations = keyIterations;

  static const int _maxCachedThumbs = 120;
  static const int _maxConcurrentThumbDecrypt = 3;

  final LocalDb _db;
  final Directory? _vaultDirOverride;
  final Directory? _tempDirOverride;
  final int _keyIterations;

  Directory? _vaultDir;
  Directory? _tempDir;
  VaultKeyManager? _keyManager;
  VaultKeyConfig? _keyConfig;

  Uint8List? _masterKey;
  List<VaultItem> _items = const [];
  bool _loaded = false;
  bool _biometricAvailable = false;

  final LinkedHashMap<String, Uint8List> _decryptedThumbs =
      LinkedHashMap<String, Uint8List>();
  final Map<String, Future<Uint8List?>> _inFlightThumbs = {};
  int _activeThumbDecrypts = 0;
  final Queue<Completer<void>> _thumbWaiters = Queue<Completer<void>>();

  int _activeVaultJobId = 0;
  bool _disposed = false;

  bool get isLoaded => _loaded;
  bool get isConfigured => _keyConfig != null;
  bool get isUnlocked => _masterKey != null;
  bool get biometricAvailable => _biometricAvailable;
  bool get biometricEnabled => _keyConfig?.hasBiometricBlob ?? false;
  int get itemCount => _items.length;
  List<VaultItem> get items => _items;

  @visibleForTesting
  Uint8List? get debugMasterKey => _masterKey;

  Future<Directory> _ensureVaultDir() async {
    if (_vaultDir != null) return _vaultDir!;
    final base = _vaultDirOverride ?? await getApplicationSupportDirectory();
    final dir = _vaultDirOverride != null
        ? base
        : Directory('${base.path}${Platform.pathSeparator}vault');
    if (!await dir.exists()) await dir.create(recursive: true);
    final nomedia = File('${dir.path}${Platform.pathSeparator}.nomedia');
    if (!await nomedia.exists()) {
      await nomedia.writeAsString('', flush: true);
    }
    return _vaultDir = dir;
  }

  Future<Directory> _ensureTempDir() async {
    if (_tempDir != null) return _tempDir!;
    final base = _tempDirOverride ?? await getTemporaryDirectory();
    final dir = _tempDirOverride != null
        ? base
        : Directory('${base.path}${Platform.pathSeparator}vault_tmp');
    if (!await dir.exists()) await dir.create(recursive: true);
    final nomedia = File('${dir.path}${Platform.pathSeparator}.nomedia');
    if (!await nomedia.exists()) {
      await nomedia.writeAsString('', flush: true);
    }
    return _tempDir = dir;
  }

  Future<VaultKeyManager> _ensureKeyManager() async {
    if (_keyManager != null) return _keyManager!;
    final dir = await _ensureVaultDir();
    return _keyManager = VaultKeyManager(
      File('${dir.path}${Platform.pathSeparator}vault_key_meta.json'),
      iterations: _keyIterations,
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Muat konfigurasi kunci, daftar metadata `vault_items`, status biometrik,
  /// dan bersihkan sisa file sementara `<cache>/vault_tmp/` saat startup.
  Future<void> load() async {
    try {
      await cleanTempFiles();
      final km = await _ensureKeyManager();
      _keyConfig = await km.loadConfig();
      _biometricAvailable =
          await VaultSecurityChannel.canAuthenticateBiometric();
      final db = await _db.database;
      final rows = await db.query('vault_items', orderBy: 'added_at DESC');
      _items = [for (final row in rows) VaultItem.fromMap(row)];
    } catch (e) {
      debugPrint('[Vault] gagal memuat store: $e');
    } finally {
      _loaded = true;
      _notify();
    }
  }

  Future<void> refreshBiometricAvailability() async {
    _biometricAvailable = await VaultSecurityChannel.canAuthenticateBiometric();
    _notify();
  }

  /// Kunci Brankas seketika: nolkan Master Key di RAM, kosongkan cache
  /// thumbnail terdekripsi, dan bersihkan seluruh `<cache>/vault_tmp/`.
  void lock() {
    if (_activeVaultJobId > 0) {
      RustBridge.instance.cancelVaultJob(_activeVaultJobId);
      _activeVaultJobId = 0;
    }
    VaultCryptoHelper.zeroize(_masterKey);
    _masterKey = null;
    for (final bytes in _decryptedThumbs.values) {
      VaultCryptoHelper.zeroize(bytes);
    }
    _decryptedThumbs.clear();
    _inFlightThumbs.clear();
    _notify();
    unawaited(cleanTempFiles());
  }

  /// Hapus seluruh file sementara dekripsi di `<cache>/vault_tmp/`.
  Future<void> cleanTempFiles() async {
    try {
      final dir = await _ensureTempDir();
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        final name = entity.path.split(Platform.pathSeparator).last;
        if (name == '.nomedia') continue;
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[Vault] gagal membersihkan vault_tmp: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // Autentikasi PIN & Biometrik
  // ---------------------------------------------------------------------------

  Future<bool> setupInitialPin(String pin) async {
    if (!VaultKeyManager.isValidPin(pin)) return false;
    try {
      final km = await _ensureKeyManager();
      final key = await km.setupPin(pin);
      VaultCryptoHelper.zeroize(_masterKey);
      _masterKey = key;
      _keyConfig = await km.loadConfig();
      _notify();
      return true;
    } catch (e) {
      debugPrint('[Vault] setup PIN gagal: $e');
      return false;
    }
  }

  Future<bool> unlockWithPin(String pin) async {
    try {
      final km = await _ensureKeyManager();
      final key = await km.verifyAndUnwrapPin(pin);
      if (key == null) return false;
      VaultCryptoHelper.zeroize(_masterKey);
      _masterKey = key;
      _notify();
      return true;
    } catch (e) {
      debugPrint('[Vault] buka kunci PIN gagal: $e');
      return false;
    }
  }

  Future<bool> unlockWithBiometric() async {
    final cfg = _keyConfig;
    if (cfg == null || !cfg.hasBiometricBlob) return false;
    final key = await VaultSecurityChannel.unlockWithBiometric(
      ciphertext: cfg.bioCiphertextBase64!,
      iv: cfg.bioIvBase64!,
    );
    if (key == null) return false;
    VaultCryptoHelper.zeroize(_masterKey);
    _masterKey = key;
    _notify();
    return true;
  }

  Future<bool> changePin({
    required String oldPin,
    required String newPin,
  }) async {
    try {
      final km = await _ensureKeyManager();
      final ok = await km.changePin(oldPin: oldPin, newPin: newPin);
      if (ok) {
        _keyConfig = await km.loadConfig();
        _notify();
      }
      return ok;
    } catch (e) {
      debugPrint('[Vault] ganti PIN gagal: $e');
      return false;
    }
  }

  Future<bool> setBiometricEnabled(bool enabled) async {
    final km = await _ensureKeyManager();
    if (!enabled) {
      await VaultSecurityChannel.clearBiometricKey();
      await km.disableBiometric();
      _keyConfig = await km.loadConfig();
      _notify();
      return true;
    }
    final activeKey = _masterKey;
    if (activeKey == null) return false;
    final copy = Uint8List.fromList(activeKey);
    try {
      final wrapped = await VaultSecurityChannel.enrollBiometricKey(copy);
      if (wrapped == null) return false;
      final ok = await km.saveBiometricBlob(
        ciphertext: wrapped.ciphertext,
        iv: wrapped.iv,
      );
      _keyConfig = await km.loadConfig();
      _notify();
      return ok;
    } finally {
      VaultCryptoHelper.zeroize(copy);
    }
  }

  // ---------------------------------------------------------------------------
  // Operasi Media Terenkripsi (Fail-Safe)
  // ---------------------------------------------------------------------------

  static String _safeBaseName(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isEmpty ? 'media' : cleaned;
  }

  static String _extensionOf(String name, {required bool isVideo}) {
    final dot = name.lastIndexOf('.');
    if (dot >= 0 && dot < name.length - 1) {
      final ext = name.substring(dot).toLowerCase();
      if (ext.length <= 8 && RegExp(r'^\.[a-z0-9]+$').hasMatch(ext)) {
        return ext;
      }
    }
    return isVideo ? '.mp4' : '.jpg';
  }

  /// Pindahkan [assets] ke Brankas secara *fail-safe*:
  /// 1. Enkripsi file asli ke `<app_support>/vault/<id>.glv`.
  /// 2. Enkripsi thumbnail kecil ke `<id>.thumb.glv`.
  /// 3. Catat ke `vault_items`.
  /// 4. **Baru** hapus file asli dari MediaStore; jika pengguna menolak
  ///    dialog sistem (`TrashResult.denied`), batalkan entri yang baru dibuat.
  Future<MoveToVaultResult> moveAssetsToVault(
    List<AssetEntity> assets, {
    required TrashStore trashStore,
    required void Function(int current, int total, double itemProgress)
    onProgress,
    required bool Function() isCancelled,
  }) async {
    final key = _masterKey;
    if (key == null) {
      return MoveToVaultResult(
        moved: 0,
        total: assets.length,
        error: 'Brankas terkunci',
      );
    }
    if (!RustBridge.instance.supportsVaultCrypto) {
      return MoveToVaultResult(
        moved: 0,
        total: assets.length,
        error: 'Mesin enkripsi Rust (ABI v4+) tidak tersedia',
      );
    }
    if (assets.isEmpty) {
      return const MoveToVaultResult(moved: 0, total: 0);
    }

    final vaultDir = await _ensureVaultDir();
    final tempDir = await _ensureTempDir();
    final db = await _db.database;

    final createdItems = <VaultItem>[];
    final succeededIds = <String>[];
    var aborted = false;

    for (var i = 0; i < assets.length; i++) {
      if (isCancelled()) {
        aborted = true;
        break;
      }
      final asset = assets[i];
      final isVideo = asset.type == AssetType.video;
      File? sourceFile;
      try {
        sourceFile = await asset.originFile ?? await asset.file;
      } catch (_) {
        sourceFile = null;
      }
      if (sourceFile == null || !await sourceFile.exists()) continue;

      final uniqueId =
          '${DateTime.now().microsecondsSinceEpoch}_${i}_${asset.id}';
      final encName = '$uniqueId.glv';
      final encPath = '${vaultDir.path}${Platform.pathSeparator}$encName';
      final thumbName = '$uniqueId.thumb.glv';
      final thumbEncPath =
          '${vaultDir.path}${Platform.pathSeparator}$thumbName';
      final rawThumbPath =
          '${tempDir.path}${Platform.pathSeparator}th_$uniqueId.jpg';

      final fileSize = await sourceFile.length();
      final jobId = RustBridge.instance.nextVaultJobId();
      _activeVaultJobId = jobId;
      final encStatus = await RustBridge.instance.vaultEncryptFile(
        jobId: jobId,
        inputPath: sourceFile.path,
        outputPath: encPath,
        key: key,
        onProgress: (p) => onProgress(i + 1, assets.length, p),
      );
      _activeVaultJobId = 0;

      if (encStatus != VaultCryptoStatus.ok || isCancelled()) {
        await _deleteFileQuietly(encPath);
        if (encStatus == VaultCryptoStatus.cancelled || isCancelled()) {
          aborted = true;
          break;
        }
        continue;
      }

      // Enkripsi thumbnail kecil agar grid Brankas cepat tanpa dekripsi video penuh.
      String? savedThumbName;
      try {
        final thumbBytes = await asset.thumbnailDataWithSize(
          const ThumbnailSize(360, 360),
          quality: 80,
        );
        if (thumbBytes != null && thumbBytes.isNotEmpty) {
          await File(rawThumbPath).writeAsBytes(thumbBytes, flush: true);
          final thumbJobId = RustBridge.instance.nextVaultJobId();
          final thumbStatus = await RustBridge.instance.vaultEncryptFile(
            jobId: thumbJobId,
            inputPath: rawThumbPath,
            outputPath: thumbEncPath,
            key: key,
            chunkSize: 64 * 1024,
          );
          if (thumbStatus == VaultCryptoStatus.ok) {
            savedThumbName = thumbName;
          } else {
            await _deleteFileQuietly(thumbEncPath);
          }
        }
      } catch (e) {
        debugPrint('[Vault] thumbnail gagal dibuat: $e');
        await _deleteFileQuietly(thumbEncPath);
      } finally {
        await _deleteFileQuietly(rawThumbPath);
      }

      final origTitle = _safeBaseName(
        asset.title ??
            (isVideo
                ? 'VID_${asset.createDateTime.millisecondsSinceEpoch}.mp4'
                : 'IMG_${asset.createDateTime.millisecondsSinceEpoch}.jpg'),
      );
      final item = VaultItem(
        id: uniqueId,
        originalFilename: origTitle,
        originalRelPath: asset.relativePath ?? '',
        mimeType: asset.mimeType,
        mediaType: isVideo ? VaultMediaType.video : VaultMediaType.image,
        width: asset.width,
        height: asset.height,
        durationMs: asset.duration * 1000,
        fileSize: fileSize,
        dateTakenMs: asset.createDateTime.millisecondsSinceEpoch,
        encFileName: encName,
        thumbEncName: savedThumbName,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await db.insert(
        'vault_items',
        item.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      createdItems.add(item);
      succeededIds.add(asset.id);
    }

    if (createdItems.isEmpty) {
      return MoveToVaultResult(
        moved: 0,
        total: assets.length,
        cancelled: aborted,
        error: aborted ? null : 'Tidak ada file yang berhasil dienkripsi',
      );
    }

    // Hapus file asli dari MediaStore setelah seluruh enkripsi sukses.
    final deleteResult = await trashStore.deletePermanently(succeededIds);
    if (deleteResult == TrashResult.denied) {
      // Rollback atomik agar tidak meninggalkan duplikat di Brankas.
      await _rollbackCreatedItems(db, vaultDir, createdItems);
      return MoveToVaultResult(
        moved: 0,
        total: assets.length,
        cancelled: true,
        error: 'Penghapusan file asli dibatalkan',
      );
    }
    if (!deleteResult.success) {
      await _rollbackCreatedItems(db, vaultDir, createdItems);
      return MoveToVaultResult(
        moved: 0,
        total: assets.length,
        error: 'Gagal menghapus file asli dari galeri publik',
      );
    }

    _items = [...createdItems.reversed, ..._items];
    _notify();
    return MoveToVaultResult(
      moved: createdItems.length,
      total: assets.length,
      cancelled: aborted,
    );
  }

  Future<void> _rollbackCreatedItems(
    Database db,
    Directory vaultDir,
    List<VaultItem> items,
  ) async {
    for (final item in items) {
      await _deleteFileQuietly(
        '${vaultDir.path}${Platform.pathSeparator}${item.encFileName}',
      );
      if (item.thumbEncName != null) {
        await _deleteFileQuietly(
          '${vaultDir.path}${Platform.pathSeparator}${item.thumbEncName}',
        );
      }
      await db.delete('vault_items', where: 'id = ?', whereArgs: [item.id]);
    }
  }

  /// Dekripsi thumbnail `.thumb.glv` ke memori LRU (maks 3 dekripsi paralel).
  Future<Uint8List?> loadThumbnailBytes(VaultItem item) {
    final cached = _decryptedThumbs.remove(item.id);
    if (cached != null) {
      _decryptedThumbs[item.id] = cached;
      return Future.value(cached);
    }
    final existing = _inFlightThumbs[item.id];
    if (existing != null) return existing;

    final thumbName = item.thumbEncName;
    final key = _masterKey;
    if (thumbName == null ||
        key == null ||
        !RustBridge.instance.supportsVaultCrypto) {
      return Future.value();
    }

    final future = () async {
      await _acquireThumbSlot();
      String? tmpPath;
      try {
        if (_masterKey == null) return null;
        final vaultDir = await _ensureVaultDir();
        final tempDir = await _ensureTempDir();
        final encPath = '${vaultDir.path}${Platform.pathSeparator}$thumbName';
        tmpPath = '${tempDir.path}${Platform.pathSeparator}dt_${item.id}.jpg';
        final jobId = RustBridge.instance.nextVaultJobId();
        final status = await RustBridge.instance.vaultDecryptFile(
          jobId: jobId,
          inputPath: encPath,
          outputPath: tmpPath,
          key: _masterKey!,
        );
        if (status != VaultCryptoStatus.ok || _masterKey == null) return null;
        final bytes = await File(tmpPath).readAsBytes();
        if (_masterKey == null) {
          VaultCryptoHelper.zeroize(bytes);
          return null;
        }
        _decryptedThumbs.remove(item.id);
        _decryptedThumbs[item.id] = bytes;
        while (_decryptedThumbs.length > _maxCachedThumbs) {
          final oldestKey = _decryptedThumbs.keys.first;
          VaultCryptoHelper.zeroize(_decryptedThumbs.remove(oldestKey));
        }
        return bytes;
      } catch (_) {
        return null;
      } finally {
        if (tmpPath != null) await _deleteFileQuietly(tmpPath);
        _inFlightThumbs.remove(item.id);
        _releaseThumbSlot();
      }
    }();

    _inFlightThumbs[item.id] = future;
    return future;
  }

  Future<void> _acquireThumbSlot() async {
    if (_activeThumbDecrypts < _maxConcurrentThumbDecrypt) {
      _activeThumbDecrypts++;
      return;
    }
    final waiter = Completer<void>();
    _thumbWaiters.add(waiter);
    await waiter.future;
    _activeThumbDecrypts++;
  }

  void _releaseThumbSlot() {
    _activeThumbDecrypts--;
    if (_thumbWaiters.isNotEmpty) {
      _thumbWaiters.removeFirst().complete();
    }
  }

  /// Dekripsi item ke `<cache>/vault_tmp/` untuk preview foto/pemutaran video.
  Future<String?> decryptItemToTempFile(
    VaultItem item, {
    required int jobId,
    ValueChanged<double>? onProgress,
  }) async {
    final key = _masterKey;
    if (key == null || !RustBridge.instance.supportsVaultCrypto) return null;
    final vaultDir = await _ensureVaultDir();
    final tempDir = await _ensureTempDir();
    final ext = _extensionOf(item.originalFilename, isVideo: item.isVideo);
    final encPath =
        '${vaultDir.path}${Platform.pathSeparator}${item.encFileName}';
    final outPath =
        '${tempDir.path}${Platform.pathSeparator}view_${item.id}$ext';
    _activeVaultJobId = jobId;
    final status = await RustBridge.instance.vaultDecryptFile(
      jobId: jobId,
      inputPath: encPath,
      outputPath: outPath,
      key: key,
      onProgress: onProgress,
    );
    _activeVaultJobId = 0;
    if (status == VaultCryptoStatus.ok && await File(outPath).exists()) {
      return outPath;
    }
    await _deleteFileQuietly(outPath);
    return null;
  }

  /// Normalisasi dan validasi `relativePath` tujuan restore sesuai aturan
  /// Android 10+ Scoped Storage (`DCIM/` atau `Movies/` untuk video;
  /// `DCIM/` atau `Pictures/` untuk gambar). Bila kosong atau tidak diizinkan,
  /// jatuhkan ke folder aman (`Movies/Galliera/` atau `DCIM/Galliera/`).
  @visibleForTesting
  static String resolveRestoreRelativePath({
    required String originalRelPath,
    required bool isVideo,
  }) {
    final fallbackDir = isVideo ? 'Movies/Galliera/' : 'DCIM/Galliera/';
    final trimmed = originalRelPath.trim().replaceAll(RegExp(r'^/+'), '');
    if (trimmed.isEmpty) return fallbackDir;
    final normalized = trimmed.endsWith('/') ? trimmed : '$trimmed/';
    final allowed = isVideo
        ? MediaSaver.isVideoSavePath(normalized)
        : MediaSaver.isImageSavePath(normalized);
    return allowed ? normalized : fallbackDir;
  }

  Future<AssetEntity?> _saveRestoredMedia(
    String tmpPath,
    String title,
    bool isVideo,
    String? relativePath,
  ) async {
    try {
      final saved = isVideo
          ? await PhotoManager.editor.saveVideo(
              File(tmpPath),
              title: title,
              relativePath: relativePath,
            )
          : await PhotoManager.editor.saveImageWithPath(
              tmpPath,
              title: title,
              relativePath: relativePath,
            );
      return saved.id.isNotEmpty ? saved : null;
    } catch (e) {
      debugPrint(
        '[Vault] simpan restore ke "${relativePath ?? '<default>'}" gagal: $e',
      );
      return null;
    }
  }

  /// Keluarkan [item] dari Brankas kembali ke MediaStore publik (`DCIM/Galliera/`
  /// atau path asal). Hanya menghapus `.glv` & baris DB setelah simpan sukses.
  Future<bool> restoreFromVault(
    VaultItem item, {
    int? jobId,
    ValueChanged<double>? onProgress,
  }) async {
    final key = _masterKey;
    if (key == null || !RustBridge.instance.supportsVaultCrypto) return false;
    final vaultDir = await _ensureVaultDir();
    final tempDir = await _ensureTempDir();
    final safeName = _safeBaseName(item.originalFilename);
    final encPath =
        '${vaultDir.path}${Platform.pathSeparator}${item.encFileName}';
    final tmpPath =
        '${tempDir.path}${Platform.pathSeparator}restore_${item.id}_$safeName';

    final useJobId = jobId ?? RustBridge.instance.nextVaultJobId();
    _activeVaultJobId = useJobId;
    try {
      final status = await RustBridge.instance.vaultDecryptFile(
        jobId: useJobId,
        inputPath: encPath,
        outputPath: tmpPath,
        key: key,
        onProgress: onProgress,
      );
      if (status != VaultCryptoStatus.ok) return false;

      final fallbackDir = item.isVideo ? 'Movies/Galliera/' : 'DCIM/Galliera/';
      final targetRelPath = resolveRestoreRelativePath(
        originalRelPath: item.originalRelPath,
        isVideo: item.isVideo,
      );

      // Fallback 3 lapis agar restore dari folder album yang kosong/dihapus
      // atau ditolak OEM ROM/Scoped Storage tetap berhasil.
      var saved = await _saveRestoredMedia(
        tmpPath,
        safeName,
        item.isVideo,
        targetRelPath,
      );
      if (saved == null && targetRelPath != fallbackDir) {
        saved = await _saveRestoredMedia(
          tmpPath,
          safeName,
          item.isVideo,
          fallbackDir,
        );
      }
      saved ??= await _saveRestoredMedia(tmpPath, safeName, item.isVideo, null);
      if (saved == null) return false;

      await deleteFromVaultPermanently([item]);
      return true;
    } catch (e) {
      debugPrint('[Vault] keluarkan dari Brankas gagal: $e');
      return false;
    } finally {
      _activeVaultJobId = 0;
      await _deleteFileQuietly(tmpPath);
    }
  }

  /// Hapus permanen item dari Brankas (file `.glv`, `.thumb.glv`, cache RAM,
  /// dan baris `vault_items`).
  Future<void> deleteFromVaultPermanently(List<VaultItem> targets) async {
    if (targets.isEmpty) return;
    final vaultDir = await _ensureVaultDir();
    final db = await _db.database;
    final removedIds = <String>{};

    for (final item in targets) {
      await _deleteFileQuietly(
        '${vaultDir.path}${Platform.pathSeparator}${item.encFileName}',
      );
      if (item.thumbEncName != null) {
        await _deleteFileQuietly(
          '${vaultDir.path}${Platform.pathSeparator}${item.thumbEncName}',
        );
      }
      VaultCryptoHelper.zeroize(_decryptedThumbs.remove(item.id));
      await db.delete('vault_items', where: 'id = ?', whereArgs: [item.id]);
      removedIds.add(item.id);
    }

    _items = _items
        .where((it) => !removedIds.contains(it.id))
        .toList(growable: false);
    _notify();
  }

  @visibleForTesting
  Future<void> insertItemForTest(VaultItem item) async {
    final db = await _db.database;
    await db.insert(
      'vault_items',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _items = [item, ..._items];
    _notify();
  }

  static Future<void> _deleteFileQuietly(String path) async {
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    VaultCryptoHelper.zeroize(_masterKey);
    _masterKey = null;
    for (final bytes in _decryptedThumbs.values) {
      VaultCryptoHelper.zeroize(bytes);
    }
    _decryptedThumbs.clear();
    super.dispose();
  }
}
