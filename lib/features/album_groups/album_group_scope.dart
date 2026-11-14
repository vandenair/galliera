import 'package:flutter/widgets.dart';

import '../../data/album_group_store.dart';

/// Menyediakan [AlbumGroupStore] untuk seluruh aplikasi (di atas
/// `MaterialApp`, seperti `VirtualAlbumScope`).
///
/// Tidak mendaftarkan dependensi rebuild: widget yang menampilkan grup
/// mendengarkan store sendiri.
class AlbumGroupScope extends InheritedWidget {
  const AlbumGroupScope({super.key, required this.store, required super.child});

  final AlbumGroupStore store;

  static AlbumGroupStore of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AlbumGroupScope>();
    assert(scope != null, 'AlbumGroupScope tidak ditemukan');
    return scope!.store;
  }

  @override
  bool updateShouldNotify(AlbumGroupScope oldWidget) =>
      store != oldWidget.store;
}
