import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

enum PhotoRenderResult { ok, cancelled, failed }

/// Satu pekerjaan render foto. [result] selesai dengan path JPEG sementara
/// (null bila batal/gagal; lihat [status]).
class PhotoRenderJob {
  PhotoRenderJob._();

  final ValueNotifier<double?> _progress = ValueNotifier(null);
  late final Future<String?> result;
  PhotoRenderResult status = PhotoRenderResult.failed;

  /// 0..1, null = belum diketahui.
  ValueListenable<double?> get progress => _progress;

  Future<void> cancel() async {
    try {
      await PhotoRenderer._channel.invokeMethod<void>('cancel');
    } on PlatformException catch (_) {}
  }
}

/// Render hasil edit foto resolusi penuh di native (channel
/// `galliera/photo_render`, thread latar): matriks warna yang sama dengan
/// pratinjau, EXIF asli ikut disalin.
abstract final class PhotoRenderer {
  static const _channel = MethodChannel('galliera/photo_render');

  /// [geometry] = argumen `PhotoGeometry.toArgs()`, null bila tanpa
  /// putar/potong.
  static PhotoRenderJob render({
    required String assetId,
    required List<double> matrix,
    Map<String, Object>? geometry,
  }) {
    final job = PhotoRenderJob._();
    job.result = _run(job, assetId, matrix, geometry);
    return job;
  }

  static Future<String?> _run(
    PhotoRenderJob job,
    String assetId,
    List<double> matrix,
    Map<String, Object>? geometry,
  ) async {
    final dir = await getTemporaryDirectory();
    final output =
        '${dir.path}/edit_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final poll = Timer.periodic(const Duration(milliseconds: 200), (_) async {
      try {
        final p = await _channel.invokeMethod<int>('progress');
        if (p != null) job._progress.value = p / 100;
      } on PlatformException catch (_) {}
    });
    try {
      final status = await _channel.invokeMethod<String>('render', {
        'id': assetId,
        'matrix': matrix,
        'geometry': geometry,
        'output': output,
      });
      job.status = PhotoRenderResult.values.firstWhere(
        (r) => r.name == status,
        orElse: () => PhotoRenderResult.failed,
      );
    } on PlatformException catch (e) {
      debugPrint('PhotoRenderer: $e');
      job.status = PhotoRenderResult.failed;
    } finally {
      poll.cancel();
    }
    if (job.status == PhotoRenderResult.ok) return output;
    unawaited(deleteTemp(output));
    return null;
  }

  static Future<void> deleteTemp(String? path) async {
    if (path == null) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
