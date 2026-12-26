import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:galliera/data/subtitle_picker.dart';
import 'package:galliera/player/video_tracks_helper.dart';

void main() {
  group('Ekstensi & nama dasar file subtitle', () {
    test('mengenali ekstensi yang didukung tanpa peka huruf besar/kecil', () {
      expect(isSupportedSubtitleFile('film.srt'), isTrue);
      expect(isSupportedSubtitleFile('/storage/emulated/0/Sub.ASS'), isTrue);
      expect(isSupportedSubtitleFile('anime.ssa'), isTrue);
      expect(isSupportedSubtitleFile('video.vtt'), isTrue);
      expect(isSupportedSubtitleFile('video.mp4'), isFalse);
      expect(isSupportedSubtitleFile('tanpa_ekstensi'), isFalse);
      expect(isSupportedSubtitleFile('.srt'), isFalse);
    });

    test('baseNameWithoutExtension memotong direktori & ekstensi terakhir', () {
      expect(baseNameWithoutExtension('/sdcard/Movies/Ep.01.mkv'), 'Ep.01');
      expect(baseNameWithoutExtension(r'C:\Videos\Clip.mp4'), 'Clip');
      expect(baseNameWithoutExtension('tanpa_titik'), 'tanpa_titik');
    });
  });

  group('Filter & formatter label track audio/subtitle', () {
    test(
      'filterAudioTracks dan filterSubtitleTracks membuang auto/no/kosong',
      () {
        final audios = filterAudioTracks([
          AudioTrack.auto(),
          AudioTrack.no(),
          const AudioTrack('', null, null),
          const AudioTrack('1', 'Utama', 'jpn', codec: 'aac', channelscount: 2),
          const AudioTrack('2', null, 'eng', codec: 'ac3', channelscount: 6),
        ]);
        expect(audios.map((t) => t.id), ['1', '2']);

        final subs = filterSubtitleTracks([
          SubtitleTrack.auto(),
          SubtitleTrack.no(),
          const SubtitleTrack('   ', null, null),
          const SubtitleTrack('1', null, 'ind', codec: 'ass'),
          const SubtitleTrack('2', 'Full Sub', 'eng', codec: 'subrip'),
        ]);
        expect(subs.map((t) => t.id), ['1', '2']);
      },
    );

    test(
      'formatSubtitleTrackLabel menghasilkan label ramah pengguna & fallback',
      () {
        expect(
          formatSubtitleTrackLabel(
            const SubtitleTrack('1', null, 'ind', codec: 'ass'),
            index: 0,
          ),
          'Indonesia (ASS)',
        );
        expect(
          formatSubtitleTrackLabel(
            const SubtitleTrack('2', 'Full Subtitle', 'eng', codec: 'subrip'),
            index: 1,
          ),
          'Full Subtitle · English (SRT)',
        );
        expect(
          formatSubtitleTrackLabel(
            const SubtitleTrack('3', 'external', 'und', codec: 'webvtt'),
            index: 2,
          ),
          'Track Subtitle 3 (VTT)',
        );
        expect(
          formatSubtitleTrackLabel(
            const SubtitleTrack('4', 'Subtitle Indonesia', 'id', codec: 'srt'),
            index: 3,
          ),
          'Subtitle Indonesia (SRT)',
        );
      },
    );

    test(
      'formatAudioTrackLabel menghasilkan label bahasa, codec, dan kanal',
      () {
        expect(
          formatAudioTrackLabel(
            const AudioTrack('1', null, 'jpn', codec: 'aac', channelscount: 2),
            index: 0,
          ),
          'Jepang · AAC 2.0',
        );
        expect(
          formatAudioTrackLabel(
            const AudioTrack(
              '2',
              'Commentary',
              'eng',
              codec: 'eac3',
              channels: '5.1(side)',
            ),
            index: 1,
          ),
          'Commentary · English · E-AC3 5.1',
        );
        expect(
          formatAudioTrackLabel(const AudioTrack('3', null, 'und'), index: 2),
          'Track Audio 3',
        );
      },
    );

    test('isSubtitleIndicatorActive menangani no, auto, dan track aktif', () {
      expect(isSubtitleIndicatorActive(SubtitleTrack.no()), isFalse);
      expect(isSubtitleIndicatorActive(SubtitleTrack.auto()), isFalse);
      expect(
        isSubtitleIndicatorActive(
          SubtitleTrack.auto(),
          visibleLines: const ['Halo dunia'],
        ),
        isTrue,
      );
      expect(
        isSubtitleIndicatorActive(const SubtitleTrack('1', null, 'ind')),
        isTrue,
      );
      expect(
        isSubtitleIndicatorActive(SubtitleTrack.uri('/tmp/sub.srt')),
        isTrue,
      );
    });
  });

  group('MediaSyncDelay & TrackSyncState (±0,1 dtk bebas float drift)', () {
    test('penjumlahan berulang tidak menghasilkan floating-point drift', () {
      var ms = 0;
      for (var i = 0; i < 3; i++) {
        ms = MediaSyncDelay.step(ms, 1);
      }
      expect(ms, 300);
      expect(MediaSyncDelay.toMpvProperty(ms), '0.3');
      expect(MediaSyncDelay.formatDisplay(ms), '+0,3 dtk');

      for (var i = 0; i < 7; i++) {
        ms = MediaSyncDelay.step(ms, -1);
      }
      expect(ms, -400);
      expect(MediaSyncDelay.toMpvProperty(ms), '-0.4');
      expect(MediaSyncDelay.formatDisplay(ms), '−0,4 dtk');

      ms = MediaSyncDelay.step(ms, 4);
      expect(ms, 0);
      expect(MediaSyncDelay.toMpvProperty(ms), '0');
      expect(MediaSyncDelay.formatDisplay(ms), '0,0 dtk');
    });

    test('batas clamp ±30,0 dtk dan snap ke kelipatan 100 ms', () {
      expect(MediaSyncDelay.step(29900, 5), 30000);
      expect(MediaSyncDelay.step(-29900, -5), -30000);
      expect(MediaSyncDelay.clampAndSnap(149), 100);
      expect(MediaSyncDelay.clampAndSnap(151), 200);
      expect(MediaSyncDelay.formatDisplay(30000), '+30,0 dtk');
      expect(MediaSyncDelay.formatDisplay(-30000), '−30,0 dtk');
    });

    test(
      'TrackSyncState mereset subDelayMs & audioDelayMs saat ganti video',
      () {
        final state = TrackSyncState();
        expect(state.stepSub(3), 300);
        expect(state.stepAudio(-2), -200);
        state.resetAll();
        expect(state.subDelayMs, 0);
        expect(state.audioDelayMs, 0);
      },
    );
  });

  group('Deteksi sidecar subtitle lokal', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('galliera_sub_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test(
      'hanya menemukan subtitle dengan nama dasar persis sama & non-kosong',
      () async {
        final video = File(
          '${tempDir.path}${Platform.pathSeparator}Episode 01.mkv',
        )..writeAsBytesSync([0, 1, 2]);
        final matchingSrt = File(
          '${tempDir.path}${Platform.pathSeparator}Episode 01.srt',
        )..writeAsStringSync('1\n00:00:00,000 --> 00:00:01,000\nHalo\n');
        final matchingAss = File(
          '${tempDir.path}${Platform.pathSeparator}episode 01.ASS',
        )..writeAsStringSync('[Script Info]\nTitle: Test\n');
        File(
          '${tempDir.path}${Platform.pathSeparator}Episode 01.vtt',
        ).writeAsStringSync(''); // kosong → diabaikan
        File(
          '${tempDir.path}${Platform.pathSeparator}Episode 02.srt',
        ).writeAsStringSync('lain'); // nama beda → diabaikan
        File(
          '${tempDir.path}${Platform.pathSeparator}Episode 01.txt',
        ).writeAsStringSync('bukan sub'); // ekstensi tak didukung

        final found = await SubtitlePickerService.detectSidecarSubtitles(
          video.path,
        );
        expect(found.map((f) => f.path).toSet(), {
          matchingAss.path,
          matchingSrt.path,
        });
        expect(found.every((f) => f.isSidecar), isTrue);
      },
    );
  });

  group('computeSubtitleLayout (posisi subtitle menempel frame video)', () {
    test('video landscape di layar portrait menempel di tepi bawah frame', () {
      final metrics = computeSubtitleLayout(
        viewport: const Size(400, 880),
        videoSize: const Size(1920, 1080),
        fit: BoxFit.contain,
        cinematicActive: false,
        cinematicBarPct: 0.10,
        safeBottom: 24,
      );
      // Tinggi video 16:9 pada lebar 400 = 225 -> bar bawah = (880-225)/2 = 327.5
      // + margin 12 = 339.5 dp.
      expect(metrics.bottomInset, closeTo(339.5, 0.5));
      expect(metrics.fontSize, closeTo(16.8, 0.5));
    });

    test(
      'video landscape di layar landscape duduk dekat safeBottom atau di atas kontrol',
      () {
        final hidden = computeSubtitleLayout(
          viewport: const Size(880, 400),
          videoSize: const Size(1920, 1080),
          fit: BoxFit.contain,
          cinematicActive: false,
          cinematicBarPct: 0.10,
          safeBottom: 16,
          controlsVisible: false,
        );
        expect(hidden.bottomInset, closeTo(28.0, 0.5));

        final visible = computeSubtitleLayout(
          viewport: const Size(880, 400),
          videoSize: const Size(1920, 1080),
          fit: BoxFit.contain,
          cinematicActive: false,
          cinematicBarPct: 0.10,
          safeBottom: 16,
          controlsVisible: true,
        );
        expect(visible.bottomInset, greaterThanOrEqualTo(124.0));
      },
    );

    test(
      'Mode Sinematik aktif mengangkat subtitle di atas bar hitam bawah',
      () {
        final metrics = computeSubtitleLayout(
          viewport: const Size(880, 400),
          videoSize: const Size(1920, 1080),
          fit: BoxFit.contain,
          cinematicActive: true,
          cinematicBarPct: 0.10,
          safeBottom: 0,
        );
        // bar bawah = 40 + margin 12 = 52 dp.
        expect(metrics.bottomInset, closeTo(52.0, 0.5));
      },
    );
  });

  group('parseMpvTracksJson & resolveEffectiveTracks (fallback resume)', () {
    test('mem-parsing JSON track-list native mpv termasuk selected track', () {
      const sampleJson = '''
      [
        {"id":1,"type":"video","codec":"h264","demux-w":1024,"demux-h":576,"selected":true,"default":true},
        {"id":1,"type":"audio","lang":"eng","title":"Main","codec":"aac","demux-channel-count":2,"demux-channels":"stereo","default":true,"selected":true},
        {"id":2,"type":"audio","lang":"eng","title":"Commentary","codec":"aac","demux-channel-count":1,"selected":false},
        {"id":1,"type":"sub","lang":"eng","codec":"subrip","default":true,"selected":false},
        {"id":2,"type":"sub","lang":"jpn","codec":"ass","selected":true}
      ]
      ''';

      final parsed = parseMpvTracksJson(sampleJson);
      expect(parsed, isNotNull);
      expect(filterAudioTracks(parsed!.tracks.audio).length, 2);
      expect(filterSubtitleTracks(parsed.tracks.subtitle).length, 2);
      expect(parsed.active.audio.id, '1');
      expect(parsed.active.audio.title, 'Main');
      expect(parsed.active.subtitle.id, '2');
      expect(parsed.active.subtitle.language, 'jpn');
    });

    test('resolveEffectiveTracks memakai native bila stream media_kit kosong saat resume', () {
      const emptyStream = Tracks();
      const nativeTracks = Tracks(
        audio: [
          AudioTrack('auto', null, null),
          AudioTrack('no', null, null),
          AudioTrack('1', 'Main', 'eng', codec: 'aac', channelscount: 2),
        ],
        subtitle: [
          SubtitleTrack('auto', null, null),
          SubtitleTrack('no', null, null),
          SubtitleTrack('1', null, 'ind', codec: 'srt'),
        ],
      );

      final resolved = resolveEffectiveTracks(emptyStream, nativeTracks);
      expect(filterAudioTracks(resolved.audio).single.id, '1');
      expect(filterSubtitleTracks(resolved.subtitle).single.language, 'ind');

      const emptyActive = Track();
      const nativeActive = Track(
        audio: AudioTrack('1', 'Main', 'eng'),
        subtitle: SubtitleTrack('1', null, 'ind'),
      );
      final active = resolveEffectiveActiveTrack(emptyActive, nativeActive);
      expect(active.audio.id, '1');
      expect(active.subtitle.id, '1');
    });

    test('parseMpvTracksJson mengembalikan null untuk input kosong/rusak', () {
      expect(parseMpvTracksJson(null), isNull);
      expect(parseMpvTracksJson(''), isNull);
      expect(parseMpvTracksJson('bukan json'), isNull);
      expect(parseMpvTracksJson('{}'), isNull);
    });
  });
}
