import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/media_playback_bridge.dart';

void main() {
  group('clampPipAspectRatio', () {
    test('mempertahankan rasio normal 16:9 dan 9:16', () {
      final landscape = clampPipAspectRatio(1920, 1080);
      expect(landscape.value, closeTo(16 / 9, 0.002));

      final portrait = clampPipAspectRatio(1080, 1920);
      expect(portrait.value, closeTo(9 / 16, 0.002));
    });

    test('meng-clamp rasio ekstrem ke batas aman Android 1:2.39..2.39:1', () {
      final ultraWide = clampPipAspectRatio(5000, 1000);
      expect(ultraWide.value, closeTo(2.39, 0.002));

      final ultraTall = clampPipAspectRatio(1000, 5000);
      expect(ultraTall.value, closeTo(100 / 239, 0.002));
    });

    test('fallback ke 16:9 untuk dimensi nol atau negatif', () {
      expect(
        clampPipAspectRatio(0, 1080),
        const PipAspectRatio(numerator: 16, denominator: 9),
      );
      expect(
        clampPipAspectRatio(1920, -1),
        const PipAspectRatio(numerator: 16, denominator: 9),
      );
    });
  });

  group('BackgroundPlaybackPolicy (guard Private Vault & R6a-core)', () {
    test('Private Vault selalu menolak Background Play dan PiP', () {
      expect(
        BackgroundPlaybackPolicy.canEnableBackgroundPlay(isPrivateVault: true),
        isFalse,
      );
      expect(
        BackgroundPlaybackPolicy.canEnterPip(
          isPrivateVault: true,
          pipSupported: true,
        ),
        isFalse,
      );
      expect(
        BackgroundPlaybackPolicy.shouldPauseOnAppBackground(
          backgroundPlayEnabled: true,
          isPrivateVault: true,
          inPipMode: false,
        ),
        isTrue,
      );
      expect(
        BackgroundPlaybackPolicy.shouldPauseOnAppBackground(
          backgroundPlayEnabled: true,
          isPrivateVault: true,
          inPipMode: true,
        ),
        isTrue,
      );
      expect(
        BackgroundPlaybackPolicy.shouldDisableVideoTrackInBackground(
          backgroundPlayEnabled: true,
          isPrivateVault: true,
          inPipMode: false,
        ),
        isFalse,
      );
    });

    test('transisi state non-vault menjaga perilaku R6a-core', () {
      // Background Play mati & bukan PiP -> wajib auto-pause (R6a-core).
      expect(
        BackgroundPlaybackPolicy.shouldPauseOnAppBackground(
          backgroundPlayEnabled: false,
          isPrivateVault: false,
          inPipMode: false,
        ),
        isTrue,
      );
      // Background Play aktif & bukan PiP -> lanjut audio + matikan video track.
      expect(
        BackgroundPlaybackPolicy.shouldPauseOnAppBackground(
          backgroundPlayEnabled: true,
          isPrivateVault: false,
          inPipMode: false,
        ),
        isFalse,
      );
      expect(
        BackgroundPlaybackPolicy.shouldDisableVideoTrackInBackground(
          backgroundPlayEnabled: true,
          isPrivateVault: false,
          inPipMode: false,
        ),
        isTrue,
      );
      // Sedang mode PiP -> jangan pause & jangan matikan video track.
      expect(
        BackgroundPlaybackPolicy.shouldPauseOnAppBackground(
          backgroundPlayEnabled: false,
          isPrivateVault: false,
          inPipMode: true,
        ),
        isFalse,
      );
      expect(
        BackgroundPlaybackPolicy.shouldDisableVideoTrackInBackground(
          backgroundPlayEnabled: true,
          isPrivateVault: false,
          inPipMode: true,
        ),
        isFalse,
      );
    });
  });

  group('Event parsing & MediaPlaybackBridge fallback non-Android', () {
    test('MediaPlaybackEvent.fromMap mem-parsing seluruh jenis event', () {
      expect(
        MediaPlaybackEvent.fromMap({'type': 'play'}),
        isA<MediaPlayEvent>(),
      );
      final paused = MediaPlaybackEvent.fromMap({
        'type': 'pause',
        'reason': 'noisy',
      });
      expect(paused, isA<MediaPauseEvent>());
      expect((paused as MediaPauseEvent).reason, 'noisy');
      expect(
        MediaPlaybackEvent.fromMap({'type': 'toggle_play_pause'}),
        isA<MediaTogglePlayPauseEvent>(),
      );
      final seekBy = MediaPlaybackEvent.fromMap({
        'type': 'seek_by',
        'deltaMs': -10000,
      });
      expect((seekBy as MediaSeekByEvent).deltaMs, -10000);
      final seekTo = MediaPlaybackEvent.fromMap({
        'type': 'seek_to',
        'positionMs': 45000,
      });
      expect((seekTo as MediaSeekToEvent).positionMs, 45000);
      expect(
        MediaPlaybackEvent.fromMap({'type': 'skip_next'}),
        isA<MediaSkipNextEvent>(),
      );
      expect(
        MediaPlaybackEvent.fromMap({'type': 'skip_previous'}),
        isA<MediaSkipPreviousEvent>(),
      );
      expect(
        MediaPlaybackEvent.fromMap({'type': 'stop'}),
        isA<MediaStopEvent>(),
      );
      expect(MediaPlaybackEvent.fromMap({'type': 'unknown'}), isNull);
    });

    test('PipEvent.fromMap mem-parsing event perubahan mode dan aksi PiP', () {
      final changed = PipEvent.fromMap({'type': 'pip_changed', 'inPip': true});
      expect(changed, isA<PipModeChangedEvent>());
      expect((changed as PipModeChangedEvent).inPip, isTrue);
      expect(
        PipEvent.fromMap({'type': 'toggle_play_pause'}),
        isA<PipTogglePlayPauseEvent>(),
      );
      expect(PipEvent.fromMap({'type': 'other'}), isNull);
    });

    test(
      'MediaPlaybackBridge aman di host non-Android & menolak vault',
      () async {
        expect(Platform.isAndroid, isFalse);
        final bridge = MediaPlaybackBridge.instance;
        expect(await bridge.hasNotificationPermission(), isFalse);
        expect(await bridge.requestNotificationPermission(), isFalse);
        expect(await bridge.isPipSupported(), isFalse);
        expect(
          await bridge.startOrUpdateBackgroundNotification(
            isPrivateVault: true,
            title: 'Rahasia',
            duration: const Duration(minutes: 2),
            position: Duration.zero,
            isPlaying: true,
          ),
          isFalse,
        );
        expect(
          await bridge.enterPip(
            isPrivateVault: true,
            aspectWidth: 16,
            aspectHeight: 9,
            isPlaying: true,
          ),
          isFalse,
        );
        expect(
          await bridge.setPipAutoEnter(
            isPrivateVault: true,
            enabled: true,
            aspectWidth: 16,
            aspectHeight: 9,
            isPlaying: true,
          ),
          isFalse,
        );
        expect(await bridge.openAudioOutputSwitcher(), isFalse);
        expect(await bridge.openCastSettings(), isFalse);
      },
    );
  });
}
