import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/media_saver.dart';

void main() {
  test('folder simpan gambar hanya di bawah DCIM/ atau Pictures/', () {
    expect(MediaSaver.isImageSavePath('DCIM/Screenshots/'), isTrue);
    expect(MediaSaver.isImageSavePath('Pictures/GIF/'), isTrue);
    expect(MediaSaver.isImageSavePath('pictures/gif'), isTrue);
    expect(MediaSaver.isImageSavePath('SHAREit/pictures/GIF/'), isFalse);
    expect(MediaSaver.isImageSavePath('Download/GIF/'), isFalse);
    expect(MediaSaver.isImageSavePath(''), isFalse);
  });
}
