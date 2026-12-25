import 'dart:async';
import 'dart:io';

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
import '../../editor/photo_edit_state.dart';
import '../../editor/services/photo_renderer.dart';
import 'geometry_view.dart';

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

/// Tab alat editor foto.
enum _EditorTab { crop, filter, adjust }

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
    unawaited(_resolveAssetFile());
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
                    onPressed: _busy || !_history.canUndo ? null : _history.undo,
                  ),
                  IconButton(
                    tooltip: 'Ulangi',
                    icon: const Icon(Symbols.redo_rounded),
                    onPressed: _busy || !_history.canRedo ? null : _history.redo,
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

    final cropping = _tab == _EditorTab.crop && !_busy;
    return RepaintBoundary(
      child: ListenableBuilder(
        listenable: _history,
        builder: (context, _) {
          final edit = _edit;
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
            photo = CroppedPhoto(
              image: image,
              base: _baseSize,
              geometry: edit.geometry,
              matrix: edit.matrix,
            );
          }

          return Semantics(
            label: cropping
                ? 'Kotak potong. Geser sudut untuk mengubah ukuran'
                : 'Pratinjau. Tekan lama untuk melihat foto asli',
            child: GestureDetector(
              // Di tab Potong, geser = kotak potong (tanpa bandingkan).
              onLongPressStart: cropping
                  ? null
                  : (_) {
                      HapticFeedback.lightImpact();
                      setState(() => _comparing = true);
                    },
              onLongPressEnd: cropping
                  ? null
                  : (_) => setState(() => _comparing = false),
              onLongPressCancel: cropping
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
    final scheme = Theme.of(context).colorScheme;
    return NavigationBar(
      backgroundColor: scheme.surfaceContainerLow,
      height: 64,
      selectedIndex: _tab.index,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      onDestinationSelected: _busy
          ? null
          : (i) => setState(() => _tab = _EditorTab.values[i]),
      destinations: const [
        NavigationDestination(
          icon: Icon(Symbols.crop_rotate_rounded, weight: 500),
          selectedIcon: Icon(
            Symbols.crop_rotate_rounded,
            fill: 1,
            weight: 600,
          ),
          label: 'Potong & Putar',
        ),
        NavigationDestination(
          icon: Icon(Symbols.photo_filter_rounded, weight: 500),
          selectedIcon: Icon(
            Symbols.photo_filter_rounded,
            fill: 1,
            weight: 600,
          ),
          label: 'Filter',
        ),
        NavigationDestination(
          icon: Icon(Symbols.tune_rounded, weight: 500),
          selectedIcon: Icon(Symbols.tune_rounded, fill: 1, weight: 600),
          label: 'Atur',
        ),
      ],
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
                    value: value,
                    min: -100,
                    max: 100,
                    divisions: 200,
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
