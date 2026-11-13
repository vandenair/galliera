import 'package:photo_manager/photo_manager.dart';

class DateSection {
  const DateSection({required this.day, required this.label, required this.assets});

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

  static List<DateSection> byDay(List<AssetEntity> assets) {
    final map = <DateTime, List<AssetEntity>>{};
    for (final asset in assets) {
      final created = asset.createDateTime;
      final day = DateTime(created.year, created.month, created.day);
      map.putIfAbsent(day, () => []).add(asset);
    }

    final days = map.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final day in days)
        DateSection(day: day, label: labelFor(day), assets: map[day]!),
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
