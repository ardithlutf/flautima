import 'package:flutter/material.dart';

/// Raw colors. Private on purpose: widgets use the roles in [Palette].
class _Raw {
  static const Color ink950 = Color(0xFF0B0F14);
  static const Color ink900 = Color(0xFF111821);
  static const Color ink850 = Color(0xFF17202C);
  static const Color ink800 = Color(0xFF1E2938);
  static const Color ink700 = Color(0xFF223044);
  static const Color ink600 = Color(0xFF2E4059);
  static const Color ink400 = Color(0xFF6A7C92);
  static const Color ink300 = Color(0xFF8495AB);
  static const Color ink200 = Color(0xFF93A3B8);
  static const Color ink50 = Color(0xFFE8EEF5);
  static const Color sky400 = Color(0xFF4CC2FF);
  static const Color sky600 = Color(0xFF2B8FD6);
  static const Color sky950 = Color(0xFF04202F);
  static const Color green400 = Color(0xFF3DDC97);
  static const Color amber400 = Color(0xFFFFB454);
  static const Color red400 = Color(0xFFFF6B6B);
  static const Color red950 = Color(0xFF2A0808);
  static const Color violet400 = Color(0xFFB18CFF);
  static const Color violet950 = Color(0xFF1A1030);
}

/// Color roles. Text roles reach 4.5:1 on every surface and [controlBorder]
/// 3:1 (WCAG 2.2 AA); `test/design_tokens_test.dart` checks both.
class Palette {
  // Surfaces, from the window background up.
  static const Color bg = _Raw.ink950;
  static const Color surface = _Raw.ink900;
  static const Color surfaceHigh = _Raw.ink850;
  static const Color surfaceHigher = _Raw.ink800;

  /// Decorative separators and card edges.
  static const Color border = _Raw.ink700;
  static const Color borderStrong = _Raw.ink600;

  /// Edges that show where a control is.
  static const Color controlBorder = _Raw.ink400;

  static const Color accent = _Raw.sky400;
  static const Color accentDeep = _Raw.sky600;
  static const Color onAccent = _Raw.sky950;

  static const Color text = _Raw.ink50;
  static const Color textSecondary = _Raw.ink200;
  static const Color textMuted = _Raw.ink300;

  static const Color success = _Raw.green400;
  static const Color warning = _Raw.amber400;
  static const Color danger = _Raw.red400;
  static const Color onDanger = _Raw.red950;
  static const Color purple = _Raw.violet400;
  static const Color onPurple = _Raw.violet950;

  static const Color focusRing = accent;
  static const Color none = Colors.transparent;
  static const Color hover = Color(0x0AFFFFFF);
  static const Color scrim = Color(0x8C000000);

  static const String monoFamily = 'Menlo';
}

/// Font sizes.
class AppText {
  static const double caption = 11;
  static const double small = 12;
  static const double body = 13;
  static const double strong = 14;
  static const double title = 16;
  static const double heading = 20;
  static const double display = 24;
}

/// Corner radii.
class AppRadius {
  static const double xs = 4;
  static const double sm = 6;
  static const double md = 8;
  static const double lg = 12;
  static const double xl = 16;
  static const double full = 999;
}

/// Spacing, in steps of 4.
class AppSpace {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

class AppMotion {
  /// Zero when the Mac is set to reduce motion.
  static Duration quick(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 180);
}
