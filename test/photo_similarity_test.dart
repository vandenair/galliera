import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/photo_similarity_service.dart';
import 'package:galliera/data/rust_bridge.dart';

PhotoFingerprint _fp(
  String id, {
  required String dHex,
  required String pHex,
  required double blur,
}) {
  return PhotoFingerprint(
    id: id,
    dHash: PhotoVisualHash.parseHash64Hex(dHex),
    pHash: PhotoVisualHash.parseHash64Hex(pHex),
    blurScore: blur,
  );
}

void main() {
  group('PhotoSimilarityService.hammingDistance64', () {
    test('menghitung tepat bit berbeda termasuk bit-63', () {
      expect(PhotoSimilarityService.hammingDistance64(0, 0), 0);
      expect(
        PhotoSimilarityService.hammingDistanceHex(
          '0000000000000000',
          'ffffffffffffffff',
        ),
        64,
      );
      expect(
        PhotoSimilarityService.hammingDistanceHex(
          '8000000000000000',
          '0000000000000000',
        ),
        1,
      );
      expect(
        PhotoSimilarityService.hammingDistanceHex(
          '00000000000000ff',
          '000000000000ff00',
        ),
        16,
      );
    });
  });

  group('PhotoSimilarityService.findBlurryPhotos', () {
    test(
      'menyaring dan mengurutkan dari paling buram dengan ambang kustom',
      () {
        final items = [
          _fp('tajam', dHex: '0', pHex: '0', blur: 320.0),
          _fp('buram_ringan', dHex: '1', pHex: '1', blur: 70.0),
          _fp('buram_berat', dHex: '2', pHex: '2', blur: 15.5),
        ];

        final defaultBlurry = PhotoSimilarityService.findBlurryPhotos(items);
        expect(defaultBlurry.map((e) => e.id).toList(), [
          'buram_berat',
          'buram_ringan',
        ]);

        final strictBlurry = PhotoSimilarityService.findBlurryPhotos(
          items,
          blurThreshold: 40.0,
        );
        expect(strictBlurry.map((e) => e.id).toList(), ['buram_berat']);
      },
    );
  });

  group('PhotoSimilarityService.groupNearDuplicates', () {
    test('mengelompokkan duplikat dan memilih bestId tertajam', () {
      final items = [
        _fp(
          'dup_buram',
          dHex: '000000000000000f',
          pHex: '0000000000000003',
          blur: 80.0,
        ),
        _fp(
          'dup_tajam',
          dHex: '0000000000000000',
          pHex: '0000000000000000',
          blur: 450.0,
        ),
        _fp(
          'dup_sedang',
          dHex: '0000000000000003',
          pHex: '0000000000000001',
          blur: 210.0,
        ),
        _fp(
          'unik',
          dHex: 'ffffffff00000000',
          pHex: '00000000ffffffff',
          blur: 300.0,
        ),
      ];

      final clusters = PhotoSimilarityService.groupNearDuplicates(items);
      expect(clusters.length, 1);
      final cluster = clusters.single;
      expect(cluster.bestId, 'dup_tajam');
      expect(cluster.redundantIds, ['dup_sedang', 'dup_buram']);
    });

    test('mencegah over-chaining dengan complete-linkage', () {
      // A vs B = 8 bit beda, B vs C = 8 bit beda, tetapi A vs C = 16 bit beda (> 10).
      final a = _fp(
        'A',
        dHex: '0000000000000000',
        pHex: '0000000000000000',
        blur: 300.0,
      );
      final b = _fp(
        'B',
        dHex: '00000000000000ff',
        pHex: '00000000000000ff',
        blur: 200.0,
      );
      final c = _fp(
        'C',
        dHex: '000000000000ffff',
        pHex: '000000000000ffff',
        blur: 100.0,
      );

      final clusters = PhotoSimilarityService.groupNearDuplicates([a, b, c]);
      expect(clusters.length, 1);
      expect(clusters.single.members.map((e) => e.id).toList(), ['A', 'B']);

      // Dengan ambang longgar 16, ketiganya baru boleh bergabung.
      final wideClusters = PhotoSimilarityService.groupNearDuplicates(
        [a, b, c],
        maxDHashDistance: 16,
        maxPHashDistance: 16,
      );
      expect(wideClusters.length, 1);
      expect(wideClusters.single.members.map((e) => e.id).toList(), [
        'A',
        'B',
        'C',
      ]);
    });

    test('syarat gabungan dHash & pHash mencegah false positive', () {
      final a = _fp(
        'A',
        dHex: '0000000000000000',
        pHex: '0000000000000000',
        blur: 200.0,
      );
      final b = _fp(
        'B',
        dHex: '0000000000000001',
        pHex: 'ffffffffffffffff',
        blur: 180.0,
      );

      expect(PhotoSimilarityService.groupNearDuplicates([a, b]), isEmpty);
    });
  });
}
