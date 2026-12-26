import 'models.dart';

/// Options that can be toggled per APK/AAB build (AUT-1, AUT-4).
class BuildOptions {
  final String mode;
  final bool splitPerAbi;
  final bool obfuscate;
  final String splitDebugInfoPath;
  final Map<String, String> dartDefineOverrides;

  const BuildOptions({
    this.mode = 'release',
    this.splitPerAbi = false,
    this.obfuscate = false,
    this.splitDebugInfoPath = 'build/symbols',
    this.dartDefineOverrides = const {},
  });

  static const List<String> modes = ['debug', 'profile', 'release'];

  factory BuildOptions.fromJson(Map<String, dynamic> json) {
    return BuildOptions(
      mode: asString(json['mode'], fallback: 'release'),
      splitPerAbi: json['splitPerAbi'] == true,
      obfuscate: json['obfuscate'] == true,
      splitDebugInfoPath: asString(json['splitDebugInfoPath'], fallback: 'build/symbols'),
      dartDefineOverrides: stringMap(json['dartDefineOverrides']),
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode,
        'splitPerAbi': splitPerAbi,
        'obfuscate': obfuscate,
        'splitDebugInfoPath': splitDebugInfoPath,
        'dartDefineOverrides': dartDefineOverrides,
      };

  BuildOptions copyWith({
    String? mode,
    bool? splitPerAbi,
    bool? obfuscate,
    String? splitDebugInfoPath,
    Map<String, String>? dartDefineOverrides,
  }) {
    return BuildOptions(
      mode: mode ?? this.mode,
      splitPerAbi: splitPerAbi ?? this.splitPerAbi,
      obfuscate: obfuscate ?? this.obfuscate,
      splitDebugInfoPath: splitDebugInfoPath ?? this.splitDebugInfoPath,
      dartDefineOverrides: dartDefineOverrides ?? this.dartDefineOverrides,
    );
  }

  String get summary {
    final parts = <String>[mode];
    if (splitPerAbi) parts.add('split-per-ABI');
    if (obfuscate) parts.add('obfuscated');
    if (dartDefineOverrides.isNotEmpty) {
      parts.add('${dartDefineOverrides.length} define${dartDefineOverrides.length == 1 ? '' : 's'}');
    }
    return parts.join(' · ');
  }
}
