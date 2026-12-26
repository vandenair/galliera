import 'dart:convert';

import 'package:flutter/painting.dart';
import 'package:media_kit/media_kit.dart';

/// Ekstensi file subtitle eksternal yang didukung (`F11a-gvf`).
const Set<String> kSupportedSubtitleExtensions = {'srt', 'ass', 'ssa', 'vtt'};

/// Cek apakah nama/path file berakhiran ekstensi subtitle yang didukung.
bool isSupportedSubtitleFile(String nameOrPath) {
  final ext = subtitleExtensionOf(nameOrPath);
  return ext.isNotEmpty && kSupportedSubtitleExtensions.contains(ext);
}

/// Ekstensi huruf kecil tanpa titik (mis. `'srt'`), atau `''` bila tidak ada.
String subtitleExtensionOf(String nameOrPath) {
  final normalized = nameOrPath.replaceAll('\\', '/');
  final base = normalized.split('/').last;
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot == base.length - 1) return '';
  return base.substring(dot + 1).toLowerCase();
}

/// Nama dasar file tanpa direktori maupun ekstensi terakhir.
String baseNameWithoutExtension(String path) {
  final normalized = path.replaceAll('\\', '/');
  final base = normalized.split('/').last;
  final dot = base.lastIndexOf('.');
  if (dot <= 0) return base;
  return base.substring(0, dot);
}

/// Peta kode bahasa ISO 639-1 / 639-2 ke nama tampilan bahasa Indonesia.
const Map<String, String> _languageNames = {
  'id': 'Indonesia',
  'ind': 'Indonesia',
  'in': 'Indonesia',
  'en': 'English',
  'eng': 'English',
  'ja': 'Jepang',
  'jpn': 'Jepang',
  'ko': 'Korea',
  'kor': 'Korea',
  'zh': 'Mandarin',
  'zho': 'Mandarin',
  'chi': 'Mandarin',
  'cmn': 'Mandarin',
  'yue': 'Kanton',
  'es': 'Spanyol',
  'spa': 'Spanyol',
  'fr': 'Prancis',
  'fra': 'Prancis',
  'fre': 'Prancis',
  'de': 'Jerman',
  'deu': 'Jerman',
  'ger': 'Jerman',
  'ar': 'Arab',
  'ara': 'Arab',
  'ru': 'Rusia',
  'rus': 'Rusia',
  'pt': 'Portugis',
  'por': 'Portugis',
  'it': 'Italia',
  'ita': 'Italia',
  'th': 'Thailand',
  'tha': 'Thailand',
  'vi': 'Vietnam',
  'vie': 'Vietnam',
  'ms': 'Melayu',
  'msa': 'Melayu',
  'may': 'Melayu',
  'hi': 'Hindi',
  'hin': 'Hindi',
  'tr': 'Turki',
  'tur': 'Turki',
  'nl': 'Belanda',
  'nld': 'Belanda',
  'dut': 'Belanda',
  'pl': 'Polandia',
  'pol': 'Polandia',
  'sv': 'Swedia',
  'swe': 'Swedia',
  'tl': 'Tagalog',
  'tgl': 'Tagalog',
  'fil': 'Filipino',
};

/// Nama bahasa ramah pengguna dari kode bahasa `mpv`, atau `null` bila kosong
/// / tidak ditentukan (`und`).
String? formatLanguageName(String? rawCode) {
  if (rawCode == null) return null;
  final clean = rawCode.trim().toLowerCase();
  if (clean.isEmpty ||
      clean == 'und' ||
      clean == 'unknown' ||
      clean == 'auto') {
    return null;
  }
  final primary = clean.split(RegExp(r'[-_]')).first;
  return _languageNames[clean] ??
      _languageNames[primary] ??
      primary.toUpperCase();
}

