/// Pengelompokan folder perangkat untuk section "Album penting" di halaman
/// Album. Fungsi murni (tanpa photo_manager) agar mudah dites.
library;

/// Folder perangkat yang punya kartu sendiri di "Album penting".
enum ImportantFolder { camera, screenshots, download }

/// Jenis folder dari namanya (tanpa beda huruf besar/kecil), `null` bila
/// bukan folder penting. Contoh: `Camera` (DCIM/Camera), `Screenshots`
/// (DCIM/Screenshots atau Pictures/Screenshots), `Download`.
ImportantFolder? importantFolderOf(String name) {
  return switch (name.trim().toLowerCase()) {
    'camera' || 'kamera' => ImportantFolder.camera,
    'screenshots' || 'screenshot' => ImportantFolder.screenshots,
    'download' || 'downloads' => ImportantFolder.download,
    _ => null,
  };
}

/// Pilih satu folder per jenis penting dari [folders]. Bila ada beberapa
/// folder dengan nama sama (mis. `DCIM/Screenshots` dan
/// `Pictures/Screenshots` adalah dua bucket berbeda), yang isinya paling
/// banyak menang; seri / jumlah belum diketahui → yang muncul lebih dulu.
/// Folder lain yang senama tetap tampil di "Album saya".
Map<ImportantFolder, T> pickImportantFolders<T>(
  Iterable<T> folders, {
  required String Function(T folder) nameOf,
  required int? Function(T folder) countOf,
}) {
  final picked = <ImportantFolder, T>{};
  for (final folder in folders) {
    final kind = importantFolderOf(nameOf(folder));
    if (kind == null) continue;
    final current = picked[kind];
    if (current == null || (countOf(folder) ?? 0) > (countOf(current) ?? 0)) {
      picked[kind] = folder;
    }
  }
  return picked;
}
