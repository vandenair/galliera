import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

/// Rasio aspek Picture-in-Picture aman Android (`100/239` .. `239/100`).
@immutable
class PipAspectRatio {
  const PipAspectRatio({required this.numerator, required this.denominator});

  final int numerator;
  final int denominator;

  double get value => numerator / denominator;

  @override
  bool operator ==(Object other) =>
      other is PipAspectRatio &&
      other.numerator == numerator &&
      other.denominator == denominator;

  @override
  int get hashCode => Object.hash(numerator, denominator);

  @override
  String toString() => 'PipAspectRatio($numerator/$denominator)';
}

/// Clamp rasio aspek video ke rentang yang diizinkan `PictureInPictureParams`
/// Android (`1:2.39` .. `2.39:1`). Dimensi `<= 0` fallback ke `16:9`.
PipAspectRatio clampPipAspectRatio(int width, int height) {
  if (width <= 0 || height <= 0) {
    return const PipAspectRatio(numerator: 16, denominator: 9);
  }
  final raw = width / height;
  const minRatio = 100.0 / 239.0;
  const maxRatio = 239.0 / 100.0;
  final clamped = raw.clamp(minRatio, maxRatio);
  final num = (clamped * 1000.0).round().clamp(419, 2390);
  return PipAspectRatio(numerator: num, denominator: 1000);
}

/// Guard kebijakan **Background Play** & **PiP** agar selalu mematuhi
/// **R6a-core** (auto-pause saat mati) dan **F10a-lib** (Private Vault dilarang
/// bocor ke notifikasi media, background audio, maupun PiP).
abstract final class BackgroundPlaybackPolicy {
  static bool canEnableBackgroundPlay({required bool isPrivateVault}) =>
      !isPrivateVault;

  static bool canEnterPip({
    required bool isPrivateVault,
    required bool pipSupported,
  }) => !isPrivateVault && pipSupported;

  /// True bila `mpv` wajib dijeda saat aplikasi masuk background (`paused` /
  /// `inactive`).
  static bool shouldPauseOnAppBackground({
    required bool backgroundPlayEnabled,
    required bool isPrivateVault,
    required bool inPipMode,
  }) {
    if (isPrivateVault) return true;
    return !backgroundPlayEnabled && !inPipMode;
  }

  /// True bila jalur video `mpv` sebaiknya dimatikan (`vid=no`) untuk hemat
  /// daya saat memutar audio di background.
  static bool shouldDisableVideoTrackInBackground({
    required bool backgroundPlayEnabled,
    required bool isPrivateVault,
    required bool inPipMode,
  }) => backgroundPlayEnabled && !isPrivateVault && !inPipMode;
}

/// Event dari notifikasi media / `MediaSession` Android (`galliera/media_playback/events`).
sealed class MediaPlaybackEvent {
  const MediaPlaybackEvent();

  static MediaPlaybackEvent? fromMap(Map<Object?, Object?> map) {
    final type = map['type'] as String?;
    return switch (type) {
      'play' => const MediaPlayEvent(),
      'pause' => MediaPauseEvent(reason: map['reason'] as String?),
      'toggle_play_pause' => const MediaTogglePlayPauseEvent(),
      'seek_by' => MediaSeekByEvent((map['deltaMs'] as num?)?.toInt() ?? 0),
      'seek_to' => MediaSeekToEvent(
        ((map['positionMs'] as num?)?.toInt() ?? 0).clamp(0, 1 << 40),
      ),
      'skip_next' => const MediaSkipNextEvent(),
      'skip_previous' => const MediaSkipPreviousEvent(),
      'stop' => const MediaStopEvent(),
      _ => null,
    };
  }
}

final class MediaPlayEvent extends MediaPlaybackEvent {
  const MediaPlayEvent();
}

final class MediaPauseEvent extends MediaPlaybackEvent {
  const MediaPauseEvent({this.reason});
  final String? reason;
}

final class MediaTogglePlayPauseEvent extends MediaPlaybackEvent {
  const MediaTogglePlayPauseEvent();
}

final class MediaSeekByEvent extends MediaPlaybackEvent {
  const MediaSeekByEvent(this.deltaMs);
  final int deltaMs;
}

final class MediaSeekToEvent extends MediaPlaybackEvent {
  const MediaSeekToEvent(this.positionMs);
  final int positionMs;
}

final class MediaSkipNextEvent extends MediaPlaybackEvent {
  const MediaSkipNextEvent();
}

final class MediaSkipPreviousEvent extends MediaPlaybackEvent {
  const MediaSkipPreviousEvent();
}

