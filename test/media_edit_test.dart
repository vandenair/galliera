import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/media_edit.dart';

void main() {
  group('FileNameParts', () {
    test('memisah ekstensi terakhir', () {
      final p = FileNameParts.of('IMG_2024.01.02.jpg');
      expect(p.base, 'IMG_2024.01.02');
      expect(p.extension, '.jpg');
      expect(p.join('Liburan'), 'Liburan.jpg');
    });

    test('tanpa ekstensi / titik di awal', () {
      expect(FileNameParts.of('README').extension, '');
      expect(FileNameParts.of('.nomedia').base, '.nomedia');
    });
  });

  group('validateBaseName', () {
    test('valid', () {
      expect(MediaEdit.validateBaseName('Liburan Bali 2024'), isNull);
    });

    test('kosong, titik awal, karakter terlarang', () {
      expect(MediaEdit.validateBaseName('   '), isNotNull);
      expect(MediaEdit.validateBaseName('.rahasia'), isNotNull);
      expect(MediaEdit.validateBaseName('a/b'), isNotNull);
      expect(MediaEdit.validateBaseName('a:b'), isNotNull);
      expect(MediaEdit.validateBaseName('a?'), isNotNull);
    });

    test('maks 255 byte termasuk ekstensi', () {
      expect(MediaEdit.validateBaseName('a' * 251, extension: '.jpg'), isNull);
      expect(
        MediaEdit.validateBaseName('a' * 252, extension: '.jpg'),
        isNotNull,
      );
    });
  });

  group('InfoFormat', () {
    test('ukuran', () {
      expect(InfoFormat.size(0), '—');
      expect(InfoFormat.size(512), '512 B');
      expect(InfoFormat.size(1536), '1,5 KB');
      expect(InfoFormat.size(3565158), '3,4 MB');
      expect(InfoFormat.size(150 * 1024 * 1024), '150 MB');
    });

    test('resolusi', () {
      expect(InfoFormat.resolution(4000, 3000), '4000 × 3000 · 12 MP');
      expect(InfoFormat.resolution(1920, 1080), '1920 × 1080 · 2,1 MP');
      expect(
        InfoFormat.resolution(1920, 1080, megapixel: false),
        '1920 × 1080',
      );
      expect(InfoFormat.resolution(0, 0), '—');
    });

    test('durasi', () {
      expect(InfoFormat.duration(const Duration(seconds: 7)), '0:07');
      expect(
        InfoFormat.duration(const Duration(minutes: 12, seconds: 30)),
        '12:30',
      );
      expect(
        InfoFormat.duration(const Duration(hours: 1, minutes: 2, seconds: 3)),
        '1:02:03',
      );
    });

    test('tanggal', () {
      expect(
        InfoFormat.date(DateTime(2026, 11, 14, 9, 5)),
        'Sabtu, 14 Nov 2026 · 09.05',
      );
    });
  });
}
