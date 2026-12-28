import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/features/pictures/grid_filter_helper.dart';

class _FakeMedia {
  const _FakeMedia({
    required this.id,
    this.relativePath,
    this.title,
    this.sizeBytes,
  });

  final String id;
  final String? relativePath;
  final String? title;
  final int? sizeBytes;
}

void main() {
  group('isScreenshotMedia (F13a-lib)', () {
    test('mendeteksi path folder Screenshots dan awalan nama file', () {
      expect(
        isScreenshotMedia(
          relativePath: 'Pictures/Screenshots/',
          title: 'IMG_001.png',
        ),
        isTrue,
      );
      expect(
        isScreenshotMedia(
          relativePath: 'DCIM/Screenshots/',
          title: 'capture.jpg',
        ),
        isTrue,
      );
      expect(
        isScreenshotMedia(
          relativePath: 'DCIM/Camera/',
          title: 'Screenshot_20261228_120000.png',
        ),
        isTrue,
      );
      expect(
        isScreenshotMedia(relativePath: 'DCIM/Camera/', title: 'IMG_2026.jpg'),
        isFalse,
      );
    });
  });

  group('normalizeFolderKey & isFolderExcluded (F13a-lib)', () {
    test('menormalisasi slash, spasi, huruf besar, dan path bertingkat', () {
      expect(normalizeFolderKey('DCIM/Camera/'), 'camera');
      expect(
        normalizeFolderKey(r'  \WhatsApp\WhatsApp Images\  '),
        'whatsapp images',
      );
      expect(normalizeFolderKey('/'), '');
    });

    test('mencocokkan folder daun maupun path penuh secara fail-safe', () {
      final excluded = {'whatsapp images', 'telegram/telegram images'};
      expect(
        isFolderExcluded(
          relativePath: 'Android/media/com.whatsapp/WhatsApp Images/',
          excludedFolderKeys: excluded,
        ),
        isTrue,
      );
      expect(
        isFolderExcluded(
          relativePath: 'Telegram/Telegram Images/',
          excludedFolderKeys: excluded,
        ),
        isTrue,
      );
      expect(
        isFolderExcluded(
          relativePath: 'DCIM/Camera/',
          excludedFolderKeys: excluded,
        ),
        isFalse,
      );
      expect(
        isFolderExcluded(relativePath: null, excludedFolderKeys: excluded),
        isFalse,
      );
      expect(
        isFolderExcluded(
          relativePath: 'WhatsApp Images/',
          excludedFolderKeys: const {},
        ),
        isFalse,
      );
    });
  });

  group('isSmallMediaFile (F13a-lib)', () {
    test('menyaring < 1024 byte dan fail-safe untuk null/0', () {
      expect(isSmallMediaFile(1), isTrue);
      expect(isSmallMediaFile(512), isTrue);
      expect(isSmallMediaFile(1023), isTrue);
      expect(isSmallMediaFile(1024), isFalse);
      expect(isSmallMediaFile(204800), isFalse);
      // Fail-safe: ukuran belum diketahui tidak boleh menyembunyikan foto normal.
      expect(isSmallMediaFile(null), isFalse);
      expect(isSmallMediaFile(0), isFalse);
      expect(isSmallMediaFile(-10), isFalse);
    });
  });

  group('isEditedMedia (F13a-lib)', () {
    test(
      'mendeteksi original_backups, clip_origins, dan pola nama MediaSaver',
      () {
        expect(
          isEditedMedia(
            id: 'orig_1',
            title: 'IMG_001.jpg',
            originalBackupIds: const {'orig_1'},
          ),
          isTrue,
        );
        expect(
          isEditedMedia(
            id: 'clip_1',
            title: 'VID_001.mp4',
            clipOriginIds: const {'clip_1'},
          ),
          isTrue,
        );
        expect(isEditedMedia(id: 'a', title: 'IMG_001_edit.jpg'), isTrue);
        expect(isEditedMedia(id: 'b', title: 'IMG_001_edit (1).jpg'), isTrue);
        expect(isEditedMedia(id: 'c', title: 'VID_2026_klip.mp4'), isTrue);
        expect(isEditedMedia(id: 'd', title: 'VID_2026_klip_2.mp4'), isTrue);
        expect(isEditedMedia(id: 'e', title: 'Collage_173000.jpg'), isTrue);
        expect(isEditedMedia(id: 'f', title: 'GIF_173000.gif'), isTrue);

        expect(isEditedMedia(id: 'x', title: 'IMG_20261228.jpg'), isFalse);
        expect(isEditedMedia(id: 'y', title: 'VID_20261228.mp4'), isFalse);
        expect(isEditedMedia(id: 'z', title: null), isFalse);
      },
    );
  });

  group('applyPicturesGridFilters gabungan & memoization (F13a-lib)', () {
    const sample = [
      _FakeMedia(
        id: 'cam',
        relativePath: 'DCIM/Camera/',
        title: 'IMG_1.jpg',
        sizeBytes: 250000,
      ),
      _FakeMedia(
        id: 'shot',
        relativePath: 'Pictures/Screenshots/',
        title: 'Screenshot_1.png',
        sizeBytes: 180000,
      ),
      _FakeMedia(
        id: 'wa',
        relativePath: 'Pictures/WhatsApp Images/',
        title: 'IMG-WA.jpg',
        sizeBytes: 90000,
      ),
      _FakeMedia(
        id: 'tiny',
        relativePath: 'Download/',
        title: 'icon.png',
        sizeBytes: 420,
      ),
      _FakeMedia(
        id: 'unknown_size',
        relativePath: 'DCIM/Camera/',
        title: 'IMG_2_edit.jpg',
        sizeBytes: null,
      ),
      _FakeMedia(
        id: 'clip',
        relativePath: 'Movies/Klip/',
        title: 'VID_1_klip.mp4',
        sizeBytes: 5000000,
      ),
    ];

    List<_FakeMedia> run(
      GridFilterKind kind,
      GridFilterOptions options, {
      Set<String> inAlbum = const {},
      Set<String> origIds = const {},
      Set<String> clipIds = const {},
    }) {
      return applyPicturesGridFilters<_FakeMedia>(
        items: sample,
        filterKind: kind,
        options: options,
        idOf: (m) => m.id,
        relativePathOf: (m) => m.relativePath,
        titleOf: (m) => m.title,
        sizeBytesOf: (m) => m.sizeBytes,
        isInAnyVirtualAlbum: inAlbum.contains,
        originalBackupIds: origIds,
        clipOriginIds: clipIds,
      );
    }

    test(
      'toggle Sembunyikan Screenshot menyembunyikan di Semua tapi tetap tampil di chip Screenshot',
      () {
        const opts = GridFilterOptions(
          hideScreenshotsInPictures: true,
          hideSmallFiles: true,
          excludedFolderKeys: {'whatsapp images'},
        );

        final allIds = run(GridFilterKind.all, opts).map((m) => m.id).toList();
        expect(allIds, ['cam', 'unknown_size', 'clip']);

        final shotIds = run(
          GridFilterKind.screenshot,
          opts,
        ).map((m) => m.id).toList();
        expect(shotIds, ['shot']);
      },
    );

    test('filter Belum di album dan Diedit bekerja konsisten', () {
      const opts = GridFilterOptions(
        hideScreenshotsInPictures: false,
        hideSmallFiles: true,
      );

      final uncat = run(
        GridFilterKind.uncategorized,
        opts,
        inAlbum: {'cam', 'shot', 'wa'},
      ).map((m) => m.id).toList();
      expect(uncat, ['unknown_size', 'clip']);

      final edited = run(
        GridFilterKind.edited,
        opts,
        origIds: {'cam'},
        clipIds: const {},
      ).map((m) => m.id).toList();
      expect(edited, ['cam', 'unknown_size', 'clip']);
    });

    test('mematikan filter < 1 KB memunculkan file kecil kembali', () {
      const opts = GridFilterOptions(hideSmallFiles: false);
      final ids = run(GridFilterKind.all, opts).map((m) => m.id).toList();
      expect(ids, contains('tiny'));
    });

    test('GridFilterOptions mendukung value equality untuk memoization', () {
      const a = GridFilterOptions(
        hideScreenshotsInPictures: true,
        hideSmallFiles: true,
        excludedFolderKeys: {'wa', 'download'},
      );
      const b = GridFilterOptions(
        hideScreenshotsInPictures: true,
        hideSmallFiles: true,
        excludedFolderKeys: {'download', 'wa'},
      );
      const c = GridFilterOptions(
        hideScreenshotsInPictures: false,
        hideSmallFiles: true,
        excludedFolderKeys: {'download', 'wa'},
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(a, isNot(equals(c)));
    });

    test('GridAspectRatio.fromName fallback aman ke square', () {
      expect(
        GridAspectRatio.fromName('portrait34'),
        GridAspectRatio.portrait34,
      );
      expect(
        GridAspectRatio.fromName('portrait45'),
        GridAspectRatio.portrait45,
      );
      expect(GridAspectRatio.fromName('tidak_dikenal'), GridAspectRatio.square);
      expect(GridAspectRatio.fromName(null), GridAspectRatio.square);
    });
  });
}
