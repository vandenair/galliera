import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/features/viewer/photo_preview_helper.dart';
import 'package:galliera/player/player_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeItem {
  const _FakeItem(this.id, {required this.isPhoto});

  final String id;
  final bool isPhoto;
}

void main() {
  group('Tayangan Slide helper (F13b-gpf)', () {
    const items = [
      _FakeItem('v0', isPhoto: false),
      _FakeItem('p1', isPhoto: true),
      _FakeItem('v2', isPhoto: false),
      _FakeItem('v3', isPhoto: false),
      _FakeItem('p4', isPhoto: true),
      _FakeItem('v5', isPhoto: false),
    ];

    test('findNextSlideshowPhotoIndex melewati video secara rapi', () {
      expect(
        findNextSlideshowPhotoIndex(items, -1, isPhoto: (e) => e.isPhoto),
        1,
      );
      expect(
        findNextSlideshowPhotoIndex(items, 1, isPhoto: (e) => e.isPhoto),
        4,
      );
      // Di foto terakhir tanpa wrap → berhenti (null).
      expect(
        findNextSlideshowPhotoIndex(items, 4, isPhoto: (e) => e.isPhoto),
        isNull,
      );
      // Dengan wrap → kembali ke foto pertama.
      expect(
        findNextSlideshowPhotoIndex(
          items,
          4,
          isPhoto: (e) => e.isPhoto,
          wrap: true,
        ),
        1,
      );
    });

    test('countSlideshowPhotos & list tanpa foto mengembalikan 0/null', () {
      expect(countSlideshowPhotos(items, isPhoto: (e) => e.isPhoto), 2);
      const videosOnly = [_FakeItem('v0', isPhoto: false)];
      expect(countSlideshowPhotos(videosOnly, isPhoto: (e) => e.isPhoto), 0);
      expect(
        findNextSlideshowPhotoIndex(
          videosOnly,
          0,
          isPhoto: (e) => e.isPhoto,
          wrap: true,
        ),
        isNull,
      );
    });

    test(
      'clampSlideshowIntervalSeconds menjaga rentang aman & default 3 dtk',
      () {
        for (final opt in kSlideshowIntervalOptions) {
          expect(clampSlideshowIntervalSeconds(opt), opt);
        }
        expect(
          clampSlideshowIntervalSeconds(0),
          kDefaultSlideshowIntervalSeconds,
        );
        expect(
          clampSlideshowIntervalSeconds(-5),
          kDefaultSlideshowIntervalSeconds,
        );
        expect(clampSlideshowIntervalSeconds(1), 2);
        expect(clampSlideshowIntervalSeconds(99), 10);
      },
    );

    test('PlayerPrefs menyimpan dan memuat interval tayangan slide', () async {
      SharedPreferences.setMockInitialValues({});
      expect(
        await PlayerPrefs.loadSlideshowIntervalSeconds(),
        kDefaultSlideshowIntervalSeconds,
      );
      await PlayerPrefs.saveSlideshowIntervalSeconds(8);
      expect(await PlayerPrefs.loadSlideshowIntervalSeconds(), 8);
      await PlayerPrefs.saveSlideshowIntervalSeconds(50);
      expect(await PlayerPrefs.loadSlideshowIntervalSeconds(), 10);
    });
  });

  group('Guard Private Vault & Cetak/PDF (F13b-gpf)', () {
    test('canPrintPhoto hanya true untuk foto non-vault', () {
      expect(canPrintPhoto(isVideo: false, isPrivateVault: false), isTrue);
      expect(canPrintPhoto(isVideo: false, isPrivateVault: true), isFalse);
      expect(canPrintPhoto(isVideo: true, isPrivateVault: false), isFalse);
      expect(canPrintPhoto(isVideo: true, isPrivateVault: true), isFalse);
    });
  });

  group('Visibilitas Filmstrip & Orientasi Preview Foto (F13b-gpf)', () {
    test('shouldShowPhotoFilmstrip tampil hanya saat chrome preview aktif', () {
      expect(
        shouldShowPhotoFilmstrip(
          playerMode: false,
          barsVisible: true,
          photoZoomed: false,
          slideshowActive: false,
          itemCount: 10,
        ),
        isTrue,
      );
      expect(
        shouldShowPhotoFilmstrip(
          playerMode: true,
          barsVisible: true,
          photoZoomed: false,
          slideshowActive: false,
          itemCount: 10,
        ),
        isFalse,
      );
      expect(
        shouldShowPhotoFilmstrip(
          playerMode: false,
          barsVisible: false,
          photoZoomed: false,
          slideshowActive: false,
          itemCount: 10,
        ),
        isFalse,
      );
      expect(
        shouldShowPhotoFilmstrip(
          playerMode: false,
          barsVisible: true,
          photoZoomed: true,
          slideshowActive: false,
          itemCount: 10,
        ),
        isFalse,
      );
      expect(
        shouldShowPhotoFilmstrip(
          playerMode: false,
          barsVisible: true,
          photoZoomed: false,
          slideshowActive: true,
          itemCount: 10,
        ),
        isFalse,
      );
      expect(
        shouldShowPhotoFilmstrip(
          playerMode: false,
          barsVisible: true,
          photoZoomed: false,
          slideshowActive: false,
          itemCount: 1,
        ),
        isFalse,
      );
    });

    test(
      'PhotoPreviewOrientation memetakan DeviceOrientation dengan benar',
      () {
        expect(PhotoPreviewOrientation.system.deviceOrientations, isEmpty);
        expect(PhotoPreviewOrientation.portrait.deviceOrientations, const [
          DeviceOrientation.portraitUp,
        ]);
        expect(PhotoPreviewOrientation.landscape.deviceOrientations, const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
      },
    );
  });
}
