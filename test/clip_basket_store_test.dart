import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/clip_basket_store.dart';
import 'package:galliera/data/local_db.dart';

void main() {
  ClipBasketStore make() => ClipBasketStore(LocalDb());

  test('add menormalkan rentang terbalik dan menolak durasi < 500ms', () {
    final store = make();

    expect(
      store.add(sourceAssetId: 'v1', startMs: 1000, endMs: 1499),
      isNull,
    );
    expect(store.count, 0);

    final added = store.add(sourceAssetId: 'v1', startMs: 8000, endMs: 3000);
    expect(added, isNotNull);
    expect(added!.startMs, 3000);
    expect(added.endMs, 8000);
    expect(added.position, 0);
    expect(store.count, 1);
  });

  test('itemsForAsset menyaring potongan milik video tertentu', () {
    final store = make();
    store.add(sourceAssetId: 'v1', startMs: 0, endMs: 2000);
    store.add(sourceAssetId: 'v2', startMs: 5000, endMs: 9000);
    store.add(sourceAssetId: 'v1', startMs: 10000, endMs: 14000);

    final v1Clips = store.itemsForAsset('v1');
    expect(v1Clips.length, 2);
    expect(v1Clips.first.startMs, 0);
    expect(v1Clips.last.startMs, 10000);
    expect(store.itemsForAsset('v2').length, 1);
    expect(store.itemsForAsset('v3'), isEmpty);
  });

  test('updateRange memperbarui rentang dan menolak rentang < 500ms', () {
    final store = make();
    final item = store.add(sourceAssetId: 'v1', startMs: 1000, endMs: 5000)!;

    expect(store.updateRange(item.id, startMs: 2000, endMs: 2200), isFalse);
    expect(store.items.single.startMs, 1000);

    expect(store.updateRange(item.id, startMs: 2000, endMs: 6500), isTrue);
    expect(store.items.single.startMs, 2000);
    expect(store.items.single.endMs, 6500);
  });

  test('reorder memperbarui urutan & position berurutan 0..n-1', () {
    final store = make();
    final a = store.add(sourceAssetId: 'v1', startMs: 0, endMs: 1000)!;
    final b = store.add(sourceAssetId: 'v2', startMs: 0, endMs: 2000)!;
    final c = store.add(sourceAssetId: 'v3', startMs: 0, endMs: 3000)!;

    // Pindah item indeks 0 (a) ke paling belakang (newIndex = 3 konvensi ReorderableListView).
    store.reorder(0, 3);
    expect(store.items.map((e) => e.id).toList(), [b.id, c.id, a.id]);
    expect(store.items.map((e) => e.position).toList(), [0, 1, 2]);

    // Pindah item indeks 2 (a) ke depan (newIndex = 0).
    store.reorder(2, 0);
    expect(store.items.map((e) => e.id).toList(), [a.id, b.id, c.id]);
    expect(store.items.map((e) => e.position).toList(), [0, 1, 2]);
  });

  test('remove, restoreItem, dan clear menjaga konsistensi position', () {
    final store = make();
    final a = store.add(sourceAssetId: 'v1', startMs: 0, endMs: 1000)!;
    final b = store.add(sourceAssetId: 'v2', startMs: 0, endMs: 2000)!;
    final c = store.add(sourceAssetId: 'v3', startMs: 0, endMs: 3000)!;

    final removed = store.remove(b.id);
    expect(removed?.id, b.id);
    expect(store.items.map((e) => e.id).toList(), [a.id, c.id]);
    expect(store.items.map((e) => e.position).toList(), [0, 1]);

    store.restoreItem(removed!);
    expect(store.items.map((e) => e.id).toList(), [a.id, b.id, c.id]);
    expect(store.items.map((e) => e.position).toList(), [0, 1, 2]);

    store.clear();
    expect(store.isEmpty, isTrue);
    expect(store.count, 0);
  });
}
