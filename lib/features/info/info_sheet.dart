import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/clip_origin_store.dart';
import '../../data/media_edit.dart';
import '../../data/media_tools.dart';

/// Buka panel Info untuk [asset] (foto atau video).
///
/// Mengembalikan entitas terbaru bila nama/tanggal diubah, atau null bila
/// tidak ada perubahan. Grid ikut berubah lewat change listener PhotoManager
/// (di-debounce, silent); id item tetap sama sehingga favorit & tag melekat.
Future<AssetEntity?> showInfoSheet(
  BuildContext context, {
  required AssetEntity asset,
  ValueChanged<AssetEntity>? onOpenSource,
}) async {
  AssetEntity? updated;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => _InfoSheet(
      asset: asset,
      onChanged: (value) => updated = value,
      onOpenSource: onOpenSource,
    ),
  );
  return updated;
}

class _InfoSheet extends StatefulWidget {
  const _InfoSheet({
    required this.asset,
    required this.onChanged,
    this.onOpenSource,
  });

  final AssetEntity asset;
  final ValueChanged<AssetEntity> onChanged;
  final ValueChanged<AssetEntity>? onOpenSource;

  @override
  State<_InfoSheet> createState() => _InfoSheetState();
}

class _InfoSheetState extends State<_InfoSheet> {
  static const _rowHeight = 64.0;
  static const _titleHeight = 48.0;

  // Snackbar error harus tampil di atas sheet (bukan di Scaffold viewer
  // yang tertutup sheet), jadi sheet punya ScaffoldMessenger sendiri.
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  late AssetEntity _asset = widget.asset;
  MediaFileInfo? _info;
  VideoTechInfo? _techInfo;
  bool _techLoaded = false;

  ClipOrigin? _clipOrigin;
  AssetEntity? _sourceAsset;
  bool _sourceLoaded = false;

  /// Pemuatan info selesai (berhasil atau gagal): "…" berganti "—".
  bool _infoLoaded = false;
  bool _busy = false;

  bool get _isVideo => _asset.type == AssetType.video;

  @override
  void initState() {
    super.initState();
    _loadInfo();
    if (_isVideo) {
      _loadClipOrigin();
    }
  }

  Future<void> _loadInfo() async {
    final info = await MediaEdit.info(_asset);
    if (!mounted) return;
    setState(() {
      _info = info;
      _infoLoaded = true;
    });
    if (_isVideo && !_techLoaded) {
      _loadVideoTech(info?.path);
    }
  }

  Future<void> _loadVideoTech(String? knownPath) async {
    var path = knownPath;
    if (path == null || path.isEmpty) {
      try {
        path = (await _asset.file)?.path;
      } catch (_) {}
    }
    final tech = (path != null && path.isNotEmpty)
        ? await VideoTechProbe.probe(path)
        : null;
    if (mounted) {
      setState(() {
        _techInfo = tech;
        _techLoaded = true;
      });
    }
  }

  void _loadClipOrigin() {
    final origin = ClipOriginScope.maybeOf(context)?.originOf(_asset.id);
    if (origin == null) return;
    _clipOrigin = origin;
    AssetEntity.fromId(origin.sourceId)
        .then((entity) {
          if (mounted) {
            setState(() {
              _sourceAsset = entity;
              _sourceLoaded = true;
            });
          }
        })
        .catchError((_) {
          if (mounted) {
            setState(() => _sourceLoaded = true);
          }
        });
  }

  String get _fileName => _info?.name ?? _asset.title ?? '';

  bool get _canSetDate => _info?.canSetDate ?? false;

