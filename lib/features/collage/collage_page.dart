import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/collage_renderer.dart';
import '../../data/favorites_store.dart';
import '../../data/media_saver.dart';
import '../selection/selection_bars.dart' show ToolbarAction;
import '../viewer/media_viewer_page.dart';
import 'collage_layouts.dart';

/// Gaya bingkai kolase; tombol Bingkai berputar Putih → Blur → Tanpa.
enum CollageFrame {
  white('Putih', Symbols.crop_square_rounded),
  blur('Blur', Symbols.blur_on_rounded),
  none('Tanpa', Symbols.border_clear_rounded);

  const CollageFrame(this.label, this.icon);

  final String label;
  final IconData icon;

  CollageFrame get next => values[(index + 1) % values.length];
}

/// Editor kolase 2–12 foto (Fase 4c).
///
/// Pratinjau memakai thumbnail kecil (aturan performa #4); hasil akhir
/// dirender di native ([CollageRenderer]). Setelah tersimpan, halaman ini
/// diganti viewer yang menampilkan kolase baru (route selesai dengan
/// hasil `true`).
class CollagePage extends StatefulWidget {
  const CollagePage({super.key, required this.photos, required this.favorites});

  static const minPhotos = 2;
  static const maxPhotos = 12;

  final List<AssetEntity> photos;
  final FavoritesStore favorites;

  @override
  State<CollagePage> createState() => _CollagePageState();
}

class _CollagePageState extends State<CollagePage> {
  late final int _count = widget.photos.length;
  late final List<CollageLayout> _layouts = CollageLayout.templatesFor(_count);

  int _layoutIndex = 0;
  CollageRatio _ratio = CollageRatio.square;
  CollageFrame _frame = CollageFrame.white;

  /// Ketebalan bingkai 0–1 (slider).
  double _thickness = 0.7;
  bool _showLayouts = false;
  bool _rendering = false;

  /// Sel i menampilkan foto `_order[i]`.
  late final List<int> _order = List.generate(_count, (i) => i);

  /// Geser/zoom per foto (ikut berpindah saat foto ditukar).
  late final List<CellTransform> _transforms = List.filled(
    _count,
    const CellTransform(),
  );

  late final List<ui.Image?> _images = List.filled(_count, null);

  /// Zoom saat gestur dimulai (ScaleUpdateDetails.scale relatif ke awal).
  double _gestureStartScale = 1;

  @override
  void initState() {
    super.initState();
    for (var i = 0; i < _count; i++) {
      unawaited(_loadThumb(i));
    }
  }

  @override
  void dispose() {
    for (final image in _images) {
      image?.dispose();
    }
    if (_rendering) unawaited(CollageRenderer.cancel());
    super.dispose();
  }

