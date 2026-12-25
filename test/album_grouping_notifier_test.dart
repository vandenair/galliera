import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/gallery_controller.dart';
import 'package:galliera/data/gallery_repository.dart';
import 'package:galliera/models/date_section.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoopRepository extends GalleryRepository {
  @override
  void dispose() {}
}

AssetEntity _asset(String id, DateTime created) => AssetEntity(
  id: id,
  typeInt: 1,
  width: 100,
  height: 100,
  createDateSecond: created.millisecondsSinceEpoch ~/ 1000,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('setAlbumGrouping hanya memicu albumGroupingNotifier tanpa notifyListeners global', () {
    SharedPreferences.setMockInitialValues({});
    final controller = GalleryController(repository: _NoopRepository());
    addTearDown(controller.dispose);

    var scopedNotifications = 0;
    var globalNotifications = 0;
    controller.albumGroupingNotifier.addListener(() => scopedNotifications++);
    controller.addListener(() => globalNotifications++);

    expect(controller.albumGrouping, DateGrouping.day);
    expect(controller.albumGroupingNotifier.value, DateGrouping.day);

    // Nilai sama tidak memicu notifikasi.
    controller.setAlbumGrouping(DateGrouping.day);
    expect(scopedNotifications, 0);
    expect(globalNotifications, 0);

    // Nilai berubah hanya memicu albumGroupingNotifier & memperbarui field.
    controller.setAlbumGrouping(DateGrouping.month);
    expect(controller.albumGrouping, DateGrouping.month);
    expect(controller.albumGroupingNotifier.value, DateGrouping.month);
    expect(scopedNotifications, 1);
    expect(globalNotifications, 0);

    controller.setAlbumGrouping(DateGrouping.year);
    expect(controller.albumGrouping, DateGrouping.year);
    expect(controller.albumGroupingNotifier.value, DateGrouping.year);
    expect(scopedNotifications, 2);
    expect(globalNotifications, 0);
  });

  test('GalleryGrouping.group bulan & tahun mengurutkan menurun dengan tie-break stabil', () {
    final tSame = DateTime(2026, 5, 10, 12, 0);
    final a1 = _asset('a1', DateTime(2025, 12, 1, 9, 0));
    final a2 = _asset('a2', DateTime(2026, 5, 2, 8, 0));
    final a3 = _asset('a3', tSame);
    final a4 = _asset('a4', tSame);
    final a5 = _asset('a5', DateTime(2026, 7, 15, 10, 0));

    final assets = [a1, a2, a3, a4, a5];

    final byMonth = GalleryGrouping.group(assets, DateGrouping.month);
    expect(byMonth.map((s) => s.label).toList(), [
      'Juli 2026',
      'Mei 2026',
      'Desember 2025',
    ]);
    expect(byMonth[1].assets.map((e) => e.id).toList(), ['a3', 'a4', 'a2']);

    final byYear = GalleryGrouping.group(assets, DateGrouping.year);
    expect(byYear.map((s) => s.label).toList(), ['2026', '2025']);
    expect(byYear[0].assets.map((e) => e.id).toList(), [
      'a5',
      'a3',
      'a4',
      'a2',
    ]);
    expect(byYear[1].assets.map((e) => e.id).toList(), ['a1']);
  });

  test('setGridColumns hanya memicu gridColumnsNotifier tanpa notifyListeners global', () {
    SharedPreferences.setMockInitialValues({});
    final controller = GalleryController(repository: _NoopRepository());
    addTearDown(controller.dispose);

    var scopedNotifications = 0;
    var globalNotifications = 0;
    controller.gridColumnsNotifier.addListener(() => scopedNotifications++);
    controller.addListener(() => globalNotifications++);

    expect(controller.gridColumns, 4);
    expect(controller.gridColumnsNotifier.value, 4);

    controller.setGridColumns(4);
    expect(scopedNotifications, 0);
    expect(globalNotifications, 0);

    controller.setGridColumns(3);
    expect(controller.gridColumns, 3);
    expect(controller.gridColumnsNotifier.value, 3);
    expect(scopedNotifications, 1);
    expect(globalNotifications, 0);
  });
}
