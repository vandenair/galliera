import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Pinch 2 jari untuk mengubah jumlah kolom grid.
///
/// Memakai [Listener] (pointer mentah), bukan GestureDetector onScale, agar
/// tidak ikut gesture arena dan tidak merebut scroll satu jari. Selama dua
/// jari menempel, scroll dimatikan lewat `physics` dari [builder].
///
/// Cubit (jari mendekat) = kolom bertambah (thumbnail mengecil);
/// regangkan = kolom berkurang (thumbnail membesar).
class PinchGridColumns extends StatefulWidget {
  const PinchGridColumns({
    super.key,
    required this.columns,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.builder,
  });

  final int columns;
  final int min;
  final int max;
  final ValueChanged<int> onChanged;

  /// `physics` bernilai [NeverScrollableScrollPhysics] selama pinch.
  final Widget Function(BuildContext context, ScrollPhysics? physics) builder;

  @override
  State<PinchGridColumns> createState() => _PinchGridColumnsState();
}

class _PinchGridColumnsState extends State<PinchGridColumns> {
  /// Rasio jarak jari terhadap awal yang memicu satu langkah kolom.
  static const _zoomInRatio = 1.25;
  static const _zoomOutRatio = 0.8;

  final Map<int, Offset> _pointers = {};
  double? _baseDistance;
  bool _pinching = false;

  double _distance() {
    final points = _pointers.values.take(2).toList();
    return (points[0] - points[1]).distance;
  }

  void _onDown(PointerDownEvent e) {
    _pointers[e.pointer] = e.position;
    if (_pointers.length == 2) {
      _baseDistance = _distance();
      setState(() => _pinching = true);
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.position;
    final base = _baseDistance;
    if (!_pinching || base == null || base <= 0 || _pointers.length < 2) return;

    final ratio = _distance() / base;
    int? next;
    if (ratio >= _zoomInRatio && widget.columns > widget.min) {
      next = widget.columns - 1;
    } else if (ratio <= _zoomOutRatio && widget.columns < widget.max) {
      next = widget.columns + 1;
    }
    if (next != null) {
      // Patokan baru → bisa lanjut beberapa langkah dalam satu pinch.
      _baseDistance = _distance();
      HapticFeedback.selectionClick();
      widget.onChanged(next);
    }
  }

  void _onUp(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.length < 2 && _pinching) {
      _baseDistance = null;
      setState(() => _pinching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: widget.builder(
        context,
        _pinching ? const NeverScrollableScrollPhysics() : null,
      ),
    );
  }
}
