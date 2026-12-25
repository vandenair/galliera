import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/editor/photo_edit_state.dart';

void main() {
  group('PhotoEditHistory', () {
    test('membatasi riwayat maks 50 langkah dan menjaga undo/redo', () {
      final history = PhotoEditHistory();
      addTearDown(history.dispose);

      for (var i = 1; i <= 60; i++) {
        history.commit(
          PhotoEdit.original.withAdjust(AdjustTool.brightness, i.toDouble()),
        );
      }

      expect(history.current.valueOf(AdjustTool.brightness), 60);
      expect(history.canRedo, isFalse);

      var undos = 0;
      while (history.canUndo) {
        history.undo();
        undos++;
      }

      expect(undos, PhotoEditHistory.maxHistory - 1);
      expect(history.current.valueOf(AdjustTool.brightness), 11);

      var redos = 0;
      while (history.canRedo) {
        history.redo();
        redos++;
      }

      expect(redos, PhotoEditHistory.maxHistory - 1);
      expect(history.current.valueOf(AdjustTool.brightness), 60);
    });

    test('preview tidak menambah riwayat dan commit duplikat diabaikan', () {
      final history = PhotoEditHistory();
      addTearDown(history.dispose);

      history.preview(
        PhotoEdit.original.withAdjust(AdjustTool.contrast, 25),
      );
      expect(history.canUndo, isFalse);
      expect(history.current.valueOf(AdjustTool.contrast), 25);

      history.commit(PhotoEdit.original);
      expect(history.canUndo, isFalse);
      expect(history.current.valueOf(AdjustTool.contrast), 0);

      history.commit(
        PhotoEdit.original.withAdjust(AdjustTool.warmth, 15),
      );
      expect(history.canUndo, isTrue);
      history.commit(
        PhotoEdit.original.withAdjust(AdjustTool.warmth, 15),
      );
      history.undo();
      expect(history.canUndo, isFalse);
    });
  });
}
