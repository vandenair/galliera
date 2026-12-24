import 'package:media_kit/media_kit.dart';

bool _mediaKitReady = false;

/// Inisialisasi `media_kit` (muat `libmpv.so`) secara lazy tepat sebelum
/// pemutar video pertama dibuat agar tidak memblokir cold start di `main()`.
void ensureMediaKitInitialized() {
  if (_mediaKitReady) return;
  _mediaKitReady = true;
  MediaKit.ensureInitialized();
}
