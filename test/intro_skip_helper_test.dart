import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:galliera/data/marathon_prefs_store.dart';
import 'package:galliera/player/intro_skip_helper.dart';

void main() {
  group('isIntroChapterTitle', () {
    test('mengenali judul chapter intro/opening yang valid', () {
      for (final title in [
        'OP',
        'OP 1',
        'OP2',
        'Opening',
        'Intro',
        'Opening Theme',
        'Opening Song',
        'Theme Song',
        'Title Sequence',
        'Chapter 2: Opening',
        'intro - Part A',
      ]) {
        expect(
          isIntroChapterTitle(title),
          isTrue,
          reason: 'Harus cocok: $title',
        );
      }
    });

    test(
      'tidak false positive pada Prologue, Episode, Outro, Hope, Stop, dsb.',
      () {
        for (final title in [
          'Prologue',
          'Episode 1',
          'Episode Start',
          'Outro',
          'Ending',
          'ED',
          'ED 1',
          'Hope',
          'Stop',
          'Recap',
          'Preview',
          'Part A',
          'Introduction',
          'Open Door',
          '',
          null,
        ]) {
          expect(
            isIntroChapterTitle(title),
            isFalse,
            reason: 'Tidak boleh cocok: $title',
          );
        }
      },
    );
  });

  group('parseMpvChaptersJson & findIntroChapter', () {
    test(
      'mem-parsing chapter JSON mpv dan menghitung rentang endMs dari chapter berikutnya',
      () {
        const rawJson = '''
      [
        {"title": "Prologue", "time": 0.0},
        {"title": "Opening Theme", "time": 65.5},
        {"title": "Part A", "time": 155.5},
        {"title": "Ending", "time": 1290.0}
      ]
      ''';
        final chapters = parseMpvChaptersJson(
          rawJson,
          videoDurationMs: 1440000,
        );
        expect(chapters.length, 4);

        final intro = findIntroChapter(chapters);
        expect(intro, isNotNull);
        expect(intro!.title, 'Opening Theme');
        expect(intro.startMs, 65500);
        expect(intro.endMs, 155500);
        expect(intro.durationMs, 90000);
      },
    );

    test('membatasi chapter intro tanpa chapter berikutnya maks 4 menit', () {
      const rawJson = '[{"title": "Intro", "time": 10.0}]';
      final chapters = parseMpvChaptersJson(rawJson, videoDurationMs: 1200000);
      final intro = findIntroChapter(chapters);
      expect(intro, isNotNull);
      expect(intro!.startMs, 10000);
      expect(intro.endMs, 10000 + kMaxFallbackIntroChapterMs);
    });

    test('mengembalikan list kosong untuk JSON kosong atau rusak', () {
      expect(parseMpvChaptersJson(null), isEmpty);
      expect(parseMpvChaptersJson(''), isEmpty);
      expect(parseMpvChaptersJson('bukan json'), isEmpty);
      expect(parseMpvChaptersJson('{}'), isEmpty);
    });
  });

  group('evaluateIntroSkip (Hybrid 2 Lapis)', () {
    const sampleIntro = MpvChapter(title: 'OP', startMs: 60000, endMs: 150000);

    test('Lapis 1 (Chapter MKV) diprioritaskan daripada Relative Skip', () {
      final action = evaluateIntroSkip(
        positionMs: 75000,
        durationMs: 1440000,
        introSkipEnabled: true,
        introDurationMs: 45000,
        useMkvChapters: true,
        introChapter: sampleIntro,
        relativeDismissed: false,
      );
      expect(action, isNotNull);
      expect(action!.kind, IntroSkipKind.chapter);
      expect(action.label, 'Lewati Intro');
      expect(action.targetMs, 150000);

      // Di luar rentang chapter (mis. 1 detik sebelum akhir atau di cold open)
      expect(
        evaluateIntroSkip(
          positionMs: 149500,
          durationMs: 1440000,
          introSkipEnabled: true,
          introDurationMs: 90000,
          useMkvChapters: true,
          introChapter: sampleIntro,
          relativeDismissed: false,
        ),
        isNull,
      );
      expect(
        evaluateIntroSkip(
          positionMs: 10000,
          durationMs: 1440000,
          introSkipEnabled: true,
          introDurationMs: 90000,
          useMkvChapters: true,
          introChapter: sampleIntro,
          relativeDismissed: false,
        ),
        isNull,
      );
    });

    test(
      'Lapis 2 (Relative Skip) aktif di 5 menit pertama untuk video >= 3 menit',
      () {
        final action = evaluateIntroSkip(
          positionMs: 45000,
          durationMs: 1200000,
          introSkipEnabled: true,
          introDurationMs: 90000,
          useMkvChapters: true,
          introChapter: null,
          relativeDismissed: false,
        );
        expect(action, isNotNull);
        expect(action!.kind, IntroSkipKind.relative);
        expect(action.label, 'Lewati Intro');
        expect(action.targetMs, 135000);

        // Lewat 5 menit pertama -> tersembunyi.
        expect(
          evaluateIntroSkip(
            positionMs: 300001,
            durationMs: 1200000,
            introSkipEnabled: true,
            introDurationMs: 90000,
            useMkvChapters: true,
            introChapter: null,
            relativeDismissed: false,
          ),
          isNull,
        );

        // Video < 3 menit -> tidak tampil.
        expect(
          evaluateIntroSkip(
            positionMs: 10000,
            durationMs: 179000,
            introSkipEnabled: true,
            introDurationMs: 90000,
            useMkvChapters: true,
            introChapter: null,
            relativeDismissed: false,
          ),
          isNull,
        );

        // Sudah dipakai (dismissed) -> tidak tampil lagi di episode itu.
        expect(
          evaluateIntroSkip(
            positionMs: 50000,
            durationMs: 1200000,
            introSkipEnabled: true,
            introDurationMs: 90000,
            useMkvChapters: true,
            introChapter: null,
            relativeDismissed: true,
          ),
          isNull,
        );

        // Target di-clamp ke duration - 1000 ms.
        final clamped = evaluateIntroSkip(
          positionMs: 170000,
          durationMs: 185000,
          introSkipEnabled: true,
          introDurationMs: 90000,
          useMkvChapters: true,
          introChapter: null,
          relativeDismissed: false,
        );
        expect(clamped, isNotNull);
        expect(clamped!.targetMs, 184000);
      },
    );

    test(
      'prioritas Lapis 1a (Chapter MKV) > Lapis 1b (Audio) > Lapis 2 (Relative)',
      () {
        const audioIntro = MpvChapter(
          title: 'Intro (Audio)',
          startMs: 30000,
          endMs: 120000,
        );

        // Saat Chapter MKV ada, Lapis 1a menang atas Lapis 1b.
        final chWins = evaluateIntroSkip(
          positionMs: 75000,
          durationMs: 1440000,
          introSkipEnabled: true,
          introDurationMs: 90000,
          useMkvChapters: true,
          introChapter: sampleIntro,
          detectedIntro: audioIntro,
          relativeDismissed: false,
        );
        expect(chWins?.kind, IntroSkipKind.chapter);
        expect(chWins?.targetMs, 150000);

        // Tanpa Chapter MKV, Lapis 1b (hasil audio Rust) dipakai.
        final audioWins = evaluateIntroSkip(
          positionMs: 45000,
          durationMs: 1440000,
          introSkipEnabled: true,
          introDurationMs: 45000,
          useMkvChapters: true,
          introChapter: null,
          detectedIntro: audioIntro,
          relativeDismissed: false,
        );
        expect(audioWins?.kind, IntroSkipKind.audioDetected);
        expect(audioWins?.label, 'Lewati Intro');
        expect(audioWins?.targetMs, 120000);

        // Muncul 1 detik lebih awal (lead-in) untuk kompensasi fade-in/tick.
        final leadIn = evaluateIntroSkip(
          positionMs: 29000,
          durationMs: 1440000,
          introSkipEnabled: true,
          introDurationMs: 90000,
          useMkvChapters: true,
          introChapter: null,
          detectedIntro: audioIntro,
          relativeDismissed: false,
        );
        expect(leadIn?.kind, IntroSkipKind.audioDetected);
        expect(leadIn?.targetMs, 120000);

        // Sebelum lead-in tetap null (tidak jatuh ke Relative Skip).
        final beforeLeadIn = evaluateIntroSkip(
          positionMs: 28500,
          durationMs: 1440000,
          introSkipEnabled: true,
          introDurationMs: 90000,
          useMkvChapters: true,
          introChapter: null,
          detectedIntro: audioIntro,
          relativeDismissed: false,
        );
        expect(beforeLeadIn, isNull);

        // Di luar rentang Lapis 1b tidak jatuh kembali ke Relative Skip.
        final outsideAudio = evaluateIntroSkip(
          positionMs: 10000,
          durationMs: 1440000,
          introSkipEnabled: true,
          introDurationMs: 90000,
          useMkvChapters: true,
          introChapter: null,
          detectedIntro: audioIntro,
          relativeDismissed: false,
        );
        expect(outsideAudio, isNull);
      },
    );

    test('formatIntroDuration memformat menit:detik rapi', () {
      expect(formatIntroDuration(45000), '0:45');
      expect(formatIntroDuration(60000), '1:00');
      expect(formatIntroDuration(90000), '1:30');
      expect(formatIntroDuration(120000), '2:00');
    });
  });

  group('matchPreferredAudioTrack & matchPreferredSubtitleTrack', () {
    final audios = [
      AudioTrack.auto(),
      AudioTrack.no(),
      const AudioTrack('1', 'English Dub', 'eng'),
      const AudioTrack('2', 'Original', 'jpn'),
    ];
    final subs = [
      SubtitleTrack.auto(),
      SubtitleTrack.no(),
      const SubtitleTrack('1', 'Full Sub', 'eng'),
      const SubtitleTrack('2', 'Terjemahan Indonesia', 'und'),
    ];

    test('mencocokkan kode ISO maupun nama bahasa Indonesia/Inggris', () {
      expect(matchPreferredAudioTrack(audios, 'ja')?.id, '2');
      expect(matchPreferredAudioTrack(audios, 'Jepang')?.id, '2');
      expect(matchPreferredAudioTrack(audios, 'en')?.id, '1');
      expect(matchPreferredAudioTrack(audios, 'kor'), isNull);

      expect(matchPreferredSubtitleTrack(subs, 'id')?.id, '2');
      expect(matchPreferredSubtitleTrack(subs, 'english')?.id, '1');
      expect(matchPreferredSubtitleTrack(subs, 'jpn'), isNull);
    });

    test('preferred_sub_lang off mengembalikan SubtitleTrack.no()', () {
      final matched = matchPreferredSubtitleTrack(
        subs,
        AlbumMarathonPrefs.subOffValue,
      );
      expect(matched, isNotNull);
      expect(matched!.id, 'no');
    });
  });
}
