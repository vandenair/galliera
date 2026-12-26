import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:photo_manager/photo_manager.dart';

import '../data/favorites_store.dart';
import '../data/media_playback_bridge.dart';
import '../data/watch_progress_store.dart';

/// Ukuran kartu **In-App Floating Mini-Player** berdasarkan rasio aspek video.
/// Fallback ke `16:9` bila [videoSize] belum terbaca.
Size computeMiniPlayerSize(
  Size videoSize, {
  double maxWidth = 216.0,
  double maxHeight = 168.0,
}) {
  const minAspect = 0.56;
  const maxAspect = 2.2;
  final rawAspect = (videoSize.width > 0 && videoSize.height > 0)
      ? videoSize.width / videoSize.height
      : (16.0 / 9.0);
  final aspect = rawAspect.clamp(minAspect, maxAspect);

  double width;
  double height;
  if (aspect >= 1.0) {
    width = maxWidth;
    height = width / aspect;
    if (height > maxHeight) {
      height = maxHeight;
      width = height * aspect;
    }
  } else {
    height = maxHeight;
    width = height * aspect;
    if (width > maxWidth) {
      width = maxWidth;
      height = width / aspect;
    }
  }
  return Size(width, height);
}

/// Membatasi posisi kartu mini-player agar selalu berada di dalam batas aman layar.
Offset clampMiniPlayerOffset(
  Offset raw, {
  required Size viewport,
  required Size cardSize,
  required EdgeInsets safePadding,
  double margin = 12.0,
}) {
  final minX = safePadding.left + margin;
  final maxX = viewport.width - safePadding.right - cardSize.width - margin;
  final minY = safePadding.top + margin;
  final maxY = viewport.height - safePadding.bottom - cardSize.height - margin;

  final clampedX = maxX < minX ? minX : raw.dx.clamp(minX, maxX);
  final clampedY = maxY < minY ? minY : raw.dy.clamp(minY, maxY);
  return Offset(clampedX, clampedY);
}

/// Menempelkan (*snap*) kartu mini-player ke tepi kiri atau kanan terdekat
/// setelah pengguna selesai menyeretnya.
Offset snapMiniPlayerOffset(
  Offset raw, {
  required Size viewport,
  required Size cardSize,
  required EdgeInsets safePadding,
  double margin = 12.0,
}) {
  final clamped = clampMiniPlayerOffset(
    raw,
    viewport: viewport,
    cardSize: cardSize,
    safePadding: safePadding,
    margin: margin,
  );
  final minX = safePadding.left + margin;
  final maxX = viewport.width - safePadding.right - cardSize.width - margin;
  final midX = viewport.width / 2.0;
  final targetX = (clamped.dx + cardSize.width / 2.0) < midX
      ? minX
      : (maxX < minX ? minX : maxX);
  return Offset(targetX, clamped.dy);
}

/// Objek serah-terima (*handoff*) `Player` aktif antara `MediaViewerPage` dan
/// `MiniPlayerController` tanpa menutup atau memuat ulang file video.
class MiniPlayerHandoff {
  const MiniPlayerHandoff({
    required this.assetId,
    required this.player,
    required this.controller,
    required this.videoPath,
    required this.videoSize,
  });

  final String assetId;
  final Player player;
  final VideoController controller;
  final String videoPath;
  final Size videoSize;
}

/// Data sesi video yang sedang diputar di **In-App Floating Mini-Player**.
class MiniPlayerSession {
  const MiniPlayerSession({
    required this.player,
    required this.controller,
    required this.asset,
    required this.assets,
    required this.index,
    required this.favorites,
    required this.fromAlbum,
    required this.albumKey,
    required this.onLoadMore,
    required this.videoPath,
    required this.videoSize,
    required this.backgroundPlayEnabled,
  });

  final Player player;
  final VideoController controller;
  final AssetEntity asset;
  final List<AssetEntity> assets;
  final int index;
  final FavoritesStore favorites;
  final bool fromAlbum;
  final String? albumKey;
  final Future<List<AssetEntity>?> Function()? onLoadMore;
  final String videoPath;
  final Size videoSize;
  final bool backgroundPlayEnabled;
}