/// Nama codec ramah pengguna untuk label track subtitle/audio.
String? formatCodecLabel(String? rawCodec) {
  if (rawCodec == null) return null;
  final clean = rawCodec.trim().toLowerCase();
  if (clean.isEmpty) return null;

  switch (clean) {
    case 'subrip':
    case 'srt':
      return 'SRT';
    case 'ass':
      return 'ASS';
    case 'ssa':
      return 'SSA';
    case 'webvtt':
    case 'vtt':
      return 'VTT';
    case 'hdmv_pgs_subtitle':
    case 'pgssub':
    case 'pgs':
      return 'PGS';
    case 'dvd_subtitle':
    case 'dvdsub':
      return 'VobSub';
    case 'mov_text':
      return 'TX3G';
    case 'dvb_subtitle':
    case 'dvbsub':
      return 'DVB';
    case 'aac':
      return 'AAC';
    case 'ac3':
      return 'AC3';
    case 'eac3':
    case 'e-ac3':
      return 'E-AC3';
    case 'dts':
    case 'dca':
      return 'DTS';
    case 'opus':
      return 'Opus';
    case 'flac':
      return 'FLAC';
    case 'mp3':
    case 'mp3float':
      return 'MP3';
    case 'vorbis':
      return 'Vorbis';
    case 'truehd':
      return 'TrueHD';
    case 'alac':
      return 'ALAC';
  }
  if (clean.startsWith('pcm_')) return 'PCM';
  if (clean.length <= 8) return clean.toUpperCase();
  return null;
}

/// Format tata letak kanal audio (mis. `2.0`, `5.1`).
String? formatAudioChannels(int? count, String? rawChannels) {
  if (count != null && count > 0) {
    return switch (count) {
      1 => '1.0',
      2 => '2.0',
      3 => '2.1',
      6 => '5.1',
      8 => '7.1',
      _ => '$count ch',
    };
  }
  final clean = rawChannels?.trim().toLowerCase() ?? '';
  if (clean.isEmpty) return null;
  if (clean == 'mono') return '1.0';
  if (clean == 'stereo') return '2.0';
  if (clean.startsWith('5.1')) return '5.1';
  if (clean.startsWith('7.1')) return '7.1';
  if (clean.startsWith('2.1')) return '2.1';
  return rawChannels!.trim();
}

bool _isPseudoTrackId(String id) {
  final clean = id.trim().toLowerCase();
  return clean.isEmpty || clean == 'auto' || clean == 'no';
}

/// Saring track audio asli dari daftar `media_kit` (buang `auto`, `no`, kosong).
List<AudioTrack> filterAudioTracks(List<AudioTrack> tracks) => [
  for (final t in tracks)
    if (!_isPseudoTrackId(t.id)) t,
];

/// Saring track subtitle asli dari daftar `media_kit` (buang `auto`, `no`, kosong).
List<SubtitleTrack> filterSubtitleTracks(List<SubtitleTrack> tracks) => [
  for (final t in tracks)
    if (!_isPseudoTrackId(t.id)) t,
];

/// Label ramah pengguna untuk satu track subtitle, mis. `"Indonesia (ASS)"`
/// atau `"Signs & Songs · English (SRT)"`.
String formatSubtitleTrackLabel(SubtitleTrack track, {required int index}) {
  final rawTitle = track.title?.trim() ?? '';
  final title = rawTitle.isEmpty || rawTitle.toLowerCase() == 'external'
      ? null
      : rawTitle;
  final lang = formatLanguageName(track.language);
  final codec = formatCodecLabel(track.codec);

  final mainParts = <String>[];
  if (title != null) mainParts.add(title);
  if (lang != null && (title == null || !_containsIgnoreCase(title, lang))) {
    mainParts.add(lang);
  }
  final main = mainParts.isEmpty
      ? 'Track Subtitle ${index + 1}'
      : mainParts.join(' · ');

  if (codec != null && !_containsIgnoreCase(main, codec)) {
    return '$main ($codec)';
  }
  return main;
}

