import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/cinematic_store.dart';
import '../features/viewer/photo_preview_helper.dart';
import 'widgets/video_coach_mark.dart';

/// Preferensi pemutar video lokal yang dipakai bersama antara Pemutar dan
/// halaman Pengaturan (`R7c-gvf`).
abstract final class PlayerPrefs {
  static const String autoPlayNextKey = 'auto_play_next_v1';
  static const String loopDefaultKey = 'video_loop_default_v1';
  static const String backgroundPlayKey = 'video_background_play_v1';
  static const String slideshowIntervalKey = 'slideshow_interval_seconds_v1';

  static Future<bool> loadAutoPlayNext() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(autoPlayNextKey) ?? true;
    } catch (e) {
      debugPrint('Baca preferensi putar otomatis gagal: $e');
      return true;
    }
  }

  static Future<void> saveAutoPlayNext(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(autoPlayNextKey, value);
    } catch (e) {
      debugPrint('Simpan preferensi putar otomatis gagal: $e');
    }
  }

  static Future<bool> loadLoopDefault() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(loopDefaultKey) ?? false;
    } catch (e) {
      debugPrint('Baca preferensi putar ulang gagal: $e');
      return false;
    }
  }

  static Future<void> saveLoopDefault(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(loopDefaultKey, value);
    } catch (e) {
      debugPrint('Simpan preferensi putar ulang gagal: $e');
    }
  }

  /// Preferensi **Putar di latar belakang** (`F11c-gvf`). Default `false`
  /// agar perilaku auto-pause `R6a-core` tetap berlaku hingga diaktifkan.
  static Future<bool> loadBackgroundPlay() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(backgroundPlayKey) ?? false;
    } catch (e) {
      debugPrint('Baca preferensi putar latar belakang gagal: $e');
      return false;
    }
  }

  static Future<void> saveBackgroundPlay(bool value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(backgroundPlayKey, value);
    } catch (e) {
      debugPrint('Simpan preferensi putar latar belakang gagal: $e');
    }
  }

  /// Preferensi interval **Tayangan Slide** foto dalam detik (`F13b-gpf`).
  static Future<int> loadSlideshowIntervalSeconds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getInt(slideshowIntervalKey);
      if (raw == null) return kDefaultSlideshowIntervalSeconds;
      return clampSlideshowIntervalSeconds(raw);
    } catch (e) {
      debugPrint('Baca interval tayangan slide gagal: $e');
      return kDefaultSlideshowIntervalSeconds;
    }
  }

  static Future<void> saveSlideshowIntervalSeconds(int seconds) async {
    final safe = clampSlideshowIntervalSeconds(seconds);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(slideshowIntervalKey, safe);
    } catch (e) {
      debugPrint('Simpan interval tayangan slide gagal: $e');
    }
  }

  /// Reset penanda panduan gestur pemutar & chip rotasi Mode Sinematik agar
  /// tampil kembali saat video diputar berikutnya.
  static Future<void> resetHints() async {
    await VideoCoachMarkPrefs.reset();
    await CinematicPrefs.resetFirstRotationHint();
  }
}