final class MediaStopEvent extends MediaPlaybackEvent {
  const MediaStopEvent();
}

/// Event perubahan status & tombol aksi PiP (`galliera/pip/events`).
sealed class PipEvent {
  const PipEvent();

  static PipEvent? fromMap(Map<Object?, Object?> map) {
    final type = map['type'] as String?;
    return switch (type) {
      'pip_changed' => PipModeChangedEvent(map['inPip'] == true),
      'toggle_play_pause' => const PipTogglePlayPauseEvent(),
      _ => null,
    };
  }
}

final class PipModeChangedEvent extends PipEvent {
  const PipModeChangedEvent(this.inPip);
  final bool inPip;
}

final class PipTogglePlayPauseEvent extends PipEvent {
  const PipTogglePlayPauseEvent();
}

/// Bridge Dart ke channel native **`F11c-core`**:
/// - `galliera/media_playback` (+ `/events`)
/// - `galliera/pip` (+ `/events`)
/// - `galliera/ctd`
///
/// Aman dipanggil di host non-Android (fallback `false` / no-op tanpa exception).
class MediaPlaybackBridge {
  MediaPlaybackBridge._();

  static final MediaPlaybackBridge instance = MediaPlaybackBridge._();

  static const _mediaChannel = MethodChannel('galliera/media_playback');
  static const _mediaEvents = EventChannel('galliera/media_playback/events');
  static const _pipChannel = MethodChannel('galliera/pip');
  static const _pipEvents = EventChannel('galliera/pip/events');
  static const _ctdChannel = MethodChannel('galliera/ctd');

  Stream<MediaPlaybackEvent>? _playbackEventStream;
  Stream<PipEvent>? _pipEventStream;

  /// Stream event kontrol dari notifikasi media / `MediaSession`.
  Stream<MediaPlaybackEvent> get playbackEvents {
    if (!Platform.isAndroid) return const Stream.empty();
    return _playbackEventStream ??= _mediaEvents
        .receiveBroadcastStream()
        .where((e) => e is Map)
        .map((e) => MediaPlaybackEvent.fromMap(e as Map<Object?, Object?>))
        .where((e) => e != null)
        .cast<MediaPlaybackEvent>();
  }

  /// Stream event perubahan mode & aksi PiP.
  Stream<PipEvent> get pipEvents {
    if (!Platform.isAndroid) return const Stream.empty();
    return _pipEventStream ??= _pipEvents
        .receiveBroadcastStream()
        .where((e) => e is Map)
        .map((e) => PipEvent.fromMap(e as Map<Object?, Object?>))
        .where((e) => e != null)
        .cast<PipEvent>();
  }