/// Label ramah pengguna untuk satu track audio, mis. `"Jepang · AAC 2.0"`
/// atau `"Track Audio 1 · AAC 2.0"`.
String formatAudioTrackLabel(AudioTrack track, {required int index}) {
  final rawTitle = track.title?.trim() ?? '';
  final title = rawTitle.isEmpty ? null : rawTitle;
  final lang = formatLanguageName(track.language);
  final codec = formatCodecLabel(track.codec);
  final channels = formatAudioChannels(track.channelscount, track.channels);

  final mainParts = <String>[];
  if (title != null) mainParts.add(title);
  if (lang != null && (title == null || !_containsIgnoreCase(title, lang))) {
    mainParts.add(lang);
  }
  final main = mainParts.isEmpty
      ? 'Track Audio ${index + 1}'
      : mainParts.join(' · ');

  final techParts = <String>[?codec, ?channels];
  if (techParts.isEmpty) return main;
  return '$main · ${techParts.join(' ')}';
}

bool _containsIgnoreCase(String haystack, String needle) =>
    haystack.toLowerCase().contains(needle.toLowerCase());

/// Hasil parsing properti JSON `track-list` langsung dari native `mpv`.
typedef ParsedMpvTracks = ({Tracks tracks, Track active});

/// Parsing string JSON dari `NativePlayer.getProperty('track-list')` menjadi
/// [Tracks] dan [Track] aktif. Dipakai sebagai fallback bila `media_kit`
/// melewatkan event observasi `track-list` (mis. saat membuka video dengan
/// `Media(path, start: resume)`).
ParsedMpvTracks? parseMpvTracksJson(String? rawJson) {
  if (rawJson == null || rawJson.trim().isEmpty) return null;
  final Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } catch (_) {
    return null;
  }
  if (decoded is! List) return null;

  final video = <VideoTrack>[VideoTrack.auto(), VideoTrack.no()];
  final audio = <AudioTrack>[AudioTrack.auto(), AudioTrack.no()];
  final subtitle = <SubtitleTrack>[SubtitleTrack.auto(), SubtitleTrack.no()];

  VideoTrack? selectedVideo;
  AudioTrack? selectedAudio;
  SubtitleTrack? selectedSub;

  for (final item in decoded) {
    if (item is! Map) continue;
    final id = item['id']?.toString() ?? '';
    final type = item['type']?.toString() ?? '';
    if (id.isEmpty || type.isEmpty) continue;

    final title = item['title'] as String?;
    final lang = item['lang'] as String?;
    final codec = item['codec'] as String?;
    final decoder = item['decoder-desc'] as String?;
    final isDefault = item['default'] as bool?;
    final isSelected = item['selected'] == true;
    final channelCount = (item['demux-channel-count'] as num?)?.toInt();
    final channels = item['demux-channels'] as String?;

    switch (type) {
      case 'video':
        final track = VideoTrack(
          id,
          title,
          lang,
          isDefault: isDefault,
          codec: codec,
          decoder: decoder,
          w: (item['demux-w'] as num?)?.toInt(),
          h: (item['demux-h'] as num?)?.toInt(),
        );
        video.add(track);
        if (isSelected) selectedVideo = track;
      case 'audio':
        final track = AudioTrack(
          id,
          title,
          lang,
          isDefault: isDefault,
          codec: codec,
          decoder: decoder,
          channelscount: channelCount,
          channels: channels,
          samplerate: (item['demux-samplerate'] as num?)?.toInt(),
        );
        audio.add(track);
        if (isSelected) selectedAudio = track;
      case 'sub':
        final track = SubtitleTrack(
          id,
          title,
          lang,
          isDefault: isDefault,
          codec: codec,
          decoder: decoder,
        );
        subtitle.add(track);
        if (isSelected) selectedSub = track;
    }
  }

  return (
    tracks: Tracks(video: video, audio: audio, subtitle: subtitle),
    active: Track(
      video: selectedVideo ?? VideoTrack.auto(),
      audio: selectedAudio ?? AudioTrack.auto(),
      subtitle: selectedSub ?? SubtitleTrack.no(),
    ),
  );
}

