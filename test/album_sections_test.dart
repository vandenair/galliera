import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/album_sections.dart';

typedef _Folder = ({String name, int? count});

Map<ImportantFolder, _Folder> _pick(List<_Folder> folders) =>
    pickImportantFolders(
      folders,
      nameOf: (f) => f.name,
      countOf: (f) => f.count,
    );

void main() {
  group('importantFolderOf', () {
    test('cocok tanpa beda huruf besar/kecil', () {
      expect(importantFolderOf('Camera'), ImportantFolder.camera);
      expect(importantFolderOf('CAMERA'), ImportantFolder.camera);
      expect(importantFolderOf('Screenshots'), ImportantFolder.screenshots);
      expect(importantFolderOf('screenshot'), ImportantFolder.screenshots);
      expect(importantFolderOf('Download'), ImportantFolder.download);
      expect(importantFolderOf('Downloads'), ImportantFolder.download);
    });

    test('folder lain bukan album penting', () {
      expect(importantFolderOf('WhatsApp Images'), isNull);
      expect(importantFolderOf('GIF'), isNull);
      expect(importantFolderOf('Camera Roll Backup'), isNull);
    });
  });

  group('pickImportantFolders', () {
    test('satu folder per jenis', () {
      final picked = _pick([
        (name: 'Camera', count: 900),
        (name: 'WhatsApp', count: 50),
        (name: 'Download', count: 77),
      ]);
      expect(picked.keys, {ImportantFolder.camera, ImportantFolder.download});
      expect(picked[ImportantFolder.camera]!.count, 900);
    });

    test('nama sama: isi terbanyak menang', () {
      final picked = _pick([
        (name: 'Screenshots', count: 3),
        (name: 'Screenshots', count: 210),
      ]);
      expect(picked[ImportantFolder.screenshots]!.count, 210);
    });

    test('jumlah belum diketahui atau seri: yang pertama', () {
      final a = (name: 'Screenshots', count: null);
      final b = (name: 'screenshots', count: null);
      expect(identical(_pick([a, b])[ImportantFolder.screenshots], a), isTrue);
    });
  });
}
