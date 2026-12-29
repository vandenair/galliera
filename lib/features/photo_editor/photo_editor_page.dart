import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/color_preset_store.dart';
import '../../data/media_edit.dart';
import '../../data/media_saver.dart';
import '../../data/original_backup_store.dart';
import '../../editor/color_filters.dart';
import '../../editor/photo_advanced_models.dart';
import '../../editor/photo_edit_state.dart';
import '../../editor/photo_pixel_ops.dart';
import '../../editor/services/photo_renderer.dart';
import 'geometry_view.dart';
import 'widgets/photo_advanced_overlay.dart';

/// Fungsi *top-level* untuk `Isolate.run` (pratinjau cepat Sorotan/Bayangan/Ketajaman).
Uint8List _processPreviewPixelsIsolate(
  ({
    Uint8List rgba,
    int width,
    int height,
    double highlights,
    double shadows,
    double sharpen,
  })
  args,
) {
  return applyAdvancedPixelsRgba(
    args.rgba,
    args.width,
    args.height,
    highlights: args.highlights,
    shadows: args.shadows,
    sharpen: args.sharpen,
  );
}

/// Hasil editor foto.
sealed class PhotoEditorResult {
  const PhotoEditorResult();
}

/// "Simpan salinan": [asset] = salinan baru.
class PhotoSavedCopy extends PhotoEditorResult {
  const PhotoSavedCopy(this.asset);

  final AssetEntity asset;
}

/// "Timpa asli": file asli ditulis ulang (id sama); cadangan tersimpan.
class PhotoOverwritten extends PhotoEditorResult {
  const PhotoOverwritten();
}

/// Tab alat editor foto (`F5a` + `F13c-tsf`).
enum _EditorTab { crop, filter, adjust, mosaic, doodle, text, frame }

/// Editor foto (Fase 5a) — ruang kerja inti: pratinjau di atas, panel alat,
/// tab alat di bawah: Potong & Putar, Filter, Atur. Simpan = salinan.
///
/// Pratinjau = satu matriks warna di GPU (`ColorFiltered`) atas foto
/// seukuran layar; Simpan me-render resolusi penuh di native dengan matriks
/// yang sama. Hasil `pop` = [PhotoEditorResult] atau null (dibatalkan).
class PhotoEditorPage extends StatefulWidget {
  const PhotoEditorPage({super.key, required this.asset});

  final AssetEntity asset;

  @override
  State<PhotoEditorPage> createState() => _PhotoEditorPageState();
}

class _PhotoEditorPageState extends State<PhotoEditorPage> {
  final PhotoEditHistory _history = PhotoEditHistory();
  File? _resolvedFile;
  bool _fileLoaded = false;

  ImageProvider? _previewImage;
  int _previewW = 0;
  int _previewH = 0;

  ImageProvider? _filterThumbImage;
  int _filterThumbPx = 0;

  _EditorTab _tab = _EditorTab.filter;
  AdjustTool _tool = AdjustTool.brightness;

  // --- F13c-tsf: State alat lanjutan & pratinjau piksel throttled ---
  MosaicStyle _mosaicStyle = MosaicStyle.pixelate;
  MosaicShape _mosaicShape = MosaicShape.brush;
  double _mosaicRadiusNorm = 0.045;
  double _mosaicStrength = 0.65;

  int _doodleColor = kEditorPaletteColors[2]; // Merah kontras default
  double _doodleWidthNorm = 0.012;

  String? _selectedTextId;
  int _nextTextSeq = 1;

  Uint8List? _basePreviewRgba;
  int _basePreviewW = 0;
  int _basePreviewH = 0;
  ui.Image? _advPreviewImage;
  Timer? _advPreviewTimer;
  int _advPreviewGen = 0;
  String? _lastAdvPixelKey;
  bool _loadingBaseRgba = false;

  /// Tekan lama pratinjau / tombol bandingkan = lihat foto asli.
  bool _comparing = false;

  PhotoRenderJob? _job;

  bool get _busy => _job != null;
  PhotoEdit get _edit => _history.current;

  /// Ukuran foto tegak (piksel) untuk bingkai potong; cadangan 3:4 bila
  /// MediaStore tidak mencatat ukurannya.
  Size get _baseSize {
    final s = widget.asset.orientatedSize;
    return s.width > 0 && s.height > 0 ? s : const Size(3, 4);
  }

  // ---------------------------------------------------------------------------
  // Potong & Putar
  // ---------------------------------------------------------------------------

  PhotoGeometry get _geometry => _edit.geometry;

  void _commitGeometry(PhotoGeometry g) {
    HapticFeedback.selectionClick();
    _history.commit(_edit.withGeometry(g));
  }

  void _pickRatio(CropRatio ratio) {
    final frame = _geometry.frameOf(_baseSize);
    _commitGeometry(_geometry.withRatio(ratio, frame));
  }

  /// Slider luruskan: dekat 0° menempel ke 0 (haptic).
  void _straighten(double value, {required bool end}) {
    var v = (value * 10).roundToDouble() / 10;
    if (v.abs() < 0.5) v = 0;
    straightenHaptic(_geometry.angle, v);
    final next = _edit.withGeometry(_geometry.copyWith(angle: v));
    if (end) {
      _history.commit(next);
    } else {
      _history.preview(next);
    }
  }

  @override
  void initState() {
    super.initState();
    _history.addListener(_onHistoryForAdvancedPreview);
    unawaited(_resolveAssetFile());
  }

  void _onHistoryForAdvancedPreview() {
    final edit = _edit;
    if (!edit.hasAdvancedPixels) {
      _advPreviewTimer?.cancel();
      _lastAdvPixelKey = null;
      if (_advPreviewImage != null) {
        final old = _advPreviewImage;
        _advPreviewImage = null;
        old?.dispose();
        if (mounted) setState(() {});
      }
      return;
    }
    final h = edit.valueOf(AdjustTool.highlights);
    final s = edit.valueOf(AdjustTool.shadows);
    final sh = edit.valueOf(AdjustTool.sharpen);
    final key = '${h.round()}|${s.round()}|${sh.round()}';
    if (key == _lastAdvPixelKey) return;
    _lastAdvPixelKey = key;
    _advPreviewTimer?.cancel();
    _advPreviewTimer = Timer(
      const Duration(milliseconds: 90),
      () => unawaited(_renderAdvancedPreview(h, s, sh)),
    );
  }