/// Pengelola **In-App Floating Mini-Player** + **Auto System PiP** (`F11c-gvf`).
///
/// Menjaga `Player` tetap hidup di level root `GallieraApp` sehingga pengguna
/// bisa kembali ke tab **Gambar**, **Album**, isi Album, atau **Jelajah**
/// sambil tetap menonton, dan otomatis beralih ke **Android System PiP** saat
/// keluar ke Home.
class MiniPlayerController extends ChangeNotifier {
  MiniPlayerController({WatchProgressStore? watchProgress})
    : _watchProgress = watchProgress;

  final WatchProgressStore? _watchProgress;

  MiniPlayerSession? _session;
  MiniPlayerSession? get session => _session;
  bool get isActive => _session != null;

  /// True saat jendela Android System PiP sedang aktif (overlay merender video
  /// bersih layar penuh tanpa UI galeri).
  final ValueNotifier<bool> inSystemPip = ValueNotifier<bool>(false);

  /// Status play/pause terkini untuk tombol overlay & aksi PiP.
  final ValueNotifier<bool> isPlaying = ValueNotifier<bool>(false);

  StreamSubscription<bool>? _playingSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<PipEvent>? _pipEventSub;
  StreamSubscription<MediaPlaybackEvent>? _playbackEventSub;

  bool _videoTrackDisabledForBg = false;
  bool _bgNotificationActive = false;
  bool _pausedByBackgroundRace = false;
  DateTime? _lastProgressSavedAt;
  DateTime? _lastNotifSyncAt;
  Rect? _lastSourceRect;

  /// Mulai sesi mini-player baru. Menolak tegas media **Private Vault**.
  void start(MiniPlayerSession next, {bool isPrivateVault = false}) {
    if (isPrivateVault) {
      unawaited(next.player.dispose());
      return;
    }
    if (_session != null) {
      close();
    }
    _session = next;
    isPlaying.value = next.player.state.playing;
    inSystemPip.value = false;
    _videoTrackDisabledForBg = false;
    _bgNotificationActive = false;
    _pausedByBackgroundRace = false;
    _lastProgressSavedAt = null;
    _lastNotifSyncAt = null;
    _lastSourceRect = null;

    _playingSub = next.player.stream.playing.listen((playing) {
      isPlaying.value = playing;
      if (!playing) _saveProgress(force: true);
      if (inSystemPip.value) {
        unawaited(
          MediaPlaybackBridge.instance.updatePipActions(
            isPrivateVault: false,
            isPlaying: playing,
            sourceRect: _lastSourceRect,
          ),
        );
      } else {
        unawaited(_armAutoPip(enabled: playing));
      }
      if (_bgNotificationActive) {
        unawaited(_syncBackgroundNotification(isPlaying: playing));
      }
    });

    _positionSub = next.player.stream.position.listen((_) {
      _saveProgress();
      if (_bgNotificationActive &&
          (_lastNotifSyncAt == null ||
              DateTime.now().difference(_lastNotifSyncAt!) >=
                  const Duration(seconds: 1))) {
        unawaited(_syncBackgroundNotification(isPlaying: isPlaying.value));
      }
    });

    _completedSub = next.player.stream.completed.listen((done) {
      if (!done) return;
      _watchProgress?.clear(next.asset.id);
      if (_bgNotificationActive) {
        unawaited(_syncBackgroundNotification(isPlaying: false));
      }
      unawaited(_armAutoPip(enabled: false));
    });

    _pipEventSub = MediaPlaybackBridge.instance.pipEvents.listen(
      _handlePipEvent,
    );
    _playbackEventSub = MediaPlaybackBridge.instance.playbackEvents.listen(
      _handleMediaPlaybackEvent,
    );

    unawaited(_armAutoPip(enabled: next.player.state.playing));
    notifyListeners();
  }

  /// Perbarui koordinat piksel fisik kartu mini-player agar transisi PiP
  /// Android 12+ (`sourceRectHint`) mengecil mulus tanpa jeda.
  void updateSourceRect(Rect? physicalRect) {
    final s = _session;
    if (s == null || physicalRect == null || physicalRect.isEmpty) return;
    final prev = _lastSourceRect;
    if (prev != null &&
        (prev.left - physicalRect.left).abs() < 2 &&
        (prev.top - physicalRect.top).abs() < 2 &&
        (prev.width - physicalRect.width).abs() < 2 &&
        (prev.height - physicalRect.height).abs() < 2) {
      return;
    }
    _lastSourceRect = physicalRect;
    if (!inSystemPip.value) {
      unawaited(_armAutoPip(enabled: s.player.state.playing));
    }
  }

