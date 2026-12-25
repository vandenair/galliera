import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/media_tools.dart';
import '../../data/video_export_effects.dart';
import 'gif_trimmer.dart';

/// Hasil editor GIF: file GIF sementara (pemanggil yang menyimpan ke galeri
/// lalu menghapusnya) + JPEG kecil frame pertama untuk thumbnail konfirmasi
/// (agar GIF besar tidak perlu dibaca utuh).
class GifEditorResult {
  const GifEditorResult(this.path, this.thumbnail);

  final String path;
  final Uint8List? thumbnail;
}

/// Halaman pembuat GIF (selalu gelap, seperti viewer).
///
/// Saat dibuka, frame kecil jendela 6 detik di sekitar posisi video diambil
/// sekali ([GifRenderer.extractFrames], decoder hardware). Preview diputar
/// dari frame itu di Flutter, jadi ganti mode / geser trim langsung terlihat;
/// GIF sungguhan baru dibuat saat Simpan.
class GifEditorPage extends StatefulWidget {
  const GifEditorPage({
    super.key,
    required this.videoPath,
    required this.totalDuration,
    required this.currentPosition,
    this.exportEffects = VideoExportEffects.empty,
  });

  final String videoPath;
  final Duration totalDuration;
  final Duration currentPosition;

  /// Snapshot efek tampilan dari pemutar (`F9c-tsf`: filter warna + sinematik).
  final VideoExportEffects exportEffects;

  @override
  State<GifEditorPage> createState() => _GifEditorPageState();
}

class _GifEditorPageState extends State<GifEditorPage> {
  static const _minLength = Duration(milliseconds: 500);
  static const _fps = GifRenderer.fps;

  late final Duration _windowStart;
  late final Duration _windowEnd;
  late Duration _start;
  late Duration _end;
  GifPlayMode _mode = GifPlayMode.forward;
  bool _burnColor = false;
  bool _burnCinematic = false;

  // Frame preview
  GifFrameJob? _frames;
  final List<ui.Image> _images = [];
  bool _decoding = false;
  bool _framesDone = false;
  bool _framesFailed = false;
  bool _disposed = false;

  // Pemutaran preview
  Timer? _ticker;
  int _tick = 0;
  bool _scrubbing = false;
  final ValueNotifier<int?> _shown = ValueNotifier(null);
  final ValueNotifier<Duration?> _playhead = ValueNotifier(null);

  // Render final
  GifRenderJob? _renderJob;
  double? _progress;

  bool get _rendering => _renderJob != null;

