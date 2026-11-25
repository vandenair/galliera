import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/media_folder.dart';

void main() {
  test('validasi nama album asli (folder perangkat)', () {
    expect(MediaFolder.validateName('  '), isNotNull);
    expect(MediaFolder.validateName('.tersembunyi'), isNotNull);
    expect(MediaFolder.validateName('a/b'), isNotNull);
    expect(MediaFolder.validateName('a:b'), isNotNull);
    expect(MediaFolder.validateName('x' * 51), isNotNull);
    expect(
      MediaFolder.validateName('Camera', existingNames: ['camera']),
      'Nama album sudah dipakai',
    );
    expect(
      MediaFolder.validateName('Liburan 2026', existingNames: ['Camera']),
      isNull,
    );
  });

  test('path folder album asli baru memakai DCIM', () {
    expect(MediaFolder.newAlbumRelativePath('  Liburan '), 'DCIM/Liburan/');
  });
}
