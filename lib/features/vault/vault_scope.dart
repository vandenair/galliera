import 'package:flutter/widgets.dart';

import '../../data/vault_store.dart';

/// Menyediakan [VaultStore] ke seluruh pohon widget (di atas `MaterialApp`,
/// sehingga terjangkau dari tab Album, Jelajah, viewer, dan mode pilih).
class VaultScope extends InheritedWidget {
  const VaultScope({super.key, required this.store, required super.child});

  final VaultStore store;

  static VaultStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<VaultScope>()?.store;

  static VaultStore of(BuildContext context) {
    final store = maybeOf(context);
    assert(store != null, 'VaultScope tidak ditemukan');
    return store!;
  }

  @override
  bool updateShouldNotify(VaultScope oldWidget) => store != oldWidget.store;
}
