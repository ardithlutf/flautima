import 'dart:math';

/// Generates a RFC-4122 v4 style identifier without external dependencies.
String newId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20, 32)}';
}

String isoNow() => DateTime.now().toUtc().toIso8601String();

DateTime? parseIso(Object? value) {
  if (value is! String || value.isEmpty) return null;
  return DateTime.tryParse(value)?.toLocal();
}

int asInt(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

String asString(Object? value, {String fallback = ''}) {
  if (value == null) return fallback;
  final text = value.toString();
  return text.isEmpty ? fallback : text;
}

Map<String, String> stringMap(Object? value) {
  if (value is Map) {
    return value.map((key, v) => MapEntry(key.toString(), v == null ? '' : v.toString()));
  }
  return <String, String>{};
}

Map<String, int> intMap(Object? value) {
  if (value is Map) {
    return value.map((key, v) => MapEntry(key.toString(), asInt(v)));
  }
  return <String, int>{};
}

/// Onboarding step identifiers, in order.
class OnboardingStep {
  static const String intro = 'intro';
  static const String codebase = 'codebase';
  static const String preflight = 'preflight';
  static const String done = 'done';

  // Only found in state saved by older versions; see [current].
  static const String fvm = 'fvm';
  static const String git = 'git';

  static const List<String> ordered = [intro, codebase, preflight];

  /// Maps the former FVM and Git steps, now part of the check, in saved state.
  static String current(String step) => step == fvm || step == git ? preflight : step;

  static String label(String step) {
    switch (step) {
      case intro:
        return 'Welcome';
      case codebase:
        return 'Project';
      case preflight:
        return 'Check';
      default:
        return 'Done';
    }
  }

  static int indexOf(String step) {
    final index = ordered.indexOf(step);
    return index < 0 ? ordered.length : index;
  }
}

/// Google Play track identifiers used by `fastlane supply`.
class PlayTrack {
  static const String internal = 'internal';
  static const String beta = 'beta';
  static const String production = 'production';

  /// Pseudo track that fans a single artifact out to every real track.
  static const String all = 'all';

  static const List<String> real = [internal, beta, production];
  static const List<String> selectable = [internal, beta, production, all];

  static String label(String track) {
    switch (track) {
      case internal:
        return 'Internal testing';
      case beta:
        return 'Beta (closed/open)';
      case production:
        return 'Production';
      case all:
        return 'All tracks';
      default:
        return track;
    }
  }

  /// Expands the UI selection into the concrete tracks to upload to.
  static List<String> expand(String selection) {
    if (selection == all) return List<String>.from(real);
    return [selection];
  }
}
