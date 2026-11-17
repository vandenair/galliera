import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

enum CollageRenderResult { ok, cancelled, failed }

/// Satu sel kolase untuk render: foto [id] bagian [crop] (0–1, foto tegak)
/// digambar ke [dst] (piksel hasil).
class CollageCellSpec {
  const CollageCellSpec({
    required this.id,
    required this.dst,
    required this.crop,
  });

  final String id;
  final Rect dst;
  final Rect crop;
}

/// Render kolase di native (channel `galliera/collage`, thread latar):
/// tiap foto di-decode seukuran kebutuhan selnya lalu dibuang, jadi 12 foto
/// tidak menumpuk di memori. Hasil JPEG ditulis ke [output].
abstract final class CollageRenderer {
  static const _channel = MethodChannel('galliera/collage');

  static List<double> _rect(Rect r) => [r.left, r.top, r.right, r.bottom];

  static Future<CollageRenderResult> render({
    required Size size,
    required List<CollageCellSpec> cells,
    required String output,
    String? blurId,
    Rect? blurCrop,
  }) async {
    try {
      final result = await _channel.invokeMethod<String>('render', {
        'width': size.width.round(),
        'height': size.height.round(),
        'output': output,
        'blurId': blurId,
        'blurCrop': blurCrop == null ? null : _rect(blurCrop),
        'cells': [
          for (final c in cells)
            {'id': c.id, 'dst': _rect(c.dst), 'crop': _rect(c.crop)},
        ],
      });
      return CollageRenderResult.values.firstWhere(
        (r) => r.name == result,
        orElse: () => CollageRenderResult.failed,
      );
    } on PlatformException catch (e) {
      debugPrint('CollageRenderer: $e');
      return CollageRenderResult.failed;
    }
  }

  static Future<void> cancel() => _channel.invokeMethod<void>('cancel');
}
