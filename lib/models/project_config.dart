import 'environment_profile.dart';
import 'models.dart';

/// A registered Flutter project plus its environment mappings.
class ProjectConfig {
  final String id;
  final String name;
  final String path;
  final String? pinnedFlutterVersion;
  final List<EnvironmentProfile> environments;
  final String createdAt;

  const ProjectConfig({
    required this.id,
    required this.name,
    required this.path,
    this.pinnedFlutterVersion,
    this.environments = const [],
    this.createdAt = '',
  });

  factory ProjectConfig.create({
    required String name,
    required String path,
    String? pinnedFlutterVersion,
  }) {
    return ProjectConfig(
      id: newId(),
      name: name,
      path: path,
      pinnedFlutterVersion: pinnedFlutterVersion,
      environments: EnvironmentProfile.defaults(),
      createdAt: isoNow(),
    );
  }

  factory ProjectConfig.fromJson(Map<String, dynamic> json) {
    final envs = (json['environments'] as List?)
            ?.whereType<Map>()
            .map((e) => EnvironmentProfile.fromJson(Map<String, dynamic>.from(e)))
            .toList() ??
        <EnvironmentProfile>[];
    final pinned = json['pinnedFlutterVersion'];
    return ProjectConfig(
      id: asString(json['id'], fallback: newId()),
      name: asString(json['name'], fallback: 'project'),
      path: asString(json['path']),
      pinnedFlutterVersion: (pinned is String && pinned.trim().isNotEmpty) ? pinned.trim() : null,
      environments: envs.isEmpty ? EnvironmentProfile.defaults() : envs,
      createdAt: asString(json['createdAt'], fallback: isoNow()),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'path': path,
        'pinnedFlutterVersion': pinnedFlutterVersion,
        'environments': environments.map((e) => e.toJson()).toList(),
        'createdAt': createdAt,
      };

  ProjectConfig copyWith({
    String? name,
    String? path,
    String? pinnedFlutterVersion,
    bool clearPinnedVersion = false,
    List<EnvironmentProfile>? environments,
  }) {
    return ProjectConfig(
      id: id,
      name: name ?? this.name,
      path: path ?? this.path,
      pinnedFlutterVersion:
          clearPinnedVersion ? null : (pinnedFlutterVersion ?? this.pinnedFlutterVersion),
      environments: environments ?? this.environments,
      createdAt: createdAt,
    );
  }

  EnvironmentProfile? environmentById(String? id) {
    if (id == null) return null;
    for (final env in environments) {
      if (env.id == id) return env;
    }
    return null;
  }
}
