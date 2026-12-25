import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:galliera/data/color_preset_store.dart';
import 'package:galliera/data/local_db.dart';
import 'package:galliera/editor/color_filters.dart';
import 'package:galliera/editor/photo_edit_state.dart';

void main() {
  group('ColorPreset model', () {
    test('toPhotoEdit menjaga geometri dan memetakan 4 slider', () {
      const preset = ColorPreset(
        id: 1,
        name: 'Senja',
        filterId: 'hangat',
        filterIntensity: 0.75,
        brightness: 12,
        contrast: -5,
        saturation: 20,
        warmth: 30,
        createdAt: 1000,
        updatedAt: 1000,
      );
      const geometry = PhotoGeometry(quarterTurns: 1, flipH: true, angle: 3.5);
      final edit = preset.toPhotoEdit(geometry: geometry);

      expect(edit.filterId, 'hangat');
      expect(edit.intensity, 0.75);
      expect(edit.valueOf(AdjustTool.brightness), 12);
      expect(edit.valueOf(AdjustTool.contrast), -5);
      expect(edit.valueOf(AdjustTool.saturation), 20);
      expect(edit.valueOf(AdjustTool.warmth), 30);
      expect(edit.geometry, geometry);
      expect(preset.matches(edit), isTrue);
      expect(preset.matches(edit.withAdjust(AdjustTool.warmth, 10)), isFalse);
    });

    test('filterId tak dikenal otomatis kembali ke asli', () {
      const preset = ColorPreset(
        id: 2,
        name: 'Lama',
        filterId: 'tidak_ada',
        filterIntensity: 0.5,
        brightness: 0,
        contrast: 0,
        saturation: 0,
        warmth: 15,
        createdAt: 1000,
        updatedAt: 1000,
      );
      final edit = preset.toPhotoEdit();
      expect(edit.filterId, PhotoFilter.none.id);
      expect(edit.intensity, 1.0);
      expect(edit.valueOf(AdjustTool.warmth), 15);
    });
  });

  group('ColorPresetStore CRUD & validasi', () {
    late ColorPresetStore store;

    setUp(() {
      store = ColorPresetStore(LocalDb());
    });

    tearDown(() {
      store.dispose();
    });

    test('validasi menolak kosong, >30 karakter, dan duplikat case-insensitive', () {
      expect(store.validateName(''), isNotNull);
      expect(store.validateName('   '), isNotNull);
      expect(store.validateName('a' * 31), isNotNull);
      expect(store.validateName('a' * 30), isNull);

      // Bentrok dengan preset bawaan (case-insensitive)
      expect(store.validateName('hangat'), isNotNull);
      expect(store.validateName('NOIR'), isNotNull);
      expect(store.validateName('Asli'), isNotNull);

      const edit = PhotoEdit(
        filterId: 'hangat',
        intensity: 0.8,
        adjust: {AdjustTool.contrast: 10},
      );
      final created = store.create(name: 'Senja Sore', edit: edit);
      expect(created, isNotNull);

      // Duplikat preset kustom (case-insensitive)
      expect(store.validateName('senja sore'), isNotNull);
      expect(store.validateName('  SENJA SORE  '), isNotNull);
      // Boleh pakai nama sendiri saat rename (ignoreId)
      expect(store.validateName('senja sore', ignoreId: created!.id), isNull);
      expect(store.create(name: 'SENJA SORE', edit: edit), isNull);
    });

    test('create, rename, delete, dan restore berjalan konsisten', () {
      const edit = PhotoEdit(
        filterId: 'retro',
        intensity: 0.65,
        adjust: {
          AdjustTool.brightness: 5,
          AdjustTool.contrast: 15,
          AdjustTool.saturation: -10,
          AdjustTool.warmth: 25,
        },
      );

      final first = store.create(name: 'Retro Aku', edit: edit);
      final second = store.create(
        name: 'Kontras Tinggi',
        edit: const PhotoEdit(adjust: {AdjustTool.contrast: 40}),
      );
      expect(first, isNotNull);
      expect(second, isNotNull);
      expect(first!.id, isNot(second!.id));
      expect(store.count, 2);

      // Rename gagal bila bentrok, berhasil bila unik
      expect(store.rename(second.id, 'retro aku'), isFalse);
      expect(store.rename(second.id, 'Dramatis'), isFalse);
      expect(store.rename(second.id, 'Kontras Pro'), isTrue);
      expect(
        store.presets.firstWhere((p) => p.id == second.id).name,
        'Kontras Pro',
      );

      // Delete & restore (Urungkan)
      final deleted = store.delete(first.id);
      expect(deleted?.name, 'Retro Aku');
      expect(store.count, 1);

      expect(store.restore(deleted!), isTrue);
      expect(store.count, 2);
      // Restore ganda ditolak
      expect(store.restore(deleted), isFalse);
    });

    test('matchFor menemukan preset kustom yang sesuai tanpa bergantung pada geometri', () {
      const edit = PhotoEdit(
        filterId: 'vivid',
        intensity: 0.9,
        adjust: {AdjustTool.saturation: 12},
        geometry: PhotoGeometry(quarterTurns: 2),
      );
      final created = store.create(name: 'Vivid Ku', edit: edit);
      expect(created, isNotNull);
      expect(store.matchFor(edit.withGeometry(PhotoGeometry.none))?.id, created!.id);
    });
  });

  group('ColorPresetScope', () {
    testWidgets('menyediakan ColorPresetStore ke subtree', (tester) async {
      final store = ColorPresetStore(LocalDb());
      addTearDown(store.dispose);

      ColorPresetStore? found;
      await tester.pumpWidget(
        ColorPresetScope(
          store: store,
          child: Builder(
            builder: (context) {
              found = ColorPresetScope.maybeOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(found, same(store));
    });
  });
}