  void _showError(String message) {
    _messenger.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// Muat ulang entitas + info setelah perubahan berhasil.
  Future<void> _reload() async {
    final fresh = await _asset.obtainForNewProperties();
    if (!mounted) return;
    if (fresh != null) {
      setState(() => _asset = fresh);
      widget.onChanged(fresh);
    }
    await _loadInfo();
  }

  String? _errorFor(MediaEditResult result, String action) {
    return switch (result) {
      MediaEditResult.ok || MediaEditResult.denied => null,
      MediaEditResult.notFound => 'File sudah tidak ada',
      MediaEditResult.unsupported => 'Tanggal file ini tidak bisa diubah',
      _ => 'Gagal $action',
    };
  }

  // ------------------------------------------------------------- ganti nama

  Future<void> _rename() async {
    if (_busy) return;
    final parts = FileNameParts.of(_fileName);
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _RenameDialog(
        parts: parts,
        onSubmit: (base) async {
          final result = await MediaEdit.rename(_asset, parts.join(base));
          return switch (result) {
            MediaEditResult.ok => const _RenameOutcome.close(changed: true),
            MediaEditResult.denied => const _RenameOutcome.close(),
            MediaEditResult.conflict => const _RenameOutcome.inline(
              'Nama sudah dipakai di folder ini',
            ),
            MediaEditResult.invalid => const _RenameOutcome.inline(
              'Nama tidak valid',
            ),
            _ => _RenameOutcome.close(
              error: _errorFor(result, 'mengganti nama'),
            ),
          };
        },
        onError: _showError,
      ),
    );
    if (changed == true) await _reload();
  }

  // ---------------------------------------------------------- ganti tanggal

  Future<void> _changeDate() async {
    if (_busy) return;
    final current = _asset.createDateTime;
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(1970),
      lastDate: DateTime(now.year + 1, 12, 31),
      helpText: 'Pilih tanggal',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
      helpText: 'Pilih waktu',
    );
    if (time == null || !mounted) return;
    final picked = DateTime(
      day.year,
      day.month,
      day.day,
      time.hour,
      time.minute,
    );
    // Sama sampai menit = tidak ada perubahan (tanpa dialog izin).
    final currentMinute = DateTime(
      current.year,
      current.month,
      current.day,
      current.hour,
      current.minute,
    );
    if (picked == currentMinute) return;
    setState(() => _busy = true);
    final result = await MediaEdit.setDate(_asset, picked);
    if (!mounted) return;
    setState(() => _busy = false);
    final error = _errorFor(result, 'mengubah tanggal');
    if (error != null) {
      _showError(error);
    } else if (result == MediaEditResult.ok) {
      HapticFeedback.selectionClick();
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = _info;
    final rows = <Widget>[
      _InfoRow(
        icon: _isVideo ? Symbols.movie_rounded : Symbols.image_rounded,
        label: 'Nama',
        value: _fileName.isEmpty ? '—' : _fileName,
        editTooltip: 'Ganti nama',
        onEdit: _busy ? null : _rename,
      ),
      _InfoRow(
        icon: Symbols.calendar_today_rounded,
        label: 'Tanggal',
        value: InfoFormat.date(_asset.createDateTime),
        // Format tanpa metadata tanggal (mis. GIF): tanpa ✎, bukan snackbar
        // setelah memilih tanggal.
        editTooltip: _canSetDate ? 'Ganti tanggal' : null,
        onEdit: _busy || !_canSetDate ? null : _changeDate,
        busy: _busy,
      ),
      _InfoRow(
        icon: Symbols.data_usage_rounded,
        label: 'Ukuran',
        value: info == null
            ? (_infoLoaded ? '—' : '…')
            : InfoFormat.size(info.size),
      ),
      _InfoRow(
        icon: Symbols.aspect_ratio_rounded,
        label: 'Resolusi',
        value: InfoFormat.resolution(
          _asset.orientatedWidth,
          _asset.orientatedHeight,
          megapixel: !_isVideo,
        ),
      ),
      if (_isVideo) ...[
        _InfoRow(
          icon: Symbols.timer_rounded,
          label: 'Durasi',
          value: InfoFormat.duration(_asset.videoDuration),
        ),
        _InfoRow(
          icon: Symbols.video_settings_rounded,
          label: 'Format video',
          value: _techLoaded ? (_techInfo?.formatSummary() ?? '—') : '…',
        ),
        _InfoRow(
          icon: Symbols.bookmarks_rounded,
          label: 'Chapter',
          value: _techLoaded ? (_techInfo?.chaptersSummary() ?? '—') : '…',
        ),
      ],
      if (_clipOrigin != null)
        _InfoRow(
          icon: Symbols.content_cut_rounded,
          label: 'Dipotong dari',
          value: !_sourceLoaded
              ? '…'
              : (_sourceAsset != null
                    ? (_sourceAsset!.title ?? 'Video asal')
                    : 'Video asal sudah dihapus'),
          onTap: (_sourceAsset != null && widget.onOpenSource != null)
              ? () {
                  final source = _sourceAsset!;
                  Navigator.pop(context);
                  widget.onOpenSource!(source);
                }
              : null,
          trailing: (_sourceAsset != null && widget.onOpenSource != null)
              ? const Icon(Symbols.chevron_right_rounded)
              : null,
        ),
      _InfoRow(
        icon: Symbols.folder_rounded,
        label: 'Folder',
        value: info == null ? (_infoLoaded ? '—' : '…') : (info.folder ?? '—'),
      ),
    ];

    final height =
        _titleHeight +
        rows.length * _rowHeight +
        AppSpacing.lg +
        MediaQuery.paddingOf(context).bottom;

    return SizedBox(
      height: height,
      child: ScaffoldMessenger(
        key: _messenger,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: false,
          body: SingleChildScrollView(
            padding: EdgeInsets.only(
              bottom: AppSpacing.lg + MediaQuery.paddingOf(context).bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: _titleHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xl,
                    ),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Text('Info', style: theme.textTheme.titleLarge),
                    ),
                  ),
                ),
                ...rows,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Satu baris info: ikon, label kecil, nilai; opsional tombol ✎ atau aksi tap.
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.editTooltip,
    this.onEdit,
    this.onTap,
    this.trailing,
    this.busy = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? editTooltip;
  final VoidCallback? onEdit;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final editable = editTooltip != null;
    return InkWell(
      onTap: onTap ?? onEdit,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.only(
            left: AppSpacing.xl,
            right: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(icon, color: scheme.onSurfaceVariant),
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    Text(
                      value,
                      style: theme.textTheme.bodyLarge,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (editable)
                busy
                    ? const SizedBox(
                        width: 48,
                        height: 48,
                        child: Padding(
                          padding: EdgeInsets.all(14),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : IconButton(
                        tooltip: editTooltip,
                        icon: const Icon(Symbols.edit_rounded),
                        onPressed: onEdit,
                      )
              else if (trailing != null)
                SizedBox(
                  width: 48,
                  height: 48,
                  child: IconTheme(
                    data: IconThemeData(color: scheme.onSurfaceVariant),
                    child: Center(child: trailing!),
                  ),
                )
              else
                const SizedBox(width: 48),
            ],
          ),
        ),
      ),
    );
  }
}

