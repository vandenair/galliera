import 'dart:convert';

import 'package:media_kit/media_kit.dart';

import '../data/marathon_prefs_store.dart';
import 'video_tracks_helper.dart';

/// Satu chapter dari properti JSON `chapter-list` native `mpv`.
class MpvChapter {
  const MpvChapter({
    required this.title,
    required this.startMs,
    required this.endMs,
  });

  final String title;
  final int startMs;
  final int endMs;

  int get durationMs => (endMs - startMs).clamp(0, 1 << 30);
}

/// Batas wajar maksimum durasi chapter intro bila tidak ada chapter berikutnya.
const int kMaxFallbackIntroChapterMs = 240000; // 4 menit

/// Ambang durasi minimum video agar *Relative Skip* aktif (selaras Maraton F8).
const int kRelativeIntroMinVideoMs = 180000; // 3 menit

/// Jendela waktu awal video untuk menampilkan *Relative Skip* (cold open).
const int kRelativeIntroWindowEndMs = 300000; // 5 menit pertama

/// Lead-in kemunculan tombol `Lewati Intro` untuk hasil deteksi audio
/// (**Lapis 1b**), mengompensasi *fade-in* lagu, *smoothing window* 5 frame,
/// dan interval tick `player.stream.position`.
const int kAudioIntroLeadInMs = 1000;

/// Pola judul chapter intro/opening (case-insensitive, batas kata ketat agar
/// tidak *false positive* pada `Prologue`, `Episode`, `Hope`, `Stop`, dsb.).
final RegExp _introTitlePattern = RegExp(
  r'\b(?:opening\s+theme|opening\s+song|theme\s+song|title\s+sequence|opening|intro|op(?:\s*\d+)?)\b',
  caseSensitive: false,
);

/// Apakah judul chapter menandakan bagian intro/opening.
bool isIntroChapterTitle(String? rawTitle) {
  if (rawTitle == null) return false;
  final clean = rawTitle.trim();
  if (clean.isEmpty) return false;
  return _introTitlePattern.hasMatch(clean);
}

/// Parsing properti JSON `NativePlayer.getProperty('chapter-list')` dari `mpv`.
List<MpvChapter> parseMpvChaptersJson(String? rawJson, {int? videoDurationMs}) {
  if (rawJson == null || rawJson.trim().isEmpty) return const [];
  final Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } catch (_) {
    return const [];
  }
  if (decoded is! List) return const [];

  final rawEntries = <({String title, int startMs})>[];
  for (final item in decoded) {
    if (item is! Map) continue;
    final rawTime = item['time'];
    final seconds = rawTime is num
        ? rawTime.toDouble()
        : double.tryParse('$rawTime');
    if (seconds == null || seconds.isNaN || seconds.isInfinite || seconds < 0) {
      continue;
    }
    final title = (item['title'] as String?)?.trim() ?? '';
    rawEntries.add((title: title, startMs: (seconds * 1000).round()));
  }
  if (rawEntries.isEmpty) return const [];

  rawEntries.sort((a, b) => a.startMs.compareTo(b.startMs));

  final chapters = <MpvChapter>[];
  for (var i = 0; i < rawEntries.length; i++) {
    final current = rawEntries[i];
    final int endMs;
    if (i + 1 < rawEntries.length) {
      endMs = rawEntries[i + 1].startMs;
    } else {
      final cap = current.startMs + kMaxFallbackIntroChapterMs;
      endMs = videoDurationMs != null && videoDurationMs > current.startMs
          ? (videoDurationMs < cap ? videoDurationMs : cap)
          : cap;
    }
    if (endMs <= current.startMs) continue;
    chapters.add(
      MpvChapter(title: current.title, startMs: current.startMs, endMs: endMs),
    );
  }
  return chapters;
}

