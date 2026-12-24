import 'package:photo_manager/photo_manager.dart';

/// Cara mengelompokkan grid berdasarkan tanggal.
enum DateGrouping {
  day('Hari'),
  month('Bulan'),
  year('Tahun');

  const DateGrouping(this.label);

  final String label;
}

class DateSection {
  const DateSection({
    required this.day,
    required this.label,
    required this.assets,
  });

  final DateTime day;
  final String label;
  final List<AssetEntity> assets;
}

class StoryCluster {
  const StoryCluster({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.assets,
  });

  final String id;
  final String title;
  final String subtitle;
  final List<AssetEntity> assets;
}

abstract final class GalleryGrouping {
  static const _months = [
    'Januari',
    'Februari',
    'Maret',
    'April',
    'Mei',
    'Juni',
    'Juli',
    'Agustus',
    'September',
    'Oktober',
    'November',
    'Desember',
  ];

  static DateTime _created(AssetEntity asset) => asset.createDateTime;

  /// [dateOf] = tanggal pengelompokan (bawaan: tanggal dibuat). Album
  /// virtual memakai tanggal video asal untuk klip.
  static List<DateSection> byDay(
    List<AssetEntity> assets, {
    DateTime Function(AssetEntity asset) dateOf = _created,
  }) {
    final map = <DateTime, List<AssetEntity>>{};
    for (final asset in assets) {
      final created = dateOf(asset);
      final day = DateTime(created.year, created.month, created.day);
      map.putIfAbsent(day, () => []).add(asset);
    }

    final days = map.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final day in days)
        DateSection(day: day, label: labelFor(day), assets: map[day]!),
    ];
  }

  /// Kelompokkan per [grouping], terbaru dulu. Di dalam tiap kelompok
  /// item juga diurutkan terbaru dulu (urutan asal tidak selalu per
  /// tanggal, mis. Favorit).
  static List<DateSection> group(
    List<AssetEntity> assets,
    DateGrouping grouping, {
    DateTime Function(AssetEntity asset) dateOf = _created,
  }) {
    if (grouping == DateGrouping.day) return byDay(assets, dateOf: dateOf);
    // Tanggal sama: pertahankan urutan masukan (mis. klip di kiri video
    // asalnya di album virtual). List.sort tidak stabil.
    final order = {for (final (i, a) in assets.indexed) a.id: i};
    final epochMs = <String, int>{};
    final map = <DateTime, List<AssetEntity>>{};
    for (final asset in assets) {
      final created = dateOf(asset);
      epochMs[asset.id] = created.millisecondsSinceEpoch;
      final key = grouping == DateGrouping.month
          ? DateTime(created.year, created.month)
          : DateTime(created.year);
      map.putIfAbsent(key, () => []).add(asset);
    }
    final keys = map.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final key in keys)
        DateSection(
          day: key,
          label: grouping == DateGrouping.month
              ? '${_months[key.month - 1]} ${key.year}'
              : '${key.year}',
          assets: map[key]!
            ..sort((a, b) {
              final byDate = epochMs[b.id]!.compareTo(epochMs[a.id]!);
              return byDate != 0 ? byDate : order[a.id]! - order[b.id]!;
            }),
        ),
    ];
  }

  static List<StoryCluster> stories(List<AssetEntity> assets) {
    final sections = byDay(assets).where((s) => s.assets.length >= 4);
    return [
      for (final section in sections)
        StoryCluster(
          id: section.day.toIso8601String(),
          title: section.label,
          subtitle: '${section.assets.length} item',
          assets: section.assets,
        ),
    ];
  }

  static String labelFor(DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final target = DateTime(day.year, day.month, day.day);

    if (target == today) return 'Hari ini';
    if (target == yesterday) return 'Kemarin';
    return '${day.day} ${_months[day.month - 1]} ${day.year}';
  }
}
