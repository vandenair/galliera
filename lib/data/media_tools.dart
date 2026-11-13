import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:path_provider/path_provider.dart';

/// Titik masuk FFmpeg untuk fitur edit/export nanti (trim, compress, thumbnail).
class MediaTools {
  Future<String?> compressVideo(String inputPath) async {
    final dir = await getTemporaryDirectory();
    final output = '${dir.path}/galliera_${DateTime.now().millisecondsSinceEpoch}.mp4';
    final session = await FFmpegKit.execute(
      '-y -i "$inputPath" -vcodec libx264 -crf 28 -preset veryfast "$output"',
    );
    final code = await session.getReturnCode();
    if (ReturnCode.isSuccess(code)) return output;
    return null;
  }
}