  /// Lepas kepemilikan `Player` untuk diperbesar kembali ke `MediaViewerPage`
  /// **tanpa** memanggil `player.dispose()` atau mengulang video.
  MiniPlayerHandoff? takeForExpand() {
    final s = _session;
    if (s == null) return null;
    _saveProgress(force: true);
    _cancelSubscriptions();
    _restoreVideoAndStopNotification(s.player);
    unawaited(
      MediaPlaybackBridge.instance.setPipAutoEnter(
        isPrivateVault: false,
        enabled: false,
      ),
    );
    final handoff = MiniPlayerHandoff(
      assetId: s.asset.id,
      player: s.player,
      controller: s.controller,
      videoPath: s.videoPath,
      videoSize: s.videoSize,
    );
    _session = null;
    inSystemPip.value = false;
    _pausedByBackgroundRace = false;
    _lastSourceRect = null;
    notifyListeners();
    return handoff;
  }

  /// Tutup mini-player dan buang `Player`.
  void close() {
    final s = _session;
    if (s == null) return;
    _saveProgress(force: true);
    _cancelSubscriptions();
    _restoreVideoAndStopNotification(s.player);
    unawaited(
      MediaPlaybackBridge.instance.setPipAutoEnter(
        isPrivateVault: false,
        enabled: false,
      ),
    );
    _session = null;
    inSystemPip.value = false;
    _pausedByBackgroundRace = false;
    _lastSourceRect = null;
    unawaited(s.player.dispose());
    notifyListeners();
  }

  void togglePlayPause() {
    final s = _session;
    if (s == null) return;
    _pausedByBackgroundRace = false;
    unawaited(s.player.playOrPause());
  }

