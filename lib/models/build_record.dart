import 'models.dart';

/// Run categories shown in the build history table (AUT-5).
class RunKind {
  static const String apk = 'apk';
  static const String androidUpload = 'androidUpload';
  static const String iosUpload = 'iosUpload';
  static const String firebaseUpload = 'firebaseUpload';
  static const String scheduledJob = 'scheduledJob';

  static String label(String kind) {
    switch (kind) {
      case apk:
        return 'Build APK';
      case androidUpload:
        return 'Android upload';
      case iosUpload:
        return 'iOS TestFlight';
      case firebaseUpload:
        return 'Firebase distribution';
      case scheduledJob:
        return 'Scheduled build';
      default:
        return kind;
    }
  }
}

class RunStatus {
  /// Waiting for a build slot; never written to the history.
  static const String queued = 'queued';
  static const String running = 'running';
  static const String success = 'success';
  static const String failed = 'failed';
  static const String cancelled = 'cancelled';

  static bool isTerminal(String status) => status != running && status != queued;
}

/// Metadata for a build/upload run, linked to its log file and artifacts.
class BuildRecord {
  final String id;
  final String projectId;
  final String environmentId;
  final String kind;
  final String title;
  final String status;
  final String startedAt;
  final String? finishedAt;
  final int? exitCode;
  final String? logPath;
  final List<String> artifacts;
  final Map<String, String> meta;

  const BuildRecord({
    required this.id,
    required this.projectId,
    required this.environmentId,
    required this.kind,
    required this.title,
    required this.status,
    required this.startedAt,
    this.finishedAt,
    this.exitCode,
    this.logPath,
    this.artifacts = const [],
    this.meta = const {},
  });

  factory BuildRecord.fromJson(Map<String, dynamic> json) {
    return BuildRecord(
      id: asString(json['id'], fallback: newId()),
      projectId: asString(json['projectId']),
      environmentId: asString(json['environmentId']),
      kind: asString(json['kind'], fallback: RunKind.apk),
      title: asString(json['title'], fallback: 'Build'),
      status: asString(json['status'], fallback: RunStatus.running),
      startedAt: asString(json['startedAt'], fallback: isoNow()),
      finishedAt: json['finishedAt'] as String?,
      exitCode: (json['exitCode'] as num?)?.toInt(),
      logPath: json['logPath'] as String?,
      artifacts: (json['artifacts'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      meta: stringMap(json['meta']),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'projectId': projectId,
        'environmentId': environmentId,
        'kind': kind,
        'title': title,
        'status': status,
        'startedAt': startedAt,
        'finishedAt': finishedAt,
        'exitCode': exitCode,
        'logPath': logPath,
        'artifacts': artifacts,
        'meta': meta,
      };

  BuildRecord copyWith({
    String? status,
    String? finishedAt,
    int? exitCode,
    String? logPath,
    List<String>? artifacts,
    Map<String, String>? meta,
  }) {
    return BuildRecord(
      id: id,
      projectId: projectId,
      environmentId: environmentId,
      kind: kind,
      title: title,
      status: status ?? this.status,
      startedAt: startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
      exitCode: exitCode ?? this.exitCode,
      logPath: logPath ?? this.logPath,
      artifacts: artifacts ?? this.artifacts,
      meta: meta ?? this.meta,
    );
  }

  DateTime? get startedAtLocal => parseIso(startedAt);
  DateTime? get finishedAtLocal => parseIso(finishedAt);

  Duration? get duration {
    final start = startedAtLocal;
    final end = finishedAtLocal;
    if (start == null || end == null) return null;
    return end.difference(start);
  }
}
