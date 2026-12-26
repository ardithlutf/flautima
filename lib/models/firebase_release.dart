import 'models.dart';

/// What one Firebase App Distribution run builds and who receives it.
class FirebaseRelease {
  static const String android = 'android';
  static const String ios = 'ios';
  static const String apk = 'apk';
  static const String aab = 'aab';

  /// Signing types testers can install. App Store builds cannot be distributed.
  static const List<String> exportMethods = ['ad-hoc', 'development', 'enterprise'];

  final String platform;
  final String androidArtifact;
  final String iosExportMethod;
  final List<String> groups;
  final List<String> testers;
  final String releaseNotes;

  const FirebaseRelease({
    this.platform = android,
    this.androidArtifact = apk,
    this.iosExportMethod = 'ad-hoc',
    this.groups = const [],
    this.testers = const [],
    this.releaseNotes = '',
  });

  bool get isIos => platform == ios;

  /// Nobody is notified when both lists are empty.
  bool get hasRecipients => groups.isNotEmpty || testers.isNotEmpty;

  String get platformLabel => isIos ? 'iOS' : 'Android';

  String get artifactLabel => isIos ? 'IPA ($iosExportMethod)' : androidArtifact.toUpperCase();

  /// Splits a comma, semicolon or newline separated list, dropping blanks.
  static List<String> parseList(String input) => input
      .split(RegExp(r'[,;\n]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet()
      .toList();

  /// Returns null when valid, otherwise a human-readable problem.
  static String? validate({required List<String> groups, required List<String> testers}) {
    for (final group in groups) {
      if (group.contains(RegExp(r'[\s@]'))) {
        return '"$group" is not a group alias. Use the alias shown in the Firebase console, such as qa-team.';
      }
    }
    for (final tester in testers) {
      if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(tester)) {
        return '"$tester" is not an email address.';
      }
    }
    return null;
  }

  factory FirebaseRelease.fromJson(Map<String, dynamic> json) {
    List<String> list(Object? value) =>
        value is List ? value.map((e) => e.toString()).toList() : const [];
    final method = asString(json['iosExportMethod']);
    return FirebaseRelease(
      platform: json['platform'] == ios ? ios : android,
      androidArtifact: json['androidArtifact'] == aab ? aab : apk,
      iosExportMethod: exportMethods.contains(method) ? method : 'ad-hoc',
      groups: list(json['groups']),
      testers: list(json['testers']),
      releaseNotes: asString(json['releaseNotes']),
    );
  }

  /// Release notes are written per run, so they are not remembered.
  Map<String, dynamic> toJson() => {
        'platform': platform,
        'androidArtifact': androidArtifact,
        'iosExportMethod': iosExportMethod,
        'groups': groups,
        'testers': testers,
      };

  FirebaseRelease copyWith({
    String? platform,
    String? androidArtifact,
    String? iosExportMethod,
    List<String>? groups,
    List<String>? testers,
    String? releaseNotes,
  }) {
    return FirebaseRelease(
      platform: platform ?? this.platform,
      androidArtifact: androidArtifact ?? this.androidArtifact,
      iosExportMethod: iosExportMethod ?? this.iosExportMethod,
      groups: groups ?? this.groups,
      testers: testers ?? this.testers,
      releaseNotes: releaseNotes ?? this.releaseNotes,
    );
  }
}
