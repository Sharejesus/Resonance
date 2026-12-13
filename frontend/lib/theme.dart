import 'package:material_ui/material_ui.dart';

/// Resonance's look: a near-black streaming-app layout with bold type, pill buttons and
/// the Resonance violet as the only accent.
abstract final class AppColors {
  static const background = Color(0xFF121212);
  static const sidebar = Color(0xFF000000);
  static const surface = Color(0xFF181818);
  static const surfaceHigh = Color(0xFF242424);
  static const surfaceHighest = Color(0xFF2E2E2E);
  static const text = Color(0xFFFFFFFF);
  static const subtle = Color(0xFFB3B3B3);
  static const faint = Color(0xFF6A6A6A);
  static const accent = Color(0xFFA47BFF);
  static const accentDeep = Color(0xFF7C4DFF);

  /// A stable, pleasant colour for a name: used for page headers and genre tiles.
  static Color forName(String name, {double saturation = 0.55, double lightness = 0.42}) {
    var hash = 0;
    for (final unit in name.toLowerCase().codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return HSLColor.fromAHSL(1, (hash % 360).toDouble(), saturation, lightness).toColor();
  }
}

ThemeData buildTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.dark,
    primary: AppColors.accent,
    onPrimary: Colors.black,
    primaryContainer: Color(0xFF3B2A66),
    onPrimaryContainer: Color(0xFFE9DDFF),
    secondary: AppColors.text,
    onSecondary: Colors.black,
    secondaryContainer: AppColors.surfaceHighest,
    onSecondaryContainer: AppColors.text,
    tertiary: Color(0xFF64D2C0),
    onTertiary: Colors.black,
    error: Color(0xFFFF6B7A),
    onError: Colors.black,
    errorContainer: Color(0xFF5C1A24),
    onErrorContainer: Color(0xFFFFDADF),
    surface: AppColors.background,
    onSurface: AppColors.text,
    onSurfaceVariant: AppColors.subtle,
    surfaceContainerLowest: AppColors.sidebar,
    surfaceContainerLow: AppColors.surface,
    surfaceContainer: AppColors.surface,
    surfaceContainerHigh: AppColors.surfaceHigh,
    surfaceContainerHighest: AppColors.surfaceHighest,
    outline: AppColors.faint,
    outlineVariant: Color(0xFF3A3A3A),
    inverseSurface: AppColors.text,
    onInverseSurface: Colors.black,
    inversePrimary: AppColors.accentDeep,
    shadow: Colors.black,
    scrim: Colors.black,
  );

  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: Brightness.dark);
  final text = base.textTheme.apply(bodyColor: AppColors.text, displayColor: AppColors.text);
  TextStyle? bold(TextStyle? s, FontWeight w, [double spacing = -0.3]) =>
      s?.copyWith(fontWeight: w, letterSpacing: spacing);

  const pill = StadiumBorder();
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.background,
    canvasColor: AppColors.background,
    visualDensity: VisualDensity.standard,
    textTheme: text.copyWith(
      displaySmall: bold(text.displaySmall, FontWeight.w900, -1),
      headlineLarge: bold(text.headlineLarge, FontWeight.w900, -1),
      headlineMedium: bold(text.headlineMedium, FontWeight.w800, -0.8),
      headlineSmall: bold(text.headlineSmall, FontWeight.w800, -0.5),
      titleLarge: bold(text.titleLarge, FontWeight.w800),
      titleMedium: bold(text.titleMedium, FontWeight.w700, -0.1),
      titleSmall: bold(text.titleSmall, FontWeight.w600, 0),
      bodySmall: text.bodySmall?.copyWith(color: AppColors.subtle),
      labelSmall: text.labelSmall?.copyWith(color: AppColors.subtle),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    cardTheme: const CardThemeData(
      color: AppColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8))),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: pill,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: pill,
        foregroundColor: AppColors.text,
        side: const BorderSide(color: AppColors.faint),
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: AppColors.text,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: AppColors.subtle)),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: AppColors.surfaceHigh,
      selectedColor: AppColors.accent,
      secondarySelectedColor: AppColors.accent,
      checkmarkColor: Colors.black,
      side: BorderSide.none,
      shape: pill,
      labelStyle: const TextStyle(color: AppColors.text, fontWeight: FontWeight.w600),
      secondaryLabelStyle: const TextStyle(color: Colors.black, fontWeight: FontWeight.w600),
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: AppColors.subtle,
      subtitleTextStyle: TextStyle(color: AppColors.subtle, fontSize: 13),
      contentPadding: EdgeInsets.symmetric(horizontal: 16),
    ),
    sliderTheme: const SliderThemeData(
      trackHeight: 4,
      activeTrackColor: AppColors.text,
      inactiveTrackColor: Color(0x4DFFFFFF),
      thumbColor: AppColors.text,
      overlayShape: RoundSliderOverlayShape(overlayRadius: 12),
      thumbShape: RoundSliderThumbShape(enabledThumbRadius: 6),
      trackShape: RoundedRectSliderTrackShape(),
      showValueIndicator: ShowValueIndicator.onDrag,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.text,
      linearTrackColor: Color(0x33FFFFFF),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xF2000000),
      surfaceTintColor: Colors.transparent,
      indicatorColor: Colors.transparent,
      height: 64,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: states.contains(WidgetState.selected) ? AppColors.text : AppColors.subtle,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) =>
            IconThemeData(size: 26, color: states.contains(WidgetState.selected) ? AppColors.text : AppColors.subtle),
      ),
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: AppColors.text,
      unselectedLabelColor: AppColors.subtle,
      indicatorColor: AppColors.accent,
      dividerColor: Colors.transparent,
      labelStyle: TextStyle(fontWeight: FontWeight.w700),
    ),
    searchBarTheme: SearchBarThemeData(
      backgroundColor: const WidgetStatePropertyAll(AppColors.surfaceHigh),
      elevation: const WidgetStatePropertyAll(0),
      shape: const WidgetStatePropertyAll(StadiumBorder()),
      hintStyle: WidgetStatePropertyAll(TextStyle(color: AppColors.subtle.withValues(alpha: 0.9))),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: AppColors.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: AppColors.faint,
    ),
    dialogTheme: const DialogThemeData(backgroundColor: AppColors.surfaceHigh, surfaceTintColor: Colors.transparent),
    popupMenuTheme: const PopupMenuThemeData(color: AppColors.surfaceHighest, surfaceTintColor: Colors.transparent),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.text,
      contentTextStyle: TextStyle(color: Colors.black, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8))),
    ),
    dividerTheme: const DividerThemeData(color: Color(0xFF2A2A2A), space: 1),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? Colors.black : AppColors.subtle,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? AppColors.accent : AppColors.surfaceHighest,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    tooltipTheme: const TooltipThemeData(
      decoration: BoxDecoration(color: AppColors.surfaceHighest, borderRadius: BorderRadius.all(Radius.circular(4))),
      textStyle: TextStyle(color: AppColors.text, fontSize: 12),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.macOS: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: FadeForwardsPageTransitionsBuilder(),
      },
    ),
  );
}
