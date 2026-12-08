import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Bilibili TV (云视听小电视) inspired living-room dark palette.
/// Neutral charcoal-ink surfaces let colorful video artwork pop, paired with
/// signature Bilibili pink (#FB7299), crisp sky cyan (#00AEEC), and an
/// unmistakable bright-white D-pad focus ring.
abstract final class TvColors {
  static const Color canvas = Color(0xFF121318);
  static const Color rail = Color(0xFF181A22);
  static const Color surface = Color(0xFF1F222C);
  static const Color surfaceElevated = Color(0xFF282C38);
  static const Color surfaceSelected = Color(0xFF36222D);
  static const Color border = Color(0xFF333848);
  static const Color borderSubtle = Color(0xFF242834);

  /// Bilibili signature pink for primary actions, active tabs & playback progress.
  static const Color primary = Color(0xFFFB7299);
  static const Color primaryDark = Color(0xFFE55B84);
  static const Color primarySoft = Color(0x33FB7299);

  /// Crisp sky cyan secondary signal (danmaku, cached badges, info tags).
  static const Color cyan = Color(0xFF00AEEC);

  /// Classic TV pure-white focus frame for maximum 10-foot visibility.
  static const Color focus = Color(0xFFFFFFFF);
  static const Color accent = Color(0xFFFFB027);
  static const Color danger = Color(0xFFF25D64);
  static const Color dangerDark = Color(0xFFC43D44);

  static const Color textPrimary = Color(0xFFF4F5F7);
  static const Color textSecondary = Color(0xFFA2A8B8);
  static const Color textMuted = Color(0xFF6E7485);
  static const Color overlayScrim = Color(0xCC090A0E);
}

/// Global D-pad remote shortcut bindings for Android TV.
final Map<ShortcutActivator, Intent> tvGlobalShortcuts =
    <ShortcutActivator, Intent>{
      const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
      const SingleActivator(LogicalKeyboardKey.gameButtonA):
          const ActivateIntent(),
      const SingleActivator(LogicalKeyboardKey.enter): const ActivateIntent(),
      const SingleActivator(LogicalKeyboardKey.numpadEnter):
          const ActivateIntent(),
    };

ThemeData buildTvTheme() {
  const colorScheme = ColorScheme.dark(
    primary: TvColors.primary,
    onPrimary: Colors.white,
    secondary: TvColors.cyan,
    onSecondary: Colors.white,
    error: TvColors.danger,
    onError: Colors.white,
    surface: TvColors.surface,
    onSurface: TvColors.textPrimary,
    outline: TvColors.border,
  );

  return ThemeData(
    useMaterial3: false,
    brightness: Brightness.dark,
    fontFamily: 'MiSans',
    colorScheme: colorScheme,
    scaffoldBackgroundColor: TvColors.canvas,
    canvasColor: TvColors.canvas,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
    textTheme: const TextTheme(
      displaySmall: TextStyle(
        fontSize: 32,
        height: 1.2,
        color: TvColors.textPrimary,
      ),
      headlineMedium: TextStyle(
        fontSize: 24,
        height: 1.25,
        color: TvColors.textPrimary,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        height: 1.28,
        color: TvColors.textPrimary,
      ),
      titleMedium: TextStyle(
        fontSize: 17,
        height: 1.3,
        color: TvColors.textPrimary,
      ),
      bodyLarge: TextStyle(
        fontSize: 15,
        height: 1.45,
        color: TvColors.textPrimary,
      ),
      bodyMedium: TextStyle(
        fontSize: 14,
        height: 1.45,
        color: TvColors.textSecondary,
      ),
      labelLarge: TextStyle(
        fontSize: 14,
        height: 1.2,
        color: TvColors.textPrimary,
      ),
      labelMedium: TextStyle(
        fontSize: 13,
        height: 1.2,
        color: TvColors.textSecondary,
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: TvColors.borderSubtle,
      thickness: 1,
      space: 1,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: TvColors.primary,
      linearTrackColor: TvColors.surfaceElevated,
      circularTrackColor: TvColors.surfaceElevated,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: TvColors.rail,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: TvColors.border),
      ),
    ),
  );
}