/// Pilih sumber [Tracks] terbaik antara stream `media_kit` dan hasil query
/// langsung `mpv` (`track-list`), menghindari kondisi daftar kosong saat resume.
Tracks resolveEffectiveTracks(Tracks streamTracks, Tracks? nativeTracks) {
  if (nativeTracks == null) return streamTracks;
  final streamHasReal =
      filterAudioTracks(streamTracks.audio).isNotEmpty ||
      filterSubtitleTracks(streamTracks.subtitle).isNotEmpty;
  if (streamHasReal) return streamTracks;
  final nativeHasReal =
      filterAudioTracks(nativeTracks.audio).isNotEmpty ||
      filterSubtitleTracks(nativeTracks.subtitle).isNotEmpty;
  return nativeHasReal ? nativeTracks : streamTracks;
}

/// Pilih [Track] aktif terbaik dengan fallback dari `nativeActive` bila stream
/// `media_kit` masih bernilai `auto`/kosong.
Track resolveEffectiveActiveTrack(Track streamActive, Track? nativeActive) {
  if (nativeActive == null) return streamActive;
  final audio = streamActive.audio.id == 'auto' || streamActive.audio.id.isEmpty
      ? nativeActive.audio
      : streamActive.audio;
  final subtitle =
      streamActive.subtitle.id == 'auto' || streamActive.subtitle.id.isEmpty
      ? nativeActive.subtitle
      : streamActive.subtitle;
  return streamActive.copyWith(audio: audio, subtitle: subtitle);
}

/// Apakah sebuah [SubtitleTrack] sedang dipilih aktif oleh pengguna/pemutar
/// (bukan `no` dan bukan kosong; untuk `auto` dianggap aktif hanya bila ada
/// baris subtitle yang sedang tampil).
bool isSubtitleIndicatorActive(
  SubtitleTrack selected, {
  List<String> visibleLines = const [],
}) {
  final id = selected.id.trim().toLowerCase();
  if (id.isEmpty || id == 'no') return false;
  if (id == 'auto') {
    return visibleLines.any((line) => line.trim().isNotEmpty);
  }
  return true;
}

/// Kalkulasi offset sinkronisasi `±0,1 dtk` berbasis integer milidetik agar
/// bebas *floating-point drift* (mis. tidak pernah muncul `0.30000000000000004`).
abstract final class MediaSyncDelay {
  static const int stepMs = 100;
  static const int minMs = -30000;
  static const int maxMs = 30000;

  /// Normalisasi nilai milidetik agar selalu kelipatan [stepMs] di rentang aman.
  static int clampAndSnap(int delayMs) {
    final snapped = (delayMs / stepMs).round() * stepMs;
    return snapped.clamp(minMs, maxMs);
  }

  /// Geser offset sebesar [deltaSteps] × `0,1 dtk` (mis. `-1` atau `+1`).
  static int step(int currentMs, int deltaSteps) =>
      clampAndSnap(currentMs + deltaSteps * stepMs);

  /// Representasi string properti native `mpv` (`sub-delay` / `audio-delay`)
  /// dalam satuan detik.
  static String toMpvProperty(int delayMs) {
    final snapped = clampAndSnap(delayMs);
    if (snapped == 0) return '0';
    return (snapped / 1000).toStringAsFixed(1);
  }

  /// Representasi tampilan bahasa Indonesia (koma desimal + tanda minus tipografis).
  static String formatDisplay(int delayMs) {
    final snapped = clampAndSnap(delayMs);
    if (snapped == 0) return '0,0 dtk';
    final absVal = (snapped.abs() / 1000)
        .toStringAsFixed(1)
        .replaceAll('.', ',');
    final sign = snapped > 0 ? '+' : '−';
    return '$sign$absVal dtk';
  }
}

