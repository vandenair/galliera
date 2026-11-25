import 'package:flutter/widgets.dart';

import 'gallery_controller.dart';

/// Menyediakan [GalleryController] ke layar anak (mis. viewer & toolbar mode
/// pilih untuk alur "Tambahkan ke" album asli) tanpa mengoper lewat banyak
/// konstruktor.
class GalleryControllerScope extends InheritedWidget {
  const GalleryControllerScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final GalleryController controller;

  static GalleryController of(BuildContext context) {
    final scope = context
        .getInheritedWidgetOfExactType<GalleryControllerScope>();
    assert(scope != null, 'GalleryControllerScope tidak ditemukan di tree');
    return scope!.controller;
  }

  @override
  bool updateShouldNotify(GalleryControllerScope oldWidget) =>
      controller != oldWidget.controller;
}
