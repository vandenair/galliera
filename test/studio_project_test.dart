import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/features/studio/studio_exporter.dart';
import 'package:galliera/features/studio/studio_project_models.dart';
import 'package:galliera/features/studio/studio_project_store.dart';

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
}
