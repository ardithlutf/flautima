/// One Dart file of the analyzed project.
class SourceFile {
  SourceFile({
    required this.path,
    required this.owner,
    required this.lines,
    required this.bytes,
    this.generated = false,
    this.hasMain = false,
    this.imports = const [],
    this.usedPackages = const {},
  });

  /// Relative to the project root, with `/` separators.
  final String path;

  /// Folder of the package the file belongs to; empty for the project itself.
  final String owner;
  final int lines;
  final int bytes;
  final bool generated;
  final bool hasMain;

  /// Project files this one imports, exports or lists as a part.
  final List<String> imports;

  /// Packages this file imports by `package:`, other than its own.
  final Set<String> usedPackages;

  final List<String> importedBy = [];

  String get name => path.substring(path.lastIndexOf('/') + 1);
}

/// A folder with its totals. Generated files are listed but not counted.
class FolderNode {
  FolderNode(this.name, this.path);

  final String name;
  final String path;
  final List<FolderNode> folders = [];
  final List<SourceFile> files = [];
  int lines = 0;
  int bytes = 0;
  int fileCount = 0;
}

class CodeStructure {
  const CodeStructure({
    required this.projectPath,
    required this.files,
    required this.root,
    this.cycles = const [],
    this.unused = const [],
    this.totalLines = 0,
    this.sourceFiles = 0,
    this.generatedFiles = 0,
    this.generatedLines = 0,
    this.folderCount = 0,
    this.truncated = false,
  });

  final String projectPath;
  final Map<String, SourceFile> files;
  final FolderNode root;

  /// Groups of files that import each other, largest first.
  final List<List<String>> cycles;

  /// `lib/` files nothing imports and that are not entry points.
  final List<String> unused;
  final int totalLines;
  final int sourceFiles;
  final int generatedFiles;
  final int generatedLines;
  final int folderCount;

  /// True when the project had more files than the analyzer reads.
  final bool truncated;

  List<SourceFile> largest(int count) {
    final list = files.values.where((f) => !f.generated).toList()
      ..sort((a, b) => b.lines != a.lines ? b.lines - a.lines : a.path.compareTo(b.path));
    return list.take(count).toList();
  }

  List<SourceFile> mostImported(int count) {
    final list = files.values.where((f) => f.importedBy.isNotEmpty).toList()
      ..sort((a, b) => b.importedBy.length != a.importedBy.length
          ? b.importedBy.length - a.importedBy.length
          : a.path.compareTo(b.path));
    return list.take(count).toList();
  }
}
