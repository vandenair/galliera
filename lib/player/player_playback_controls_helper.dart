import 'package:flutter/widgets.dart';

import '../data/media_playback_bridge.dart';

/// Batas lebar layar minimum agar keempat slot kiri atas pemutar landscape
/// muat penuh tanpa mengorbankan target sentuh `48 dp` maupun judul 2,5 dtk.
const double kTopBarSplitScreenBreakpointDp = 600.0;

/// Batas lebar menengah (mis. split-screen) tempat Sinematik + PiP tetap di
/// bilah kiri atas sementara CTD & Filter Warna dipindah ke menu `⋮`.
const double kTopBarMediumLandscapeBreakpointDp = 460.0;

/// Batas lebar sangat sempit tempat hanya Sinematik yang muat di bilah kiri.
const double kTopBarNarrowLandscapeBreakpointDp = 380.0;

/// Hasil penempatan responsif 4 slot kiri atas pemutar video (`F11c-gvf`):
/// - Grup Tampilan: **Mode Sinematik** · **Filter Warna**
/// - Grup Output: **PiP** · **CTD**
@immutable
class TopLeftBarLayout {
  const TopLeftBarLayout({
    required this.showCinematicInBar,
    required this.showColorFilterInBar,
    required this.showPipInBar,
    required this.showCtdInBar,
    required this.hasColorFilter,
    required this.canShowPip,
    required this.hasCtd,
  });

  final bool showCinematicInBar;
  final bool showColorFilterInBar;
  final bool showPipInBar;
  final bool showCtdInBar;
  final bool hasColorFilter;
  final bool canShowPip;
  final bool hasCtd;

  bool get hasDisplayGroupInBar => showCinematicInBar || showColorFilterInBar;
  bool get hasOutputGroupInBar => showPipInBar || showCtdInBar;
  bool get hasAnyInBar => hasDisplayGroupInBar || hasOutputGroupInBar;

  bool get showCinematicInMenu => !showCinematicInBar;
  bool get showColorFilterInMenu => hasColorFilter && !showColorFilterInBar;
  bool get showPipInMenu => canShowPip && !showPipInBar;
  bool get showCtdInMenu => hasCtd && !showCtdInBar;

  @override
  bool operator ==(Object other) =>
      other is TopLeftBarLayout &&
      other.showCinematicInBar == showCinematicInBar &&
      other.showColorFilterInBar == showColorFilterInBar &&
      other.showPipInBar == showPipInBar &&
      other.showCtdInBar == showCtdInBar &&
      other.hasColorFilter == hasColorFilter &&
      other.canShowPip == canShowPip &&
      other.hasCtd == hasCtd;

  @override
  int get hashCode => Object.hash(
    showCinematicInBar,
    showColorFilterInBar,
    showPipInBar,
    showCtdInBar,
    hasColorFilter,
    canShowPip,
    hasCtd,
  );
}

/// Menghitung penempatan 4 slot kiri atas pemutar secara responsif agar target
/// sentuh `48 dp` tidak pernah menyusut dan judul 2,5 dtk tetap lega.
///
/// Menjaga guard **Private Vault (`F10a-lib`)**: [canShowPip] selalu `false`
/// ketika [isPrivateVault] bernilai `true`.
TopLeftBarLayout computeTopLeftSlots({
  required bool landscape,
  required double availableWidth,
  required bool hasColorFilter,
  required bool isPrivateVault,
  required bool pipSupported,
  required bool hasCtd,
}) {
  final canShowPip = BackgroundPlaybackPolicy.canEnterPip(
    isPrivateVault: isPrivateVault,
    pipSupported: pipSupported,
  );

  if (!landscape || availableWidth < kTopBarNarrowLandscapeBreakpointDp) {
    return TopLeftBarLayout(
      showCinematicInBar: false,
      showColorFilterInBar: false,
      showPipInBar: false,
      showCtdInBar: false,
      hasColorFilter: hasColorFilter,
      canShowPip: canShowPip,
      hasCtd: hasCtd,
    );
  }

  if (availableWidth >= kTopBarSplitScreenBreakpointDp) {
    return TopLeftBarLayout(
      showCinematicInBar: true,
      showColorFilterInBar: hasColorFilter,
      showPipInBar: canShowPip,
      showCtdInBar: hasCtd,
      hasColorFilter: hasColorFilter,
      canShowPip: canShowPip,
      hasCtd: hasCtd,
    );
  }

  if (availableWidth >= kTopBarMediumLandscapeBreakpointDp) {
    return TopLeftBarLayout(
      showCinematicInBar: true,
      showColorFilterInBar: false,
      showPipInBar: canShowPip,
      showCtdInBar: false,
      hasColorFilter: hasColorFilter,
      canShowPip: canShowPip,
      hasCtd: hasCtd,
    );
  }

  return TopLeftBarLayout(
    showCinematicInBar: true,
    showColorFilterInBar: false,
    showPipInBar: false,
    showCtdInBar: false,
    hasColorFilter: hasColorFilter,
    canShowPip: canShowPip,
    hasCtd: hasCtd,
  );
}

/// Keputusan transisi lifecycle pemutar saat aplikasi berpindah ke background.
@immutable
class BackgroundTransitionAction {
  const BackgroundTransitionAction({
    this.pausePlayer = false,
    this.disableVideoTrack = false,
    this.startOrUpdateNotification = false,
  });

  final bool pausePlayer;
  final bool disableVideoTrack;
  final bool startOrUpdateNotification;

  @override
  bool operator ==(Object other) =>
      other is BackgroundTransitionAction &&
      other.pausePlayer == pausePlayer &&
      other.disableVideoTrack == disableVideoTrack &&
      other.startOrUpdateNotification == startOrUpdateNotification;

  @override
  int get hashCode =>
      Object.hash(pausePlayer, disableVideoTrack, startOrUpdateNotification);

  @override
  String toString() =>
      'BackgroundTransitionAction(pause: $pausePlayer, '
      'disableVid: $disableVideoTrack, notify: $startOrUpdateNotification)';
}

/// Evaluasi aksi lifecycle pemutar video sesuai **R6a-core**, **F10a-lib**,
/// dan mode **Background Play / PiP** (`F11c-gvf`).
BackgroundTransitionAction evaluatePlayerBackgroundTransition({
  required AppLifecycleState lifecycleState,
  required bool isPlaying,
  required bool backgroundPlayEnabled,
  required bool isPrivateVault,
  required bool inPipMode,
}) {
  final shouldPause = BackgroundPlaybackPolicy.shouldPauseOnAppBackground(
    backgroundPlayEnabled: backgroundPlayEnabled,
    isPrivateVault: isPrivateVault,
    inPipMode: inPipMode,
  );

  return switch (lifecycleState) {
    AppLifecycleState.inactive =>
      shouldPause
          ? const BackgroundTransitionAction(pausePlayer: true)
          : const BackgroundTransitionAction(),
    AppLifecycleState.paused || AppLifecycleState.hidden =>
      shouldPause
          ? const BackgroundTransitionAction(pausePlayer: true)
          : (isPlaying &&
                BackgroundPlaybackPolicy.shouldDisableVideoTrackInBackground(
                  backgroundPlayEnabled: backgroundPlayEnabled,
                  isPrivateVault: isPrivateVault,
                  inPipMode: inPipMode,
                ))
          ? const BackgroundTransitionAction(
              disableVideoTrack: true,
              startOrUpdateNotification: true,
            )
          : const BackgroundTransitionAction(),
    AppLifecycleState.resumed ||
    AppLifecycleState.detached => const BackgroundTransitionAction(),
  };
}
