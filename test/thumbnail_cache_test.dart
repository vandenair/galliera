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
}
