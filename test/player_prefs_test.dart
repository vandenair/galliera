import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:galliera/data/cinematic_store.dart';
import 'package:galliera/player/player_prefs.dart';
import 'package:galliera/player/widgets/video_coach_mark.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('PlayerPrefs', () {
    test('loadAutoPlayNext bawaan true dan menyimpan perubahan', () async {
      expect(await PlayerPrefs.loadAutoPlayNext(), isTrue);
      await PlayerPrefs.saveAutoPlayNext(false);
      expect(await PlayerPrefs.loadAutoPlayNext(), isFalse);
      await PlayerPrefs.saveAutoPlayNext(true);
      expect(await PlayerPrefs.loadAutoPlayNext(), isTrue);
    });

    test('loadLoopDefault bawaan false dan menyimpan perubahan', () async {
      expect(await PlayerPrefs.loadLoopDefault(), isFalse);
      await PlayerPrefs.saveLoopDefault(true);
      expect(await PlayerPrefs.loadLoopDefault(), isTrue);
      await PlayerPrefs.saveLoopDefault(false);
      expect(await PlayerPrefs.loadLoopDefault(), isFalse);
    });

    test('resetHints mereset coach mark gestur dan hint rotasi sinematik', () async {
      await VideoCoachMarkPrefs.markSeen();
      expect(await VideoCoachMarkPrefs.seen(), isTrue);
      expect(await CinematicPrefs.consumeFirstRotationHint(), isTrue);
      expect(await CinematicPrefs.consumeFirstRotationHint(), isFalse);

      await PlayerPrefs.resetHints();
      expect(await VideoCoachMarkPrefs.seen(), isFalse);
      expect(await CinematicPrefs.consumeFirstRotationHint(), isTrue);
    });
  });
}
