import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/player/player_playback_controls_helper.dart';
import 'package:galliera/player/video_tracks_helper.dart';
import 'package:galliera/player/widgets/ctd_sheet.dart';

void main() {
  group('computeTopLeftSlots', () {
    test('portrait memindahkan semua slot ke menu ⋮', () {
      final layout = computeTopLeftSlots(
        landscape: false,
        availableWidth: 412,
        hasColorFilter: true,
        isPrivateVault: false,
        pipSupported: true,
        hasCtd: true,
      );

      expect(layout.hasAnyInBar, isFalse);
      expect(layout.showCinematicInBar, isFalse);
      expect(layout.showColorFilterInBar, isFalse);
      expect(layout.showPipInBar, isFalse);
      expect(layout.showCtdInBar, isFalse);

      expect(layout.showCinematicInMenu, isTrue);
      expect(layout.showColorFilterInMenu, isTrue);
      expect(layout.showPipInMenu, isTrue);
      expect(layout.showCtdInMenu, isTrue);
    });

    test(
      'landscape lebar >= 600 dp menampilkan 4 slot penuh di bilah atas',
      () {
        final layout = computeTopLeftSlots(
          landscape: true,
          availableWidth: 800,
          hasColorFilter: true,
          isPrivateVault: false,
          pipSupported: true,
          hasCtd: true,
        );

        expect(layout.showCinematicInBar, isTrue);
        expect(layout.showColorFilterInBar, isTrue);
        expect(layout.showPipInBar, isTrue);
        expect(layout.showCtdInBar, isTrue);
        expect(layout.hasDisplayGroupInBar, isTrue);
        expect(layout.hasOutputGroupInBar, isTrue);

        expect(layout.showCinematicInMenu, isFalse);
        expect(layout.showColorFilterInMenu, isFalse);
        expect(layout.showPipInMenu, isFalse);
        expect(layout.showCtdInMenu, isFalse);
      },
    );

    test(
      'split-screen 460..599 dp memindahkan CTD & Filter Warna ke menu ⋮',
      () {
        final layout = computeTopLeftSlots(
          landscape: true,
          availableWidth: 520,
          hasColorFilter: true,
          isPrivateVault: false,
          pipSupported: true,
          hasCtd: true,
        );

        expect(layout.showCinematicInBar, isTrue);
        expect(layout.showColorFilterInBar, isFalse);
        expect(layout.showPipInBar, isTrue);
        expect(layout.showCtdInBar, isFalse);

        expect(layout.showCinematicInMenu, isFalse);
        expect(layout.showColorFilterInMenu, isTrue);
        expect(layout.showPipInMenu, isFalse);
        expect(layout.showCtdInMenu, isTrue);
      },
    );

    test('landscape sangat sempit fallback progresif ke menu ⋮', () {
      final narrow420 = computeTopLeftSlots(
        landscape: true,
        availableWidth: 420,
        hasColorFilter: true,
        isPrivateVault: false,
        pipSupported: true,
        hasCtd: true,
      );
      expect(narrow420.showCinematicInBar, isTrue);
      expect(narrow420.showColorFilterInBar, isFalse);
      expect(narrow420.showPipInBar, isFalse);
      expect(narrow420.showCtdInBar, isFalse);
      expect(narrow420.showPipInMenu, isTrue);
      expect(narrow420.showCtdInMenu, isTrue);

      final tiny350 = computeTopLeftSlots(
        landscape: true,
        availableWidth: 350,
        hasColorFilter: true,
        isPrivateVault: false,
        pipSupported: true,
        hasCtd: true,
      );
      expect(tiny350.hasAnyInBar, isFalse);
      expect(tiny350.showCinematicInMenu, isTrue);
    });

    test('Private Vault menyembunyikan PiP di bilah atas maupun menu ⋮', () {
      final layout = computeTopLeftSlots(
        landscape: true,
        availableWidth: 840,
        hasColorFilter: true,
        isPrivateVault: true,
        pipSupported: true,
        hasCtd: true,
      );

      expect(layout.canShowPip, isFalse);
      expect(layout.showPipInBar, isFalse);
      expect(layout.showPipInMenu, isFalse);
      expect(layout.showCinematicInBar, isTrue);
      expect(layout.showColorFilterInBar, isTrue);
      expect(layout.showCtdInBar, isTrue);
    });

    test('pipSupported false menyembunyikan PiP dengan rapi', () {
      final layout = computeTopLeftSlots(
        landscape: true,
        availableWidth: 840,
        hasColorFilter: true,
        isPrivateVault: false,
        pipSupported: false,
        hasCtd: true,
      );

      expect(layout.canShowPip, isFalse);
      expect(layout.showPipInBar, isFalse);
      expect(layout.showPipInMenu, isFalse);
    });
  });

  group('evaluatePlayerBackgroundTransition', () {
    test('R6a-core: auto-pause saat Background Play mati', () {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
      ]) {
        final action = evaluatePlayerBackgroundTransition(
          lifecycleState: state,
          isPlaying: true,
          backgroundPlayEnabled: false,
          isPrivateVault: false,
          inPipMode: false,
        );
        expect(action.pausePlayer, isTrue);
        expect(action.disableVideoTrack, isFalse);
        expect(action.startOrUpdateNotification, isFalse);
      }
    });

    test(
      'Background Play aktif tidak mematikan video di inactive, aktif di paused',
      () {
        final onInactive = evaluatePlayerBackgroundTransition(
          lifecycleState: AppLifecycleState.inactive,
          isPlaying: true,
          backgroundPlayEnabled: true,
          isPrivateVault: false,
          inPipMode: false,
        );
        expect(onInactive, const BackgroundTransitionAction());

        final onPaused = evaluatePlayerBackgroundTransition(
          lifecycleState: AppLifecycleState.paused,
          isPlaying: true,
          backgroundPlayEnabled: true,
          isPrivateVault: false,
          inPipMode: false,
        );
        expect(onPaused.pausePlayer, isFalse);
        expect(onPaused.disableVideoTrack, isTrue);
        expect(onPaused.startOrUpdateNotification, isTrue);

        final onPausedWhileStopped = evaluatePlayerBackgroundTransition(
          lifecycleState: AppLifecycleState.paused,
          isPlaying: false,
          backgroundPlayEnabled: true,
          isPrivateVault: false,
          inPipMode: false,
        );
        expect(onPausedWhileStopped, const BackgroundTransitionAction());
      },
    );

    test('Private Vault selalu pause dan menolak background notification', () {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
      ]) {
        final action = evaluatePlayerBackgroundTransition(
          lifecycleState: state,
          isPlaying: true,
          backgroundPlayEnabled: true,
          isPrivateVault: true,
          inPipMode: true,
        );
        expect(action.pausePlayer, isTrue);
        expect(action.disableVideoTrack, isFalse);
        expect(action.startOrUpdateNotification, isFalse);
      }
    });

    test(
      'mode PiP tidak menjeda atau mematikan track video saat background',
      () {
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.paused,
        ]) {
          final action = evaluatePlayerBackgroundTransition(
            lifecycleState: state,
            isPlaying: true,
            backgroundPlayEnabled: false,
            isPrivateVault: false,
            inPipMode: true,
          );
          expect(action, const BackgroundTransitionAction());
        }
      },
    );
  });

  group('computeSubtitleLayout viewport PiP kecil', () {
    test('tidak melempar ArgumentError pada ukuran 180x100 dan 50x28', () {
      for (final viewport in [const Size(180, 100), const Size(50, 28)]) {
        final metrics = computeSubtitleLayout(
          viewport: viewport,
          videoSize: const Size(1920, 1080),
          fit: BoxFit.contain,
          cinematicActive: false,
          cinematicBarPct: 0.0,
          safeBottom: 0.0,
          safeHorizontal: 6.0,
          controlsVisible: false,
          frameMargin: 4.0,
        );

        expect(metrics.bottomInset, greaterThanOrEqualTo(0));
        expect(metrics.horizontalInset, greaterThanOrEqualTo(0));
        expect(
          metrics.horizontalInset,
          lessThanOrEqualTo(viewport.width * 0.25),
        );
        expect(metrics.fontSize, greaterThan(0));
      }
    });
  });

  group('showCtdSheet', () {
    testWidgets(
      'menampilkan 2 opsi, memanggil callback, & aman di landscape sempit',
      (tester) async {
        tester.view.physicalSize = const Size(640, 320);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        var audioCalls = 0;
        var castCalls = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: ElevatedButton(
                    onPressed: () => showCtdSheet(
                      context,
                      onOpenAudioOutput: () async {
                        audioCalls++;
                        return false;
                      },
                      onOpenCast: () async {
                        castCalls++;
                        return true;
                      },
                    ),
                    child: const Text('Buka CTD'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Buka CTD'));
        await tester.pumpAndSettle();

        expect(find.text('Hubungkan ke perangkat'), findsOneWidget);
        expect(find.text('Output Audio'), findsOneWidget);
        expect(find.text('Cast / Layar Nirkabel'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Output Audio'));
        await tester.pumpAndSettle();

        expect(audioCalls, 1);
        expect(
          find.text('Pemilih output audio tidak tersedia di perangkat ini.'),
          findsOneWidget,
        );

        await tester.tap(find.text('Buka CTD'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Cast / Layar Nirkabel'));
        await tester.pumpAndSettle();

        expect(castCalls, 1);
      },
    );
  });
}