  void handleAppLifecycleState(AppLifecycleState state) {
    final s = _session;
    if (s == null) return;
    switch (state) {
      case AppLifecycleState.resumed:
        _pausedByBackgroundRace = false;
        _restoreVideoAndStopNotification(s.player);
        unawaited(_armAutoPip(enabled: s.player.state.playing));
      case AppLifecycleState.inactive:
        // Jangan pause di `inactive` saat mini-player aktif agar transisi
        // Auto-PiP (`onUserLeaveHint` / `setAutoEnterEnabled`) tidak membeku.
        _saveProgress(force: true);
      case AppLifecycleState.paused || AppLifecycleState.hidden:
        _saveProgress(force: true);
        if (inSystemPip.value) return;
        if (s.backgroundPlayEnabled && s.player.state.playing) {
          _videoTrackDisabledForBg = true;
          _bgNotificationActive = true;
          unawaited(
            MediaPlaybackBridge.instance.setVideoTrackEnabled(
              s.player,
              enabled: false,
            ),
          );
          unawaited(_syncBackgroundNotification(isPlaying: true));
        } else if (s.player.state.playing) {
          _pausedByBackgroundRace = true;
          unawaited(s.player.pause());
        }
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _armAutoPip({required bool enabled}) async {
    final s = _session;
    if (s == null) return;
    final w = s.videoSize.width > 0
        ? s.videoSize.width.round()
        : (s.player.state.width ?? 16);
    final h = s.videoSize.height > 0
        ? s.videoSize.height.round()
        : (s.player.state.height ?? 9);
    await MediaPlaybackBridge.instance.setPipAutoEnter(
      isPrivateVault: false,
      enabled: enabled,
      aspectWidth: w,
      aspectHeight: h,
      isPlaying: s.player.state.playing,
      sourceRect: _lastSourceRect,
    );
  }

  void _handlePipEvent(PipEvent event) {
    final s = _session;
    if (s == null) return;
    switch (event) {
      case PipModeChangedEvent(:final inPip):
        inSystemPip.value = inPip;
        if (inPip) {
          if (_videoTrackDisabledForBg) {
            _videoTrackDisabledForBg = false;
            unawaited(
              MediaPlaybackBridge.instance.setVideoTrackEnabled(
                s.player,
                enabled: true,
              ),
            );
          }
          if (_pausedByBackgroundRace) {
            _pausedByBackgroundRace = false;
            unawaited(s.player.play());
          }
          unawaited(
            MediaPlaybackBridge.instance.updatePipActions(
              isPrivateVault: false,
              isPlaying: s.player.state.playing,
              sourceRect: _lastSourceRect,
            ),
          );
        } else {
          unawaited(_armAutoPip(enabled: s.player.state.playing));
        }
      case PipTogglePlayPauseEvent():
        togglePlayPause();
    }
  }

  void _handleMediaPlaybackEvent(MediaPlaybackEvent event) {
    final s = _session;
    if (s == null) return;
    switch (event) {
      case MediaPlayEvent():
        _pausedByBackgroundRace = false;
        unawaited(s.player.play());
        if (_bgNotificationActive) {
          unawaited(_syncBackgroundNotification(isPlaying: true));
        }
      case MediaPauseEvent():
        unawaited(s.player.pause());
        if (_bgNotificationActive) {
          unawaited(_syncBackgroundNotification(isPlaying: false));
        }
      case MediaTogglePlayPauseEvent():
        togglePlayPause();
      case MediaSeekByEvent(:final deltaMs):
        final dur = s.player.state.duration;
        var target = s.player.state.position + Duration(milliseconds: deltaMs);
        if (target < Duration.zero) target = Duration.zero;
        if (dur > Duration.zero && target > dur) target = dur;
        unawaited(s.player.seek(target));
        if (_bgNotificationActive) {
          unawaited(_syncBackgroundNotification(isPlaying: isPlaying.value));
        }
      case MediaSeekToEvent(:final positionMs):
        final dur = s.player.state.duration;
        var target = Duration(milliseconds: positionMs);
        if (target < Duration.zero) target = Duration.zero;
        if (dur > Duration.zero && target > dur) target = dur;
        unawaited(s.player.seek(target));
        if (_bgNotificationActive) {
          unawaited(_syncBackgroundNotification(isPlaying: isPlaying.value));
        }
      case MediaSkipNextEvent() || MediaSkipPreviousEvent():
        break;
      case MediaStopEvent():
        close();
    }
  }

  Future<void> _syncBackgroundNotification({required bool isPlaying}) async {
    final s = _session;
    if (s == null) return;
    _lastNotifSyncAt = DateTime.now();
    final duration = s.player.state.duration > Duration.zero
        ? s.player.state.duration
        : Duration(seconds: s.asset.duration);
    await MediaPlaybackBridge.instance.startOrUpdateBackgroundNotification(
      isPrivateVault: false,
      title: s.asset.title ?? 'Video',
      duration: duration,
      position: s.player.state.position,
      isPlaying: isPlaying,
    );
  }

  void _restoreVideoAndStopNotification(Player player) {
    if (_videoTrackDisabledForBg) {
      _videoTrackDisabledForBg = false;
      unawaited(
        MediaPlaybackBridge.instance.setVideoTrackEnabled(
          player,
          enabled: true,
        ),
      );
    }
    if (_bgNotificationActive) {
      _bgNotificationActive = false;
      unawaited(MediaPlaybackBridge.instance.stopBackgroundNotification());
    }
  }

  void _saveProgress({bool force = false}) {
    final s = _session;
    final store = _watchProgress;
    if (s == null || store == null) return;
    final duration = s.player.state.duration;
    if (duration.inMilliseconds < WatchProgress.minDurationMs) return;
    final now = DateTime.now();
    if (!force &&
        _lastProgressSavedAt != null &&
        now.difference(_lastProgressSavedAt!) < const Duration(seconds: 5)) {
      return;
    }
    _lastProgressSavedAt = now;
    store.record(
      s.asset.id,
      s.player.state.position.inMilliseconds,
      duration.inMilliseconds,
    );
  }

  void _cancelSubscriptions() {
    unawaited(_playingSub?.cancel());
    unawaited(_positionSub?.cancel());
    unawaited(_completedSub?.cancel());
    unawaited(_pipEventSub?.cancel());
    unawaited(_playbackEventSub?.cancel());
    _playingSub = null;
    _positionSub = null;
    _completedSub = null;
    _pipEventSub = null;
    _playbackEventSub = null;
  }

  @override
  void dispose() {
    close();
    inSystemPip.dispose();
    isPlaying.dispose();
    super.dispose();
  }
}

/// Scope akses [MiniPlayerController] di seluruh pohon widget Galliera.
class MiniPlayerScope extends InheritedNotifier<MiniPlayerController> {
  const MiniPlayerScope({
    super.key,
    required MiniPlayerController controller,
    required super.child,
  }) : super(notifier: controller);

  static MiniPlayerController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<MiniPlayerScope>()
        ?.notifier;
  }

  static MiniPlayerController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'MiniPlayerScope tidak ditemukan di tree.');
    return controller!;
  }
}
