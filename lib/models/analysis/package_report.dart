enum PackageKind { direct, dev, overridden, transitive }

/// What `pub outdated` says about one package.
class OutdatedInfo {
  const OutdatedInfo({
    this.current,
    this.upgradable,
    this.resolvable,
    this.latest,
    this.discontinued = false,
    this.retracted = false,
    this.advisory = false,
  });

  final String? current;
  final String? upgradable;
  final String? resolvable;
  final String? latest;
  final bool discontinued;
  final bool retracted;
  final bool advisory;

  bool get hasNewer => current != null && latest != null && current != latest;

  bool get isProblem => discontinued || retracted || advisory;
}

class PackageInfo {
  const PackageInfo({
    required this.name,
    required this.kind,
    this.constraint,
    this.version,
    this.source = '',
    this.sourceDetail = '',
    this.files = const [],
    this.requiredBy = const [],
    this.platforms = const [],
    this.unusedHint = false,
    this.devUsedInLib = false,
    this.outdated,
  });

  final String name;
  final PackageKind kind;

  /// As written in pubspec.yaml; null for transitive packages.
  final String? constraint;

  /// The locked version.
  final String? version;

  /// `pub.dev`, `git`, `path`, `SDK` or the host of another package server.
  final String source;
  final String sourceDetail;

  /// Project files that import the package.
  final List<String> files;
  final List<String> requiredBy;

  /// Native platforms, when it is a plugin.
  final List<String> platforms;

  /// Declared but never imported. A hint only: tools and fonts are not imported.
  final bool unusedHint;
  final bool devUsedInLib;
  final OutdatedInfo? outdated;

  bool get flagged => unusedHint || devUsedInLib || (outdated?.isProblem ?? false);

  PackageInfo withOutdated(OutdatedInfo? info) => PackageInfo(
        name: name,
        kind: kind,
        constraint: constraint,
        version: version,
        source: source,
        sourceDetail: sourceDetail,
        files: files,
        requiredBy: requiredBy,
        platforms: platforms,
        unusedHint: unusedHint,
        devUsedInLib: devUsedInLib,
        outdated: info,
      );
}

/// Imported by the app's own code but missing from pubspec.yaml.
class UndeclaredImport {
  const UndeclaredImport(this.name, this.files);

  final String name;
  final List<String> files;
}

class PackageReport {
  const PackageReport({
    required this.projectPath,
    required this.packages,
    this.undeclared = const [],
    this.sdkConstraint,
    this.flutterConstraint,
    this.notes = const [],
  });

  final String projectPath;

  /// Declared ones first, each group by name.
  final List<PackageInfo> packages;
  final List<UndeclaredImport> undeclared;
  final String? sdkConstraint;
  final String? flutterConstraint;

  /// What could not be read, and so is missing from the report.
  final List<String> notes;

  int count(PackageKind kind) => packages.where((p) => p.kind == kind).length;

  PackageReport withOutdated(Map<String, OutdatedInfo> outdated) => PackageReport(
        projectPath: projectPath,
        packages: [for (final p in packages) p.withOutdated(outdated[p.name])],
        undeclared: undeclared,
        sdkConstraint: sdkConstraint,
        flutterConstraint: flutterConstraint,
        notes: notes,
      );
}
