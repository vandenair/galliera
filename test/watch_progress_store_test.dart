import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/local_db.dart';
import 'package:galliera/data/watch_progress_store.dart';

void main() {
  WatchProgressStore make() => WatchProgressStore(LocalDb());

  test('WatchProgress.qualifies hanya untuk video >= 3 menit, pos > 30 dtk, sisa > 30 dtk', () {
    // Video 2 menit (< 3 menit) tidak disimpan
    expect(WatchProgress.qualifies(60000, 120000), isFalse);
    // Video 5 menit tapi masih 30 detik awal
    expect(WatchProgress.qualifies(30000, 300000), isFalse);
    // Video 5 menit tapi sisa <= 30 detik
    expect(WatchProgress.qualifies(270000, 300000), isFalse);
    // Video 5 menit, posisi 31 detik, sisa 4m29s -> lolos
    expect(WatchProgress.qualifies(31000, 300000), isTrue);
    // Video 5 menit, sisa 31 detik -> lolos
    expect(WatchProgress.qualifies(269000, 300000), isTrue);
  });

  test('record menyimpan, menghapus bila mendekati akhir, dan mengurutkan terbaru', () async {
    final store = make();

    // Video pendek diabaikan
    store.record('short', 45000, 90000);
    expect(store.progressOf('short'), isNull);

    // Video panjang valid disimpan
    store.record('vid1', 60000, 300000);
    await Future<void>.delayed(const Duration(milliseconds: 2));
    store.record('vid2', 120000, 360000);

    expect(store.progressOf('vid1')?.fraction, closeTo(0.2, 0.001));
    expect(store.recentEntries.map((e) => e.assetId).toList(), ['vid2', 'vid1']);

    // Jika mendekati selesai (sisa 15 detik), otomatis dihapus
    store.record('vid1', 285000, 300000);
    expect(store.progressOf('vid1'), isNull);
    expect(store.recentEntries.map((e) => e.assetId).toList(), ['vid2']);

    store.clear('vid2');
    expect(store.recentEntries, isEmpty);
  });
}
