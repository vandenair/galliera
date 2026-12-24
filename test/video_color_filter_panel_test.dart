import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galliera/editor/color_filters.dart';
import 'package:galliera/editor/color_matrix.dart';
import 'package:galliera/editor/photo_edit_state.dart';
import 'package:galliera/player/widgets/video_color_filter_panel.dart';

void main() {
  Widget buildSubject({
    required ValueNotifier<PhotoEdit> colorEdit,
    required VoidCallback onClose,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: VideoColorFilterPanel(
            colorEdit: colorEdit,
            safePadding: EdgeInsets.zero,
            onClose: onClose,
          ),
        ),
      ),
    );
  }

  testWidgets('preset 10 filter mengubah state, matriks, dan memunculkan slider intensitas', (
    tester,
  ) async {
    final colorEdit = ValueNotifier<PhotoEdit>(PhotoEdit.original);
    addTearDown(colorEdit.dispose);
    var closed = false;

    await tester.pumpWidget(
      buildSubject(colorEdit: colorEdit, onClose: () => closed = true),
    );

    expect(PhotoFilter.all.length, 10);
    expect(find.text('Asli'), findsOneWidget);
    expect(find.text('Intensitas'), findsNothing);

    await tester.tap(find.text('Mono'));
    await tester.pump();

    expect(colorEdit.value.filterId, 'mono');
    expect(colorEdit.value.hasColor, isTrue);
    expect(ColorMatrixMath.isIdentity(colorEdit.value.matrix), isFalse);
    expect(find.text('Intensitas'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);

    await tester.tap(find.byTooltip('Tutup panel filter'));
    expect(closed, isTrue);
  });

  testWidgets('tab Atur mengubah slider dan tombol Reset mengembalikan ke default', (
    tester,
  ) async {
    final colorEdit = ValueNotifier<PhotoEdit>(PhotoEdit.original);
    addTearDown(colorEdit.dispose);

    await tester.pumpWidget(
      buildSubject(colorEdit: colorEdit, onClose: () {}),
    );

    await tester.tap(find.text('Atur'));
    await tester.pump();

    expect(find.text('Kecerahan'), findsOneWidget);
    expect(find.text('Kontras'), findsOneWidget);
    expect(find.text('Saturasi'), findsOneWidget);
    expect(find.text('Kehangatan'), findsOneWidget);

    // Geser slider ke kanan untuk menaikkan Kecerahan.
    await tester.drag(find.byType(Slider), const Offset(120, 0));
    await tester.pump();

    expect(colorEdit.value.hasColor, isTrue);
    expect(colorEdit.value.valueOf(AdjustTool.brightness), greaterThan(0));
    expect(ColorMatrixMath.isIdentity(colorEdit.value.matrix), isFalse);

    // Reset mengembalikan ke PhotoEdit.original.
    await tester.tap(find.text('Reset'));
    await tester.pump();

    expect(colorEdit.value, PhotoEdit.original);
    expect(colorEdit.value.hasColor, isFalse);
    expect(ColorMatrixMath.isIdentity(colorEdit.value.matrix), isTrue);
  });
}
