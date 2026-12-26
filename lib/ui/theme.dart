import 'package:flutter/material.dart';

class Palette {
  static const Color bg = Color(0xFF0B0F14);
  static const Color surface = Color(0xFF111821);
  static const Color surfaceHigh = Color(0xFF17202C);
  static const Color surfaceHigher = Color(0xFF1E2938);
  static const Color border = Color(0xFF223044);
  static const Color borderStrong = Color(0xFF2E4059);
  static const Color accent = Color(0xFF4CC2FF);
  static const Color accentDeep = Color(0xFF2B8FD6);
  static const Color text = Color(0xFFE8EEF5);
  static const Color textSecondary = Color(0xFF93A3B8);
  static const Color textMuted = Color(0xFF5F7085);
  static const Color success = Color(0xFF3DDC97);
  static const Color warning = Color(0xFFFFB454);
  static const Color danger = Color(0xFFFF6B6B);
  static const Color purple = Color(0xFFB18CFF);
  static const String monoFamily = 'Menlo';
}

ThemeData buildFlautimaTheme() {
  const scheme = ColorScheme.dark(
    primary: Palette.accent,
    onPrimary: Color(0xFF04202F),
    secondary: Palette.purple,
    onSecondary: Color(0xFF1A1030),
    surface: Palette.surface,
    onSurface: Palette.text,
    error: Palette.danger,
    onError: Colors.white,
    outline: Palette.border,
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: Palette.bg,
    hoverColor: Colors.white.withValues(alpha: 0.04),
    splashFactory: NoSplash.splashFactory,
  );
  final textTheme = base.textTheme.apply(bodyColor: Palette.text, displayColor: Palette.text).copyWith(
        titleLarge: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: Palette.text, letterSpacing: -0.2),
        titleMedium: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: Palette.text),
        titleSmall: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Palette.text),
        bodyLarge: const TextStyle(fontSize: 14, color: Palette.text, height: 1.45),
        bodyMedium: const TextStyle(fontSize: 13, color: Palette.text, height: 1.4),
        bodySmall: const TextStyle(fontSize: 12, color: Palette.textSecondary, height: 1.4),
        labelLarge: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Palette.text),
        labelMedium: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Palette.textSecondary, letterSpacing: 0.3),
      );

  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(9),
        borderSide: BorderSide(color: color, width: width),
      );

  return base.copyWith(
    textTheme: textTheme,
    dividerTheme: const DividerThemeData(color: Palette.border, thickness: 1, space: 1),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: Palette.surfaceHigher,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Palette.border),
      ),
      textStyle: const TextStyle(fontSize: 12, color: Palette.text),
      waitDuration: const Duration(milliseconds: 350),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Palette.accent,
        foregroundColor: const Color(0xFF04202F),
        disabledBackgroundColor: Palette.surfaceHigher,
        disabledForegroundColor: Palette.textMuted,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        elevation: 0,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Palette.text,
        backgroundColor: Palette.surfaceHigh,
        disabledForegroundColor: Palette.textMuted,
        side: const BorderSide(color: Palette.borderStrong),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Palette.accent,
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Palette.bg,
      isDense: true,
      hintStyle: const TextStyle(color: Palette.textMuted, fontSize: 13),
      labelStyle: const TextStyle(color: Palette.textSecondary, fontSize: 12),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      enabledBorder: border(Palette.border),
      focusedBorder: border(Palette.accent, 1.4),
      border: border(Palette.border),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? Palette.bg : Palette.textSecondary,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? Palette.accent : Palette.surfaceHigher,
      ),
      trackOutlineColor: WidgetStateProperty.all(Palette.borderStrong),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(Palette.borderStrong),
      thickness: WidgetStateProperty.all(6),
      radius: const Radius.circular(4),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Palette.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Palette.border),
      ),
      textStyle: const TextStyle(fontSize: 13, color: Palette.text),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Palette.accent),
  );
}
