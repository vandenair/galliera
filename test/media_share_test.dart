import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/data/media_share.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('galliera/media_share');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final calls = <MethodCall>[];
  Future<Object?> Function(MethodCall call)? handler;

  setUp(() {
    calls.clear();
    handler = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return handler?.call(call);
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('MediaShare.openWith', () {
    test('mengabaikan id kosong tanpa memanggil channel', () async {
      expect(await MediaShare.openWith(''), isNull);
      expect(calls, isEmpty);
    });

    test('mengembalikan null saat ok dan mengirim argumen id', () async {
      handler = (_) async => 'ok';
      expect(await MediaShare.openWith('42'), isNull);
      expect(calls.single.method, 'openWith');
      expect(calls.single.arguments, {'id': '42'});
    });

    test('menangani no_app, failed, dan PlatformException', () async {
      handler = (_) async => 'no_app';
      expect(
        await MediaShare.openWith('42'),
        'Tidak ada aplikasi yang bisa membuka file ini',
      );

      handler = (_) async => 'failed';
      expect(await MediaShare.openWith('42'), 'Gagal membuka file');

      handler = (_) async => throw PlatformException(code: 'ERR');
      expect(await MediaShare.openWith('42'), 'Gagal membuka file');
    });
  });

  group('MediaShare.copyImage', () {
    test('mengabaikan id kosong tanpa memanggil channel', () async {
      expect(await MediaShare.copyImage(''), isNull);
      expect(calls, isEmpty);
    });

    test('mengembalikan null saat ok dan mengirim argumen id', () async {
      handler = (_) async => 'ok';
      expect(await MediaShare.copyImage('77'), isNull);
      expect(calls.single.method, 'copyImage');
      expect(calls.single.arguments, {'id': '77'});
    });

    test('menangani failed dan PlatformException', () async {
      handler = (_) async => 'failed';
      expect(await MediaShare.copyImage('77'), 'Gagal menyalin gambar');

      handler = (_) async => throw PlatformException(code: 'ERR');
      expect(await MediaShare.copyImage('77'), 'Gagal menyalin gambar');
    });
  });

  group('MediaShare.setWallpaper', () {
    test('mengabaikan id kosong tanpa memanggil channel', () async {
      expect(await MediaShare.setWallpaper(''), isNull);
      expect(calls, isEmpty);
    });

    test('mengembalikan null saat ok dan mengirim argumen id', () async {
      handler = (_) async => 'ok';
      expect(await MediaShare.setWallpaper('99'), isNull);
      expect(calls.single.method, 'setWallpaper');
      expect(calls.single.arguments, {'id': '99'});
    });

    test('menangani no_app, failed, dan PlatformException', () async {
      handler = (_) async => 'no_app';
      expect(
        await MediaShare.setWallpaper('99'),
        'Tidak ada aplikasi untuk mengatur wallpaper',
      );

      handler = (_) async => 'failed';
      expect(await MediaShare.setWallpaper('99'), 'Gagal memasang wallpaper');

      handler = (_) async => throw PlatformException(code: 'ERR');
      expect(await MediaShare.setWallpaper('99'), 'Gagal memasang wallpaper');
    });
  });
}
