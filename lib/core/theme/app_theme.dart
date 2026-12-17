import 'package:flutter/material.dart';

/// Terjemahan token `docs/DESIGN.md` ke Flutter.
///
/// Kerangka MD3, skin netral minimalis dengan satu aksen (`primary`).
abstract final class AppTheme {
  /// Family aktif; aset dimuat dari `assets/fonts/plus-jakarta-sans/`.
  static const fontFamily = 'PlusJakartaSans';

  static ThemeData light() => _build(_lightScheme);
  static ThemeData dark() => _build(_darkScheme);

  // ---------------------------------------------------------------------------
  // Warna (eksplisit, bukan fromSeed — agar palet netral tidak tercampur seed)
  // ---------------------------------------------------------------------------

  static const _lightScheme = ColorScheme(
    brightness: Brightness.light,
    primary: Color(0xFF2B5FD9),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFE3EBFB),
    onPrimaryContainer: Color(0xFF0F2C66),
    secondary: Color(0xFF52525B),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFE3EBFB),
    onSecondaryContainer: Color(0xFF0F2C66),
    error: Color(0xFFB3261E),
    onError: Color(0xFFFFFFFF),
    surface: Color(0xFFFAFAFA),
    onSurface: Color(0xFF18181B),
    onSurfaceVariant: Color(0xFF52525B),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFF4F4F5),
    surfaceContainer: Color(0xFFEEEEF0),
    surfaceContainerHigh: Color(0xFFFFFFFF),
    surfaceContainerHighest: Color(0xFFE7E7EA),
    outline: Color(0xFF71717A),
    outlineVariant: Color(0xFFD4D4D8),
    inverseSurface: Color(0xFF27272A),
    onInverseSurface: Color(0xFFF4F4F5),
    inversePrimary: Color(0xFFA8C3F5),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF000000),
    surfaceTint: Colors.transparent, // elevasi tonal tanpa semburat biru
  );

  static const _darkScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: Color(0xFFA8C3F5),
    onPrimary: Color(0xFF0B2A5E),
    primaryContainer: Color(0xFF1E3A75),
    onPrimaryContainer: Color(0xFFDCE6FB),
    secondary: Color(0xFFA1A1AA),
    onSecondary: Color(0xFF18181B),
    secondaryContainer: Color(0xFF1E3A75),
    onSecondaryContainer: Color(0xFFDCE6FB),
    error: Color(0xFFF2B8B5),
    onError: Color(0xFF601410),
    surface: Color(0xFF0E0E10),
    onSurface: Color(0xFFF4F4F5),
    onSurfaceVariant: Color(0xFFA1A1AA),
    surfaceContainerLowest: Color(0xFF0A0A0B),
    surfaceContainerLow: Color(0xFF161618),
    surfaceContainer: Color(0xFF1C1C1F),
    surfaceContainerHigh: Color(0xFF26262A),
    surfaceContainerHighest: Color(0xFF2E2E33),
    outline: Color(0xFF8B8B93),
    outlineVariant: Color(0xFF3F3F46),
    inverseSurface: Color(0xFFF4F4F5),
    onInverseSurface: Color(0xFF18181B),
    inversePrimary: Color(0xFF2B5FD9),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF000000),
    surfaceTint: Colors.transparent,
  );

  // ---------------------------------------------------------------------------
  // Tipografi (Poppins, skala MD3; ukuran & tinggi baris dari DESIGN.md)
  // ---------------------------------------------------------------------------

  static TextStyle _style(double size, double lineHeight, FontWeight weight) =>
      TextStyle(
        fontFamily: fontFamily,
        fontSize: size,
        height: lineHeight / size,
        fontWeight: weight,
        letterSpacing: 0,
        // Poppins punya ascender tinggi; "even" menjaga teks tetap di tengah
        // secara vertikal di chip/tombol.
        leadingDistribution: TextLeadingDistribution.even,
      );

  static final TextTheme _textTheme = TextTheme(
    displayLarge: _style(57, 64, FontWeight.w400),
    displayMedium: _style(45, 52, FontWeight.w400),
    displaySmall: _style(36, 44, FontWeight.w400),
    headlineLarge: _style(32, 40, FontWeight.w400),
    headlineMedium: _style(28, 36, FontWeight.w500),
    headlineSmall: _style(24, 32, FontWeight.w400),
    titleLarge: _style(22, 28, FontWeight.w500),
    titleMedium: _style(16, 24, FontWeight.w500),
    titleSmall: _style(14, 20, FontWeight.w500),
    bodyLarge: _style(16, 24, FontWeight.w400),
    bodyMedium: _style(14, 20, FontWeight.w400),
    bodySmall: _style(12, 16, FontWeight.w400),
    labelLarge: _style(14, 20, FontWeight.w500),
    labelMedium: _style(12, 16, FontWeight.w500),
    labelSmall: _style(11, 16, FontWeight.w500),
  );

  // ---------------------------------------------------------------------------
  // ThemeData
  // ---------------------------------------------------------------------------

  static ThemeData _build(ColorScheme scheme) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: fontFamily,
      textTheme: _textTheme,
    );
    final text = base.textTheme;

    return base.copyWith(
      scaffoldBackgroundColor: scheme.surface,
      iconTheme: IconThemeData(
        size: 24,
        weight: 500,
        opticalSize: 24,
        color: scheme.onSurface,
      ),
      extensions: [
        scheme.brightness == Brightness.dark
            ? GallieraColors.dark
            : GallieraColors.light,
      ],
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: text.titleLarge?.copyWith(color: scheme.onSurface),
        iconTheme: IconThemeData(
          size: 24,
          weight: 500,
          opticalSize: 24,
          color: scheme.onSurface,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: AppSizes.navBarHeight,
        elevation: 0,
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        indicatorColor: scheme.secondaryContainer,
        indicatorShape: const StadiumBorder(),
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return text.labelMedium?.copyWith(
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 24,
            weight: selected ? 600 : 500,
            opticalSize: 24,
            color: selected
                ? scheme.onSecondaryContainer
                : scheme.onSurfaceVariant,
          );
        }),
      ),
      searchBarTheme: SearchBarThemeData(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainerLow),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        textStyle: WidgetStatePropertyAll(
          text.bodyLarge?.copyWith(color: scheme.onSurface),
        ),
        hintStyle: WidgetStatePropertyAll(
          text.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        ),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        selectedColor: scheme.secondaryContainer,
        checkmarkColor: scheme.onSecondaryContainer,
        labelStyle: text.labelLarge?.copyWith(color: scheme.onSurface),
        secondaryLabelStyle: text.labelLarge?.copyWith(
          color: scheme.onSecondaryContainer,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        side: BorderSide.none,
        shape: const StadiumBorder(),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.md)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.xl)),
        ),
        titleTextStyle: text.titleLarge?.copyWith(color: scheme.onSurface),
        contentTextStyle: text.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.lg),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.sm)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: text.bodyMedium?.copyWith(
          color: scheme.onInverseSurface,
        ),
        actionTextColor: scheme.inversePrimary,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? scheme.primaryContainer
                : Colors.transparent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? scheme.onPrimaryContainer
                : scheme.onSurface,
          ),
          side: WidgetStatePropertyAll(BorderSide(color: scheme.outline)),
          textStyle: WidgetStatePropertyAll(text.labelLarge),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(AppRadius.lg)),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.surfaceContainerHighest,
        thumbColor: scheme.primary,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant,
        thickness: 1,
        space: 1,
      ),
    );
  }
}