  Future<bool> _ensureBasePreviewRgba() async {
    if (_basePreviewRgba != null) return true;
    if (_loadingBaseRgba) return false;
    final file = _resolvedFile;
    if (file == null || !file.existsSync()) return false;
    _loadingBaseRgba = true;
    try {
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 720);
      final frameInfo = await codec.getNextFrame();
      final img = frameInfo.image;
      final byteData = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) {
        img.dispose();
        return false;
      }
      _basePreviewRgba = byteData.buffer.asUint8List();
      _basePreviewW = img.width;
      _basePreviewH = img.height;
      img.dispose();
      codec.dispose();
      return true;
    } catch (e) {
      debugPrint('[Editor foto] decode RGBA preview gagal: $e');
      return false;
    } finally {
      _loadingBaseRgba = false;
    }
  }

  Future<void> _renderAdvancedPreview(
    double highlights,
    double shadows,
    double sharpen,
  ) async {
    final gen = ++_advPreviewGen;
    final ready = await _ensureBasePreviewRgba();
    if (!ready || !mounted || gen != _advPreviewGen) return;
    final base = _basePreviewRgba!;
    final w = _basePreviewW;
    final h = _basePreviewH;
    final out = await Isolate.run(
      () => _processPreviewPixelsIsolate((
        rgba: base,
        width: w,
        height: h,
        highlights: highlights,
        shadows: shadows,
        sharpen: sharpen,
      )),
    );
    if (!mounted || gen != _advPreviewGen) return;
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      out,
      w,
      h,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    final decoded = await completer.future;
    if (!mounted || gen != _advPreviewGen) {
      decoded.dispose();
      return;
    }
    final old = _advPreviewImage;
    setState(() => _advPreviewImage = decoded);
    old?.dispose();
  }

  Future<void> _resolveAssetFile() async {
    File? file;
    try {
      file = await widget.asset.file;
    } catch (e) {
      debugPrint('[Editor foto] gagal memuat file: $e');
    }
    if (!mounted) return;
    setState(() {
      _resolvedFile = file;
      _fileLoaded = true;
      _previewImage = null;
      _filterThumbImage = null;
    });
  }

  ImageProvider? _ensurePreviewImage(Size screenPx) {
    final file = _resolvedFile;
    if (file == null) return null;
    final w = screenPx.width.round().clamp(1, 8192);
    final h = screenPx.height.round().clamp(1, 8192);
    if (_previewImage == null || _previewW != w || _previewH != h) {
      _previewW = w;
      _previewH = h;
      _previewImage = ResizeImage(
        FileImage(file),
        width: w,
        height: h,
        policy: ResizeImagePolicy.fit,
      );
    }
    return _previewImage;
  }

  ImageProvider? _ensureFilterThumbImage(double dpr) {
    final file = _resolvedFile;
    if (file == null) return null;
    final px = (_FilterStrip._size * dpr).round().clamp(1, 512);
    if (_filterThumbImage == null || _filterThumbPx != px) {
      _filterThumbPx = px;
      _filterThumbImage = ResizeImage(
        FileImage(file),
        width: px,
        height: px,
        policy: ResizeImagePolicy.fit,
      );
    }
    return _filterThumbImage;
  }

  @override
  void dispose() {
    _history.removeListener(_onHistoryForAdvancedPreview);
    _advPreviewTimer?.cancel();
    _advPreviewImage?.dispose();
    _advPreviewImage = null;
    final activeJob = _job;
    _job = null;
    if (activeJob != null) {
      unawaited(activeJob.cancel());
      activeJob.dispose();
    }
    _history.dispose();
    super.dispose();
  }

  void _retireJob(PhotoRenderJob job) {
    if (_job == job) _job = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => job.dispose());
  }

  // ---------------------------------------------------------------------------
  // Simpan
  // ---------------------------------------------------------------------------

  Future<void> _save() async {
    if (_busy || _edit.isOriginal) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final job = PhotoRenderer.render(
      assetId: widget.asset.id,
      matrix: _edit.matrix,
      geometry: _edit.geometry.isIdentity ? null : _edit.geometry.toArgs(),
      advanced: _edit.advancedRenderArgs(),
    );
    setState(() => _job = job);

    final temp = await job.result;
    AssetEntity? saved;
    if (temp != null) {
      try {
        saved = await MediaSaver.saveEditedCopy(temp, widget.asset);
      } catch (e) {
        debugPrint('[Editor foto] simpan gagal: $e');
      } finally {
        unawaited(PhotoRenderer.deleteTemp(temp));
      }
    }
    if (saved != null) {
      navigator.pop(PhotoSavedCopy(saved));
      return;
    }
    if (!mounted) return;
    setState(() => _retireJob(job));
    if (job.status == PhotoRenderResult.cancelled) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Gagal menyimpan salinan')));
  }

  /// Format file asli bila bisa ditimpa (JPEG/PNG/WebP); null = tidak bisa
  /// (HEIC dan lainnya).
  PhotoFormat? get _overwriteFormat =>
      PhotoFormat.overwritable(widget.asset.mimeType, widget.asset.title);

  /// "Timpa asli": konfirmasi → render dengan format asli → cadangkan file
  /// asli → tulis ulang (dialog izin sistem bila perlu).
  Future<void> _overwrite() async {
    final format = _overwriteFormat;
    if (format == null || _busy || _edit.isOriginal) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        return AlertDialog(
          title: const Text('Timpa foto asli?'),
          content: Text(
            'Foto asli diganti hasil edit. Foto asli dicadangkan '
            '${OriginalBackupStore.keep.inDays} hari dan bisa dikembalikan '
            'lewat menu ⋮ "Kembalikan ke asli".',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Batal'),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: scheme.error),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Timpa'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;

    final backups = OriginalBackupScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final asset = widget.asset;
    final hadBackup = backups.has(asset.id);
    final job = PhotoRenderer.render(
      assetId: asset.id,
      matrix: _edit.matrix,
      geometry: _edit.geometry.isIdentity ? null : _edit.geometry.toArgs(),
      advanced: _edit.advancedRenderArgs(),
      format: format,
    );
    setState(() => _job = job);

    final temp = await job.result;
    MediaEditResult? result;
    if (temp != null) {
      try {
        if (await backups.ensureBackup(asset)) {
          result = await MediaEdit.writeFrom(asset, temp);
          // Gagal menimpa: cadangan yang baru dibuat tidak diperlukan.
          if (result != MediaEditResult.ok && !hadBackup) {
            await backups.discard(asset.id);
          }
        } else {
          result = MediaEditResult.failed;
        }
      } finally {
        unawaited(PhotoRenderer.deleteTemp(temp));
      }
    }
    if (result == MediaEditResult.ok) {
      navigator.pop(const PhotoOverwritten());
      return;
    }
    if (!mounted) return;
    setState(() => _retireJob(job));
    // Batal render / izin ditolak: tanpa pesan.
    if (job.status == PhotoRenderResult.cancelled ||
        result == MediaEditResult.denied) {
      return;
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Gagal menimpa foto asli')));
  }

  Future<void> _onPopBlocked() async {
    final busy = _busy;
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(busy ? 'Batalkan penyimpanan?' : 'Buang perubahan?'),
        content: Text(
          busy
              ? 'Salinan yang sedang dibuat tidak akan disimpan.'
              : 'Hasil edit belum disimpan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(busy ? 'Lanjutkan' : 'Batal'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(busy ? 'Batalkan' : 'Buang'),
          ),
        ],
      ),
    );
    if (leave != true || !mounted) return;
    await _job?.cancel();
    if (mounted) Navigator.of(context).pop();
  }

  // ---------------------------------------------------------------------------
  // Edit
  // ---------------------------------------------------------------------------

  void _pickFilter(PhotoFilter filter) {
    if (filter.id == _edit.filterId && !_edit.hasAdjust) return;
    HapticFeedback.selectionClick();
    _history.commit(_edit.withFilter(filter.id));
  }

  void _pickCustomPreset(ColorPreset preset) {
    HapticFeedback.selectionClick();
    _history.commit(preset.toPhotoEdit(geometry: _edit.geometry));
  }

  Future<void> _savePresetDialog() async {
    final store = ColorPresetScope.maybeOf(context);
    if (store == null || !_edit.hasColor) return;
    final name = await _showPresetNameDialog(
      context,
      title: 'Simpan preset',
      confirmLabel: 'Simpan',
      hintText: 'Mis. Senja hangat',
      validator: store.validateName,
    );
    if (name == null || !mounted) return;
    store.create(name: name, edit: _edit);
  }

  Future<void> _showCustomPresetMenu(ColorPreset preset) async {
    final store = ColorPresetScope.maybeOf(context);
    if (store == null) return;
    HapticFeedback.mediumImpact();
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Symbols.bookmark_rounded),
              title: Text(
                preset.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: const Text('Preset warna kustom'),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Symbols.edit_rounded),
              title: const Text('Ganti nama'),
              onTap: () => Navigator.pop(sheetContext, 'rename'),
            ),
            ListTile(
              leading: Icon(
                Symbols.delete_rounded,
                color: Theme.of(sheetContext).colorScheme.error,
              ),
              title: Text(
                'Hapus',
                style: TextStyle(
                  color: Theme.of(sheetContext).colorScheme.error,
                ),
              ),
              onTap: () => Navigator.pop(sheetContext, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'rename') {
      final newName = await _showPresetNameDialog(
        context,
        title: 'Ganti nama preset',
        confirmLabel: 'Simpan',
        initialValue: preset.name,
        validator: (value) => store.validateName(value, ignoreId: preset.id),
      );
      if (newName == null || !mounted) return;
      store.rename(preset.id, newName);
    } else if (action == 'delete') {
      final deleted = store.delete(preset.id);
      if (deleted == null || !mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            persist: false,
            content: Text('Preset "${deleted.name}" dihapus'),
            action: SnackBarAction(
              label: 'Urungkan',
              onPressed: () => store.restore(deleted),
            ),
          ),
        );
    }
  }

  void _resetTool(AdjustTool tool) {
    if (_edit.valueOf(tool) == 0) return;
    HapticFeedback.lightImpact();
    _history.commit(_edit.withAdjust(tool, 0));
  }

  void _resetAll() {
    if (_edit.isOriginal) return;
    HapticFeedback.lightImpact();
    _history.commit(PhotoEdit.original);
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
    final scheme = Theme.of(context).colorScheme;
    final scaffold = Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Symbols.close_rounded),
          tooltip: 'Batal',
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        actions: [
          ListenableBuilder(
            listenable: _history,
            builder: (context, _) {
              final dirty = !_edit.isOriginal;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Urungkan',
                    icon: const Icon(Symbols.undo_rounded),
                    onPressed: _busy || !_history.canUndo
                        ? null
                        : _history.undo,
                  ),
                  IconButton(
                    tooltip: 'Ulangi',
                    icon: const Icon(Symbols.redo_rounded),
                    onPressed: _busy || !_history.canRedo
                        ? null
                        : _history.redo,
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Lainnya',
                    icon: const Icon(Symbols.more_vert_rounded),
                    enabled: !_busy,
                    onSelected: (value) {
                      if (value == 'reset') _resetAll();
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'reset',
                        enabled: dirty,
                        child: const Text('Reset semua'),
                      ),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.sm),
                    child: _SaveSplitButton(
                      enabled: !_busy && dirty,
                      canOverwrite: _overwriteFormat != null,
                      onSaveCopy: _save,
                      onOverwrite: _overwrite,
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isLandscape = constraints.maxWidth > constraints.maxHeight;
            final preview = _buildPreview(context);
            final controls = DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                border: isLandscape
                    ? Border(left: BorderSide(color: scheme.outlineVariant))
                    : Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _busy
                      ? _buildRenderPanel(context)
                      : ListenableBuilder(
                          listenable: _history,
                          builder: (context, _) => _buildToolPanel(context),
                        ),
                  _buildTabs(context),
                ],
              ),
            );
            if (isLandscape) {
              return Row(
                children: [
                  Expanded(child: preview),
                  SizedBox(
                    width: 360,
                    child: Center(
                      child: SingleChildScrollView(child: controls),
                    ),
                  ),
                ],
              );
            }
            return Column(
              children: [
                Expanded(child: preview),
                controls,
              ],
            );
          },
        ),
      ),
    );

    return ListenableBuilder(
      listenable: _history,
      child: scaffold,
      builder: (context, child) {
        final dirty = !_edit.isOriginal;
        return PopScope(
          canPop: !dirty && !_busy,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _onPopBlocked();
          },
          child: child!,
        );
      },
    );
  }

  /// Foto seukuran layar (aturan performa #4) dengan matriks warna GPU.
  Widget _buildPreview(BuildContext context) {
    if (!_fileLoaded) {
      return const Center(child: CircularProgressIndicator());
    }
    final media = MediaQuery.of(context);
    final image = _ensurePreviewImage(media.size * media.devicePixelRatio);
    if (image == null) {
      return const Center(
        child: Text(
          'Foto tidak bisa dibuka',
          style: TextStyle(color: Colors.white),
        ),
      );
    }

    return RepaintBoundary(
      child: ListenableBuilder(
        listenable: _history,
        builder: (context, _) {
          final edit = _edit;
          final cropping = _tab == _EditorTab.crop && !_busy;
          final canvasMode = switch (_tab) {
            _EditorTab.mosaic => AdvancedCanvasMode.mosaic,
            _EditorTab.doodle => AdvancedCanvasMode.doodle,
            _EditorTab.text => AdvancedCanvasMode.text,
            _ => AdvancedCanvasMode.none,
          };
          final advOverride =
              (edit.hasAdvancedPixels && _advPreviewImage != null)
              ? RawImage(
                  image: _advPreviewImage,
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.medium,
                )
              : null;
          final Widget photo;
          if (_comparing) {
            photo = Image(
              image: image,
              fit: BoxFit.contain,
              gaplessPlayback: true,
            );
          } else if (cropping) {
            photo = CropEditor(
              image: image,
              base: _baseSize,
              geometry: edit.geometry,
              matrix: edit.matrix,
              onChanged: (g) => _history.preview(_edit.withGeometry(g)),
              onChangeEnd: (g) => _history.commit(_edit.withGeometry(g)),
            );
          } else {
            final frameSize = edit.geometry.frameOf(_baseSize);
            final cropW = frameSize.width * edit.geometry.crop.width;
            final cropH = frameSize.height * edit.geometry.crop.height;
            final croppedAspect = cropH > 0 ? cropW / cropH : 1.0;
            final croppedWidget = CroppedPhoto(
              image: image,
              base: _baseSize,
              geometry: edit.geometry,
              matrix: edit.matrix,
              imageOverride: advOverride,
            );
            photo =
                (edit.hasOverlaysOrFrame ||
                    canvasMode != AdvancedCanvasMode.none)
                ? PhotoAdvancedOverlay(
                    mode: canvasMode,
                    photoChild: croppedWidget,
                    mosaicStrokes: edit.mosaicStrokes,
                    doodleStrokes: edit.doodleStrokes,
                    textLayers: edit.textLayers,
                    frame: edit.frame,
                    photoAspectRatio: croppedAspect,
                    mosaicStyle: _mosaicStyle,
                    mosaicShape: _mosaicShape,
                    mosaicRadiusNorm: _mosaicRadiusNorm,
                    mosaicStrength: _mosaicStrength,
                    doodleColorValue: _doodleColor,
                    doodleWidthNorm: _doodleWidthNorm,
                    selectedTextId: _selectedTextId,
                    onMosaicCommit: (s) {
                      HapticFeedback.selectionClick();
                      _history.commit(_edit.withMosaicAdded(s));
                    },
                    onDoodleCommit: (s) {
                      _history.commit(_edit.withDoodleAdded(s));
                    },
                    onSelectText: (id) => setState(() => _selectedTextId = id),
                    onEditText: _showTextEditorDialog,
                    onUpdateText: (updated) {
                      _history.commit(_edit.withTextUpdated(updated));
                    },
                    onDeleteText: (id) {
                      HapticFeedback.lightImpact();
                      setState(() {
                        if (_selectedTextId == id) _selectedTextId = null;
                      });
                      _history.commit(_edit.withTextRemoved(id));
                    },
                  )
                : croppedWidget;
          }

          return Semantics(
            label: cropping
                ? 'Kotak potong. Geser sudut untuk mengubah ukuran'
                : 'Pratinjau. Tekan lama untuk melihat foto asli',
            child: GestureDetector(
              // Nonaktifkan tahan-bandingkan saat menggambar / potong / atur teks.
              onLongPressStart:
                  (cropping || canvasMode != AdvancedCanvasMode.none)
                  ? null
                  : (_) {
                      HapticFeedback.lightImpact();
                      setState(() => _comparing = true);
                    },
              onLongPressEnd:
                  (cropping || canvasMode != AdvancedCanvasMode.none)
                  ? null
                  : (_) => setState(() => _comparing = false),
              onLongPressCancel:
                  (cropping || canvasMode != AdvancedCanvasMode.none)
                  ? null
                  : () => setState(() => _comparing = false),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: photo,
                  ),
                  if (_comparing)
                    Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.lg),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: const Color(0x99000000),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: AppSpacing.md,
                              vertical: AppSpacing.xs,
                            ),
                            child: Text(
                              'Asli',
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (!edit.isOriginal && !_busy)
                    Positioned(
                      right: AppSpacing.md,
                      bottom: AppSpacing.md,
                      child: Semantics(
                        button: true,
                        label: 'Tahan untuk melihat foto asli',
                        excludeSemantics: true,
                        child: GestureDetector(
                          onTapDown: (_) {
                            HapticFeedback.lightImpact();
                            setState(() => _comparing = true);
                          },
                          onTapUp: (_) => setState(() => _comparing = false),
                          onTapCancel: () => setState(() => _comparing = false),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: _comparing
                                  ? Theme.of(context).colorScheme.primary
                                  : const Color(0x8C000000),
                              shape: BoxShape.circle,
                            ),
                            child: SizedBox(
                              width: 48,
                              height: 48,
                              child: Icon(
                                Symbols.compare_rounded,
                                fill: _comparing ? 1 : 0,
                                weight: _comparing ? 600 : 500,
                                color: _comparing
                                    ? Theme.of(context).colorScheme.onPrimary
                                    : Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTabs(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const items = [
      (_EditorTab.crop, Symbols.crop_rotate_rounded, 'Potong'),
      (_EditorTab.filter, Symbols.photo_filter_rounded, 'Filter'),
      (_EditorTab.adjust, Symbols.tune_rounded, 'Atur'),
      (_EditorTab.mosaic, Symbols.blur_on_rounded, 'Mosaik'),
      (_EditorTab.doodle, Symbols.draw_rounded, 'Coretan'),
      (_EditorTab.text, Symbols.title_rounded, 'Teks'),
      (_EditorTab.frame, Symbols.filter_frames_rounded, 'Bingkai'),
    ];
    return Material(
      color: scheme.surfaceContainerLow,
      child: SizedBox(
        height: 64,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
          child: Row(
            children: [
              for (final entry in items)
                Builder(
                  builder: (context) {
                    final selected = _tab == entry.$1;
                    final fg = selected
                        ? scheme.primary
                        : scheme.onSurfaceVariant;
                    return Semantics(
                      button: true,
                      selected: selected,
                      label: entry.$3,
                      excludeSemantics: true,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: _busy
                            ? null
                            : () => setState(() {
                                _tab = entry.$1;
                                if (_tab != _EditorTab.text) {
                                  _selectedTextId = null;
                                }
                              }),
                        child: SizedBox(
                          width: 68,
                          height: 60,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: selected
                                      ? scheme.primaryContainer
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Icon(
                                  entry.$2,
                                  size: 21,
                                  fill: selected ? 1 : 0,
                                  weight: selected ? 600 : 500,
                                  color: selected
                                      ? scheme.onPrimaryContainer
                                      : fg,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                entry.$3,
                                maxLines: 1,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: fg,
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Panel alat setinggi tetap agar pratinjau tidak melompat antar tab.
  Widget _buildToolPanel(BuildContext context) {
    return SizedBox(
      height: 168,
      child: switch (_tab) {
        _EditorTab.filter => _buildFilterPanel(context),
        _EditorTab.adjust => _buildAdjustPanel(context),
        _EditorTab.crop => _buildCropPanel(context),
        _EditorTab.mosaic => _buildMosaicPanel(context),
        _EditorTab.doodle => _buildDoodlePanel(context),
        _EditorTab.text => _buildTextPanel(context),
        _EditorTab.frame => _buildFramePanel(context),
      },
    );
  }

  Widget _buildCropPanel(BuildContext context) {
    final theme = Theme.of(context);
    final g = _geometry;
    final angle = g.angle;
    final angleText =
        '${angle.toStringAsFixed(angle.truncateToDouble() == angle ? 0 : 1).replaceAll('.', ',')}°';
    return Column(
      children: [
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            children: [
              for (final ratio in CropRatio.values)
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.sm),
                  child: ChoiceChip(
                    label: Text(ratio.label),
                    selected: g.ratio == ratio,
                    showCheckmark: false,
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    onSelected: (_) => _pickRatio(ratio),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Putar 90°',
                icon: const Icon(Symbols.rotate_90_degrees_cw_rounded),
                onPressed: () => _commitGeometry(g.rotated()),
              ),
              IconButton(
                tooltip: 'Balik horizontal',
                icon: const Icon(Symbols.flip_rounded),
                onPressed: () => _commitGeometry(g.flipped()),
              ),
              Expanded(
                child: GestureDetector(
                  // Ketuk dua kali = kembali lurus (0°).
                  onDoubleTap: angle == 0
                      ? null
                      : () => _commitGeometry(g.copyWith(angle: 0)),
                  child: Slider(
                    value: angle,
                    min: -45,
                    max: 45,
                    label: angleText,
                    semanticFormatterCallback: (v) => 'Luruskan $angleText',
                    onChanged: (v) => _straighten(v, end: false),
                    onChangeEnd: (v) => _straighten(v, end: true),
                  ),
                ),
              ),
              SizedBox(
                width: 48,
                child: Text(
                  angleText,
                  textAlign: TextAlign.end,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: angle == 0
                        ? theme.colorScheme.onSurfaceVariant
                        : Colors.white,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
            ],
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: TextButton(
              onPressed: g.isIdentity && g.ratio == CropRatio.free
                  ? null
                  : () => _commitGeometry(PhotoGeometry.none),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              child: const Text('Reset potong & putar'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFilterPanel(BuildContext context) {
    final theme = Theme.of(context);
    final edit = _edit;
    final hasPresetStore = ColorPresetScope.maybeOf(context) != null;
    return Column(
      children: [
        SizedBox(
          height: 56,
          child: edit.filter.isNone
              ? (hasPresetStore
                    ? Align(
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.only(right: AppSpacing.sm),
                          child: TextButton.icon(
                            onPressed: edit.hasColor ? _savePresetDialog : null,
                            style: TextButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            icon: const Icon(
                              Symbols.bookmark_add_rounded,
                              size: 18,
                            ),
                            label: const Text('Simpan preset'),
                          ),
                        ),
                      )
                    : null)
              : Padding(
                  padding: const EdgeInsets.only(
                    left: AppSpacing.lg,
                    right: AppSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Text('Intensitas', style: theme.textTheme.bodyMedium),
                      Expanded(
                        child: GestureDetector(
                          // Ketuk dua kali slider intensitas = kembali ke 100.
                          onDoubleTap: (edit.intensity - 1).abs() < 1e-3
                              ? null
                              : () {
                                  HapticFeedback.lightImpact();
                                  _history.commit(_edit.withIntensity(1));
                                },
                          child: Slider(
                            value: edit.intensity * 100,
                            max: 100,
                            label: '${(edit.intensity * 100).round()}',
                            semanticFormatterCallback: (v) =>
                                'Intensitas ${v.round()} persen',
                            onChanged: (v) => _history.preview(
                              edit.withIntensity((v.roundToDouble()) / 100),
                            ),
                            onChangeEnd: (v) => _history.commit(
                              _edit.withIntensity(v.roundToDouble() / 100),
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 36,
                        child: Text(
                          '${(edit.intensity * 100).round()}',
                          textAlign: TextAlign.end,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (hasPresetStore)
                        IconButton(
                          tooltip: 'Simpan preset',
                          icon: const Icon(Symbols.bookmark_add_rounded),
                          onPressed: edit.hasColor ? _savePresetDialog : null,
                        ),
                    ],
                  ),
                ),
        ),
        Expanded(
          child: _FilterStrip(
            image: _ensureFilterThumbImage(
              MediaQuery.devicePixelRatioOf(context),
            ),
            edit: edit,
            onPick: _pickFilter,
            onPickCustom: _pickCustomPreset,
            onLongPressCustom: _showCustomPresetMenu,
          ),
        ),
      ],
    );
  }

  static IconData _iconForTool(AdjustTool tool) => switch (tool) {
    AdjustTool.brightness => Symbols.light_mode_rounded,
    AdjustTool.contrast => Symbols.contrast_rounded,
    AdjustTool.saturation => Symbols.water_drop_rounded,
    AdjustTool.warmth => Symbols.thermostat_rounded,
    AdjustTool.highlights => Symbols.wb_sunny_rounded,
    AdjustTool.shadows => Symbols.dark_mode_rounded,
    AdjustTool.sharpen => Symbols.details_rounded,
    AdjustTool.tint => Symbols.palette_rounded,
  };

  Widget _buildAdjustPanel(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final edit = _edit;
    final value = edit.valueOf(_tool);
    return Column(
      children: [
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            children: [
              for (final tool in AdjustTool.values) ...[
                Builder(
                  builder: (context) {
                    final toolVal = edit.valueOf(tool);
                    final modified = toolVal != 0;
                    final selected = tool == _tool;
                    final bg = selected
                        ? scheme.primaryContainer
                        : scheme.surfaceContainerHigh;
                    final fg = selected
                        ? scheme.onPrimaryContainer
                        : scheme.onSurface;
                    return Padding(
                      padding: const EdgeInsets.only(right: AppSpacing.sm),
                      child: Semantics(
                        button: true,
                        selected: selected,
                        label: modified
                            ? '${tool.label} ${_signed(toolVal)}'
                            : tool.label,
                        excludeSemantics: true,
                        child: Material(
                          color: bg,
                          borderRadius: BorderRadius.circular(999),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => setState(() => _tool = tool),
                            // Ketuk dua kali = reset alat ini.
                            onDoubleTap: () => _resetTool(tool),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.md,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      _iconForTool(tool),
                                      size: 18,
                                      fill: selected ? 1 : 0,
                                      weight: selected ? 600 : 500,
                                      color: fg,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      modified
                                          ? '${tool.label} ${_signed(toolVal)}'
                                          : tool.label,
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: fg,
                                            fontWeight: selected
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                            fontFeatures: modified
                                                ? const [
                                                    FontFeature.tabularFigures(),
                                                  ]
                                                : null,
                                          ),
                                    ),
                                    if (modified && !selected) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        width: 6,
                                        height: 6,
                                        decoration: BoxDecoration(
                                          color: scheme.primary,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          child: Row(
            children: [
              Expanded(
                child: GestureDetector(
                  // Ketuk dua kali slider = kembali ke 0.
                  onDoubleTap: () => _resetTool(_tool),
                  child: Slider(
                    value: value.clamp(_tool.min, _tool.max),
                    min: _tool.min,
                    max: _tool.max,
                    divisions: (_tool.max - _tool.min).round(),
                    label: _signed(value),
                    semanticFormatterCallback: (v) =>
                        '${_tool.label} ${_signed(v)}',
                    onChanged: (v) {
                      final next = v.roundToDouble();
                      if (value != 0 &&
                          (next == 0 ||
                              (value < 0 && next > 0) ||
                              (value > 0 && next < 0))) {
                        HapticFeedback.selectionClick();
                      }
                      _history.preview(_edit.withAdjust(_tool, next));
                    },
                    onChangeEnd: (v) => _history.commit(
                      _edit.withAdjust(_tool, v.roundToDouble()),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: 44,
                child: Text(
                  _signed(value),
                  textAlign: TextAlign.end,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: value == 0 ? scheme.onSurfaceVariant : Colors.white,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          child: Row(
            children: [
              if (ColorPresetScope.maybeOf(context) != null)
                TextButton.icon(
                  onPressed: edit.hasColor ? _savePresetDialog : null,
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: const Icon(Symbols.bookmark_add_rounded, size: 18),
                  label: const Text('Simpan preset'),
                ),
              const Spacer(),
              TextButton(
                onPressed: value == 0 ? null : () => _resetTool(_tool),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: Text('Reset ${_tool.label.toLowerCase()}'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _signed(double v) {
    final n = v.round();
    return n > 0 ? '+$n' : '$n';
  }

  // ---------------------------------------------------------------------------
  // Panel Alat Lanjutan (`F13c-tsf`): Mosaik, Coretan, Teks, Bingkai
  // ---------------------------------------------------------------------------

  Widget _buildMosaicPanel(BuildContext context) {
    final theme = Theme.of(context);
    final edit = _edit;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final st in MosaicStyle.values) ...[
                  ChoiceChip(
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    label: Text(st.label),
                    selected: _mosaicStyle == st,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _mosaicStyle = st),
                  ),
                  const SizedBox(width: 6),
                ],
                const SizedBox(width: 4),
                for (final sh in MosaicShape.values) ...[
                  ChoiceChip(
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    label: Text(sh.label),
                    selected: _mosaicShape == sh,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _mosaicShape = sh),
                  ),
                  const SizedBox(width: 6),
                ],
                IconButton(
                  tooltip: 'Hapus goresan terakhir',
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  icon: const Icon(Symbols.undo_rounded, size: 20),
                  onPressed: edit.mosaicStrokes.isEmpty
                      ? null
                      : () => _history.commit(edit.withLastMosaicRemoved()),
                ),
                IconButton(
                  tooltip: 'Bersihkan semua sensor',
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  icon: const Icon(Symbols.delete_sweep_rounded, size: 20),
                  onPressed: edit.mosaicStrokes.isEmpty
                      ? null
                      : () => _history.commit(edit.withMosaicsCleared()),
                ),
              ],
            ),
          ),
          if (_mosaicShape == MosaicShape.brush)
            Row(
              children: [
                SizedBox(
                  width: 64,
                  child: Text('Ukuran', style: theme.textTheme.labelMedium),
                ),
                Expanded(
                  child: Slider(
                    value: _mosaicRadiusNorm,
                    min: 0.018,
                    max: 0.11,
                    onChanged: (v) => setState(() => _mosaicRadiusNorm = v),
                  ),
                ),
              ],
            ),
          Row(
            children: [
              SizedBox(
                width: 64,
                child: Text('Kuat', style: theme.textTheme.labelMedium),
              ),
              Expanded(
                child: Slider(
                  value: _mosaicStrength,
                  min: 0.25,
                  max: 1.0,
                  onChanged: (v) => setState(() => _mosaicStrength = v),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDoodlePanel(BuildContext context) {
    final theme = Theme.of(context);
    final edit = _edit;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final c in kEditorPaletteColors)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Semantics(
                            button: true,
                            selected: _doodleColor == c,
                            label: 'Pilih warna coretan',
                            child: InkWell(
                              customBorder: const CircleBorder(),
                              onTap: () => setState(() => _doodleColor = c),
                              child: Container(
                                width: 40,
                                height: 40,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: _doodleColor == c
                                        ? theme.colorScheme.primary
                                        : Colors.white24,
                                    width: _doodleColor == c ? 2.5 : 1,
                                  ),
                                ),
                                child: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: Color(c),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Hapus goresan terakhir',
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                icon: const Icon(Symbols.undo_rounded, size: 20),
                onPressed: edit.doodleStrokes.isEmpty
                    ? null
                    : () => _history.commit(edit.withLastDoodleRemoved()),
              ),
              IconButton(
                tooltip: 'Bersihkan coretan',
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                icon: const Icon(Symbols.delete_sweep_rounded, size: 20),
                onPressed: edit.doodleStrokes.isEmpty
                    ? null
                    : () => _history.commit(edit.withDoodlesCleared()),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 64,
                child: Text('Tebal', style: theme.textTheme.labelMedium),
              ),
              Expanded(
                child: Slider(
                  value: _doodleWidthNorm,
                  min: 0.005,
                  max: 0.036,
                  onChanged: (v) => setState(() => _doodleWidthNorm = v),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTextPanel(BuildContext context) {
    final theme = Theme.of(context);
    final edit = _edit;
    final selected = _selectedTextId == null
        ? null
        : edit.textLayers.where((l) => l.id == _selectedTextId).firstOrNull;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => _showTextEditorDialog(null),
                icon: const Icon(Symbols.add_rounded, size: 18),
                label: const Text('Tambah teks'),
              ),
              const SizedBox(width: 8),
              if (selected != null) ...[
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => _showTextEditorDialog(selected),
                  icon: const Icon(Symbols.edit_rounded, size: 18),
                  label: const Text('Edit'),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Hapus teks',
                  constraints: const BoxConstraints.tightFor(
                    width: 48,
                    height: 48,
                  ),
                  icon: Icon(
                    Symbols.delete_rounded,
                    color: theme.colorScheme.error,
                  ),
                  onPressed: () {
                    setState(() => _selectedTextId = null);
                    _history.commit(edit.withTextRemoved(selected.id));
                  },
                ),
              ] else
                Expanded(
                  child: Text(
                    edit.textLayers.isEmpty
                        ? 'Ketuk "Tambah teks" lalu geser & cubit di foto'
                        : 'Ketuk teks di foto untuk menggeser atau mengedit',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
          if (selected != null) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                SizedBox(
                  width: 54,
                  child: Text('Skala', style: theme.textTheme.labelMedium),
                ),
                Expanded(
                  child: Slider(
                    value: selected.scale,
                    min: 0.4,
                    max: 3.5,
                    onChanged: (v) => _history.preview(
                      edit.withTextUpdated(selected.copyWith(scale: v)),
                    ),
                    onChangeEnd: (v) => _history.commit(
                      edit.withTextUpdated(selected.copyWith(scale: v)),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showTextEditorDialog(PhotoTextLayer? existing) async {
    final textController = TextEditingController(text: existing?.text ?? '');
    var colorVal = existing?.colorValue ?? 0xFFFFFFFF;
    var badgeStyle = existing?.badgeStyle ?? TextBadgeStyle.darkPill;

    final result = await showDialog<PhotoTextLayer>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final theme = Theme.of(ctx);
          return AlertDialog(
            title: Text(existing == null ? 'Tambah teks' : 'Edit teks'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: textController,
                    autofocus: true,
                    maxLines: 3,
                    minLines: 1,
                    decoration: const InputDecoration(
                      hintText: 'Tulis label atau keterangan…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('Gaya latar', style: theme.textTheme.labelMedium),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final st in TextBadgeStyle.values)
                        ChoiceChip(
                          label: Text(st.label),
                          selected: badgeStyle == st,
                          showCheckmark: false,
                          onSelected: (_) =>
                              setDialogState(() => badgeStyle = st),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text('Warna teks', style: theme.textTheme.labelMedium),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final c in kEditorPaletteColors)
                        InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => setDialogState(() => colorVal = c),
                          child: Container(
                            width: 34,
                            height: 34,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colorVal == c
                                    ? theme.colorScheme.primary
                                    : Colors.white24,
                                width: colorVal == c ? 2.5 : 1,
                              ),
                            ),
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: Color(c),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: const Text('Batal'),
              ),
              FilledButton(
                onPressed: () {
                  final trimmed = textController.text.trim();
                  if (trimmed.isEmpty) {
                    Navigator.pop(dialogCtx);
                    return;
                  }
                  final layer = existing != null
                      ? existing.copyWith(
                          text: trimmed,
                          colorValue: colorVal,
                          badgeStyle: badgeStyle,
                        )
                      : PhotoTextLayer(
                          id: 'txt_${_nextTextSeq++}',
                          text: trimmed,
                          colorValue: colorVal,
                          badgeStyle: badgeStyle,
                        );
                  Navigator.pop(dialogCtx, layer);
                },
                child: const Text('Terapkan'),
              ),
            ],
          );
        },
      ),
    );
    textController.dispose();
    if (result == null || !mounted) return;
    setState(() => _selectedTextId = result.id);
    _history.commit(
      existing == null
          ? _edit.withTextAdded(result)
          : _edit.withTextUpdated(result),
    );
  }

  Widget _buildFramePanel(BuildContext context) {
    final theme = Theme.of(context);
    final frame = _edit.frame;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
      ),
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                ChoiceChip(
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  label: const Text('Tanpa'),
                  selected: !frame.enabled,
                  showCheckmark: false,
                  onSelected: (_) =>
                      _history.commit(_edit.withFrame(PhotoFrameConfig.none)),
                ),
                const SizedBox(width: 8),
                for (final preset in kFrameColorPresets)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Semantics(
                      button: true,
                      selected:
                          frame.enabled &&
                          frame.colorValue == preset.colorValue,
                      label: preset.label,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => _history.commit(
                          _edit.withFrame(
                            frame.copyWith(
                              enabled: true,
                              colorValue: preset.colorValue,
                            ),
                          ),
                        ),
                        child: Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color:
                                  frame.enabled &&
                                      frame.colorValue == preset.colorValue
                                  ? theme.colorScheme.primary
                                  : Colors.white24,
                              width:
                                  frame.enabled &&
                                      frame.colorValue == preset.colorValue
                                  ? 2.5
                                  : 1,
                            ),
                          ),
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: Color(preset.colorValue),
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final aspect in FrameAspect.values) ...[
                  ChoiceChip(
                    materialTapTargetSize: MaterialTapTargetSize.padded,
                    label: Text(aspect.label),
                    selected: frame.aspect == aspect,
                    showCheckmark: false,
                    onSelected: (_) => _history.commit(
                      _edit.withFrame(
                        frame.copyWith(enabled: true, aspect: aspect),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          if (frame.enabled)
            Row(
              children: [
                SizedBox(
                  width: 54,
                  child: Text('Tebal', style: theme.textTheme.labelMedium),
                ),
                Expanded(
                  child: Slider(
                    value: frame.thickness,
                    min: 0.0,
                    max: 0.18,
                    onChanged: (v) => _history.preview(
                      _edit.withFrame(frame.copyWith(thickness: v)),
                    ),
                    onChangeEnd: (v) => _history.commit(
                      _edit.withFrame(frame.copyWith(thickness: v)),
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  /// Progres + Batal saat menyimpan (menggantikan panel alat).
  Widget _buildRenderPanel(BuildContext context) {
    final theme = Theme.of(context);
    final job = _job!;
    return SizedBox(
      height: 168,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: Row(
          children: [
            Expanded(
              child: ValueListenableBuilder<double?>(
                valueListenable: job.progress,
                builder: (context, progress, _) => Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      progress == null
                          ? 'Menyimpan salinan…'
                          : 'Menyimpan salinan… ${(progress * 100).round()}%',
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
            ),
            const SizedBox(width: AppSpacing.lg),
            OutlinedButton(onPressed: job.cancel, child: const Text('Batal')),
          ],
        ),
      ),
    );
  }
}

/// Deretan pratinjau filter: preset kustom di depan (bila ada), diikuti
/// 10 preset bawaan dengan satu decode gambar bersama.
class _FilterStrip extends StatelessWidget {
  const _FilterStrip({
    required this.image,
    required this.edit,
    required this.onPick,
    required this.onPickCustom,
    required this.onLongPressCustom,
  });

  final ImageProvider? image;
  final PhotoEdit edit;
  final ValueChanged<PhotoFilter> onPick;
  final ValueChanged<ColorPreset> onPickCustom;
  final ValueChanged<ColorPreset> onLongPressCustom;

  static const _size = 64.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final presetStore = ColorPresetScope.maybeOf(context);

    Widget buildList(List<ColorPreset> customPresets) {
      final matchedCustom = customPresets.cast<ColorPreset?>().firstWhere(
        (p) => p!.matches(edit),
        orElse: () => null,
      );
      return ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        children: [
          if (customPresets.isNotEmpty) ...[
            Center(
              child: Padding(
                padding: const EdgeInsets.only(right: AppSpacing.xs),
                child: RotatedBox(
                  quarterTurns: 3,
                  child: Text(
                    'Kustom',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      letterSpacing: 0.4,
                    ),
                  ),
                ),
              ),
            ),
            for (final preset in customPresets)
              _CustomPresetTile(
                preset: preset,
                image: image,
                selected: matchedCustom?.id == preset.id,
                onTap: () => onPickCustom(preset),
                onLongPress: () => onLongPressCustom(preset),
                size: _size,
                scheme: scheme,
                style: theme.textTheme.labelSmall,
              ),
            const Padding(
              padding: EdgeInsets.symmetric(
                horizontal: AppSpacing.xs,
                vertical: 14,
              ),
              child: SizedBox(
                width: 1,
                child: ColoredBox(color: Colors.white24),
              ),
            ),
          ],
          for (final filter in PhotoFilter.all)
            _FilterTile(
              filter: filter,
              image: image,
              selected: matchedCustom == null && filter.id == edit.filterId,
              onTap: () => onPick(filter),
              size: _size,
              scheme: scheme,
              style: theme.textTheme.labelSmall,
            ),
        ],
      );
    }

    if (presetStore == null) return buildList(const []);
    return ListenableBuilder(
      listenable: presetStore,
      builder: (context, _) => buildList(presetStore.presets),
    );
  }
}

class _CustomPresetTile extends StatelessWidget {
  const _CustomPresetTile({
    required this.preset,
    required this.image,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    required this.size,
    required this.scheme,
    required this.style,
  });

  final ColorPreset preset;
  final ImageProvider? image;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final double size;
  final ColorScheme scheme;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final picture = image == null
        ? const ColoredBox(color: Color(0xFF222222))
        : Image(image: image!, fit: BoxFit.cover, gaplessPlayback: true);
    return Semantics(
      button: true,
      selected: selected,
      label: 'Preset kustom ${preset.name}. Tekan lama untuk ubah atau hapus',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xs,
            vertical: AppSpacing.xs,
          ),
          child: SizedBox(
            width: size,
            child: Column(
              children: [
                Stack(
                  children: [
                    Container(
                      width: size,
                      height: size,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        border: Border.all(
                          color: selected
                              ? scheme.primary
                              : Colors.white.withValues(alpha: 0.2),
                          width: 2,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ColorFiltered(
                        colorFilter: ColorFilter.matrix(preset.matrix),
                        child: picture,
                      ),
                    ),
                    Positioned(
                      top: 3,
                      right: 3,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Symbols.bookmark_rounded,
                            size: 12,
                            fill: 1,
                            color: selected ? scheme.primary : Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  preset.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: style?.copyWith(
                    color: selected ? scheme.primary : Colors.white,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<String?> _showPresetNameDialog(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  required String? Function(String) validator,
  String initialValue = '',
  String? hintText,
}) async {
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => _PresetNameDialog(
      title: title,
      confirmLabel: confirmLabel,
      initialValue: initialValue,
      hintText: hintText,
      validator: validator,
    ),
  );
}

class _PresetNameDialog extends StatefulWidget {
  const _PresetNameDialog({
    required this.title,
    required this.confirmLabel,
    required this.initialValue,
    required this.validator,
    this.hintText,
  });

  final String title;
  final String confirmLabel;
  final String initialValue;
  final String? hintText;
  final String? Function(String) validator;

  @override
  State<_PresetNameDialog> createState() => _PresetNameDialogState();
}

class _PresetNameDialogState extends State<_PresetNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final err = widget.validator(_controller.text);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: ColorPresetStore.maxNameLength,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          labelText: 'Nama preset',
          hintText: widget.hintText,
          errorText: _error,
        ),
        onChanged: (value) {
          if (_error != null) {
            setState(() => _error = widget.validator(value));
          }
        },
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(onPressed: _submit, child: Text(widget.confirmLabel)),
      ],
    );
  }
}

class _FilterTile extends StatelessWidget {
  const _FilterTile({
    required this.filter,
    required this.image,
    required this.selected,
    required this.onTap,
    required this.size,
    required this.scheme,
    required this.style,
  });

  final PhotoFilter filter;
  final ImageProvider? image;
  final bool selected;
  final VoidCallback onTap;
  final double size;
  final ColorScheme scheme;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final picture = image == null
        ? const ColoredBox(color: Color(0xFF222222))
        : Image(image: image!, fit: BoxFit.cover, gaplessPlayback: true);
    return Semantics(
      button: true,
      selected: selected,
      label: 'Filter ${filter.name}',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xs,
            vertical: AppSpacing.xs,
          ),
          child: Column(
            children: [
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(
                    color: selected ? scheme.primary : Colors.transparent,
                    width: 2,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: filter.isNone
                    ? picture
                    : ColorFiltered(
                        colorFilter: ColorFilter.matrix(filter.matrix),
                        child: picture,
                      ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                filter.name,
                style: style?.copyWith(
                  color: selected ? scheme.primary : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Split button Simpan (MD3, docs/EDITOR.md): kiri "Simpan" = Simpan
/// salinan (bawaan); kanan ▾ = menu "Simpan salinan" ✓ / "Timpa asli".
class _SaveSplitButton extends StatelessWidget {
  const _SaveSplitButton({
    required this.enabled,
    required this.canOverwrite,
    required this.onSaveCopy,
    required this.onOverwrite,
  });

  final bool enabled;

  /// Format file asli bisa ditimpa (JPEG/PNG/WebP).
  final bool canOverwrite;
  final VoidCallback onSaveCopy;
  final VoidCallback onOverwrite;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const height = 40.0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FilledButton(
          onPressed: enabled ? onSaveCopy : null,
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, height),
            tapTargetSize: MaterialTapTargetSize.padded,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.horizontal(
                left: Radius.circular(20),
                right: Radius.circular(4),
              ),
            ),
          ),
          child: const Text('Simpan'),
        ),
        const SizedBox(width: 2),
        MenuAnchor(
          alignmentOffset: const Offset(-160, 4),
          menuChildren: [
            MenuItemButton(
              leadingIcon: const Icon(Symbols.check_rounded),
              onPressed: onSaveCopy,
              child: const Text('Simpan salinan'),
            ),
            MenuItemButton(
              leadingIcon: const Icon(Symbols.save_as_rounded),
              onPressed: canOverwrite ? onOverwrite : null,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Timpa asli'),
                  Text(
                    canOverwrite
                        ? 'Foto asli diganti'
                        : 'Hanya untuk JPEG, PNG, WebP',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
          builder: (context, controller, _) => FilledButton(
            onPressed: enabled
                ? () =>
                      controller.isOpen ? controller.close() : controller.open()
                : null,
            style: FilledButton.styleFrom(
              minimumSize: const Size(height, height),
              tapTargetSize: MaterialTapTargetSize.padded,
              padding: EdgeInsets.zero,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.horizontal(
                  left: Radius.circular(4),
                  right: Radius.circular(20),
                ),
              ),
            ),
            child: const Icon(
              Symbols.expand_more_rounded,
              semanticLabel: 'Pilihan simpan',
            ),
          ),
        ),
      ],
    );
  }
}
