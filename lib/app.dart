import 'package:flutter/material.dart';

import 'core/theme/app_theme.dart';
import 'data/gallery_controller.dart';
import 'features/shell/gallery_shell.dart';

class GallieraApp extends StatefulWidget {
  const GallieraApp({super.key});

  @override
  State<GallieraApp> createState() => _GallieraAppState();
}

class _GallieraAppState extends State<GallieraApp> {
  late final GalleryController _controller = GalleryController();

  @override
  void initState() {
    super.initState();
    _controller.bootstrap();
  }

  @override
  void dispose() {
    _controller.dispose();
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
      home: GalleryShell(controller: _controller),
    );
  }
}
