import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:photo_manager/photo_manager.dart';

import '../../core/theme/app_theme.dart';
import '../../data/gallery_controller.dart';
import '../../data/gallery_repository.dart';
import '../../widgets/asset_tile.dart';
import '../../widgets/permission_view.dart';
import '../../widgets/pinch_grid_columns.dart';
import '../selection/drag_select_region.dart';
import '../selection/selection_bars.dart';
import '../selection/selection_controller.dart';

/// Pemilih item untuk mengisi album virtual: grid semua foto + video (urutan
/// sama dengan Terbaru, dipaging per 120) yang selalu dalam mode pilih.
/// Tombol "Tambah (N)" memanggil [onSubmit] lalu menutup halaman.
///
/// Item yang sudah ada di album ([alreadyIn]) tampil terpilih dan tidak bisa
/// dibatalkan di sini (keluarkan lewat mode pilih isi album).
class ItemPickerPage extends StatefulWidget {
  const ItemPickerPage({
    super.key,
    required this.controller,
    required this.albumName,
    required this.onSubmit,
    this.alreadyIn = const {},
  });

  final GalleryController controller;
  final String albumName;
  final ValueChanged<List<String>> onSubmit;
  final Set<String> alreadyIn;

  @override
  State<ItemPickerPage> createState() => _ItemPickerPageState();
}

class _ItemPickerPageState extends State<ItemPickerPage> {
  final SelectionController _selection = SelectionController();
  final ScrollController _scroll = ScrollController();

  List<AssetEntity>? _assets;
  int _page = 0;
  bool _hasMore = false;
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    _selection.start();
    _selection.addListener(_keepAlreadyIn);
    _load();
  }

  @override
  void dispose() {
    _selection.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Item yang sudah ada di album tetap terpilih (Pilih semua / batal semua
  /// / geser berderet tidak melepasnya).
  void _keepAlreadyIn() {
    if (widget.alreadyIn.isEmpty) return;
    final missing = widget.alreadyIn
        .where((id) => _selection.indexOf(id) != null)
        .where((id) => !_selection.isSelected(id));
    if (missing.isEmpty) return;
    _selection.replace({..._selection.snapshot(), ...missing});
  }

  Future<List<AssetEntity>> _loadPage(int page) async {
    final all = widget.controller.allAlbum;
    if (all == null) return const [];
    return widget.controller.assetsForAlbum(all, page: page);
  }

  Future<void> _load() async {
    try {
      final assets = await _loadPage(0);
      if (!mounted) return;
      setState(() {
        _assets = assets;
        _hasMore = assets.length >= GalleryRepository.pageSize;
      });
      _syncUniverse();
    } catch (e) {
      debugPrint('Muat pemilih item gagal: $e');
      if (mounted) setState(() => _assets = const []);
    }
  }

  Future<void> _loadMore() async {
    final current = _assets;
    if (current == null || !_hasMore || _loadingMore) return;
    _loadingMore = true;
    try {
      final next = _page + 1;
      final extra = await _loadPage(next);
      if (!mounted) return;
      setState(() {
        _assets = [...current, ...extra];
        _page = next;
        _hasMore = extra.length >= GalleryRepository.pageSize;
      });
      _syncUniverse();
    } catch (e) {
      debugPrint('Muat lanjutan pemilih item gagal: $e');
    } finally {
      _loadingMore = false;
    }
  }

  void _syncUniverse() {
    _selection.universe = [for (final a in _assets ?? const []) a.id];
    _keepAlreadyIn();
  }

  /// Item baru yang dipilih (di luar [ItemPickerPage.alreadyIn]).
  List<String> get _newSelection => [
    for (final id in _selection.selectedInOrder)
      if (!widget.alreadyIn.contains(id)) id,
  ];

  void _submit() {
    final ids = _newSelection;
    if (ids.isNotEmpty) widget.onSubmit(ids);
    Navigator.pop(context, ids);
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final assets = _assets;
    final selection = _selection;
    final indexOf = <String, int>{
      for (var i = 0; i < (assets?.length ?? 0); i++) assets![i].id: i,
    };

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Tutup',
          icon: const Icon(Symbols.close_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        title: ListenableBuilder(
          listenable: selection,
          builder: (context, _) {
            final n = _newSelection.length;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(n == 0 ? 'Pilih item' : '$n dipilih'),
                Text(
                  widget.albumName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            );
          },
        ),
        actions: [
          ListenableBuilder(
            listenable: selection,
            builder: (context, _) => SelectAllButton(selection: selection),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          child: ListenableBuilder(
            listenable: selection,
            builder: (context, _) {
              final n = _newSelection.length;
              return FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: n == 0 ? null : _submit,
                child: Text(n == 0 ? 'Tambah' : 'Tambah ($n)'),
              );
            },
          ),
        ),
      ),
      body: assets == null
          ? const Center(child: CircularProgressIndicator())
          : assets.isEmpty
          ? const EmptyGalleryView(message: 'Belum ada foto atau video')
          : ListenableBuilder(
              listenable: controller,
              builder: (context, _) => PinchGridColumns(
                columns: controller.gridColumns,
                min: GalleryController.minGridColumns,
                max: GalleryController.maxGridColumns,
                onChanged: controller.setGridColumns,
                builder: (context, physics) => DragSelectRegion(
                  selection: selection,
                  scroll: _scroll,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification.metrics.axis == Axis.vertical &&
                          notification.metrics.pixels >
                              notification.metrics.maxScrollExtent - 800) {
                        _loadMore();
                      }
                      return false;
                    },
                    child: GridView.builder(
                      controller: _scroll,
                      physics: physics,
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.lg,
                        AppSpacing.sm,
                        AppSpacing.lg,
                        AppSpacing.xl,
                      ),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: controller.gridColumns,
                        mainAxisSpacing: AppSpacing.grid,
                        crossAxisSpacing: AppSpacing.grid,
                      ),
                      itemCount: assets.length,
                      // Aturan performa #1: key + findChildIndexCallback.
                      findChildIndexCallback: (key) =>
                          indexOf[(key as ValueKey<String>).value],
                      itemBuilder: (context, index) {
                        final asset = assets[index];
                        return AssetTile(
                          key: ValueKey(asset.id),
                          asset: asset,
                          selection: selection,
                          onTap: () {
                            if (widget.alreadyIn.contains(asset.id)) return;
                            selection.toggle(asset.id);
                          },
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