/// Skala spasi (dp).
abstract final class AppSpacing {
  /// Gap grid foto.
  static const grid = 2.0;
  /// Dalam komponen.
  static const xs = 4.0;
  static const sm = 8.0;

  /// Gap grid album.
  static const md = 12.0;

  /// Margin layar.
  static const lg = 16.0;

  /// Antar section.
  static const xl = 24.0;
}

/// Skala radius (dp).
abstract final class AppRadius {
  /// Thumbnail, badge.
  static const xs = 4.0;

  /// Chip, menu.
  static const sm = 8.0;

  /// Kartu, cover album.
  static const md = 12.0;

  /// FAB, sheet.
  static const lg = 16.0;

  /// Nav bar mengambang, dialog.
  static const xl = 28.0;
}

/// Ukuran komponen khusus.
abstract final class AppSizes {
  static const navBarHeight = 68.0;
  static const navBarSideMargin = 20.0;
  static const navBarBottomMargin = 16.0;
}

/// Bayangan — hanya untuk elemen mengambang (halus).
abstract final class AppShadows {
  /// elevation-3 halus: `0 4 16 rgba(0,0,0,.10)`.
  static const elevation3 = [
    BoxShadow(color: Color(0x1A000000), offset: Offset(0, 4), blurRadius: 16),
  ];
}

/// Token warna kustom di luar ColorScheme (elemen di atas media).
@immutable
class GallieraColors extends ThemeExtension<GallieraColors> {
  const GallieraColors({required this.mediaScrim, required this.onMedia});

  /// Badge durasi, latar ikon di atas foto.
  final Color mediaScrim;

  /// Teks/ikon di atas media.
  final Color onMedia;

  static const light = GallieraColors(
    mediaScrim: Color(0x8C000000), // rgba(0,0,0,.55)
    onMedia: Color(0xFFFFFFFF),
  );
  static const dark = light;

  static GallieraColors of(BuildContext context) =>
      Theme.of(context).extension<GallieraColors>() ?? light;

  @override
  GallieraColors copyWith({Color? mediaScrim, Color? onMedia}) =>
      GallieraColors(
        mediaScrim: mediaScrim ?? this.mediaScrim,
        onMedia: onMedia ?? this.onMedia,
      );

  @override
  GallieraColors lerp(ThemeExtension<GallieraColors>? other, double t) {
    if (other is! GallieraColors) return this;
    return GallieraColors(
      mediaScrim: Color.lerp(mediaScrim, other.mediaScrim, t)!,
      onMedia: Color.lerp(onMedia, other.onMedia, t)!,
    );
  }
}