  Future<void> _loadThumb(int i) async {
    // Sel terbesar (2 foto) ± selebar layar; 12 foto cukup lebih kecil.
    final size = _count <= 4 ? 1080 : 720;
    try {
      final bytes = await widget.photos[i].thumbnailDataWithSize(
        ThumbnailSize(size, size),
        quality: 90,
      );
      if (bytes == null || !mounted) return;
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _images[i] = frame.image);
    } catch (e) {
      debugPrint('Thumbnail kolase gagal: $e');
    }
  }

  /// Rasio foto tegak (lebar/tinggi).
  double _aspectOf(int photo) {
    final asset = widget.photos[photo];
    final w = asset.orientatedWidth;
    final h = asset.orientatedHeight;
    if (w > 0 && h > 0) return w / h;
    final image = _images[photo];
    if (image != null) return image.width / image.height;
    return 1;
  }

  Rect _cropOf(int photo, Size cell) =>
      cropFor(_aspectOf(photo), cell.width / cell.height, _transforms[photo]);

  /// Celah bingkai sebagai pecahan sisi pendek kanvas (0,5–2,5 %).
  double get _gapFraction =>
      _frame == CollageFrame.none ? 0 : 0.005 + _thickness * 0.02;

  CollageLayout get _layout => _layouts[_layoutIndex];

  // ---------------------------------------------------------------------------
  // Gestur sel
  // ---------------------------------------------------------------------------

  void _onScaleStart(int photo) {
    _gestureStartScale = _transforms[photo].scale;
  }

  void _onScaleUpdate(int photo, ScaleUpdateDetails d, Size cell) {
    final t = _transforms[photo];
    final scale = (_gestureStartScale * d.scale).clamp(
      1.0,
      CellTransform.maxScale,
    );
    final cellAspect = cell.width / cell.height;
    final crop = cropFor(
      _aspectOf(photo),
      cellAspect,
      CellTransform(scale: scale, center: t.center),
    );
    // Geser jari ke kanan = bagian foto di kiri yang tampil.
    final moved = Offset(
      crop.center.dx - d.focalPointDelta.dx / cell.width * crop.width,
      crop.center.dy - d.focalPointDelta.dy / cell.height * crop.height,
    );
    // Simpan titik tengah yang sudah dibatasi (tidak keluar dari foto).
    final clamped = cropFor(
      _aspectOf(photo),
      cellAspect,
      CellTransform(scale: scale, center: moved),
    ).center;
    setState(
      () => _transforms[photo] = CellTransform(scale: scale, center: clamped),
    );
  }

  void _swap(int from, int to) {
    if (from == to) return;
    HapticFeedback.lightImpact();
    setState(() {
      final a = _order[from];
      _order[from] = _order[to];
      _order[to] = a;
    });
  }

  // ---------------------------------------------------------------------------
  // Simpan
  // ---------------------------------------------------------------------------

  Future<void> _save() async {
    if (_rendering) return;
    setState(() {
      _rendering = true;
      _showLayouts = false;
    });
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    final size = _ratio.outputSize();
    final rects = _layout.cells(size, size.shortestSide * _gapFraction);
    final cells = [
      for (var i = 0; i < rects.length; i++)
        CollageCellSpec(
          id: widget.photos[_order[i]].id,
          dst: rects[i],
          crop: _cropOf(_order[i], rects[i].size),
        ),
    ];
    final blurPhoto = _order.first;
    final dir = await getTemporaryDirectory();
    final file = File(
      '${dir.path}/collage_${DateTime.now().millisecondsSinceEpoch}.jpg',
    );

    final result = await CollageRenderer.render(
      size: size,
      cells: cells,
      output: file.path,
      blurId: _frame == CollageFrame.blur ? widget.photos[blurPhoto].id : null,
      blurCrop: _frame == CollageFrame.blur
          ? cropFor(_aspectOf(blurPhoto), _ratio.aspect, const CellTransform())
          : null,
    );

    AssetEntity? saved;
    if (result == CollageRenderResult.ok) {
      try {
        saved = await MediaSaver.saveCollage(file.path);
      } catch (e) {
        debugPrint('Simpan kolase gagal: $e');
      }
    }
    unawaited(file.delete().then((_) {}, onError: (_) {}));

    final asset = saved;
    if (asset != null) {
      // Tampilkan kolase baru di preview; kembali dari sana = ke grid.
      unawaited(
        navigator.pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => MediaViewerPage(
              assets: [asset],
              initialIndex: 0,
              favorites: widget.favorites,
            ),
          ),
          result: true,
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() => _rendering = false);
    if (result == CollageRenderResult.cancelled) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Kolase gagal disimpan')));
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: AppTheme.dark(),
      child: Builder(builder: _buildScaffold),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return PopScope(
      // Kembali saat render = batalkan render dulu.
      canPop: !_rendering,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(CollageRenderer.cancel());
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          leading: IconButton(
            icon: const Icon(Symbols.close_rounded),
            tooltip: 'Tutup',
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          title: const Text('Kolase'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.sm),
              child: FilledButton(
                onPressed: _rendering ? null : _save,
                child: const Text('Simpan'),
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final canvas = Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: AbsorbPointer(
                  absorbing: _rendering,
                  child: _buildCanvas(context),
                ),
              );
              final controls = _buildControls(context);
              // Landscape: pratinjau kiri, kontrol kanan (lihat ISU-016).
              if (constraints.maxWidth > constraints.maxHeight) {
                return Row(
                  children: [
                    Expanded(child: canvas),
                    SizedBox(
                      width: 320,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: controls,
                      ),
                    ),
                  ],
                );
              }
              return Column(
                children: [
                  Expanded(child: canvas),
                  ...controls,
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildCanvas(BuildContext context) {
    final placeholder = Theme.of(context).colorScheme.surfaceContainerHigh;
    return LayoutBuilder(
      builder: (context, constraints) {
        final box = constraints.biggest;
        final size = box.width / box.height > _ratio.aspect
            ? Size(box.height * _ratio.aspect, box.height)
            : Size(box.width, box.width / _ratio.aspect);
        final rects = _layout.cells(size, size.shortestSide * _gapFraction);
        return Center(
          child: SizedBox.fromSize(
            size: size,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _BackgroundPainter(
                      blur: _frame == CollageFrame.blur
                          ? _images[_order.first]
                          : null,
                    ),
                  ),
                ),
                for (var i = 0; i < rects.length; i++)
                  Positioned.fromRect(
                    rect: rects[i],
                    child: _CollageCell(
                      cell: i,
                      image: _images[_order[i]],
                      crop: _cropOf(_order[i], rects[i].size),
                      placeholder: placeholder,
                      onScaleStart: () => _onScaleStart(_order[i]),
                      onScaleUpdate: (d, cell) =>
                          _onScaleUpdate(_order[i], d, cell),
                      onSwap: (from) => _swap(from, i),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Deretan template, slider ketebalan, lalu toolbar (urut atas-bawah).
  List<Widget> _buildControls(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_rendering) {
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.sm,
            AppSpacing.sm,
          ),
          child: Row(
            children: [
              const Expanded(child: LinearProgressIndicator()),
              const SizedBox(width: AppSpacing.md),
              TextButton(
                onPressed: () => unawaited(CollageRenderer.cancel()),
                child: const Text('Batal'),
              ),
            ],
          ),
        ),
      ];
    }
    return [
      if (_showLayouts)
        SizedBox(
          height: 72,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            itemCount: _layouts.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.sm),
            itemBuilder: (context, i) {
              final selected = i == _layoutIndex;
              return Tooltip(
                message: 'Tata letak ${i + 1}',
                child: InkWell(
                  onTap: () => setState(() => _layoutIndex = i),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: Container(
                    width: 64,
                    padding: const EdgeInsets.all(AppSpacing.xs),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      border: Border.all(
                        color: selected ? scheme.primary : Colors.transparent,
                        width: 2,
                      ),
                    ),
                    child: Center(
                      child: AspectRatio(
                        aspectRatio: _ratio.aspect,
                        child: CustomPaint(
                          painter: _LayoutIconPainter(
                            layout: _layouts[i],
                            color: selected
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      if (_frame != CollageFrame.none)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          child: Row(
            children: [
              const SizedBox(width: AppSpacing.sm),
              Icon(Symbols.line_weight_rounded, color: scheme.onSurfaceVariant),
              Expanded(
                child: Slider(
                  value: _thickness,
                  label: 'Ketebalan bingkai',
                  semanticFormatterCallback: (v) =>
                      'Ketebalan bingkai ${(v * 100).round()} persen',
                  onChanged: (v) => setState(() => _thickness = v),
                ),
              ),
            ],
          ),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.xs,
          AppSpacing.lg,
          AppSpacing.sm,
        ),
        child: Row(
          children: [
            ToolbarAction(
              icon: _frame.icon,
              label: _frame.label,
              tooltip: 'Bingkai: ${_frame.label}',
              onPressed: () => setState(() => _frame = _frame.next),
            ),
            ToolbarAction(
              icon: Symbols.aspect_ratio_rounded,
              label: _ratio.label,
              tooltip: 'Rasio ${_ratio.label}',
              onPressed: () => setState(() => _ratio = _ratio.next),
            ),
            ToolbarAction(
              icon: Symbols.dashboard_rounded,
              filled: _showLayouts,
              label: 'Tata letak',
              tooltip: _showLayouts
                  ? 'Tutup pilihan tata letak'
                  : 'Pilih tata letak',
              onPressed: () => setState(() => _showLayouts = !_showLayouts),
            ),
          ],
        ),
      ),
    ];
  }
}

// -----------------------------------------------------------------------------
// Sel
// -----------------------------------------------------------------------------

/// Satu sel: geser/cubit = atur posisi & zoom foto; tekan lama lalu seret ke
/// sel lain = tukar foto.
class _CollageCell extends StatelessWidget {
  const _CollageCell({
    required this.cell,
    required this.image,
    required this.crop,
    required this.placeholder,
    required this.onScaleStart,
    required this.onScaleUpdate,
    required this.onSwap,
  });

  final int cell;
  final ui.Image? image;
  final Rect crop;
  final Color placeholder;
  final VoidCallback onScaleStart;
  final void Function(ScaleUpdateDetails details, Size cell) onScaleUpdate;

  /// Foto dari sel [from] dijatuhkan ke sel ini.
  final ValueChanged<int> onSwap;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        Widget picture(Size s) => CustomPaint(
          size: s,
          painter: _CellPainter(
            image: image,
            crop: crop,
            placeholder: placeholder,
          ),
        );
        // Bayangan seret maks ±160 dp, di bawah jari.
        final feedbackScale = (160 / size.longestSide).clamp(0.0, 1.0);
        final feedbackSize = size * feedbackScale;

        return DragTarget<int>(
          onWillAcceptWithDetails: (d) => d.data != cell,
          onAcceptWithDetails: (d) => onSwap(d.data),
          builder: (context, candidates, _) => LongPressDraggable<int>(
            data: cell,
            hapticFeedbackOnStart: true,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            feedback: Transform.translate(
              offset: Offset(-feedbackSize.width / 2, -feedbackSize.height / 2),
              child: Opacity(opacity: 0.85, child: picture(feedbackSize)),
            ),
            childWhenDragging: Opacity(opacity: 0.35, child: picture(size)),
            child: GestureDetector(
              onScaleStart: (_) => onScaleStart(),
              onScaleUpdate: (d) => onScaleUpdate(d, size),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  picture(size),
                  if (candidates.isNotEmpty)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: primary, width: 3),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CellPainter extends CustomPainter {
  _CellPainter({
    required this.image,
    required this.crop,
    required this.placeholder,
  });

  final ui.Image? image;
  final Rect crop;
  final Color placeholder;

  @override
  void paint(Canvas canvas, Size size) {
    final img = image;
    final dst = Offset.zero & size;
    if (img == null) {
      canvas.drawRect(dst, Paint()..color = placeholder);
      return;
    }
    final src = Rect.fromLTRB(
      crop.left * img.width,
      crop.top * img.height,
      crop.right * img.width,
      crop.bottom * img.height,
    );
    canvas.drawImageRect(
      img,
      src,
      dst,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_CellPainter old) =>
      old.image != image || old.crop != crop || old.placeholder != placeholder;
}

/// Latar kanvas: putih, atau foto [blur] (menutupi kanvas) yang di-blur.
class _BackgroundPainter extends CustomPainter {
  _BackgroundPainter({required this.blur});

  final ui.Image? blur;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = Colors.white);
    final img = blur;
    if (img == null) return;
    final crop = cropFor(
      img.width / img.height,
      size.width / size.height,
      const CellTransform(),
    );
    final src = Rect.fromLTRB(
      crop.left * img.width,
      crop.top * img.height,
      crop.right * img.width,
      crop.bottom * img.height,
    );
    // Sigma ± blur hasil render (bitmap 64 px di-box-blur lalu dibesarkan).
    final sigma = size.longestSide * 0.045;
    canvas
      ..save()
      ..clipRect(rect)
      ..drawImageRect(
        img,
        src,
        rect,
        Paint()
          ..filterQuality = FilterQuality.low
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: TileMode.clamp,
          ),
      )
      ..restore();
  }

  @override
  bool shouldRepaint(_BackgroundPainter old) => old.blur != blur;
}

/// Ikon template di deretan Tata letak.
class _LayoutIconPainter extends CustomPainter {
  _LayoutIconPainter({required this.layout, required this.color});

  final CollageLayout layout;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (final r in layout.cells(size, 2)) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(1.5)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LayoutIconPainter old) =>
      old.layout != layout || old.color != color;
}
