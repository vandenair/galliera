import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';

/// Penanda "coach mark gestur video sudah dilihat" di preferensi lokal.
abstract final class VideoCoachMarkPrefs {
  static const _key = 'coach_video_gestures_v1';

  static Future<bool> seen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_key) ?? false;
    } catch (e) {
      debugPrint('Baca preferensi coach mark gagal: $e');
      // Jangan mengganggu pengguna bila preferensi tidak terbaca.
      return true;
    }
  }

  static Future<void> markSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, true);
    } catch (e) {
      debugPrint('Simpan preferensi coach mark gagal: $e');
    }
  }

  static Future<void> reset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, false);
    } catch (e) {
      debugPrint('Reset preferensi coach mark gagal: $e');
    }
  }
}

/// Coach mark sekali tampil: kecerahan (kiri), volume (kanan), scrub
/// (tahan lalu geser). Video tetap berputar di belakang.
class VideoCoachMark extends StatelessWidget {
  const VideoCoachMark({super.key, required this.onDismiss});

  /// Dipanggil oleh "Mengerti" maupun "Lewati".
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: AppTheme.dark(),
      child: Builder(
        builder: (context) {
          final text = Theme.of(context).textTheme;
          return Material(
            color: Colors.black.withValues(alpha: 0.78),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Column(
                  children: [
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: onDismiss,
                        child: const Text('Lewati'),
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Gestur video',
                      style: text.headlineMedium?.copyWith(color: Colors.white),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _Hint(
                            icon: Symbols.swipe_vertical_rounded,
                            title: 'Kecerahan',
                            body: 'Geser naik/turun\ndi sisi kiri',
                          ),
                        ),
                        SizedBox(width: AppSpacing.lg),
                        Expanded(
                          child: _Hint(
                            icon: Symbols.swipe_vertical_rounded,
                            title: 'Volume',
                            body: 'Geser naik/turun\ndi sisi kanan',
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xl),
                    const _Hint(
                      icon: Symbols.swipe_rounded,
                      title: 'Scrub per frame',
                      body: 'Tahan sampai bergetar,\nlalu geser kiri/kanan',
                    ),
                    const Spacer(),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: onDismiss,
                        child: const Text('Mengerti'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint({required this.icon, required this.title, required this.body});

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        Icon(icon, color: Colors.white, size: 40),
        const SizedBox(height: AppSpacing.sm),
        Text(
          title,
          style: text.titleMedium?.copyWith(color: Colors.white),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          body,
          style: text.bodyMedium?.copyWith(color: Colors.white70),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
