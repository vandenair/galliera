import 'dart:async';

import 'package:flutter/material.dart';

import 'core/theme/app_theme.dart';
import 'data/favorites_store.dart';
import 'data/gallery_controller.dart';
import 'data/local_db.dart';
import 'features/shell/gallery_shell.dart';

class GallieraApp extends StatefulWidget {
  const GallieraApp({super.key});

  @override
  State<GallieraApp> createState() => _GallieraAppState();
}

class _GallieraAppState extends State<GallieraApp> with WidgetsBindingObserver {
  late final GalleryController _controller = GalleryController();
  final LocalDb _db = LocalDb();
  late final FavoritesStore _favorites = FavoritesStore(_db);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Favorit dimuat sekali (paralel dengan galeri); cover kartu Favorit
    // dimuat ulang setelah izin galeri pasti ada.
    unawaited(_favorites.load());
    unawaited(_controller.bootstrap().then((_) => _favorites.refreshCover()));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _controller.refreshOnResume();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    _favorites.dispose();
    unawaited(_db.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Galliera',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      home: GalleryShell(controller: _controller, favorites: _favorites),
    );
  }
}