/// State ringan sinkronisasi delay per sesi video; otomatis reset ke `0`
/// saat berpindah ke video/episode baru.
class TrackSyncState {
  int subDelayMs = 0;
  int audioDelayMs = 0;

  int stepSub(int deltaSteps) {
    subDelayMs = MediaSyncDelay.step(subDelayMs, deltaSteps);
    return subDelayMs;
  }

  int stepAudio(int deltaSteps) {
    audioDelayMs = MediaSyncDelay.step(audioDelayMs, deltaSteps);
    return audioDelayMs;
  }

  void resetAll() {
    subDelayMs = 0;
    audioDelayMs = 0;
  }
}

/// Hasil kalkulasi tata letak overlay subtitle yang menempel pada tepi bawah
/// *frame video yang benar-benar tampil* (bukan selalu di bar hitam bawah layar).
class SubtitleLayoutMetrics {
  const SubtitleLayoutMetrics({
    required this.bottomInset,
    required this.horizontalInset,
    required this.fontSize,
  });

  final double bottomInset;
  final double horizontalInset;
  final double fontSize;
}

/// Menghitung posisi & ukuran subtitle agar selalu berada di bagian bawah frame
/// video yang tampil (termasuk video landscape yang diputar dalam layar portrait,
/// maupun saat Mode Sinematik aktif).
SubtitleLayoutMetrics computeSubtitleLayout({
  required Size viewport,
  required Size videoSize,
  required BoxFit fit,
  required bool cinematicActive,
  required double cinematicBarPct,
  required double safeBottom,
  double safeHorizontal = 16.0,
  bool controlsVisible = false,
  double frameMargin = 12.0,
  double controlsBottomClearance = 108.0,
}) {
  if (viewport.width <= 0 || viewport.height <= 0) {
    return SubtitleLayoutMetrics(
      bottomInset: safeBottom + frameMargin,
      horizontalInset: safeHorizontal,
      fontSize: 16.0,
    );
  }

  final effectiveFit = fit == BoxFit.fill && cinematicActive
      ? BoxFit.cover
      : fit;

  double renderedWidth = viewport.width;
  double renderedBottomGap = 0.0;

  if (videoSize.width > 0 && videoSize.height > 0 && !cinematicActive) {
    final fitted = applyBoxFit(effectiveFit, videoSize, viewport).destination;
    renderedWidth = fitted.width.clamp(1.0, viewport.width);
    if (fitted.height < viewport.height) {
      renderedBottomGap = (viewport.height - fitted.height) / 2.0;
    }
  } else if (cinematicActive) {
    renderedBottomGap = viewport.height * cinematicBarPct.clamp(0.0, 0.45);
  }

  final frameBottomInset = renderedBottomGap + frameMargin;
  final safeMinInset = safeBottom + frameMargin;
  final controlsMinInset = controlsVisible
      ? safeBottom + controlsBottomClearance
      : 0.0;

  final bottomInset = [
    frameBottomInset,
    safeMinInset,
    controlsMinInset,
  ].reduce((a, b) => a > b ? a : b);

  // Jaga agar subtitle tidak melebihi tepi kiri/kanan video saat video sempit
  // maupun saat viewport sangat kecil seperti jendela PiP.
  final upper = viewport.width * 0.25;
  final sideGap = ((viewport.width - renderedWidth) / 2.0).clamp(0.0, upper);
  final effectiveSafeH = safeHorizontal > upper ? upper : safeHorizontal;
  final horizontalInset = (sideGap + 12.0).clamp(effectiveSafeH, upper);

  // Skala font proporsional terhadap lebar frame video yang tampil.
  final fontSize = (renderedWidth * 0.042).clamp(13.0, 22.0);

  return SubtitleLayoutMetrics(
    bottomInset: bottomInset,
    horizontalInset: horizontalInset,
    fontSize: fontSize,
  );
}
