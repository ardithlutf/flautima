import 'package:flutter/material.dart';

import 'tokens.dart';

export 'tokens.dart';

/// A 2 px ring around the focused control, else [idle].
WidgetStateProperty<BorderSide?> _focusSide([BorderSide? idle]) => WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(color: Palette.text, width: 2, strokeAlign: BorderSide.strokeAlignOutside)
          : idle,
    );

/// Filled button for actions that delete or publish.
final ButtonStyle dangerButtonStyle = FilledButton.styleFrom(
  backgroundColor: Palette.danger,
  foregroundColor: Palette.onDanger,
);

ThemeData buildFlautimaTheme() {
  const scheme = ColorScheme.dark(
    primary: Palette.accent,
    onPrimary: Palette.onAccent,
    secondary: Palette.purple,
    onSecondary: Palette.onPurple,
    surface: Palette.surface,
    onSurface: Palette.text,
    onSurfaceVariant: Palette.textSecondary,
    error: Palette.danger,
    onError: Palette.onDanger,
    outline: Palette.controlBorder,
    outlineVariant: Palette.border,
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: Palette.bg,
    hoverColor: Palette.hover,
    splashFactory: NoSplash.splashFactory,
  );
  final textTheme = base.textTheme.apply(bodyColor: Palette.text, displayColor: Palette.text).copyWith(
        displaySmall: const TextStyle(
            fontSize: AppText.display, fontWeight: FontWeight.w800, color: Palette.text, letterSpacing: -0.3),
        titleLarge: const TextStyle(
            fontSize: AppText.heading, fontWeight: FontWeight.w700, color: Palette.text, letterSpacing: -0.2),
        titleMedium: const TextStyle(fontSize: AppText.title, fontWeight: FontWeight.w600, color: Palette.text),
        titleSmall: const TextStyle(fontSize: AppText.strong, fontWeight: FontWeight.w700, color: Palette.text),
        bodyLarge: const TextStyle(fontSize: AppText.strong, color: Palette.text, height: 1.45),
        bodyMedium: const TextStyle(fontSize: AppText.body, color: Palette.text, height: 1.4),
        bodySmall: const TextStyle(fontSize: AppText.small, color: Palette.textSecondary, height: 1.4),
        labelLarge: const TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w600, color: Palette.text),
        labelMedium: const TextStyle(
            fontSize: AppText.small, fontWeight: FontWeight.w600, color: Palette.textSecondary, letterSpacing: 0.3),
      );

  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: color, width: width),
      );
  final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md));
  const buttonPadding = EdgeInsets.symmetric(horizontal: 14, vertical: AppSpace.md);

  return base.copyWith(
    textTheme: textTheme,
    dividerTheme: const DividerThemeData(color: Palette.border, thickness: 1, space: 1),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: Palette.surfaceHigher,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: Palette.border),
      ),
      textStyle: const TextStyle(fontSize: AppText.small, color: Palette.text),
      waitDuration: const Duration(milliseconds: 350),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Palette.accent,
        foregroundColor: Palette.onAccent,
        disabledBackgroundColor: Palette.surfaceHigher,
        disabledForegroundColor: Palette.textMuted,
        padding: buttonPadding,
        textStyle: const TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w700),
        shape: buttonShape,
        elevation: 0,
      ).copyWith(side: _focusSide()),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Palette.text,
        backgroundColor: Palette.surfaceHigh,
        disabledForegroundColor: Palette.textMuted,
        padding: buttonPadding,
        textStyle: const TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w600),
        shape: buttonShape,
      ).copyWith(side: _focusSide(const BorderSide(color: Palette.borderStrong))),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Palette.accent,
        textStyle: const TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w600),
        shape: buttonShape,
      ).copyWith(side: _focusSide()),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: Palette.textSecondary, shape: buttonShape)
          .copyWith(side: _focusSide()),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Palette.bg,
      isDense: true,
      hintStyle: const TextStyle(color: Palette.textMuted, fontSize: AppText.body),
      labelStyle: const TextStyle(color: Palette.textSecondary, fontSize: AppText.small),
      helperStyle: const TextStyle(color: Palette.textMuted, fontSize: AppText.small),
      errorStyle: const TextStyle(color: Palette.danger, fontSize: AppText.small),
      errorMaxLines: 3,
      contentPadding: const EdgeInsets.all(AppSpace.md),
      enabledBorder: border(Palette.controlBorder),
      focusedBorder: border(Palette.accent, 2),
      errorBorder: border(Palette.danger),
      focusedErrorBorder: border(Palette.danger, 2),
      border: border(Palette.controlBorder),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: Palette.surfaceHigher,
      contentTextStyle: const TextStyle(fontSize: AppText.body, color: Palette.text),
      actionTextColor: Palette.accent,
      width: 480,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: const BorderSide(color: Palette.borderStrong),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? Palette.bg : Palette.textSecondary,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? Palette.accent : Palette.surfaceHigher,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused) ? Palette.text : Palette.controlBorder,
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(Palette.borderStrong),
      thickness: WidgetStateProperty.all(6),
      radius: const Radius.circular(AppRadius.xs),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: Palette.surfaceHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: const BorderSide(color: Palette.border),
      ),
      textStyle: const TextStyle(fontSize: AppText.body, color: Palette.text),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Palette.accent),
  );
}
