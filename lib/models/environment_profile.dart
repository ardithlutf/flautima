import 'models.dart';

/// Environment mapping persisted per project (PRD `environments[]`).
class EnvironmentProfile {
  final String id;
  final String label;
  final String flavor;
  final String target;
  final String dartDefineFile;

  /// Per-environment `--dart-define` values, kept by Flautima (not the project).
  final Map<String, String> dartDefines;
  final String androidTrackDefault;
  final String androidPackageName;
  final String iosBundleId;
  final String keychainCredentialRef;

  const EnvironmentProfile({
    required this.id,
    required this.label,
    this.flavor = '',
    this.target = '',
    this.dartDefineFile = '',
    this.dartDefines = const {},
    this.androidTrackDefault = PlayTrack.internal,
    this.androidPackageName = '',
    this.iosBundleId = '',
    this.keychainCredentialRef = '',
  });

  factory EnvironmentProfile.fromJson(Map<String, dynamic> json) {
    final id = asString(json['id'], fallback: 'development');
    return EnvironmentProfile(
      id: id,
      label: asString(json['label'], fallback: id),
      flavor: asString(json['flavor']),
      target: asString(json['target']),
      dartDefineFile: asString(json['dartDefineFile']),
      dartDefines: stringMap(json['dartDefines']),
      androidTrackDefault: asString(json['androidTrackDefault'], fallback: PlayTrack.internal),
      androidPackageName: asString(json['androidPackageName']),
      iosBundleId: asString(json['iosBundleId']),
      keychainCredentialRef: asString(json['keychainCredentialRef']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'flavor': flavor,
        'target': target,
        'dartDefineFile': dartDefineFile,
        'dartDefines': dartDefines,
        'androidTrackDefault': androidTrackDefault,
        'androidPackageName': androidPackageName,
        'iosBundleId': iosBundleId,
        'keychainCredentialRef': keychainCredentialRef,
      };

  EnvironmentProfile copyWith({
    String? label,
    String? flavor,
    String? target,
    String? dartDefineFile,
    Map<String, String>? dartDefines,
    String? androidTrackDefault,
    String? androidPackageName,
    String? iosBundleId,
    String? keychainCredentialRef,
  }) {
    return EnvironmentProfile(
      id: id,
      label: label ?? this.label,
      flavor: flavor ?? this.flavor,
      target: target ?? this.target,
      dartDefineFile: dartDefineFile ?? this.dartDefineFile,
      dartDefines: dartDefines ?? this.dartDefines,
      androidTrackDefault: androidTrackDefault ?? this.androidTrackDefault,
      androidPackageName: androidPackageName ?? this.androidPackageName,
      iosBundleId: iosBundleId ?? this.iosBundleId,
      keychainCredentialRef: keychainCredentialRef ?? this.keychainCredentialRef,
    );
  }

  /// `com.flautima.signing.<env>` is the default keychain reference pattern.
  static String defaultKeychainRef(String envId) => 'com.flautima.signing.$envId';

  /// The three environments the PRD requires out of the box.
  static List<EnvironmentProfile> defaults() {
    final base = <EnvironmentProfile>[
      const EnvironmentProfile(
        id: 'development',
        label: 'Development',
        flavor: 'development',
        target: 'lib/main_development.dart',
        dartDefineFile: 'config/development.json',
        androidTrackDefault: PlayTrack.internal,
      ),
      const EnvironmentProfile(
        id: 'staging',
        label: 'Staging',
        flavor: 'staging',
        target: 'lib/main_staging.dart',
        dartDefineFile: 'config/staging.json',
        androidTrackDefault: PlayTrack.beta,
      ),
      const EnvironmentProfile(
        id: 'production',
        label: 'Production',
        flavor: 'production',
        target: 'lib/main_production.dart',
        dartDefineFile: 'config/production.json',
        androidTrackDefault: PlayTrack.production,
      ),
    ];
    return base.map((env) => env.copyWith(keychainCredentialRef: defaultKeychainRef(env.id))).toList();
  }
}
