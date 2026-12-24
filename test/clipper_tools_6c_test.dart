import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/media_edit.dart';
import 'package:galliera/data/media_saver.dart';
import 'package:galliera/data/media_tools.dart';

void main() {
  group('InfoFormat (6C)', () {
    test('fps memformat nilai bulat dan desimal dengan koma', () {
      expect(InfoFormat.fps(0), '—');
      expect(InfoFormat.fps(-1), '—');
      expect(InfoFormat.fps(double.nan), '—');
      expect(InfoFormat.fps(30), '30 fps');
      expect(InfoFormat.fps(59.995), '60 fps');
      expect(InfoFormat.fps(59.94), '59,94 fps');
      expect(InfoFormat.fps(29.97), '29,97 fps');
      expect(InfoFormat.fps(23.976), '23,98 fps');
    });

    test('bitrate memformat Kbps dan Mbps', () {
      expect(InfoFormat.bitrate(0), '—');
      expect(InfoFormat.bitrate(-500), '—');
      expect(InfoFormat.bitrate(850000), '850 Kbps');
      expect(InfoFormat.bitrate(14200000), '14,2 Mbps');
      expect(InfoFormat.bitrate(20000000), '20 Mbps');
    });
  });

  group('VideoTechInfo', () {
    test('parseFrameRate membaca pecahan dan angka tunggal', () {
      expect(VideoTechInfo.parseFrameRate(null), isNull);
      expect(VideoTechInfo.parseFrameRate(''), isNull);
      expect(VideoTechInfo.parseFrameRate('0/0'), isNull);
      expect(VideoTechInfo.parseFrameRate('30/0'), isNull);
      expect(VideoTechInfo.parseFrameRate('60/1'), 60.0);
      expect(VideoTechInfo.parseFrameRate('24'), 24.0);
      expect(
        VideoTechInfo.parseFrameRate('30000/1001'),
        closeTo(29.97, 0.001),
      );
    });

    test('formatCodec memetakan codec umum dan fallback uppercase', () {
      expect(VideoTechInfo.formatCodec(null), isNull);
      expect(VideoTechInfo.formatCodec('unknown'), isNull);
      expect(VideoTechInfo.formatCodec('h264'), 'H.264');
      expect(VideoTechInfo.formatCodec('avc1'), 'H.264');
      expect(VideoTechInfo.formatCodec('hevc'), 'HEVC');
      expect(VideoTechInfo.formatCodec('h265'), 'HEVC');
      expect(VideoTechInfo.formatCodec('vp9'), 'VP9');
      expect(VideoTechInfo.formatCodec('av1'), 'AV1');
      expect(VideoTechInfo.formatCodec('aac'), 'AAC');
      expect(VideoTechInfo.formatCodec('opus'), 'Opus');
      expect(VideoTechInfo.formatCodec('mpeg2video'), 'MPEG2VIDEO');
    });

    test('formatSummary menggabungkan metadata yang tersedia', () {
      const empty = VideoTechInfo();
      expect(empty.formatSummary(), '—');

      const full = VideoTechInfo(
        videoCodec: 'hevc',
        audioCodec: 'aac',
        fps: 59.995,
        bitrateBps: 14200000,
        hasAudio: true,
      );
      expect(full.formatSummary(), 'HEVC · 60 fps · 14,2 Mbps · AAC');

      const partial = VideoTechInfo(
        videoCodec: 'h264',
        fps: 29.97,
        hasAudio: false,
      );
      expect(partial.formatSummary(), 'H.264 · 29,97 fps');
    });
  });

  group('MediaSaver.buildAudioFileName', () {
    test('mengganti ekstensi video menjadi .m4a', () {
      expect(MediaSaver.buildAudioFileName('Liburan.mp4'), 'Liburan.m4a');
      expect(
        MediaSaver.buildAudioFileName('clip.final.mov'),
        'clip.final.m4a',
      );
      expect(MediaSaver.buildAudioFileName('tanpa_ekstensi'), 'tanpa_ekstensi.m4a');
    });

    test('fallback saat nama kosong', () {
      expect(MediaSaver.buildAudioFileName(null), matches(r'^Audio_\d+\.m4a$'));
      expect(MediaSaver.buildAudioFileName('   '), matches(r'^Audio_\d+\.m4a$'));
    });
  });
}
