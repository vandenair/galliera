import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../core/theme/app_theme.dart';
import '../../data/media_tools.dart';
import 'gif_trimmer.dart';

/// Halaman pembuat GIF (selalu gelap, seperti viewer).
///
/// Mengembalikan path GIF sementara lewat `Navigator.pop`; pemanggil yang
/// menyimpan ke galeri lalu menghapus file sementaranya.
class GifEditorPage extends StatefulWidget {
  const GifEditorPage({
    super.key,
    required this.videoPath,
    required this.totalDuration,
    required this.currentPosition,
  });

  final String videoPath;
  final Duration totalDuration;
  final Duration currentPosition;

  @override
  State<GifEditorPage> createState() => _GifEditorPageState();
}

class _GifEditorPageState extends State<GifEditorPage> {
  /// Rentang awal: sekian detik sebelum & sesudah posisi saat ini.
  static const _initialHalfRange = Duration(seconds: 3);

  /// Jendela trimmer: sekian detik sebelum & sesudah posisi saat ini.
  static const _windowHalf = Duration(seconds: 20);

  static const _minLength = Duration(milliseconds: 500);
  static const _previewDebounce = Duration(milliseconds: 350);

  late final Duration _windowStart;
  late final Duration _windowEnd;
  late Duration _start;
  late Duration _end;
  GifPlayMode _mode = GifPlayMode.forward;

  // Preview
  String? _previewPath;
  GifRenderJob? _previewJob;
  Timer? _previewTimer;
  int _previewGeneration = 0;
  bool _previewLoading = false;
  bool _previewFailed = false;

  // Render final
  GifRenderJob? _renderJob;
  double? _progress;

  bool get _rendering => _renderJob != null;

  @override
  void initState() {
    super.initState();
    final total = widget.totalDuration;
    final pos = _clamp(widget.currentPosition, Duration.zero, total);

    _windowStart = _clamp(pos - _windowHalf, Duration.zero, total);
    _windowEnd = _clamp(pos + _windowHalf, Duration.zero, total);

    // Dipotong di batas video, tidak digeser.
    _start = _clamp(pos - _initialHalfRange, Duration.zero, total);
    _end = _clamp(pos + _initialHalfRange, Duration.zero, total);

    // Pastikan panjang minimum (mis. posisi persis di ujung video pendek).
    if (_end - _start < _minLength) {
      if (_start + _minLength <= total) {
        _end = _start + _minLength;
      } else {
        _start = _clamp(_end - _minLength, Duration.zero, total);
      }
    }

    _schedulePreview(immediate: true);
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    unawaited(_previewJob?.cancel());
    unawaited(_renderJob?.cancel());
    _discardPreview(_previewPath);
    super.dispose();
  }

  static Duration _clamp(Duration v, Duration lo, Duration hi) =>
      v < lo ? lo : (v > hi ? hi : v);

  // ---------------------------------------------------------------------------
  // Preview
  // ---------------------------------------------------------------------------

  void _schedulePreview({bool immediate = false}) {
    _previewTimer?.cancel();
    if (immediate) {
      _renderPreview();
    } else {
      _previewTimer = Timer(_previewDebounce, _renderPreview);
    }
  }

  Future<void> _renderPreview() async {
    if (widget.videoPath.isEmpty || _rendering) return;

    unawaited(_previewJob?.cancel());
    final generation = ++_previewGeneration;
    setState(() {
      _previewLoading = true;
      _previewFailed = false;
    });

    final job = GifRenderer.render(
      inputPath: widget.videoPath,
      start: _start,
      length: _end - _start,
      mode: _mode,
      width: GifRenderer.previewWidth,
    );
    _previewJob = job;

    String? path;
    var failed = false;
    try {
      path = await job.result;
    } on GifRenderException catch (e) {
      debugPrint('Preview GIF gagal: ${e.message}');
      failed = true;
    }

    // Hasil usang (rentang/mode sudah berubah) atau halaman ditutup.
    if (!mounted || generation != _previewGeneration) {
      _discardPreview(path);
      return;
    }

    final old = _previewPath;
    setState(() {
      if (path != null) _previewPath = path;
      _previewLoading = false;
      _previewFailed = failed;
    });
    if (path != null) _discardPreview(old);
  }

  /// Keluarkan dari image cache lalu hapus file preview.
  void _discardPreview(String? path) {
    if (path == null) return;
    unawaited(FileImage(File(path)).evict());
    unawaited(GifRenderer.deleteTemp(path));
  }

  // ---------------------------------------------------------------------------
  // Render final
  // ---------------------------------------------------------------------------

  Future<void> _save() async {
    if (_rendering || widget.videoPath.isEmpty) return;

    // Hentikan preview agar CPU dipakai penuh untuk hasil akhir.
    _previewTimer?.cancel();
    _previewGeneration++;
    unawaited(_previewJob?.cancel());

    final job = GifRenderer.render(
      inputPath: widget.videoPath,
      start: _start,
      length: _end - _start,
      mode: _mode,
      onProgress: (value) {
        if (mounted && _renderJob != null) setState(() => _progress = value);
      },
    );
    setState(() {
      _renderJob = job;
      _progress = null;
      _previewLoading = false;
    });

    try {
      final path = await job.result;
      if (!mounted) {
        unawaited(GifRenderer.deleteTemp(path));
        return;
      }
      if (path != null) {
        Navigator.of(context).pop(path);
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
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final text = theme.textTheme;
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
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: _buildPreview(context),
              ),
            ),
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: '${formatGifTime(_start)} – ${formatGifTime(_end)}',
                  ),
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
                onChanged: (s, e) => setState(() {
                  _start = s;
                  _end = e;
                }),
                onChangeEnd: _schedulePreview,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg + 18,
                AppSpacing.xs,
                AppSpacing.lg + 18,
                0,
              ),
              child: DefaultTextStyle(
                style: text.labelSmall!.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(formatGifTime(_windowStart)),
                    Text(
                      'Maks ${GifRenderer.maxLength.inSeconds} detik',
                    ),
                    Text(formatGifTime(_windowEnd)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<GifPlayMode>(
                  segments: const [
                    ButtonSegment(
                      value: GifPlayMode.forward,
                      label: Text('Maju'),
                    ),
                    ButtonSegment(
                      value: GifPlayMode.reverse,
                      label: Text('Mundur'),
                    ),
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
                          setState(() => _mode = value.first);
                          _schedulePreview();
                        },
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            _buildRenderPanel(context),
          ],
        ),
      ),
    );
  }

  Widget _buildPreview(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final path = _previewPath;

    Widget content;
    if (path != null) {
      content = Image.file(
        File(path),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
        semanticLabel: 'Pratinjau GIF',
      );
    } else if (_previewFailed) {
      content = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Pratinjau gagal dibuat',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextButton(
            onPressed: () => _schedulePreview(immediate: true),
            child: const Text('Coba lagi'),
          ),
        ],
      );
    } else {
      content = const SizedBox.shrink();
    }

    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(child: Center(child: content)),
        if (_previewLoading)
          const SizedBox(
            width: 32,
            height: 32,
            child: CircularProgressIndicator(strokeWidth: 3),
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
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                ),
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