/// Hasil percobaan ganti nama dari dialog.
class _RenameOutcome {
  const _RenameOutcome.close({this.changed = false, this.error})
    : inlineError = null;
  const _RenameOutcome.inline(String this.inlineError)
    : changed = false,
      error = null;

  /// Tutup dialog; true = nama berubah.
  final bool changed;

  /// Error untuk snackbar setelah dialog ditutup.
  final String? error;

  /// Error di bawah kolom (dialog tetap terbuka).
  final String? inlineError;
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({
    required this.parts,
    required this.onSubmit,
    required this.onError,
  });

  final FileNameParts parts;
  final Future<_RenameOutcome> Function(String base) onSubmit;
  final ValueChanged<String> onError;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _input = TextEditingController(text: widget.parts.base)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.parts.base.length,
    );
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final base = _input.text.trim();
    if (base == widget.parts.base) {
      Navigator.pop(context, false);
      return;
    }
    final invalid = MediaEdit.validateBaseName(
      base,
      extension: widget.parts.extension,
    );
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final outcome = await widget.onSubmit(base);
    if (!mounted) return;
    if (outcome.inlineError != null) {
      setState(() {
        _saving = false;
        _error = outcome.inlineError;
      });
      return;
    }
    Navigator.pop(context, outcome.changed);
    final error = outcome.error;
    if (error != null) widget.onError(error);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Ganti nama'),
      content: TextField(
        controller: _input,
        autofocus: true,
        enabled: !_saving,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        decoration: InputDecoration(
          labelText: 'Nama',
          // Ekstensi tampil tapi tidak bisa diubah.
          suffixText: widget.parts.extension,
          errorText: _error,
          errorMaxLines: 2,
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Batal'),
        ),
        _saving
            ? const Padding(
                padding: EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : TextButton(onPressed: _submit, child: const Text('Simpan')),
      ],
    );
  }
}