  @override
  void initState() {
    super.initState();
    final total = widget.totalDuration;
    final pos = _clamp(widget.currentPosition, Duration.zero, total);

    // Jendela = 6 detik di sekitar posisi (−3 s … +3 s); di dekat awal/akhir
    // video jendela digeser agar tetap 6 detik. Video lebih pendek = semua.
    final windowLength = total < GifRenderer.maxLength
        ? total
        : GifRenderer.maxLength;
    _windowStart = _clamp(
      pos - windowLength ~/ 2,
      Duration.zero,
      total - windowLength,
    );
    _windowEnd = _windowStart + windowLength;
    _start = _windowStart;
    _end = _windowEnd;

    _loadFrames();
    _ticker = Timer.periodic(
      Duration(microseconds: Duration.microsecondsPerSecond ~/ _fps),
      (_) => _onTick(),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    unawaited(_renderJob?.cancel());
    unawaited(_frames?.dispose());
    for (final image in _images) {
      image.dispose();
    }
    _shown.dispose();
    _playhead.dispose();
    super.dispose();
  }

  static Duration _clamp(Duration v, Duration lo, Duration hi) =>
      v < lo ? lo : (v > hi ? hi : v);

  // ---------------------------------------------------------------------------
  // Frame
  // ---------------------------------------------------------------------------

  void _loadFrames() {
    if (widget.videoPath.isEmpty) return;
    final old = _frames;
    if (old != null) unawaited(old.dispose());
    for (final image in _images) {
      image.dispose();
    }
    _images.clear();
    _shown.value = null;
    _framesDone = false;
    _framesFailed = false;

    final job = GifRenderer.extractFrames(
      inputPath: widget.videoPath,
      start: _windowStart,
      length: _windowEnd - _windowStart,
    );
    _frames = job;
    job.ready.addListener(_decodeReady);
    unawaited(
      job.done.then((count) {
        if (_disposed || _frames != job) return;
        setState(() {
          _framesDone = true;
          _framesFailed = count == null || count == 0;
        });
        _decodeReady();
      }),
    );
  }

  /// Jumlah frame jendela (perkiraan sampai pengambilan selesai).
  int get _frameCount {
    final job = _frames;
    if (job == null) return 0;
    return _framesDone ? job.ready.value : job.expectedCount;
  }

  /// Decode frame yang sudah ditulis, berurutan, di luar build.
  Future<void> _decodeReady() async {
    final job = _frames;
    if (_decoding || job == null) return;
    _decoding = true;
    try {
      while (!_disposed && _frames == job && _images.length < job.ready.value) {
        final index = _images.length;
        final bytes = await File(job.framePath(index)).readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        codec.dispose();
        if (_disposed || _frames != job) {
          frame.image.dispose();
          return;
        }
        _images.add(frame.image);
        if (_shown.value == null) _show(index);
        // Strip frame cukup diperbarui sesekali.
        if (index % 6 == 0 || _images.length == job.ready.value) {
          setState(() {});
        }
      }
    } catch (e) {
      debugPrint('[GIF] decode frame gagal: $e');
    } finally {
      _decoding = false;
    }
  }

  int _indexAt(Duration t) =>
      ((t - _windowStart).inMilliseconds * _fps / 1000).round();

  Duration _timeOf(int index) =>
      _windowStart + Duration(milliseconds: (index * 1000 / _fps).round());

  /// Index frame rentang saat ini: `[first, end)`; null bila belum ada frame.
  (int, int)? _range() {
    final count = _frameCount;
    if (count == 0) return null;
    final a = _indexAt(_start).clamp(0, count - 1);
    final b = _indexAt(_end).clamp(a + 1, count);
    return (a, b);
  }

  /// Urutan index frame untuk rentang + mode saat ini (sama dengan graf
  /// filter render: Keduanya = maju lalu mundur tanpa frame balik ganda).
  List<int> _sequence() {
    final range = _range();
    if (range == null) return const [];
    final (a, b) = range;
    final forward = [for (var i = a; i < b; i++) i];
    return switch (_mode) {
      GifPlayMode.forward => forward,
      GifPlayMode.reverse => forward.reversed.toList(),
      GifPlayMode.pingPong => [...forward, ...forward.reversed.skip(1)],
    };
  }

  void _onTick() {
    if (_scrubbing || _rendering || _images.isEmpty) return;
    final sequence = _sequence();
    if (sequence.isEmpty) return;
    final index = sequence[_tick % sequence.length];
    _tick++;
    // Frame belum siap: tetap di frame terakhir yang tampil.
    if (index < _images.length) _show(index);
  }

  void _show(int index, {bool playhead = true}) {
    if (index < 0 || index >= _images.length) return;
    _shown.value = index;
    _playhead.value = playhead ? _timeOf(index) : null;
  }

  /// Saat trim digeser: tampilkan frame di batas yang sedang digeser. Garis
  /// playhead disembunyikan selama menggeser (posisinya di tepi rentang
  /// membuatnya muncul-hilang).
  void _onTrimChanged(Duration start, Duration end) {
    final at = start != _start
        ? start
        : end != _end
        ? end - const Duration(milliseconds: 1000 ~/ _fps)
        : start;
    setState(() {
      _start = start;
      _end = end;
      _scrubbing = true;
    });
    if (_images.isEmpty) return;
    _show(_indexAt(at).clamp(0, _images.length - 1), playhead: false);
  }

  void _onTrimEnd() {
    _scrubbing = false;
    _tick = 0;
  }

  // ---------------------------------------------------------------------------
  // Render final
  // ---------------------------------------------------------------------------

  Future<void> _save() async {
    if (_rendering || widget.videoPath.isEmpty) return;

    void onProgress(double value) {
      if (mounted && _renderJob != null) setState(() => _progress = value);
    }

    String? tempCubePath;
    try {
      final effects = widget.exportEffects;
      if (_burnColor && effects.hasColor) {
        tempCubePath = await VideoExportEffects.writeTempCubeLut(
          effects.colorEdit!.matrix,
        );
      }
      if (!mounted) return;
      final videoFilter = VideoExportEffects.buildCombinedVideoFilter(
        cubeLutPath: tempCubePath,
        burnCinematic: _burnCinematic,
        segments: effects.cinematicSegments,
        clipStart: _start,
        clipEnd: _end,
        manualCinematic: effects.manualCinematic,
        manualBarPct: effects.manualBarPct,
      );

      // Dari frame yang sudah diambil bila lengkap (tanpa decode ulang video);
      // selain itu langsung dari video.
      final frames = _frames;
      final range = _range();
      final fromFrames =
          frames != null && _framesDone && !_framesFailed && range != null;
      final job = fromFrames
          ? GifRenderer.renderFromFrames(
              frames: frames,
              firstIndex: range.$1,
              count: range.$2 - range.$1,
              mode: _mode,
              videoFilter: videoFilter,
              onProgress: onProgress,
            )
          : GifRenderer.render(
              inputPath: widget.videoPath,
              start: _start,
              length: _end - _start,
              mode: _mode,
              videoFilter: videoFilter,
              onProgress: onProgress,
            );
      setState(() {
        _renderJob = job;
        _progress = null;
      });

      final path = await job.result;
      if (!mounted) {
        unawaited(GifRenderer.deleteTemp(path));
        return;
      }
      if (path != null) {
        final thumbnail = await _thumbnail();
        if (!mounted) {
          unawaited(GifRenderer.deleteTemp(path));
          return;
        }
        Navigator.of(context).pop(GifEditorResult(path, thumbnail));
        return;
      }
      // Dibatalkan: kembali ke mode edit.
      setState(() => _renderJob = null);
    } on GifRenderException catch (e) {
      debugPrint('Render GIF gagal: ${e.message}');
      if (!mounted) return;
      setState(() => _renderJob = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gagal membuat GIF. Coba rentang lain.')),
      );
    } finally {
      await GifRenderer.deleteTemp(tempCubePath);
    }
  }

  /// JPEG kecil frame pertama GIF (urutan mode) untuk thumbnail konfirmasi.
  Future<Uint8List?> _thumbnail() async {
    final job = _frames;
    final sequence = _sequence();
    if (job == null || sequence.isEmpty) return null;
    final index = sequence.first;
    if (index >= job.ready.value) return null;
    try {
      return await File(job.framePath(index)).readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<void> _cancelRender() async {
    await _renderJob?.cancel();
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
    final length = _end - _start;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Symbols.close_rounded),
          tooltip: 'Tutup',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: const Text('Buat GIF'),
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
        // Landscape (lebih lebar dari tinggi): preview di kiri, kontrol di
        // kanan. Satu kolom di landscape / font besar membuat kontrol
        // memakan semua tinggi dan preview mengecil jadi ±0 (ISU-016).
        child: LayoutBuilder(
          builder: (context, constraints) {
            final preview = Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: _buildPreview(context),
            );
            final controls = _buildControls(context, length);
            if (constraints.maxWidth > constraints.maxHeight) {
              return Row(
                children: [
                  Expanded(flex: 5, child: preview),
                  Expanded(
                    flex: 6,
                    child: Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.lg,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: controls,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }
            return Column(
              children: [
                Expanded(child: preview),
                ...controls,
              ],
            );
          },
        ),
      ),
    );
  }

  /// Label rentang, trimmer, mode putar, dan panel render (urut atas-bawah).
  List<Widget> _buildControls(BuildContext context, Duration length) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
    return [
      Text.rich(
        TextSpan(
          children: [
            TextSpan(text: '${formatGifTime(_start)} – ${formatGifTime(_end)}'),
            TextSpan(
              text: '  ·  ${formatGifLength(length)}',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
        style: text.titleMedium?.copyWith(
          color: Colors.white,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: GifTrimmer(
          windowStart: _windowStart,
          windowEnd: _windowEnd,
          start: _start,
          end: _end,
          minLength: _minLength,
          maxLength: GifRenderer.maxLength,
          enabled: !_rendering,
          strip: _FrameStrip(images: _images, total: _frameCount),
          playhead: _playhead,
          onChanged: _onTrimChanged,
          onChangeEnd: _onTrimEnd,
        ),
      ),
      const SizedBox(height: AppSpacing.xl),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: SizedBox(
          width: double.infinity,
          child: SegmentedButton<GifPlayMode>(
            segments: const [
              ButtonSegment(value: GifPlayMode.forward, label: Text('Maju')),
              ButtonSegment(value: GifPlayMode.reverse, label: Text('Mundur')),
              ButtonSegment(
                value: GifPlayMode.pingPong,
                label: Text('Keduanya'),
              ),
            ],
            selected: {_mode},
            showSelectedIcon: false,
            onSelectionChanged: _rendering
                ? null
                : (value) {
                    HapticFeedback.selectionClick();
                    setState(() {
                      _mode = value.first;
                      _tick = 0;
                    });
                  },
          ),
        ),
      ),
      const SizedBox(height: AppSpacing.md),
      _buildEffectsRow(context),
      const SizedBox(height: AppSpacing.sm),
      _buildRenderPanel(context),
    ];
  }

  Widget _buildEffectsRow(BuildContext context) {
    final effects = widget.exportEffects;
    final theme = Theme.of(context);
    final hasColor = effects.hasColor;
    final hasCinematic = effects.hasCinematic;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            Text(
              'Sertakan efek:',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            FilterChip(
              avatar: const Icon(Symbols.palette_rounded, size: 18),
              label: const Text('Filter warna'),
              selected: _burnColor,
              onSelected: _rendering || !hasColor
                  ? null
                  : (value) {
                      HapticFeedback.selectionClick();
                      setState(() => _burnColor = value);
                    },
            ),
            const SizedBox(width: AppSpacing.xs),
            FilterChip(
              avatar: const Icon(Symbols.theaters_rounded, size: 18),
              label: const Text('Bar sinematik'),
              selected: _burnCinematic,
              onSelected: _rendering || !hasCinematic
                  ? null
                  : (value) {
                      HapticFeedback.selectionClick();
                      setState(() => _burnCinematic = value);
                    },
            ),
          ],
        ),
      ),
    );
  }

  double _previewCinematicBarPct(int frameIndex) {
    if (!_burnCinematic) return 0;
    final effects = widget.exportEffects;
    if (effects.cinematicSegments.isNotEmpty) {
      final t = _timeOf(frameIndex);
      for (final seg in effects.cinematicSegments) {
        if (seg.contains(t)) return seg.barPct;
      }
      return 0;
    }
    return effects.manualCinematic ? effects.manualBarPct : 0;
  }

  Widget _buildPreview(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final effects = widget.exportEffects;
    final applyColor = _burnColor && effects.hasColor;

    if (_framesFailed && _images.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Pratinjau gagal dibuat',
              style: TextStyle(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextButton(
              onPressed: () => setState(_loadFrames),
              child: const Text('Coba lagi'),
            ),
          ],
        ),
      );
    }

