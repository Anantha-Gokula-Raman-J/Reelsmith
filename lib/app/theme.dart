import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../ui/tokens.dart';

/// Brand identity. The UI itself follows the Astryx *Neutral* design system
/// (`lib/ui/tokens.dart`): monochrome accent, quiet surfaces. The ember
/// gradient is reserved for the app mark.
class Brand {
  static const name = 'Reelsmith';
  static const tagline = 'Compress, convert, trim, play & capture — without losing quality';
  static const ember = Color(0xFFFF6A3D);
  static const magenta = Color(0xFFE5337A);
  static const gradient = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [ember, magenta]);
}

/// System font chain from Astryx Neutral (Figtree is not bundled: the app
/// only ships MIT / Apache / BSD assets): Segoe UI on Windows, Roboto on Android.
const _fontFallback = ['Segoe UI', 'Roboto', 'Helvetica', 'Arial'];

/// Pinned per platform so every widget (including icon buttons' labels)
/// resolves the same face.
final String? _fontFamily = Platform.isWindows ? 'Segoe UI' : (Platform.isAndroid ? 'Roboto' : null);
const monoFont = TextStyle(fontFamily: 'Cascadia Mono', fontFamilyFallback: ['Consolas', 'monospace'], fontSize: 12, height: 1.45);

