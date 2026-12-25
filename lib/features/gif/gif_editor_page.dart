import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/media_tools.dart';
import '../../data/rust_bridge.dart';
import '../../data/video_export_effects.dart';
import 'gif_frame_buffer.dart';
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
    this.initialPreviewBytes,
  });

  final String videoPath;
  final Duration totalDuration;
  final Duration currentPosition;

  /// Snapshot efek tampilan dari pemutar (`F9c-tsf`: filter warna + sinematik).
  final VideoExportEffects exportEffects;

  /// Tangkap layar instan dari pemutar agar pratinjau langsung tampil sejak
  /// frame pertama tanpa layar hitam + spinner saat video 4K mulai diekstrak.
  final Uint8List? initialPreviewBytes;

  @override
  State<GifEditorPage> createState() => _GifEditorPageState();
}

class _GifEditorPageState extends State<GifEditorPage>
    with SingleTickerProviderStateMixin {
  static const _minLength = Duration(milliseconds: 500);
  static const _fps = GifRenderer.fps;
  static const _maxStripSamples = 12;

  late final Duration _windowStart;
  late final Duration _windowEnd;
  late Duration _start;
  late Duration _end;
  GifPlayMode _mode = GifPlayMode.forward;
  bool _burnColor = false;
  bool _burnCinematic = false;

  // Buffer frame hemat RAM (`ISU-012`): bytes JPEG terkompresi + LRU preview
  // (maks 4 `ui.Image`) + <= 12 thumbnail strip kecil.
  GifFrameJob? _frames;
  GifSlidingFrameBuffer _buffer = GifSlidingFrameBuffer(maxPreviewFrames: 4);
  Set<int> _stripTargets = const {};
  int _lastKnownStripTotal = 0;
  bool _ingesting = false;
  bool _framesDone = false;
  bool _framesFailed = false;
  bool _disposed = false;
  int _targetPreviewPx = GifRenderer.longSide;

  // Pemutaran preview tersinkron vsync
  late final Ticker _ticker;
  int _lastTickStep = -1;
  int _tick = 0;
  bool _scrubbing = false;
  int _scrubGen = 0;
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

    _ticker = createTicker(_onVsyncTick);
    _loadFrames();
  }

  @override
  void dispose() {
    _disposed = true;
    _ticker.dispose();
    unawaited(_renderJob?.cancel());
    unawaited(_frames?.dispose());
    _buffer.dispose();
    _shown.dispose();
    _playhead.dispose();
    super.dispose();
  }

  static Duration _clamp(Duration v, Duration lo, Duration hi) =>
      v < lo ? lo : (v > hi ? hi : v);

  // ---------------------------------------------------------------------------
  // Frame
  // ---------------------------------------------------------------------------

  void _syncTicker() {
    final shouldRun =
        !_disposed && !_scrubbing && !_rendering && _buffer.compressedCount > 0;
    if (shouldRun && !_ticker.isActive) {
      _lastTickStep = -1;
      _ticker.start();
    } else if (!shouldRun && _ticker.isActive) {
      _ticker.stop();
      _lastTickStep = -1;
    }
  }

  void _refreshStripTargets() {
    final total = _frameCount;
    if (total == _lastKnownStripTotal && _stripTargets.isNotEmpty) return;
    _lastKnownStripTotal = total;
    _stripTargets = computeStripSampleIndices(
      total,
      maxSamples: _maxStripSamples,
    ).toSet();
  }

  void _loadFrames() {
    if (widget.videoPath.isEmpty) return;
    final old = _frames;
    if (old != null) unawaited(old.dispose());
    _buffer.dispose();
    _buffer = GifSlidingFrameBuffer(maxPreviewFrames: 4);
    _shown.value = null;
    _playhead.value = null;
    _framesDone = false;
    _framesFailed = false;
    _stripTargets = const {};
    _lastKnownStripTotal = 0;

    final job = GifRenderer.extractFrames(
      inputPath: widget.videoPath,
      start: _windowStart,
      length: _windowEnd - _windowStart,
    );
    _frames = job;
    _refreshStripTargets();
    job.ready.addListener(_ingestReadyFrames);
    unawaited(
      job.done.then((count) {
        if (_disposed || _frames != job) return;
        setState(() {
          _framesDone = true;
          _framesFailed = count == null || count == 0;
        });
        _refreshStripTargets();
        _ingestReadyFrames();
      }),
    );
  }

  /// Jumlah frame jendela (perkiraan sampai pengambilan selesai).
  int get _frameCount {
    final job = _frames;
    if (job == null) return 0;
    return _framesDone ? job.ready.value : job.expectedCount;
  }

  /// Baca bytes JPEG frame yang baru selesai ditulis ke memori terkompresi;
  /// hanya decode thumbnail strip (<= 12) dan frame preview aktif/prefetch.
  Future<void> _ingestReadyFrames() async {
    final job = _frames;
    if (_ingesting || job == null || _buffer.isDisposed) return;
    _ingesting = true;
    try {
      while (!_disposed &&
          _frames == job &&
          !_buffer.isDisposed &&
          _buffer.compressedCount < job.ready.value) {
        final index = _buffer.compressedCount;
        final bytes = await File(job.framePath(index)).readAsBytes();
        if (_disposed || _frames != job || _buffer.isDisposed) return;
        _buffer.putCompressed(index, bytes);

        _refreshStripTargets();
        var updatedUi = false;
        if (_stripTargets.contains(index)) {
          await _buffer.ensureStripDecoded(index);
          updatedUi = true;
        }
        if (_shown.value == null) {
          final img = await _buffer.ensurePreviewDecoded(
            index,
            targetMaxSide: _targetPreviewPx,
          );
          if (img != null && !_disposed && _frames == job) {
            _show(index);
            _syncTicker();
          }
          updatedUi = true;
        }
        // Strip & progres cukup diperbarui tiap beberapa frame atau saat akhir.
        if (updatedUi || index % 6 == 0 || index + 1 == job.ready.value) {
          if (mounted) setState(() {});
        }
      }
      if (!_disposed && _frames == job && _framesDone) {
        for (final target in _stripTargets) {
          if (_buffer.hasCompressed(target) &&
              _buffer.stripAt(target) == null) {
            await _buffer.ensureStripDecoded(target);
          }
        }
        if (mounted) setState(() {});
      }
    } catch (e) {
      debugPrint('[GIF] baca frame gagal: $e');
    } finally {
      _ingesting = false;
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
    return GifRenderer.buildFrameSequence(
      firstIndex: a,
      count: b - a,
      mode: _mode,
    );
  }

  void _onVsyncTick(Duration elapsed) {
    if (_scrubbing || _rendering || _buffer.compressedCount == 0) return;
    final step =
        (elapsed.inMicroseconds * _fps) ~/ Duration.microsecondsPerSecond;
    if (step == _lastTickStep) return;
    _lastTickStep = step;

    final sequence = _sequence();
    if (sequence.isEmpty) return;

    final index = sequence[_tick % sequence.length];
    if (_buffer.previewAt(index) != null) {
      _show(index);
      _tick++;
    } else if (_buffer.hasCompressed(index)) {
      unawaited(
        _buffer.ensurePreviewDecoded(
          index,
          pinnedIndex: _shown.value,
          targetMaxSide: _targetPreviewPx,
        ),
      );
    }

    // Prefetch 2 frame berikutnya agar pergantian 15 fps mulus tanpa lonjakan RAM.
    final pinned = _shown.value;
    for (var ahead = 0; ahead < 2; ahead++) {
      final nextIdx = sequence[(_tick + ahead) % sequence.length];
      if (_buffer.previewAt(nextIdx) == null &&
          _buffer.hasCompressed(nextIdx)) {
        unawaited(
          _buffer.ensurePreviewDecoded(
            nextIdx,
            pinnedIndex: pinned,
            targetMaxSide: _targetPreviewPx,
          ),
        );
      }
    }
  }

  void _show(int index, {bool playhead = true}) {
    if (_buffer.previewAt(index) == null) return;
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
    _syncTicker();
    if (_buffer.compressedCount == 0) return;
    final targetIdx = _indexAt(at).clamp(0, _buffer.compressedCount - 1);
    if (_buffer.previewAt(targetIdx) != null) {
      _show(targetIdx, playhead: false);
      return;
    }
    final gen = ++_scrubGen;
    unawaited(
      _buffer
          .ensurePreviewDecoded(
            targetIdx,
            pinnedIndex: _shown.value,
            targetMaxSide: _targetPreviewPx,
          )
          .then((img) {
            if (_disposed || !_scrubbing || gen != _scrubGen || img == null) {
              return;
            }
            _show(targetIdx, playhead: false);
          }),
    );
  }

  void _onTrimEnd() {
    _scrubbing = false;
    _tick = 0;
    _syncTicker();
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
      final frames = _frames;
      final range = _range();
      final fromFrames =
          frames != null && _framesDone && !_framesFailed && range != null;
      final useRustFrames = fromFrames && RustBridge.instance.supportsGifEngine;

      // Bila memakai jalur Rust dari frame, matriks warna & bar sinematik
      // dikirim langsung tanpa membuat file `.cube` LUT sementara.
      String? videoFilter;
      if (!useRustFrames) {
        if (_burnColor && effects.hasColor) {
          tempCubePath = await VideoExportEffects.writeTempCubeLut(
            effects.colorEdit!.matrix,
          );
        }
        if (!mounted) return;
        videoFilter = VideoExportEffects.buildCombinedVideoFilter(
          cubeLutPath: tempCubePath,
          burnCinematic: _burnCinematic,
          segments: effects.cinematicSegments,
          clipStart: _start,
          clipEnd: _end,
          manualCinematic: effects.manualCinematic,
          manualBarPct: effects.manualBarPct,
        );
      }

      final job = fromFrames
          ? GifRenderer.renderFromFrames(
              frames: frames,
              firstIndex: range.$1,
              count: range.$2 - range.$1,
              mode: _mode,
              videoFilter: videoFilter,
              colorMatrix: (_burnColor && effects.hasColor)
                  ? effects.colorEdit!.matrix
                  : null,
              barPctAt: _burnCinematic ? _previewCinematicBarPct : null,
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
      _syncTicker();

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
      _syncTicker();
    } on GifRenderException catch (e) {
      debugPrint('Render GIF gagal: ${e.message}');
      if (!mounted) return;
      setState(() => _renderJob = null);
      _syncTicker();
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
    final cached = _buffer.compressedAt(index);
    if (cached != null) return cached;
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
          strip: _FrameStrip(
            buffer: _buffer,
            sampleIndices: computeStripSampleIndices(
              _frameCount,
              maxSamples: _maxStripSamples,
            ),
            total: _frameCount,
          ),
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

    if (_framesFailed && _buffer.compressedCount == 0) {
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
          child: LayoutBuilder(
            builder: (context, constraints) {
              final dpr = MediaQuery.devicePixelRatioOf(context);
              final longest = constraints.maxWidth > constraints.maxHeight
                  ? constraints.maxWidth
                  : constraints.maxHeight;
              if (longest.isFinite && longest > 0) {
                _targetPreviewPx = (longest * dpr).round().clamp(
                  240,
                  GifRenderer.longSide,
                );
              }
              return ValueListenableBuilder<int?>(
                valueListenable: _shown,
                builder: (context, index, _) {
                  final img = index == null ? null : _buffer.previewAt(index);
                  if (img == null || index == null) {
                    final poster = widget.initialPreviewBytes;
                    if (poster != null && poster.isNotEmpty) {
                      return Semantics(
                        image: true,
                        label: 'Pratinjau awal GIF',
                        child: Image.memory(
                          poster,
                          fit: BoxFit.contain,
                          gaplessPlayback: true,
                          filterQuality: FilterQuality.medium,
                        ),
                      );
                    }
                    return const Center(
                      child: SizedBox(
                        width: 32,
                        height: 32,
                        child: CircularProgressIndicator(strokeWidth: 3),
                      ),
                    );
                  }
                  Widget frameWidget = RawImage(
                    image: img,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.medium,
                  );
                  if (applyColor && effects.colorEdit != null) {
                    frameWidget = ColorFiltered(
                      colorFilter: ColorFilter.matrix(
                        effects.colorEdit!.matrix,
                      ),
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
                                  flex: ((1 - barPct * 2) * 1000).round().clamp(
                                    1,
                                    1000,
                                  ),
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
                  value: count == 0 ? null : _buffer.compressedCount / count,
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

/// Strip frame di trek trimmer: memakai sampel thumbnail kecil (<= 12) dari
/// [GifSlidingFrameBuffer] agar RAM tetap ringan (`ISU-012`).
class _FrameStrip extends StatelessWidget {
  const _FrameStrip({
    required this.buffer,
    required this.sampleIndices,
    required this.total,
  });

  final GifSlidingFrameBuffer buffer;
  final List<int> sampleIndices;
  final int total;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (total == 0 || sampleIndices.isEmpty) return const SizedBox.shrink();
        // Sel kira-kira berbentuk potret (lebar ±0,6 × tinggi).
        final cells = (constraints.maxWidth / (constraints.maxHeight * 0.6))
            .ceil()
            .clamp(1, sampleIndices.length);
        return Row(
          children: [
            for (var k = 0; k < cells; k++)
              Expanded(child: _cell(_sampleFor(k, cells))),
          ],
        );
      },
    );
  }

  /// Indeks sampel terdekat dengan tengah sel ke-[k].
  int _sampleFor(int k, int cells) {
    final target = (((k + 0.5) / cells) * total).floor().clamp(0, total - 1);
    var best = sampleIndices.first;
    var bestDist = (best - target).abs();
    for (final idx in sampleIndices.skip(1)) {
      final d = (idx - target).abs();
      if (d < bestDist) {
        bestDist = d;
        best = idx;
      }
    }
    return best;
  }

  Widget _cell(int sampleIdx) {
    final img = buffer.stripAt(sampleIdx);
    return AnimatedOpacity(
      opacity: img == null ? 0 : 1,
      duration: const Duration(milliseconds: 140),
      child: img == null
          ? const SizedBox.expand()
          : RawImage(
              image: img,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.low,
            ),
    );
  }
}
