import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/cinematic_store.dart';
import 'package:galliera/data/local_db.dart';

void main() {
  CinematicStore make() => CinematicStore(LocalDb());

  test('konstanta default Mode Sinematik', () {
    expect(kCinematicBarPct, 0.10);
    expect(kCinematicEnterMs, 500);
    expect(kCinematicExitMs, 350);
    expect(kCinematicResumeFadeMs, 150);
    expect(kCinematicTransitionMs, kCinematicEnterMs);
  });

  test('replaceSegments mengurutkan & membuang segmen tidak valid', () {
    final store = make();
    store.replaceSegments('vid1', const [
      CinematicSegment(assetId: 'vid1', startMs: 10000, endMs: 15000),
      CinematicSegment(assetId: 'vid1', startMs: 5000, endMs: 5000), // invalid
      CinematicSegment(
        assetId: 'vid1',
        startMs: 2000,
        endMs: 6000,
        barPct: 0.12,
        transitionMs: 400,
      ),
    ]);

    expect(store.hasSegments('vid1'), isTrue);
    expect(store.hasSegments('vid2'), isFalse);
    final list = store.segmentsOf('vid1');
    expect(list.length, 2);
    expect(list.first.startMs, 2000);
    expect(list.first.barPct, 0.12);
    expect(list.last.startMs, 10000);
    expect(list.last.barPct, kCinematicBarPct);
  });

  test('segmentAt mencocokkan rentang [startMs, endMs)', () {
    final store = make();
    store.replaceSegments('vid1', const [
      CinematicSegment(assetId: 'vid1', startMs: 3000, endMs: 8000),
      CinematicSegment(assetId: 'vid1', startMs: 12000, endMs: 15000),
    ]);

    expect(store.segmentAt('vid1', const Duration(milliseconds: 2999)), isNull);
    expect(
      store.segmentAt('vid1', const Duration(milliseconds: 3000))?.startMs,
      3000,
    );
    expect(
      store.segmentAt('vid1', const Duration(milliseconds: 7999))?.startMs,
      3000,
    );
    expect(store.segmentAt('vid1', const Duration(milliseconds: 8000)), isNull);
    expect(
      store.segmentAt('vid1', const Duration(milliseconds: 13500))?.startMs,
      12000,
    );
  });
}