/// Builds the Material theme from Astryx tokens. [touch] selects the touch
/// type scale (base 16 px, ratio 1.1736) used at phone widths; desktop uses
/// base 14 px, ratio 1.2.
ThemeData buildTheme(Brightness brightness, {bool touch = false}) {
  final k = brightness == Brightness.dark ? AppTokens.darkTokens : AppTokens.light;
  final base = touch ? 16.0 : 14.0;
  final ratio = touch ? 1.1736 : 1.2;
  double step(int n) => (base * math.pow(ratio, n)).roundToDouble();

  final scheme = ColorScheme(
    brightness: brightness,
    primary: k.accent,
    onPrimary: k.onAccent,
    primaryContainer: k.accentMuted,
    onPrimaryContainer: k.textPrimary,
    secondary: k.textSecondary,
    onSecondary: k.surface,
    secondaryContainer: k.accentMuted,
    onSecondaryContainer: k.textPrimary,
    tertiary: k.info,
    onTertiary: k.onStatus,
    tertiaryContainer: k.infoMuted,
    onTertiaryContainer: k.textInfo,
    error: k.error,
    onError: k.onStatus,
    errorContainer: k.errorMuted,
    onErrorContainer: k.textError,
    surface: k.surface,
    onSurface: k.textPrimary,
    onSurfaceVariant: k.textSecondary,
    surfaceContainerLowest: k.card,
    surfaceContainerLow: k.muted,
    surfaceContainer: k.card,
    surfaceContainerHigh: k.dark ? Neutral.n20 : Neutral.n95,
    surfaceContainerHighest: k.dark ? Neutral.n25 : Neutral.n90,
    outline: k.borderEmphasized,
    outlineVariant: k.dark ? Neutral.n25 : Neutral.n90,
    shadow: Colors.black,
    scrim: k.overlay,
    inverseSurface: k.inverted,
    onInverseSurface: k.dark ? Neutral.n5 : Neutral.n100,
    inversePrimary: k.dark ? Neutral.n10 : Neutral.n95,
    surfaceTint: Colors.transparent,
  );

  TextStyle ts(double size, FontWeight w, {double height = 1.4, double spacing = 0, Color? color}) => TextStyle(
    fontFamily: _fontFamily,
    fontSize: size,
    fontWeight: w,
    height: height,
    letterSpacing: spacing,
    color: color ?? k.textPrimary,
    fontFamilyFallback: _fontFallback,
  );
  final textTheme = TextTheme(
    displaySmall: ts(step(5), FontWeight.w700, height: 1.15, spacing: -0.6),
    headlineLarge: ts(step(5), FontWeight.w700, height: 1.15, spacing: -0.6),
    headlineMedium: ts(step(4), FontWeight.w700, height: 1.2, spacing: -0.4),
    headlineSmall: ts(step(3), FontWeight.w700, height: 1.2, spacing: -0.3),
    titleLarge: ts(step(2), FontWeight.w600, height: 1.25, spacing: -0.2),
    titleMedium: ts(step(1), FontWeight.w600, height: 1.3),
    titleSmall: ts(base, FontWeight.w600, height: 1.35),
    bodyLarge: ts(base + 1, FontWeight.w400, height: 1.5),
    bodyMedium: ts(base, FontWeight.w400, height: 1.45),
    bodySmall: ts(step(-1), FontWeight.w400, height: 1.4, color: k.textSecondary),
    labelLarge: ts(base, FontWeight.w600, height: 1.2),
    labelMedium: ts(step(-1), FontWeight.w500, height: 1.2),
    labelSmall: ts(step(-1) - 1, FontWeight.w600, height: 1.2, spacing: 0.2),
  );

  final controlH = touch ? ControlSize.lg : ControlSize.md;
  final hoverOverlay = WidgetStateProperty.resolveWith<Color?>((s) {
    if (s.contains(WidgetState.pressed)) return k.overlayPressed;
    if (s.contains(WidgetState.hovered) || s.contains(WidgetState.focused)) return k.overlayHover;
    return null;
  });
  const elementShape = RoundedRectangleBorder(borderRadius: Radii.elementAll);
  final focusSide = BorderSide(color: k.focusRing, width: 2);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    textTheme: textTheme,
    fontFamily: _fontFamily,
    fontFamilyFallback: _fontFallback,
    scaffoldBackgroundColor: k.body,
    canvasColor: k.surface,
    cardColor: k.card,
    dividerColor: k.border,
    hoverColor: k.overlayHover,
    highlightColor: k.overlayPressed,
    splashColor: k.overlayPressed,
    focusColor: k.overlayHover,
    splashFactory: InkRipple.splashFactory,
    disabledColor: k.textDisabled,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: touch ? MaterialTapTargetSize.padded : MaterialTapTargetSize.shrinkWrap,
    extensions: [k],
    iconTheme: IconThemeData(color: k.textSecondary, size: 20),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: k.card,
      shape: RoundedRectangleBorder(
        borderRadius: Radii.containerAll,
        side: BorderSide(color: k.border),
      ),
    ),
    dividerTheme: DividerThemeData(color: k.border, space: 1, thickness: 1),
    listTileTheme: ListTileThemeData(
      shape: const RoundedRectangleBorder(borderRadius: Radii.elementAll),
      iconColor: k.textSecondary,
      selectedColor: k.textPrimary,
      selectedTileColor: k.overlayHover,
      titleTextStyle: textTheme.bodyMedium,
      subtitleTextStyle: textTheme.bodySmall,
      contentPadding: const EdgeInsets.symmetric(horizontal: Space.s3),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: k.dark ? Neutral.n10 : Neutral.n100,
      hoverColor: k.overlayHover,
      contentPadding: EdgeInsets.symmetric(horizontal: Space.s3, vertical: touch ? 13 : 10),
      hintStyle: textTheme.bodyMedium?.copyWith(color: k.textDisabled),
      labelStyle: textTheme.bodyMedium?.copyWith(color: k.textSecondary),
      border: OutlineInputBorder(
        borderRadius: Radii.elementAll,
        borderSide: BorderSide(color: k.borderEmphasized),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: Radii.elementAll,
        borderSide: BorderSide(color: k.borderEmphasized),
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: Radii.elementAll,
        borderSide: BorderSide(color: k.border),
      ),
      focusedBorder: OutlineInputBorder(borderRadius: Radii.elementAll, borderSide: focusSide),
      errorBorder: OutlineInputBorder(
        borderRadius: Radii.elementAll,
        borderSide: BorderSide(color: k.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: Radii.elementAll,
        borderSide: BorderSide(color: k.error, width: 2),
      ),
    ),
    dropdownMenuTheme: DropdownMenuThemeData(
      menuStyle: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(k.surface),
        shape: const WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: Radii.containerAll)),
        elevation: const WidgetStatePropertyAll(6),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(k.surface),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: Radii.containerAll,
            side: BorderSide(color: k.border),
          ),
        ),
        elevation: const WidgetStatePropertyAll(6),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(Space.s1)),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: k.surface,
      elevation: 6,
      shadowColor: Colors.black.withValues(alpha: .3),
      shape: RoundedRectangleBorder(
        borderRadius: Radii.containerAll,
        side: BorderSide(color: k.border),
      ),
      textStyle: textTheme.bodyMedium,
      labelTextStyle: WidgetStatePropertyAll(textTheme.bodyMedium),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style:
          FilledButton.styleFrom(
            backgroundColor: k.accent,
            foregroundColor: k.onAccent,
            disabledBackgroundColor: k.accentMuted.withValues(alpha: .6),
            disabledForegroundColor: k.textDisabled,
            minimumSize: Size(0, controlH),
            padding: const EdgeInsets.symmetric(horizontal: Space.s4),
            shape: elementShape,
            textStyle: textTheme.labelLarge,
            elevation: 0,
          ).copyWith(
            overlayColor: WidgetStateProperty.resolveWith(
              (s) => s.contains(WidgetState.pressed)
                  ? k.onAccent.withValues(alpha: .16)
                  : (s.contains(WidgetState.hovered) ? k.onAccent.withValues(alpha: .10) : null),
            ),
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: k.textPrimary,
        backgroundColor: k.dark ? Colors.transparent : Neutral.n100,
        minimumSize: Size(0, controlH),
        padding: const EdgeInsets.symmetric(horizontal: Space.s4),
        shape: elementShape,
        side: BorderSide(color: k.borderEmphasized),
        textStyle: textTheme.labelLarge,
      ).copyWith(overlayColor: hoverOverlay),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: k.textPrimary,
        minimumSize: Size(0, controlH),
        padding: const EdgeInsets.symmetric(horizontal: Space.s3),
        shape: elementShape,
        textStyle: textTheme.labelLarge,
      ).copyWith(overlayColor: hoverOverlay),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: k.textSecondary,
        shape: elementShape,
        minimumSize: Size(controlH, controlH),
      ).copyWith(overlayColor: hoverOverlay),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: k.muted,
        foregroundColor: k.textSecondary,
        selectedBackgroundColor: k.dark ? Neutral.n30 : Neutral.n100,
        selectedForegroundColor: k.textPrimary,
        side: BorderSide(color: k.border),
        shape: elementShape,
        visualDensity: VisualDensity.compact,
        textStyle: textTheme.labelMedium,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: k.muted,
      selectedColor: k.accent,
      secondarySelectedColor: k.accent,
      checkmarkColor: k.onAccent,
      labelStyle: textTheme.labelMedium,
      secondaryLabelStyle: textTheme.labelMedium?.copyWith(color: k.onAccent),
      side: BorderSide(color: k.border),
      shape: const RoundedRectangleBorder(borderRadius: Radii.pill),
      padding: const EdgeInsets.symmetric(horizontal: Space.s2),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: const RoundedRectangleBorder(borderRadius: Radii.innerAll),
      side: BorderSide(color: k.borderEmphasized, width: 1.5),
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? k.accent : null),
      checkColor: WidgetStatePropertyAll(k.onAccent),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? k.onAccent : k.textSecondary),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? k.accent : k.muted),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? k.accent : k.borderEmphasized),
    ),
    radioTheme: RadioThemeData(fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? k.accent : k.borderEmphasized)),
    sliderTheme: SliderThemeData(
      activeTrackColor: k.accent,
      inactiveTrackColor: k.accentMuted,
      thumbColor: k.accent,
      overlayColor: k.overlayHover,
      trackHeight: 4,
      showValueIndicator: ShowValueIndicator.onDrag,
      valueIndicatorColor: k.inverted,
      valueIndicatorTextStyle: textTheme.labelMedium?.copyWith(color: scheme.onInverseSurface),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: k.accent,
      linearTrackColor: k.accentMuted.withValues(alpha: k.dark ? 1 : .7),
      circularTrackColor: Colors.transparent,
      borderRadius: Radii.pill,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: Colors.transparent,
      indicatorColor: k.overlayPressed,
      indicatorShape: elementShape,
      selectedIconTheme: IconThemeData(color: k.textPrimary),
      unselectedIconTheme: IconThemeData(color: k.textSecondary),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: k.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: k.accentMuted.withValues(alpha: k.dark ? 1 : .7),
      indicatorShape: const RoundedRectangleBorder(borderRadius: Radii.pill),
      elevation: 0,
      height: 68,
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? k.textPrimary : k.textSecondary, size: 22)),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => textTheme.labelMedium!.copyWith(
          color: s.contains(WidgetState.selected) ? k.textPrimary : k.textSecondary,
          fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500,
        ),
      ),
    ),
    badgeTheme: BadgeThemeData(backgroundColor: k.accent, textColor: k.onAccent, textStyle: textTheme.labelSmall),
    tooltipTheme: TooltipThemeData(
      waitDuration: Motion.hoverDelay,
      decoration: BoxDecoration(color: k.inverted, borderRadius: Radii.innerAll),
      textStyle: textTheme.labelMedium?.copyWith(color: scheme.onInverseSurface),
      padding: const EdgeInsets.symmetric(horizontal: Space.s2, vertical: 6),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      width: touch ? null : 460,
      backgroundColor: k.inverted,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: scheme.onInverseSurface),
      actionTextColor: scheme.onInverseSurface,
      shape: const RoundedRectangleBorder(borderRadius: Radii.containerAll),
      elevation: 6,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: k.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: Radii.pageAll),
      titleTextStyle: textTheme.titleLarge,
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: k.textSecondary),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: k.surface,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: k.surface,
      showDragHandle: true,
      dragHandleColor: k.borderEmphasized,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Radii.page))),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: k.surface,
      foregroundColor: k.textPrimary,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: textTheme.titleMedium,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: k.textPrimary,
      unselectedLabelColor: k.textSecondary,
      labelStyle: textTheme.labelLarge,
      unselectedLabelStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w500),
      indicatorColor: k.accent,
      dividerColor: k.border,
      overlayColor: hoverOverlay,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(k.textSecondary.withValues(alpha: .35)),
      radius: const Radius.circular(Radii.full),
      thickness: const WidgetStatePropertyAll(6),
    ),
  );
}