  Future<bool> hasNotificationPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _mediaChannel.invokeMethod<bool>(
            'hasNotificationPermission',
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestNotificationPermission() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _mediaChannel.invokeMethod<bool>(
            'requestNotificationPermission',
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Mulai atau perbarui notifikasi media foreground.
  ///
  /// Menolak tegas media **Private Vault (`F10a-lib`)**: memanggil
  /// [stopBackgroundNotification] dan mengembalikan `false`.
  Future<bool> startOrUpdateBackgroundNotification({
    required bool isPrivateVault,
    required String title,
    required Duration duration,
    required Duration position,
    required bool isPlaying,
    bool canSkipPrev = false,
    bool canSkipNext = false,
    String? thumbPath,
  }) async {
    if (!BackgroundPlaybackPolicy.canEnableBackgroundPlay(
      isPrivateVault: isPrivateVault,
    )) {
      await stopBackgroundNotification();
      return false;
    }
    if (!Platform.isAndroid) return false;
    try {
      return await _mediaChannel.invokeMethod<bool>('startOrUpdate', {
            'title': title,
            'durationMs': duration.inMilliseconds.clamp(0, 1 << 40),
            'positionMs': position.inMilliseconds.clamp(0, 1 << 40),
            'isPlaying': isPlaying,
            'canSkipPrev': canSkipPrev,
            'canSkipNext': canSkipNext,
            'thumbPath': thumbPath,
          }) ??
          false;
    } catch (e) {
      debugPrint('[MediaPlaybackBridge] startOrUpdate gagal: $e');
      return false;
    }
  }

  Future<void> stopBackgroundNotification() async {
    if (!Platform.isAndroid) return;
    try {
      await _mediaChannel.invokeMethod<void>('stop');
    } catch (e) {
      debugPrint('[MediaPlaybackBridge] stop gagal: $e');
    }
  }

  /// Cek dukungan Picture-in-Picture perangkat (Android 8.0+ / API 26+).
  Future<bool> isPipSupported() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _pipChannel.invokeMethod<bool>('isPipSupported') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Masuk ke mode Picture-in-Picture dengan rasio aspek ter-clamp aman.
  /// Menolak tegas media **Private Vault (`F10a-lib`)**.
  Future<bool> enterPip({
    required bool isPrivateVault,
    required int aspectWidth,
    required int aspectHeight,
    required bool isPlaying,
    Rect? sourceRect,
  }) async {
    if (isPrivateVault || !Platform.isAndroid) return false;
    final ratio = clampPipAspectRatio(aspectWidth, aspectHeight);
    try {
      return await _pipChannel.invokeMethod<bool>('enterPip', {
            'aspectWidth': ratio.numerator,
            'aspectHeight': ratio.denominator,
            'isPlaying': isPlaying,
            if (sourceRect != null && !sourceRect.isEmpty)
              'sourceRect': {
                'left': sourceRect.left.round(),
                'top': sourceRect.top.round(),
                'right': sourceRect.right.round(),
                'bottom': sourceRect.bottom.round(),
              },
          }) ??
          false;
    } catch (e) {
      debugPrint('[MediaPlaybackBridge] enterPip gagal: $e');
      return false;
    }
  }

  /// Aktifkan/nonaktifkan **Auto System PiP** saat pengguna keluar ke Home
  /// (`setAutoEnterEnabled` di Android 12+ & `onUserLeaveHint` di Android 8–11).
  /// Menolak tegas media **Private Vault (`F10a-lib`)**.
  Future<bool> setPipAutoEnter({
    required bool isPrivateVault,
    required bool enabled,
    int aspectWidth = 16,
    int aspectHeight = 9,
    bool isPlaying = true,
    Rect? sourceRect,
  }) async {
    final safeEnabled = isPrivateVault ? false : enabled;
    if (!Platform.isAndroid) return false;
    final ratio = clampPipAspectRatio(aspectWidth, aspectHeight);
    try {
      return await _pipChannel.invokeMethod<bool>('setAutoEnter', {
            'enabled': safeEnabled,
            'aspectWidth': ratio.numerator,
            'aspectHeight': ratio.denominator,
            'isPlaying': isPlaying,
            if (safeEnabled && sourceRect != null && !sourceRect.isEmpty)
              'sourceRect': {
                'left': sourceRect.left.round(),
                'top': sourceRect.top.round(),
                'right': sourceRect.right.round(),
                'bottom': sourceRect.bottom.round(),
              },
          }) ??
          false;
    } catch (e) {
      debugPrint('[MediaPlaybackBridge] setPipAutoEnter gagal: $e');
      return false;
    }
  }

  /// Perbarui tombol Play/Pause di jendela PiP yang sedang terbuka.
  Future<bool> updatePipActions({
    required bool isPrivateVault,
    required bool isPlaying,
    Rect? sourceRect,
  }) async {
    if (isPrivateVault || !Platform.isAndroid) return false;
    try {
      return await _pipChannel.invokeMethod<bool>('updatePipActions', {
            'isPlaying': isPlaying,
            if (sourceRect != null && !sourceRect.isEmpty)
              'sourceRect': {
                'left': sourceRect.left.round(),
                'top': sourceRect.top.round(),
                'right': sourceRect.right.round(),
                'bottom': sourceRect.bottom.round(),
              },
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Buka pemilih output audio sistem (Media Output Switcher / Bluetooth).
  Future<bool> openAudioOutputSwitcher() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _ctdChannel.invokeMethod<bool>('openAudioOutputSwitcher') ??
          false;
    } catch (e) {
      debugPrint('[MediaPlaybackBridge] openAudioOutputSwitcher gagal: $e');
      return false;
    }
  }

  /// Buka pengaturan Wireless Display / Cast sistem secara *fail-safe*.
  Future<bool> openCastSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _ctdChannel.invokeMethod<bool>('openCastSettings') ?? false;
    } catch (e) {
      debugPrint('[MediaPlaybackBridge] openCastSettings gagal: $e');
      return false;
    }
  }

  /// Nonaktifkan (`vid=no`) atau pulihkan (`vid=auto`) jalur video `mpv` agar
  /// *Background Play* hemat daya tanpa mengganggu decoder hardware.
  Future<void> setVideoTrackEnabled(
    Player player, {
    required bool enabled,
  }) async {
    final platform = player.platform;
    if (platform is! NativePlayer) return;
    try {
      await platform.setProperty('vid', enabled ? 'auto' : 'no');
    } catch (e) {
      debugPrint('[MediaPlaybackBridge] setProperty vid gagal: $e');
    }
  }
}
