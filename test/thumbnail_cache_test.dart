import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/widgets/asset_tile.dart';

void main() {
  tearDown(ThumbnailCache.clear);

  test('ThumbnailCache LRU put, trimTo, dan clear bekerja sesuai batas', () {
    ThumbnailCache.clear();
    for (var i = 0; i < 10; i++) {
      ThumbnailCache.put('k$i', Uint8List.fromList([i]));
    }
    // Akses k0 agar menjadi paling baru dipakai (LRU)
    expect(ThumbnailCache.get('k0'), isNotNull);

    // Pangkas ke 3 entri -> harus menyisakan k8, k9, k0
    ThumbnailCache.trimTo(3);
    expect(ThumbnailCache.get('k1'), isNull);
    expect(ThumbnailCache.get('k7'), isNull);
    expect(ThumbnailCache.get('k8'), isNotNull);
    expect(ThumbnailCache.get('k9'), isNotNull);
    expect(ThumbnailCache.get('k0'), isNotNull);

    ThumbnailCache.clear();
    expect(ThumbnailCache.get('k0'), isNull);
  });

  group('ThumbLoadQueue', () {
    test('membatasi konkurensi dan memprioritaskan LIFO', () async {
      final queue = ThumbLoadQueue(maxConcurrent: 2, maxPending: 10);
      final gates = [Completer<Uint8List?>(), Completer<Uint8List?>()];
      final started = <String>[];

      final f1 = queue.enqueue(
        isStillNeeded: () => true,
        task: () {
          started.add('t1');
          return gates[0].future;
        },
      );
      final f2 = queue.enqueue(
        isStillNeeded: () => true,
        task: () {
          started.add('t2');
          return gates[1].future;
        },
      );
      final f3 = queue.enqueue(
        isStillNeeded: () => true,
        task: () async {
          started.add('t3');
          return Uint8List.fromList([3]);
        },
      );
      final f4 = queue.enqueue(
        isStillNeeded: () => true,
        task: () async {
          started.add('t4');
          return Uint8List.fromList([4]);
        },
      );

      expect(queue.activeCount, 2);
      expect(queue.pendingCount, 2);
      expect(started, ['t1', 't2']);

      // Selesaikan t1 -> t4 (paling baru masuk antrean) harus jalan lebih dulu.
      gates[0].complete(Uint8List.fromList([1]));
      await Future<void>.delayed(Duration.zero);
      expect(started, ['t1', 't2', 't4', 't3']);

      gates[1].complete(Uint8List.fromList([2]));
      expect(await f1, Uint8List.fromList([1]));
      expect(await f2, Uint8List.fromList([2]));
      expect(await f3, Uint8List.fromList([3]));
      expect(await f4, Uint8List.fromList([4]));
      expect(queue.activeCount, 0);
      expect(queue.pendingCount, 0);
    });

    test('slot terpisah foto vs video agar video berat tidak memblokir foto', () async {
      final queue = ThumbLoadQueue(
        maxConcurrent: 3,
        maxVideoConcurrent: 1,
        maxPending: 10,
      );
      final videoGate = Completer<Uint8List?>();
      final photoGate = Completer<Uint8List?>();
      final started = <String>[];

      final fVideo1 = queue.enqueue(
        isVideo: true,
        isStillNeeded: () => true,
        task: () {
          started.add('v1');
          return videoGate.future;
        },
      );
      final fVideo2 = queue.enqueue(
        isVideo: true,
        isStillNeeded: () => true,
        task: () async {
          started.add('v2');
          return Uint8List.fromList([2]);
        },
      );
      final fPhoto = queue.enqueue(
        isVideo: false,
        isStillNeeded: () => true,
        task: () {
          started.add('p1');
          return photoGate.future;
        },
      );

      // v1 & p1 langsung berjalan paralel; v2 menunggu slot video selesai.
      expect(started, ['v1', 'p1']);
      expect(queue.activeCount, 2);
      expect(queue.pendingCount, 1);

      photoGate.complete(Uint8List.fromList([3]));
      await Future<void>.delayed(Duration.zero);
      expect(started, ['v1', 'p1']);

      videoGate.complete(Uint8List.fromList([1]));
      expect(await fVideo1, Uint8List.fromList([1]));
      expect(await fVideo2, Uint8List.fromList([2]));
      expect(await fPhoto, Uint8List.fromList([3]));
      expect(started, ['v1', 'p1', 'v2']);
    });

    test('membersihkan job stale saat penuh tanpa membuang job aktif di layar', () async {
      final queue = ThumbLoadQueue(maxConcurrent: 1, maxPending: 2);
      final gate = Completer<Uint8List?>();
      final started = <String>[];
      var staleAlive = true;

      final fActive = queue.enqueue(
        isStillNeeded: () => true,
        task: () {
          started.add('active');
          return gate.future;
        },
      );
      final fKeep = queue.enqueue(
        isStillNeeded: () => true,
        task: () async {
          started.add('keep');
          return Uint8List.fromList([1]);
        },
      );
      final fStale = queue.enqueue(
        isStillNeeded: () => staleAlive,
        task: () async {
          started.add('stale');
          return Uint8List.fromList([2]);
        },
      );

      staleAlive = false;
      // Antrean penuh (2 == maxPending) -> fStale dibersihkan, fKeep tetap disimpan.
      final fNewest = queue.enqueue(
        isStillNeeded: () => true,
        task: () async {
          started.add('newest');
          return Uint8List.fromList([3]);
        },
      );

      expect(await fStale, isNull);
      gate.complete(Uint8List.fromList([0]));
      expect(await fActive, Uint8List.fromList([0]));
      expect(await fNewest, Uint8List.fromList([3]));
      expect(await fKeep, Uint8List.fromList([1]));
      expect(started, ['active', 'newest', 'keep']);
    });

    test('kapasitas default ThumbLoadQueue.instance sesuai R6b-lib', () {
      expect(ThumbLoadQueue.instance.maxConcurrent, 8);
      expect(ThumbLoadQueue.instance.maxVideoConcurrent, 3);
    });

    test('prioritas viewport-first mendahulukan priority kecil (atas ke bawah)', () async {
      final queue = ThumbLoadQueue(maxConcurrent: 1, maxPending: 10);
      final gate = Completer<Uint8List?>();
      final started = <String>[];

      final fActive = queue.enqueue(
        isStillNeeded: () => true,
        priority: 0,
        task: () {
          started.add('active');
          return gate.future;
        },
      );
      final fBottom = queue.enqueue(
        isStillNeeded: () => true,
        priority: 600,
        task: () async {
          started.add('bottom');
          return Uint8List.fromList([2]);
        },
      );
      final fTop = queue.enqueue(
        isStillNeeded: () => true,
        priority: 100,
        task: () async {
          started.add('top');
          return Uint8List.fromList([1]);
        },
      );

      gate.complete(Uint8List.fromList([0]));
      expect(await fActive, Uint8List.fromList([0]));
      expect(await fTop, Uint8List.fromList([1]));
      expect(await fBottom, Uint8List.fromList([2]));
      expect(started, ['active', 'top', 'bottom']);
    });
  });
}