    final count = _frameCount;
    final loading = !_framesDone && count > 0;
    return Column(
      children: [
        Expanded(
          child: ValueListenableBuilder<int?>(
            valueListenable: _shown,
            builder: (context, index, _) {
              if (index == null || index >= _images.length) {
                return const Center(
                  child: SizedBox(
                    width: 32,
                    height: 32,
                    child: CircularProgressIndicator(strokeWidth: 3),
                  ),
                );
              }
              final img = _images[index];
              Widget frameWidget = RawImage(
                image: img,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
              );
              if (applyColor && effects.colorEdit != null) {
                frameWidget = ColorFiltered(
                  colorFilter: ColorFilter.matrix(effects.colorEdit!.matrix),
                  child: frameWidget,
                );
              }
              final barPct = _previewCinematicBarPct(index);
              if (barPct > 0) {
                final aspect = img.width / img.height;
                frameWidget = Center(
                  child: AspectRatio(
                    aspectRatio: aspect,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        frameWidget,
                        Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              flex: (barPct * 1000).round(),
                              child: const ColoredBox(color: Colors.black),
                            ),
                            Spacer(
                              flex: ((1 - barPct * 2) * 1000)
                                  .round()
                                  .clamp(1, 1000),
                            ),
                            Expanded(
                              flex: (barPct * 1000).round(),
                              child: const ColoredBox(color: Colors.black),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }
              return Semantics(
                image: true,
                label: 'Pratinjau GIF',
                child: frameWidget,
              );
            },
          ),
        ),
        // Progres pengambilan frame; tinggi tetap agar tata letak diam.
        SizedBox(
          height: AppSpacing.lg,
          child: Center(
            child: AnimatedOpacity(
              opacity: loading ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: SizedBox(
                width: 96,
                child: LinearProgressIndicator(
                  value: count == 0 ? null : _images.length / count,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// Progres + Batal saat render; ruang kosong setinggi sama bila tidak,
  /// agar tata letak tidak melompat.
  Widget _buildRenderPanel(BuildContext context) {
    final theme = Theme.of(context);
    final progress = _progress;
    final label = progress == null
        ? 'Menyiapkan GIF…'
        : 'Membuat GIF… ${(progress * 100).round()}%';

    return SizedBox(
      height: 72,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        child: !_rendering
            ? const SizedBox.expand()
            : Padding(
                key: const ValueKey('render'),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          LinearProgressIndicator(
                            value: progress,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.lg),
                    OutlinedButton(
                      onPressed: _cancelRender,
                      child: const Text('Batal'),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Strip frame di trek trimmer: beberapa frame merata sepanjang jendela.
/// Sel yang frame-nya belum siap dibiarkan kosong.
class _FrameStrip extends StatelessWidget {
  const _FrameStrip({required this.images, required this.total});

  final List<ui.Image> images;
  final int total;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (total == 0) return const SizedBox.shrink();
        // Sel kira-kira berbentuk potret (lebar ±0,6 × tinggi).
        final cells = (constraints.maxWidth / (constraints.maxHeight * 0.6))
            .ceil()
            .clamp(1, total);
        return Row(
          children: [
            for (var k = 0; k < cells; k++)
              Expanded(child: _cell(_frameFor(k, cells))),
          ],
        );
      },
    );
  }

  /// Frame di tengah sel ke-[k].
  int _frameFor(int k, int cells) =>
      (((k + 0.5) / cells) * total).floor().clamp(0, total - 1);

  Widget _cell(int index) {
    if (index >= images.length) return const SizedBox.expand();
    return RawImage(
      image: images[index],
      fit: BoxFit.cover,
      filterQuality: FilterQuality.low,
    );
  }
}
