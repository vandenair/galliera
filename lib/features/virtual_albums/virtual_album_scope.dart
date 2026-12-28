import 'package:flutter/widgets.dart';

import '../../data/virtual_album_store.dart';

/// Menyediakan [VirtualAlbumStore] untuk seluruh aplikasi (di atas
/// `MaterialApp`, seperti `TagScope`), jadi terjangkau dari route viewer dan
/// bottom sheet.
///
/// Tidak mendaftarkan dependensi rebuild: widget yang menampilkan album
/// mendengarkan store sendiri.
class VirtualAlbumScope extends InheritedWidget {
  const VirtualAlbumScope({
    super.key,
    required this.store,
    required super.child,
  });

  final VirtualAlbumStore store;

  static VirtualAlbumStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<VirtualAlbumScope>()?.store;

  static VirtualAlbumStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'VirtualAlbumScope tidak ditemukan');
    return store!;
  }

  @override
  bool updateShouldNotify(VirtualAlbumScope oldWidget) =>
      store != oldWidget.store;
}
