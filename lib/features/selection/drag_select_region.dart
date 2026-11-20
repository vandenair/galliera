import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'selection_controller.dart';

/// Penanda item yang bisa dipilih, dipasang lewat [MetaData] di tile agar
/// [DragSelectRegion] tahu item mana yang ada di bawah jari.
class SelectableItemId {
  const SelectableItemId(this.id);

  final String id;
}

/// Tekan lama pada item = masuk mode pilih + pilih item itu; lanjut geser
/// (tanpa melepas) = pilih berderet dari item awal sampai item di bawah jari.
/// Bila item awal sudah terpilih, geser justru membatalkan pilihan berderet.
/// Jari di dekat tepi atas/bawah = grid bergulir otomatis.
///
/// Tekan lama baru menang setelah jari diam ±0,5 detik, jadi tidak bentrok
/// dengan tap (buka viewer) maupun scroll biasa.
class DragSelectRegion extends StatefulWidget {
  const DragSelectRegion({
    super.key,
    required this.selection,
    required this.scroll,
    required this.child,
  });

  final SelectionController selection;
  final ScrollController scroll;
  final Widget child;

  @override
  State<DragSelectRegion> createState() => _DragSelectRegionState();
}

class _DragSelectRegionState extends State<DragSelectRegion> {
  /// Lebar zona tepi pemicu auto-scroll dan kecepatan maksimum (px/frame).
  static const _edge = 80.0;
  static const _maxSpeed = 22.0;

  int? _anchor;
  int? _lastIndex;
  bool _adding = true;
  Set<String> _base = const {};
  Offset? _pointer;
  Timer? _autoScroll;
  double _speed = 0;

  @override
  void dispose() {
    _autoScroll?.cancel();
    super.dispose();
  }

  String? _idAt(Offset global) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final result = BoxHitTestResult();
    box.hitTest(result, position: box.globalToLocal(global));
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderMetaData && target.metaData is SelectableItemId) {
        return (target.metaData as SelectableItemId).id;
      }
    }
    return null;
  }

  void _onStart(LongPressStartDetails details) {
    final selection = widget.selection;
    final id = _idAt(details.globalPosition);
    final index = id == null ? null : selection.indexOf(id);
    if (id == null || index == null) return;

    if (!selection.active) selection.start();
    _adding = !selection.isSelected(id);
    _base = selection.snapshot();
    _anchor = index;
    _lastIndex = null;
    _pointer = details.globalPosition;
    HapticFeedback.mediumImpact();
    _applyRange(index);
  }

  void _onMove(LongPressMoveUpdateDetails details) {
    if (_anchor == null) return;
    _pointer = details.globalPosition;
    _updateAutoScroll(details.localPosition.dy);
    _applyAt(details.globalPosition);
  }

  void _onEndDetails(LongPressEndDetails _) => _onEnd();

  void _onEnd() {
    _anchor = null;
    _pointer = null;
    _base = const {};
    _stopAutoScroll();
  }

  void _applyAt(Offset global) {
    final id = _idAt(global);
    if (id == null) return;
    final index = widget.selection.indexOf(id);
    if (index != null) _applyRange(index);
  }

  void _applyRange(int index) {
    final anchor = _anchor;
    if (anchor == null || index == _lastIndex) return;
    final first = _lastIndex == null;
    _lastIndex = index;

    final universe = widget.selection.universe;
    // Diiterasi dari jangkar ke arah jari, jadi nomor urut pilih mengikuti
    // arah seret.
    final step = index >= anchor ? 1 : -1;
    final next = Set.of(_base);
    for (var i = anchor; ; i += step) {
      if (i >= 0 && i < universe.length) {
        if (_adding) {
          next.add(universe[i]);
        } else {
          next.remove(universe[i]);
        }
      }
      if (i == index) break;
    }
    widget.selection.replace(next);
    if (!first) HapticFeedback.selectionClick();
  }

  void _updateAutoScroll(double localY) {
    final box = context.findRenderObject();
    if (box is! RenderBox) return;
    // Area di belakang bar bawah (shell extendBody) tidak dihitung: zona
    // auto-scroll bawah berada tepat di atas toolbar mode pilih.
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final bottom = box.size.height - bottomInset;
    if (localY < _edge) {
      _speed = -_maxSpeed * ((_edge - localY) / _edge).clamp(0.0, 1.0);
    } else if (localY > bottom - _edge) {
      _speed =
          _maxSpeed * ((localY - (bottom - _edge)) / _edge).clamp(0.0, 1.0);
    } else {
      _speed = 0;
    }
    if (_speed == 0) {
      _stopAutoScroll();
    } else {
      _autoScroll ??= Timer.periodic(const Duration(milliseconds: 16), (_) {
        _tickAutoScroll();
      });
    }
  }

  void _tickAutoScroll() {
    final scroll = widget.scroll;
    if (!scroll.hasClients || _speed == 0) return;
    final position = scroll.position;
    final target = (position.pixels + _speed).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target == position.pixels) return;
    scroll.jumpTo(target);
    // Item di bawah jari berganti walau jari diam.
    final pointer = _pointer;
    if (pointer != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _anchor != null) _applyAt(pointer);
      });
    }
  }

  void _stopAutoScroll() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _speed = 0;
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
              LongPressGestureRecognizer.new,
              (recognizer) {
                recognizer
                  ..onLongPressStart = _onStart
                  ..onLongPressMoveUpdate = _onMove
                  ..onLongPressEnd = _onEndDetails
                  ..onLongPressCancel = _onEnd;
              },
            ),
      },
      child: widget.child,
    );
  }
}
