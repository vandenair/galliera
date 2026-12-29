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
}
