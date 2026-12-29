import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/features/studio/studio_caption_renderer.dart';
import 'package:galliera/features/studio/studio_exporter.dart';
import 'package:galliera/features/studio/studio_project_models.dart';
import 'package:galliera/features/studio/studio_project_store.dart';
import 'package:galliera/features/studio/widgets/studio_audio_sheet.dart';
import 'package:galliera/features/studio/widgets/studio_caption_sheet.dart';
import 'package:galliera/features/studio/widgets/studio_timeline.dart';

StudioClipItem _clip({
  required String id,
  String assetId = 'a1',
  String path = '/tmp/nonexistent.mp4',
  int srcDur = 5000,
  int start = 0,
  int? end,
  bool hasAudio = true,
}) => StudioClipItem(
  id: id,
  assetId: assetId,
  path: path,
  sourceDurationMs: srcDur,
  trimStartMs: start,
  trimEndMs: end ?? srcDur,
  hasAudio: hasAudio,
);

void main() {
  group('StudioProject timeline ops', () {
    test('totalDurationMs and global <-> clip mapping', () {
      final project = StudioProject(
        id: 'p1',
        name: 'Tes',
        updatedAtMs: 100,
        clips: [
          _clip(id: 'c1', srcDur: 4000, start: 1000, end: 3000), // 2000 ms
          _clip(id: 'c2', srcDur: 5000, start: 500, end: 3500), // 3000 ms
        ],
      );

      expect(project.totalDurationMs, 5000);
      expect(project.clipStartGlobalMs(0), 0);
      expect(project.clipStartGlobalMs(1), 2000);

      expect(project.mapGlobalToClip(0), (clipIndex: 0, localMs: 1000));
      expect(project.mapGlobalToClip(1500), (clipIndex: 0, localMs: 2500));
      expect(project.mapGlobalToClip(2000), (clipIndex: 1, localMs: 500));
      expect(project.mapGlobalToClip(5000), (clipIndex: 1, localMs: 3500));
      expect(project.mapGlobalToClip(9999), (clipIndex: 1, localMs: 3500));

      expect(project.mapClipToGlobal(0, 1500), 500);
      expect(project.mapClipToGlobal(1, 2000), 3500);
    });

    test('withClipTrimmed clamps bounds and enforces min 300 ms', () {
      final project = StudioProject(
        id: 'p1',
        name: 'Tes',
        updatedAtMs: 100,
        clips: [_clip(id: 'c1', srcDur: 2000, start: 500, end: 1500)],
      );

      final tooCloseStart = project.withClipTrimmed(0, startMs: 1400);
      expect(tooCloseStart.clips.first.trimStartMs, 1200);
      expect(
        tooCloseStart.clips.first.trimmedDurationMs,
        kStudioMinClipDurationMs,
      );

      final tooCloseEnd = project.withClipTrimmed(0, endMs: 600);
      expect(tooCloseEnd.clips.first.trimEndMs, 800);
      expect(
        tooCloseEnd.clips.first.trimmedDurationMs,
        kStudioMinClipDurationMs,
      );

      final clamped = project.withClipTrimmed(0, startMs: -100, endMs: 9999);
      expect(clamped.clips.first.trimStartMs, 0);
      expect(clamped.clips.first.trimEndMs, 2000);
    });

    test('splitAtGlobalMs splits cleanly and rejects edges < 300 ms', () {
      final project = StudioProject(
        id: 'p1',
        name: 'Tes',
        updatedAtMs: 100,
        clips: [_clip(id: 'c1', srcDur: 5000, start: 1000, end: 4000)],
      );

      expect(project.splitAtGlobalMs(299, newClipId: 'c2'), isNull);
      expect(project.splitAtGlobalMs(2701, newClipId: 'c2'), isNull);

      final split = project.splitAtGlobalMs(1000, newClipId: 'c2');
      expect(split, isNotNull);
      expect(split!.clips.length, 2);
      expect(split.clips[0].id, 'c1');
      expect(split.clips[0].trimStartMs, 1000);
      expect(split.clips[0].trimEndMs, 2000);
      expect(split.clips[1].id, 'c2');
      expect(split.clips[1].trimStartMs, 2000);
      expect(split.clips[1].trimEndMs, 4000);
      expect(split.totalDurationMs, 3000);
    });

    test('delete (ripple), duplicate, and reorder', () {
      final project = StudioProject(
        id: 'p1',
        name: 'Tes',
        updatedAtMs: 100,
        clips: [
          _clip(id: 'c1', srcDur: 1000),
          _clip(id: 'c2', srcDur: 2000),
          _clip(id: 'c3', srcDur: 3000),
        ],
      );

      final deleted = project.withClipDeleted(1);
      expect(deleted.clips.map((c) => c.id), ['c1', 'c3']);
      expect(deleted.totalDurationMs, 4000);

      final duped = deleted.withClipDuplicated(0, newClipId: 'c1_copy');
      expect(duped.clips.map((c) => c.id), ['c1', 'c1_copy', 'c3']);
      expect(duped.totalDurationMs, 5000);

      final movedDown = project.withClipReordered(0, 3);
      expect(movedDown.clips.map((c) => c.id), ['c2', 'c3', 'c1']);

      final movedUp = project.withClipReordered(2, 0);
      expect(movedUp.clips.map((c) => c.id), ['c3', 'c1', 'c2']);
    });
  });

  group('StudioProjectHistory', () {
    test('undo/redo and caps history at 50 entries', () {
      final start = StudioProject(
        id: 'p1',
        name: 'V0',
        updatedAtMs: 0,
        clips: [_clip(id: 'c1')],
      );
      final history = StudioProjectHistory(start);
      expect(history.canUndo, isFalse);
      expect(history.canRedo, isFalse);

      for (var i = 1; i <= 60; i++) {
        history.commit(history.current.withName('V$i'));
      }
      expect(history.current.name, 'V60');

      var undoCount = 0;
      while (history.canUndo) {
        history.undo();
        undoCount++;
      }
      expect(undoCount, StudioProjectHistory.maxHistory - 1);
      expect(history.current.name, 'V11');

      history.redo();
      expect(history.current.name, 'V12');

      // Preview does not commit until commit().
      history.preview(history.current.withName('Live'));
      expect(history.current.name, 'Live');
      history.cancelPreview();
      expect(history.current.name, 'V12');
      history.preview(history.current.withName('Live2'));
      expect(history.current.name, 'Live2');
      history.undo();
      expect(history.current.name, 'V11');
    });
  });

  group('JSON codec & StudioProjectStore', () {
    test('round-trips JSON and supplies neutral F13e-2/3 defaults', () {
      const legacyJson = '''
      {
        "version": 1,
        "id": "p_legacy",
        "name": "Proyek Lama",
        "aspectRatio": "r9x16",
        "updatedAtMs": 12345,
        "clips": [
          {
            "id": "c1",
            "assetId": "a1",
            "path": "/storage/v1.mp4",
            "sourceDurationMs": 8000,
            "trimStartMs": 1000,
            "trimEndMs": 5000,
            "hasAudio": false
          }
        ]
      }
      ''';
      final parsed = StudioProject.decodeJson(legacyJson);
      expect(parsed, isNotNull);
      expect(parsed!.aspectRatio, StudioAspectRatio.r9x16);
      final clip = parsed.clips.first;
      expect(clip.hasAudio, isFalse);
      expect(clip.speed, 1.0);
      expect(clip.transitionType, 'none');
      expect(clip.transitionDurationMs, 0);
      expect(clip.volume, 1.0);

      final reencoded = StudioProject.decodeJson(parsed.encodeJson());
      expect(reencoded, parsed);
    });

    test(
      'save/load/rename/delete drafts & detect missing/trashed clips',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'galliera_studio_',
        );
        try {
          final realFile = File('${tempDir.path}/real.mp4')
            ..writeAsBytesSync([1, 2, 3]);
          final store = StudioProjectStore(directoryOverride: tempDir);
          final proj = StudioProject(
            id: 'proj_1',
            name: 'Awal',
            updatedAtMs: 1,
            clips: [
              _clip(id: 'ok', assetId: 'a_ok', path: realFile.path),
              _clip(id: 'trashed', assetId: 'a_trash', path: realFile.path),
              _clip(
                id: 'gone',
                assetId: 'a_gone',
                path: '${tempDir.path}/x.mp4',
              ),
            ],
          );

          await store.saveProject(proj);
          final reloaded = StudioProjectStore(directoryOverride: tempDir);
          await reloaded.loadAll();
          expect(reloaded.projects.length, 1);
          expect(reloaded.byId('proj_1')?.name, 'Awal');

          final missing = findMissingClipIds(
            reloaded.byId('proj_1')!,
            trashedIds: {'a_trash'},
          );
          expect(missing, {'trashed', 'gone'});

          await reloaded.renameProject('proj_1', 'Baru');
          expect(reloaded.byId('proj_1')?.name, 'Baru');

          await reloaded.deleteProject('proj_1');
          expect(reloaded.projects, isEmpty);
          store.dispose();
          reloaded.dispose();
        } finally {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        }
      },
    );
  });

  group('StudioExporter helpers', () {
    test('resolveExportDimensions always returns even H.264 dimensions', () {
      for (final res in StudioExportResolution.values) {
        for (final aspect in StudioAspectRatio.values) {
          final dims = resolveExportDimensions(
            aspect: aspect,
            resolution: res,
            firstClipSize: const Size(1080, 1920),
          );
          expect(dims.width.isEven, isTrue);
          expect(dims.height.isEven, isTrue);
          expect(dims.width, inInclusiveRange(240, 1920));
          expect(dims.height, inInclusiveRange(240, 1920));
        }
      }

      final land = resolveExportDimensions(
        aspect: StudioAspectRatio.r16x9,
        resolution: StudioExportResolution.p720,
      );
      expect(land, (width: 1280, height: 720));

      final port = resolveExportDimensions(
        aspect: StudioAspectRatio.r9x16,
        resolution: StudioExportResolution.p1080,
      );
      expect(port, (width: 1080, height: 1920));
    });

    test('estimateExportBytes scales with duration and resolution', () {
      expect(
        estimateExportBytes(
          totalDurationMs: 0,
          resolution: StudioExportResolution.p720,
        ),
        0,
      );
      final bytes720 = estimateExportBytes(
        totalDurationMs: 10000,
        resolution: StudioExportResolution.p720,
      );
      final bytes1080 = estimateExportBytes(
        totalDurationMs: 10000,
        resolution: StudioExportResolution.p1080,
      );
      expect(bytes720, greaterThan(0));
      expect(bytes1080, greaterThan(bytes720));
    });

    test('sanitizeStudioFileTitle removes unsafe filename chars', () {
      expect(
        sanitizeStudioFileTitle('Proyek 29/12 09:30'),
        'Proyek 29-12 09-30',
      );
      expect(
        sanitizeStudioFileTitle('  a\\b:c*d?e"f<g>h|i  '),
        'a-b-c-d-e-f-g-h-i',
      );
      expect(sanitizeStudioFileTitle('///::  ...'), 'Studio_Galliera');
    });
  });

  group('F13e-2-tsf transitions & speed curve', () {
    test('constant speed effectiveDurationMs and global <-> local mapping', () {
      final project = StudioProject(
        id: 'p_spd',
        name: 'Speed',
        updatedAtMs: 0,
        clips: [
          _clip(id: 'c1', srcDur: 4000).copyWith(speed: 2.0), // eff 2000 ms
          _clip(id: 'c2', srcDur: 1000).copyWith(speed: 0.25), // eff 4000 ms
          _clip(id: 'c3', srcDur: 4000).copyWith(speed: 4.0), // eff 1000 ms
        ],
      );

      expect(project.clips[0].effectiveDurationMs, 2000);
      expect(project.clips[1].effectiveDurationMs, 4000);
      expect(project.clips[2].effectiveDurationMs, 1000);
      expect(project.totalDurationMs, 7000);
      expect(project.hasAnySpeedEffect, isTrue);

      expect(project.mapGlobalToClip(1000), (clipIndex: 0, localMs: 2000));
      expect(project.mapGlobalToClip(4000), (clipIndex: 1, localMs: 500));
      expect(project.mapGlobalToClip(6500), (clipIndex: 2, localMs: 2000));

      expect(project.mapClipToGlobal(0, 2000), 1000);
      expect(project.mapClipToGlobal(1, 500), 4000);
      expect(project.mapClipToGlobal(2, 2000), 6500);
    });

    test('speed curve analytic integration and bidirectional inverse', () {
      final clip = _clip(id: 'c_curve', srcDur: 5000).copyWith(
        speedMode: StudioSpeedMode.curve,
        speedCurve: StudioSpeedPreset.hero.points,
      );

      expect(clip.hasCustomSpeed, isTrue);
      expect(clip.sourceOffsetToEffectiveMs(0), 0);
      expect(clip.effectiveOffsetToSourceMs(0), 0);
      expect(
        clip.sourceOffsetToEffectiveMs(clip.trimmedDurationMs),
        clip.effectiveDurationMs,
      );
      expect(
        clip.effectiveOffsetToSourceMs(clip.effectiveDurationMs),
        clip.trimmedDurationMs,
      );

      // Linear 1.0 -> 2.0 over 1000 ms has exact output 1000 * ln(2) ≈ 693 ms.
      final ramp = _clip(id: 'ramp', srcDur: 1000).copyWith(
        speedMode: StudioSpeedMode.curve,
        speedCurve: const [
          StudioSpeedPoint(0.0, 1.0),
          StudioSpeedPoint(1.0, 2.0),
        ],
      );
      expect(ramp.effectiveDurationMs, 693);

      // Round-trip across interior samples.
      for (final srcMs in [500, 1250, 2500, 3750, 4600]) {
        final eff = clip.sourceOffsetToEffectiveMs(srcMs);
        final back = clip.effectiveOffsetToSourceMs(eff);
        expect((back - srcMs).abs(), lessThanOrEqualTo(6));
      }
    });

    test('transition clamping and overlap duration math', () {
      final project =
          StudioProject(
                id: 'p_tr',
                name: 'Transisi',
                updatedAtMs: 0,
                clips: [
                  _clip(id: 'c1', srcDur: 3000),
                  _clip(id: 'c2', srcDur: 1000), // shortest = 1000 -> max 400
                  _clip(id: 'c3', srcDur: 4000),
                ],
              )
              .withClipTransition(
                0,
                type: StudioTransitionType.crossfade,
                durationMs: 900,
              )
              .withClipTransition(
                1,
                type: StudioTransitionType.fadeBlack,
                durationMs: 500,
              );

      expect(project.hasAnyTransition, isTrue);
      expect(project.maxTransitionMs(0), 400);
      expect(project.effectiveTransitionMs(0), 400); // clamped from 900
      expect(project.maxTransitionMs(1), 400);
      expect(project.effectiveTransitionMs(1), 400); // clamped from 500
      expect(project.clipStartGlobalMs(0), 0);
      expect(project.clipStartGlobalMs(1), 2600);
      expect(project.clipStartGlobalMs(2), 3200);
      expect(project.totalDurationMs, 7200);

      final appliedAll = project.withAllTransitions(
        type: StudioTransitionType.fadeWhite,
        durationMs: 600,
      );
      expect(appliedAll.clips[0].transition, StudioTransitionType.fadeWhite);
      expect(appliedAll.clips[1].transition, StudioTransitionType.fadeWhite);
      expect(appliedAll.clips[2].transition, StudioTransitionType.none);
    });

    test('split inherits speed/curve and preserves outgoing transition', () {
      final curveClip = _clip(id: 'c1', srcDur: 4000).copyWith(
        speedMode: StudioSpeedMode.curve,
        speedCurve: StudioSpeedPreset.flashIn.points,
        transitionType: StudioTransitionType.fadeBlack.name,
        transitionDurationMs: 500,
      );
      final project = StudioProject(
        id: 'p_split',
        name: 'Split',
        updatedAtMs: 0,
        clips: [
          curveClip,
          _clip(id: 'c2', srcDur: 3000),
        ],
      );

      final midEff = curveClip.sourceOffsetToEffectiveMs(2000);
      final split = project.splitAtGlobalMs(midEff, newClipId: 'c1_b');
      expect(split, isNotNull);
      expect(split!.clips.length, 3);
      expect(split.clips[0].speedMode, StudioSpeedMode.curve);
      expect(split.clips[1].speedMode, StudioSpeedMode.curve);
      expect(split.clips[0].transition, StudioTransitionType.none);
      expect(split.clips[1].transition, StudioTransitionType.fadeBlack);
      expect(split.clips[1].transitionDurationMs, 500);
      expect(split.clips[0].normalizedCurve.first.tNorm, 0.0);
      expect(split.clips[0].normalizedCurve.last.tNorm, 1.0);
      expect(split.clips[1].normalizedCurve.first.tNorm, 0.0);
      expect(split.clips[1].normalizedCurve.last.tNorm, 1.0);
      // Curve continuity at split boundary.
      expect(
        (split.clips[0].normalizedCurve.last.speed -
                split.clips[1].normalizedCurve.first.speed)
            .abs(),
        lessThan(0.05),
      );
    });

    test('legacy F13e-1 JSON defaults speedMode/speedCurve cleanly', () {
      const v1Json = '''
      {
        "version": 1,
        "id": "p_old",
        "name": "Lama",
        "aspectRatio": "original",
        "updatedAtMs": 1,
        "clips": [
          {
            "id": "c1",
            "assetId": "a1",
            "path": "/tmp/a.mp4",
            "sourceDurationMs": 3000,
            "trimStartMs": 0,
            "trimEndMs": 3000,
            "hasAudio": true,
            "speed": 1.0,
            "transitionType": "none",
            "transitionDurationMs": 0,
            "volume": 1.0
          }
        ]
      }
      ''';
      final decoded = StudioProject.decodeJson(v1Json);
      expect(decoded, isNotNull);
      expect(decoded!.clips.first.speedMode, StudioSpeedMode.constant);
      expect(decoded.clips.first.speedCurve, isEmpty);
      expect(decoded.hasAnySpeedEffect, isFalse);
      expect(decoded.hasAnyTransition, isFalse);

      // Undo/redo on transition & speed mutations.
      final history = StudioProjectHistory(decoded);
      history.commit(
        history.current.withClipSpeed(
          0,
          mode: StudioSpeedMode.curve,
          curve: StudioSpeedPreset.montage.points,
        ),
      );
      expect(history.current.clips.first.speedMode, StudioSpeedMode.curve);
      history.undo();
      expect(history.current.clips.first.speedMode, StudioSpeedMode.constant);
      history.redo();
      expect(history.current.clips.first.speedMode, StudioSpeedMode.curve);
    });

    test(
      'buildAtempoChain and buildStudioFfmpegArgs for curve + xfade + mute',
      () {
        expect(buildAtempoChain(0.25), 'atempo=0.5000,atempo=0.5000');
        expect(buildAtempoChain(1.5), 'atempo=1.5000');
        expect(buildAtempoChain(4.0), 'atempo=2.0000,atempo=2.0000');

        final c1 = _clip(id: 'c1', srcDur: 4000, hasAudio: true).copyWith(
          speedMode: StudioSpeedMode.curve,
          speedCurve: StudioSpeedPreset.montage.points,
          transitionType: StudioTransitionType.crossfade.name,
          transitionDurationMs: 500,
        );
        final c2 = _clip(
          id: 'c2',
          srcDur: 3000,
          hasAudio: false,
        ).copyWith(speed: 0.25);

        final project = StudioProject(
          id: 'p_ff',
          name: 'FFmpeg',
          aspectRatio: StudioAspectRatio.r9x16,
          updatedAtMs: 0,
          clips: [c1, c2],
        );

        final args = buildStudioFfmpegArgs(
          project: project,
          clips: project.clips,
          outputPath: '/tmp/out.mp4',
          dims: (width: 720, height: 1280),
        );
        final filterIdx = args.indexOf('-filter_complex');
        expect(filterIdx, greaterThan(-1));
        final graph = args[filterIdx + 1];

        expect(graph, contains('split='));
        expect(graph, contains('asplit='));
        expect(graph, contains('trim=start='));
        expect(graph, contains('atempo='));
        expect(graph, contains('anullsrc=r=44100:cl=stereo:d='));
        expect(graph, contains('settb=AVTB'));
        expect(graph, contains('xfade=transition=fade:duration=0.500:offset='));
        expect(graph, contains('acrossfade=d=0.500:c1=tri:c2=tri'));
        expect(args.last, '/tmp/out.mp4');
      },
    );
  });

  group('F13e-3-tsf captions & separate audio tracks', () {
    StudioAudioTrack audio({
      String id = 'aud1',
      String path = '/tmp/music.m4a',
      String name = 'Musik.m4a',
      int srcDur = 10000,
      int offsetMs = 0,
      int trimStartMs = 0,
      int? trimEndMs,
      double volume = 1.0,
      bool muted = false,
    }) => StudioAudioTrack(
      id: id,
      path: path,
      name: name,
      sourceDurationMs: srcDur,
      offsetMs: offsetMs,
      trimStartMs: trimStartMs,
      trimEndMs: trimEndMs ?? srcDur,
      volume: volume,
      muted: muted,
    );

    test(
      'caption clamping against post-transition/speed duration, visibility & undo/redo',
      () {
        final project = StudioProject(
          id: 'p_cap',
          name: 'Caption',
          updatedAtMs: 0,
          clips: [
            _clip(id: 'c1', srcDur: 4000).copyWith(
              speed: 2.0, // eff 2000 ms
              transitionType: StudioTransitionType.crossfade.name,
              transitionDurationMs: 500,
            ),
            _clip(id: 'c2', srcDur: 2000), // overlap 500 -> total 3500 ms
          ],
        );
        expect(project.totalDurationMs, 3500);

        final history = StudioProjectHistory(project);
        final rawCap = const StudioCaptionItem(
          id: 'cap1',
          text: 'Baris 1\nBaris 2',
          startMs: 3400,
          endMs: 9000,
          x: 1.5,
          y: -0.2,
          sizeScale: 5.0,
        );
        history.commit(history.current.withCaptionAdded(rawCap));
        final added = history.current.captions.single;
        expect(added.startMs, 3200); // shifted back to enforce 300 ms min
        expect(added.endMs, 3500);
        expect(added.x, 0.95);
        expect(added.y, 0.05);
        expect(added.sizeScale, kStudioMaxCaptionScale);
        expect(added.isVisibleAt(3199), isFalse);
        expect(added.isVisibleAt(3300), isTrue);
        expect(added.isVisibleAt(3500), isTrue);
        expect(history.current.hasActiveCaptions, isTrue);

        history.commit(
          history.current.withCaptionUpdated(
            added.copyWith(text: 'Ubah', startMs: 500, endMs: 2000),
          ),
        );
        expect(history.current.captions.single.text, 'Ubah');
        expect(history.current.captions.single.durationMs, 1500);

        history.undo();
        expect(history.current.captions.single.text, 'Baris 1\nBaris 2');
        history.undo();
        expect(history.current.captions, isEmpty);
        history.redo();
        expect(history.current.captions.length, 1);

        history.commit(history.current.withCaptionDeleted('cap1'));
        expect(history.current.captions, isEmpty);
      },
    );

    test(
      'audio track offset, trim, volume, mute, and exceeding project duration',
      () {
        const projectTotalMs = 5000;
        final track = audio(
          srcDur: 12000,
          offsetMs: 2000,
          trimStartMs: 1000,
          trimEndMs: 11000, // trimmed 10000 ms -> overflows project by 7000 ms
          volume: 0.8,
        );
        expect(track.trimmedDurationMs, 10000);
        expect(track.effectiveEndGlobalMs(projectTotalMs), 5000);
        expect(track.playableDurationMs(projectTotalMs), 3000);
        expect(track.effectiveVolume, closeTo(0.8, 1e-6));

        expect(track.sourceMsAtGlobal(1999, projectTotalMs), isNull);
        expect(track.sourceMsAtGlobal(2000, projectTotalMs), 1000);
        expect(track.sourceMsAtGlobal(3500, projectTotalMs), 2500);
        expect(track.sourceMsAtGlobal(5000, projectTotalMs), isNull);

        final muted = track.copyWith(muted: true);
        expect(muted.effectiveVolume, 0.0);

        final pastEnd = track.copyWith(offsetMs: 6000);
        expect(pastEnd.playableDurationMs(projectTotalMs), 0);
        expect(pastEnd.sourceMsAtGlobal(6000, projectTotalMs), isNull);

        final project = StudioProject(
          id: 'p_aud',
          name: 'Audio',
          updatedAtMs: 0,
          clips: [_clip(id: 'c1', srcDur: projectTotalMs)],
        ).withAudioTrackAdded(track);
        expect(project.hasActiveAudioTracks, isTrue);

        final updated = project.withAudioTrackUpdated(
          track.copyWith(trimStartMs: 1000, trimEndMs: 1100), // < 300 ms
        );
        expect(
          updated.audioTracks.single.trimmedDurationMs,
          kStudioMinAudioDurationMs,
        );
      },
    );

    test('vault path protection and findMissingAudioIds', () async {
      final tempDir = await Directory.systemTemp.createTemp('galliera_aud_');
      try {
        final realAudio = File('${tempDir.path}/ok.m4a')
          ..writeAsBytesSync([1, 2, 3]);
        expect(isVaultProtectedPath('/data/app/vault/secret.glv'), isTrue);
        expect(isVaultProtectedPath('/tmp/vault_tmp/temp.m4a'), isTrue);
        expect(isVaultProtectedPath('/storage/emulated/0/x.glv'), isTrue);
        expect(isVaultProtectedPath(realAudio.path), isFalse);

        final project = StudioProject(
          id: 'p_v',
          name: 'Vault Guard',
          updatedAtMs: 0,
          clips: [_clip(id: 'c1')],
          audioTracks: [
            audio(id: 'ok', path: realAudio.path),
            audio(id: 'missing', path: '${tempDir.path}/nope.m4a'),
            audio(id: 'vault', path: '${tempDir.path}/vault/secret.m4a'),
          ],
        );
        expect(findMissingAudioIds(project), {'missing', 'vault'});
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test(
      'JSON round-trip preserves captions and audioTracks in StudioProjectStore',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'galliera_draft3_',
        );
        try {
          final store = StudioProjectStore(directoryOverride: tempDir);
          final proj = StudioProject(
            id: 'proj_f13e3',
            name: 'Draft Lengkap',
            updatedAtMs: 1,
            clips: [_clip(id: 'c1', srcDur: 6000)],
            captions: const [
              StudioCaptionItem(
                id: 'cap1',
                text: 'Halo\nGalliera',
                startMs: 500,
                endMs: 2500,
                x: 0.4,
                y: 0.78,
                sizeScale: 1.4,
                colorValue: 0xFFFFD60A,
                bgStyle: StudioCaptionBgStyle.lightPill,
              ),
            ],
            audioTracks: [
              audio(
                id: 'aud1',
                path: '/tmp/bgm.m4a',
                name: 'BGM.m4a',
                srcDur: 9000,
                offsetMs: 1000,
                trimStartMs: 500,
                trimEndMs: 7500,
                volume: 0.65,
                muted: false,
              ),
            ],
          );

          await store.saveProject(proj);
          final reloaded = StudioProjectStore(directoryOverride: tempDir);
          await reloaded.loadAll();
          final got = reloaded.byId('proj_f13e3');
          expect(got, isNotNull);
          expect(got!.captions, proj.captions);
          expect(got.audioTracks, proj.audioTracks);

          store.dispose();
          reloaded.dispose();
        } finally {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        }
      },
    );

    test(
      'legacy JSON without captions/audioTracks defaults to empty lists',
      () {
        const legacy = '''
      {
        "version": 1,
        "id": "p_old2",
        "name": "Lama",
        "aspectRatio": "original",
        "updatedAtMs": 1,
        "clips": []
      }
      ''';
        final parsed = StudioProject.decodeJson(legacy);
        expect(parsed, isNotNull);
        expect(parsed!.captions, isEmpty);
        expect(parsed.audioTracks, isEmpty);
        expect(parsed.hasActiveCaptions, isFalse);
        expect(parsed.hasActiveAudioTracks, isFalse);
        expect(parsed.hasCustomClipVolume, isFalse);
      },
    );

    test(
      'buildStudioFfmpegArgs handles baseline, captions, audio mixing, and clip mute/volume',
      () {
        final baseProject = StudioProject(
          id: 'p_base',
          name: 'Base',
          updatedAtMs: 0,
          clips: [
            _clip(id: 'c1', srcDur: 4000, hasAudio: true),
            _clip(id: 'c2', srcDur: 3000, hasAudio: true),
          ],
        );
        final baseArgs = buildStudioFfmpegArgs(
          project: baseProject,
          clips: baseProject.clips,
          outputPath: '/tmp/base.mp4',
          dims: (width: 1280, height: 720),
        );
        final baseGraph = baseArgs[baseArgs.indexOf('-filter_complex') + 1];
        expect(baseGraph, isNot(contains('amix=')));
        expect(baseGraph, isNot(contains('overlay=')));

        final composedProject = StudioProject(
          id: 'p_comp',
          name: 'Composed',
          updatedAtMs: 0,
          clips: [
            _clip(id: 'c1', srcDur: 4000, hasAudio: true).copyWith(volume: 0.0),
            _clip(id: 'c2', srcDur: 3000, hasAudio: true).copyWith(volume: 0.5),
          ],
          audioTracks: [
            audio(
              id: 'aud_ok',
              path: '/tmp/bgm.m4a',
              srcDur: 20000, // longer than 7000 ms project
              offsetMs: 1500,
              trimStartMs: 2000,
              trimEndMs: 18000,
              volume: 0.7,
            ),
            audio(id: 'aud_vault', path: '/tmp/vault/secret.glv', srcDur: 5000),
          ],
        );
        final composedArgs = buildStudioFfmpegArgs(
          project: composedProject,
          clips: composedProject.clips,
          outputPath: '/tmp/comp.mp4',
          dims: (width: 720, height: 1280),
          renderedCaptions: const [
            StudioRenderedCaption(
              path: '/tmp/cap0.png',
              startMs: 500,
              endMs: 2500,
              xPx: 120,
              yPx: 980,
            ),
          ],
        );
        final graph = composedArgs[composedArgs.indexOf('-filter_complex') + 1];
        expect(graph, contains('anullsrc=r=44100:cl=stereo:d=4.000[a0]'));
        expect(graph, contains('volume=0.500'));
        expect(graph, contains('volume=0.700'));
        expect(graph, contains('adelay=1500|1500'));
        expect(graph, contains('atrim=0:7.000'));
        expect(
          graph,
          contains(
            'amix=inputs=2:duration=first:dropout_transition=0:normalize=0[amix_out]',
          ),
        );
        expect(
          graph,
          contains(
            "overlay=x=120:y=980:enable='between(t,0.500,2.500)':eof_action=repeat:shortest=0",
          ),
        );
        expect(composedArgs, contains('/tmp/cap0.png'));
        expect(composedArgs, isNot(contains('/tmp/vault/secret.glv')));
        // Overflow audio truncated to remaining project duration (7.0 - 1.5 = 5.5 s).
        expect(composedArgs, contains('5.500'));
      },
    );

    testWidgets(
      'StudioTimeline displays caption and audio lanes with semantics',
      (tester) async {
        final project = StudioProject(
          id: 'p_ui',
          name: 'UI',
          updatedAtMs: 0,
          clips: [_clip(id: 'c1', srcDur: 5000)],
          captions: const [
            StudioCaptionItem(
              id: 'cap1',
              text: 'Judul Pembuka',
              startMs: 0,
              endMs: 2000,
            ),
          ],
          audioTracks: [
            audio(
              id: 'aud1',
              name: 'Lagu Latar.m4a',
              srcDur: 8000,
              offsetMs: 500,
            ),
          ],
        );

        StudioCaptionItem? tappedCap;
        StudioAudioTrack? tappedAudio;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StudioTimeline(
                project: project,
                selectedClipIndex: 0,
                missingClipIds: const {},
                missingAudioIds: const {},
                selectedCaptionId: 'cap1',
                playheadMs: 1000,
                onSelectClip: (_) {},
                onSeekGlobal: (_) {},
                onTrimPreview: (_, {startMs, endMs}) {},
                onTrimCommit: (_, {startMs, endMs}) {},
                onTrimCancel: () {},
                onTapCaption: (c) => tappedCap = c,
                onTapAudioTrack: (t) => tappedAudio = t,
              ),
            ),
          ),
        );

        expect(find.text('Judul Pembuka'), findsOneWidget);
        expect(find.text('Lagu Latar.m4a'), findsOneWidget);
        expect(find.bySemanticsLabel('Teks Judul Pembuka'), findsOneWidget);
        expect(find.bySemanticsLabel('Audio Lagu Latar.m4a'), findsOneWidget);

        await tester.tap(find.text('Judul Pembuka'));
        await tester.tap(find.text('Lagu Latar.m4a'));
        expect(tappedCap?.id, 'cap1');
        expect(tappedAudio?.id, 'aud1');
      },
    );

    testWidgets(
      'StudioCaptionSheet saves new caption and StudioAudioSheet commits clip mute',
      (tester) async {
        final project = StudioProject(
          id: 'p_sheet',
          name: 'Sheet',
          updatedAtMs: 0,
          clips: [_clip(id: 'c1', srcDur: 4000, hasAudio: true)],
        );

        StudioCaptionSheetResult? capResult;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: [
                    ElevatedButton(
                      onPressed: () async {
                        capResult = await showStudioCaptionSheet(
                          context,
                          project: project,
                          playheadMs: 500,
                          nextId: () => 'cap_new',
                        );
                      },
                      child: const Text('Buka Teks'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Buka Teks'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'Halo Dunia\nBaris 2');
        await tester.pump();
        await tester.tap(find.text('Simpan'));
        await tester.pumpAndSettle();

        expect(capResult, isA<StudioCaptionSave>());
        final saved = (capResult as StudioCaptionSave).item;
        expect(saved.id, 'cap_new');
        expect(saved.text, 'Halo Dunia\nBaris 2');
      },
    );

    testWidgets('StudioAudioSheet commits clip mute', (tester) async {
      final project = StudioProject(
        id: 'p_aud_sheet',
        name: 'Audio Sheet',
        updatedAtMs: 0,
        clips: [_clip(id: 'c1', srcDur: 4000, hasAudio: true)],
      );
      StudioProject? audioCommitted;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showStudioAudioSheet(
                  context,
                  project: project,
                  selectedClipIndex: 0,
                  missingAudioIds: const {},
                  nextId: () => 'aud_new',
                  onCommit: (p) => audioCommitted = p,
                ),
                child: const Text('Buka Audio'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka Audio'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Bisukan audio asli klip 1'));
      await tester.pump();
      await tester.tap(find.text('Terapkan'));
      await tester.pumpAndSettle();

      expect(audioCommitted, isNotNull);
      expect(audioCommitted!.clips.first.volume, 0.0);
    });
  });
}
