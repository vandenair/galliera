import 'package:flutter/services.dart';

/// Opsi interval **Tayangan Slide** dalam detik (`F13b-gpf`).
const List<int> kSlideshowIntervalOptions = [2, 3, 5, 8, 10];

/// Interval bawaan **Tayangan Slide** (3 detik).
const int kDefaultSlideshowIntervalSeconds = 3;

/// Batasi interval tayangan slide ke rentang aman `2..10` detik (fallback `3`).
int clampSlideshowIntervalSeconds(int value) {
  if (value <= 0) return kDefaultSlideshowIntervalSeconds;
  if (kSlideshowIntervalOptions.contains(value)) return value;
  return value.clamp(
    kSlideshowIntervalOptions.first,
    kSlideshowIntervalOptions.last,
  );
}

/// Orientasi tampilan sementara di preview foto (`F13b-gpf`, non-destruktif).
///
/// Terpisah sepenuhnya dari Mode Sinematik `6A` & orientasi pemutar video.
enum PhotoPreviewOrientation {
  system('Ikuti sistem', <DeviceOrientation>[]),
  portrait('Potret', <DeviceOrientation>[DeviceOrientation.portraitUp]),
  landscape('Lanskap', <DeviceOrientation>[
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);

  const PhotoPreviewOrientation(this.label, this.deviceOrientations);

  final String label;
  final List<DeviceOrientation> deviceOrientations;
}

/// Cari indeks foto berikutnya untuk **Tayangan Slide**, melewati item video
/// secara rapi. Mengembalikan `null` bila tidak ada foto berikutnya.
int? findNextSlideshowPhotoIndex<T>(
  List<T> items,
  int currentIndex, {
  required bool Function(T item) isPhoto,
  bool wrap = false,
}) {
  if (items.isEmpty) return null;
  final start = (currentIndex + 1).clamp(0, items.length);
  for (var i = start; i < items.length; i++) {
    if (isPhoto(items[i])) return i;
  }
  if (wrap) {
    final limit = currentIndex.clamp(-1, items.length - 1);
    for (var i = 0; i <= limit; i++) {
      if (isPhoto(items[i])) return i;
    }
  }
  return null;
}

/// Hitung jumlah item foto yang memenuhi syarat untuk **Tayangan Slide**.
int countSlideshowPhotos<T>(
  List<T> items, {
  required bool Function(T item) isPhoto,
}) {
  var count = 0;
  for (final item in items) {
    if (isPhoto(item)) count++;
  }
  return count;
}

/// Menentukan apakah strip thumbnail navigasi cepat (*filmstrip*) ditampilkan
/// di bagian bawah preview foto (`F13b-gpf`).
bool shouldShowPhotoFilmstrip({
  required bool playerMode,
  required bool barsVisible,
  required bool photoZoomed,
  required bool slideshowActive,
  required int itemCount,
}) {
  return !playerMode &&
      barsVisible &&
      !photoZoomed &&
      !slideshowActive &&
      itemCount > 1;
}

/// Guard privasi & jenis media untuk aksi **Cetak / Simpan PDF**:
/// hanya foto non-vault yang boleh dikirim ke layanan print sistem Android.
bool canPrintPhoto({required bool isVideo, required bool isPrivateVault}) {
  return !isVideo && !isPrivateVault;
}