/// Temukan chapter intro/opening pertama dari daftar chapter video.
MpvChapter? findIntroChapter(List<MpvChapter> chapters) {
  for (final ch in chapters) {
    if (isIntroChapterTitle(ch.title) && ch.durationMs > 2000) {
      return ch;
    }
  }
  return null;
}

/// Format durasi intro singkat untuk label tombol (mis. `90000` → `'1:30'`).
String formatIntroDuration(int durationMs) {
  final totalSec = (durationMs / 1000).round().clamp(0, 86400);
  final m = totalSec ~/ 60;
  final s = totalSec % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

enum IntroSkipKind { chapter, audioDetected, relative }

class IntroSkipAction {
  const IntroSkipAction({
    required this.kind,
    required this.label,
    required this.targetMs,
  });

  final IntroSkipKind kind;
  final String label;
  final int targetMs;
}

/// Evaluasi Hybrid 3 Lapis untuk menentukan apakah tombol **Lewati Intro**
/// perlu ditampilkan pada posisi [positionMs] saat ini:
/// - **Lapis 1a:** Chapter MKV/MP4 otomatis (`useMkvChapters && introChapter`).
/// - **Lapis 1b:** Segmen intro hasil korelasi audio Rust (`detectedIntro`).
/// - **Lapis 2:** Fallback *Relative Skip* di 5 menit pertama (`introSkipEnabled`).
IntroSkipAction? evaluateIntroSkip({
  required int positionMs,
  required int durationMs,
  required bool introSkipEnabled,
  required int introDurationMs,
  required bool useMkvChapters,
  required MpvChapter? introChapter,
  MpvChapter? detectedIntro,
  required bool relativeDismissed,
}) {
  if (positionMs < 0) return null;

  // Lapis 1a: Chapter MKV/MP4 otomatis (prioritas utama bila tersedia).
  if (useMkvChapters && introChapter != null) {
    if (positionMs >= introChapter.startMs &&
        positionMs < introChapter.endMs - 1000) {
      return IntroSkipAction(
        kind: IntroSkipKind.chapter,
        label: 'Lewati Intro',
        targetMs: introChapter.endMs,
      );
    }
    return null;
  }

  // Lapis 1b: Hasil deteksi korelasi audio lintas episode (Rust ABI v5).
  if ((introSkipEnabled || useMkvChapters) && detectedIntro != null) {
    final leadStartMs = (detectedIntro.startMs - kAudioIntroLeadInMs).clamp(
      0,
      detectedIntro.startMs,
    );
    if (positionMs >= leadStartMs && positionMs < detectedIntro.endMs - 1000) {
      return IntroSkipAction(
        kind: IntroSkipKind.audioDetected,
        label: 'Lewati Intro',
        targetMs: detectedIntro.endMs,
      );
    }
    return null;
  }

  // Lapis 2: Fallback Relative Skip (+durasi intro) selama 5 menit pertama.
  if (!introSkipEnabled || relativeDismissed) return null;
  if (durationMs < kRelativeIntroMinVideoMs) return null;
  if (positionMs > kRelativeIntroWindowEndMs) return null;
  if (positionMs >= durationMs - 1000) return null;

  final clampedIntroMs = introDurationMs.clamp(
    AlbumMarathonPrefs.minIntroDurationMs,
    AlbumMarathonPrefs.maxIntroDurationMs,
  );
  final targetMs = (positionMs + clampedIntroMs).clamp(0, durationMs - 1000);
  if (targetMs <= positionMs + 500) return null;

  return IntroSkipAction(
    kind: IntroSkipKind.relative,
    label: 'Lewati Intro',
    targetMs: targetMs,
  );
}

/// Peta alias kode/nama bahasa agar pencocokan preferensi album fleksibel.
const Map<String, String> _canonicalLangAliases = {
  'id': 'id',
  'ind': 'id',
  'in': 'id',
  'indonesia': 'id',
  'bahasa indonesia': 'id',
  'en': 'en',
  'eng': 'en',
  'english': 'en',
  'inggris': 'en',
  'ja': 'ja',
  'jpn': 'ja',
  'jp': 'ja',
  'jepang': 'ja',
  'japanese': 'ja',
  'ko': 'ko',
  'kor': 'ko',
  'kr': 'ko',
  'korea': 'ko',
  'korean': 'ko',
  'zh': 'zh',
  'zho': 'zh',
  'chi': 'zh',
  'cmn': 'zh',
  'yue': 'zh',
  'mandarin': 'zh',
  'chinese': 'zh',
  'es': 'es',
  'spa': 'es',
  'spanyol': 'es',
  'spanish': 'es',
  'fr': 'fr',
  'fra': 'fr',
  'fre': 'fr',
  'prancis': 'fr',
  'french': 'fr',
  'de': 'de',
  'deu': 'de',
  'ger': 'de',
  'jerman': 'de',
  'german': 'de',
  'ms': 'ms',
  'msa': 'ms',
  'may': 'ms',
  'melayu': 'ms',
  'malay': 'ms',
  'th': 'th',
  'tha': 'th',
  'thailand': 'th',
  'thai': 'th',
  'vi': 'vi',
  'vie': 'vi',
  'vietnam': 'vi',
  'vietnamese': 'vi',
  'ar': 'ar',
  'ara': 'ar',
  'arab': 'ar',
  'arabic': 'ar',
};

String _normalizeLangToken(String raw) {
  final lower = raw.trim().toLowerCase();
  if (lower.isEmpty) return '';
  final primary = lower.split(RegExp(r'[-_]')).first;
  return _canonicalLangAliases[lower] ??
      _canonicalLangAliases[primary] ??
      primary;
}

bool _trackMatchesPreferredLang({
  required String? language,
  required String? title,
  required String preferred,
}) {
  final target = _normalizeLangToken(preferred);
  if (target.isEmpty) return false;

  if (language != null && language.trim().isNotEmpty) {
    final trackLang = _normalizeLangToken(language);
    if (trackLang == target) return true;
    final pretty = formatLanguageName(language);
    if (pretty != null && _normalizeLangToken(pretty) == target) return true;
  }

  if (title != null && title.trim().isNotEmpty) {
    final lowerTitle = title.toLowerCase();
    final lowerPref = preferred.trim().toLowerCase();
    if (lowerTitle.contains(lowerPref)) return true;
    final prettyTarget = formatLanguageName(target)?.toLowerCase();
    if (prettyTarget != null && lowerTitle.contains(prettyTarget)) return true;
  }
  return false;
}

/// Cari track audio pertama yang cocok dengan [preferredAudioLang].
AudioTrack? matchPreferredAudioTrack(
  List<AudioTrack> tracks,
  String? preferredAudioLang,
) {
  if (preferredAudioLang == null || preferredAudioLang.trim().isEmpty) {
    return null;
  }
  final real = filterAudioTracks(tracks);
  for (final track in real) {
    if (_trackMatchesPreferredLang(
      language: track.language,
      title: track.title,
      preferred: preferredAudioLang,
    )) {
      return track;
    }
  }
  return null;
}

/// Cari track subtitle yang cocok dengan [preferredSubLang], atau kembalikan
/// `SubtitleTrack.no()` bila bernilai `'off'`.
SubtitleTrack? matchPreferredSubtitleTrack(
  List<SubtitleTrack> tracks,
  String? preferredSubLang,
) {
  if (preferredSubLang == null || preferredSubLang.trim().isEmpty) {
    return null;
  }
  if (preferredSubLang.trim().toLowerCase() == AlbumMarathonPrefs.subOffValue) {
    return SubtitleTrack.no();
  }
  final real = filterSubtitleTracks(tracks);
  for (final track in real) {
    if (_trackMatchesPreferredLang(
      language: track.language,
      title: track.title,
      preferred: preferredSubLang,
    )) {
      return track;
    }
  }
  return null;
}
