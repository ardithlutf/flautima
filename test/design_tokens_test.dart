import 'dart:io';

import 'package:flautima/ui/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return ((x > y ? x : y) + 0.05) / ((x > y ? y : x) + 0.05);
}

void main() {
  const surfaces = {
    'bg': Palette.bg,
    'surface': Palette.surface,
    'surfaceHigh': Palette.surfaceHigh,
    'surfaceHigher': Palette.surfaceHigher,
  };

  test('text is readable on every surface (WCAG 1.4.3)', () {
    const roles = {
      'text': Palette.text,
      'textSecondary': Palette.textSecondary,
      'textMuted': Palette.textMuted,
      'accent': Palette.accent,
      'success': Palette.success,
      'warning': Palette.warning,
      'danger': Palette.danger,
      'purple': Palette.purple,
    };
    for (final role in roles.entries) {
      for (final surface in surfaces.entries) {
        expect(_contrast(role.value, surface.value), greaterThanOrEqualTo(4.5),
            reason: '${role.key} on ${surface.key}');
      }
    }
    expect(_contrast(Palette.onAccent, Palette.accent), greaterThanOrEqualTo(4.5));
    expect(_contrast(Palette.onDanger, Palette.danger), greaterThanOrEqualTo(4.5));
  });

  test('control edges and focus rings are visible (WCAG 1.4.11)', () {
    for (final surface in surfaces.entries) {
      for (final color in [Palette.controlBorder, Palette.focusRing]) {
        expect(_contrast(color, surface.value), greaterThanOrEqualTo(3), reason: surface.key);
      }
    }
  });

  test('widgets use tokens, not raw values', () {
    final raw = RegExp(r'Color\(0x|Color\.from|\bColors\.|fontSize: *[\d.]+|[rR]adius\.circular\([\d.]+\)');
    final found = <String>[];
    for (final file in Directory('lib/ui').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') || file.path.endsWith('ui/tokens.dart')) continue;
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (raw.hasMatch(lines[i])) found.add('${file.path}:${i + 1}: ${lines[i].trim()}');
      }
    }
    expect(found, isEmpty);
  });
}
