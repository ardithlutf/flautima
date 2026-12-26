import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/analysis/code_structure.dart';
import '../../models/project_config.dart';
import '../../util/format.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/notice.dart';
import '../widgets/pressable.dart';
import '../widgets/segment_bar.dart';
import 'analyze_widgets.dart';

enum _Sort { name, size }

/// The findings the tree can be narrowed to.
enum _Only { cycles, unused }

/// The project's folders and files, and who imports whom.
class StructureTab extends StatefulWidget {
  const StructureTab({super.key, required this.project});

  final ProjectConfig project;

  @override
  State<StructureTab> createState() => _StructureTabState();
}

/// A visible line of the tree: a folder or a file.
class _Row {
  const _Row(this.depth, {this.folder, this.file});

  final int depth;
  final FolderNode? folder;
  final SourceFile? file;
}

class _StructureTabState extends State<StructureTab> {
  static const double _rowHeight = 28;

  final Set<String> _open = {'lib'};
  final TextEditingController _search = TextEditingController();
  final ScrollController _tree = ScrollController();
  _Sort _sort = _Sort.name;
  _Only? _only;
  String? _selected;

  @override
  void dispose() {
    _search.dispose();
    _tree.dispose();
    super.dispose();
  }

  List<_Row> _rows(CodeStructure code) {
    final query = _search.text.trim().toLowerCase();
    int files(SourceFile a, SourceFile b) =>
        _sort == _Sort.size && a.lines != b.lines ? b.lines - a.lines : a.path.compareTo(b.path);
    final only = switch (_only) {
      _Only.cycles => {for (final group in code.cycles) ...group},
      _Only.unused => code.unused.toSet(),
      null => null,
    };
    if (query.isNotEmpty || only != null) {
      final matches =
          code.files.values
              .where((f) => f.path.toLowerCase().contains(query) && (only?.contains(f.path) ?? true))
              .toList()
            ..sort(files);
      return [for (final file in matches) _Row(0, file: file)];
    }
    final rows = <_Row>[];
    void add(FolderNode node, int depth) {
      final folders = [...node.folders]
        ..sort(
          (a, b) => _sort == _Sort.size && a.lines != b.lines ? b.lines - a.lines : a.name.compareTo(b.name),
        );
      for (final folder in folders) {
        rows.add(_Row(depth, folder: folder));
        if (_open.contains(folder.path)) add(folder, depth + 1);
      }
      for (final file in [...node.files]..sort(files)) {
        rows.add(_Row(depth, file: file));
      }
    }

    add(code.root, 0);
    return rows;
  }

  void _toggle(_Only filter) => setState(() => _only = _only == filter ? null : filter);

  /// Selects a file and brings it into view in the tree.
  void _show(CodeStructure code, String path) {
    setState(() {
      _selected = path;
      _search.clear();
      _only = null;
      final parts = path.split('/');
      for (var i = 1; i < parts.length; i++) {
        _open.add(parts.sublist(0, i).join('/'));
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_tree.hasClients) return;
      final index = _rows(code).indexWhere((r) => r.file?.path == path);
      if (index < 0) return;
      final position = _tree.position;
      final target = index * _rowHeight - position.viewportDimension / 3;
      _tree.jumpTo(target.clamp(0.0, position.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) {
    final analysis = AppScope.of(context).analysis;
    if (!analysis.isFor(widget.project) || analysis.structure.needsLoad) {
      WidgetsBinding.instance.addPostFrameCallback((_) => analysis.loadStructure(widget.project));
    }
    return LoadableView<CodeStructure>(
      loadable: analysis.structure,
      loadingLabel: 'Reading the code…',
      onRetry: () => analysis.loadStructure(widget.project, force: true),
      builder: (code) {
        if (code.files.isEmpty) {
          return const EmptyHint(
            icon: Icons.account_tree_outlined,
            title: 'No Dart files',
            message: 'This folder holds no .dart files to analyze.',
          );
        }
        return _content(code);
      },
    );
  }

  Widget _content(CodeStructure code) {
    final selected = code.files[_selected];
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Scrolls sideways so it never takes height from the tree.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 8,
              children: [
                StatTile(label: 'Dart files', value: formatCount(code.sourceFiles)),
                StatTile(label: 'Lines', value: formatCount(code.totalLines)),
                StatTile(label: 'Folders', value: formatCount(code.folderCount)),
                StatTile(
                  label: 'Circular imports',
                  value: formatCount(code.cycles.length),
                  color: code.cycles.isEmpty ? null : Palette.warning,
                  tooltip: 'Groups of files that import each other. Click to list them.',
                  selected: _only == _Only.cycles,
                  onTap: code.cycles.isEmpty ? null : () => _toggle(_Only.cycles),
                ),
                StatTile(
                  label: 'Possibly unused',
                  value: formatCount(code.unused.length),
                  color: code.unused.isEmpty ? null : Palette.warning,
                  tooltip: 'lib/ files that nothing imports. Click to list them.',
                  selected: _only == _Only.unused,
                  onTap: code.unused.isEmpty ? null : () => _toggle(_Only.unused),
                ),
                StatTile(
                  label: 'Generated files',
                  value: formatCount(code.generatedFiles),
                  tooltip: '${formatCount(code.generatedLines)} lines, not counted above',
                ),
              ],
            ),
          ),
          if (code.truncated)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'The project is very large: only the first files were read.',
                style: TextStyle(fontSize: AppText.small, color: Palette.warning),
              ),
            ),
          const SizedBox(height: 10),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 5, child: _treePanel(code)),
                const SizedBox(width: 12),
                Expanded(
                  flex: 5,
                  child: selected == null
                      ? _Overview(code: code, onOpen: (path) => _show(code, path))
                      : _FileDetail(
                          key: ValueKey(selected.path),
                          code: code,
                          file: selected,
                          onOpen: (path) => _show(code, path),
                          onClose: () => setState(() => _selected = null),
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _treePanel(CodeStructure code) {
    final rows = _rows(code);
    final searching = _search.text.trim().isNotEmpty || _only != null;
    final unused = code.unused.toSet();
    final cyclic = {for (final group in code.cycles) ...group};
    return SectionCard(
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: SearchField(
                  hint: 'Find a file',
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 8),
              SegmentBar<_Sort>(
                value: _sort,
                onChanged: (value) => setState(() => _sort = value),
                options: const [
                  SegmentOption(value: _Sort.name, label: 'Name'),
                  SegmentOption(value: _Sort.size, label: 'Lines'),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: rows.isEmpty
                ? Center(child: Text('No file matches', style: Theme.of(context).textTheme.bodySmall))
                : Material(
                    type: MaterialType.transparency,
                    child: ListView.builder(
                      controller: _tree,
                      itemExtent: _rowHeight,
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        final folder = row.folder;
                        final file = row.file;
                        if (folder != null) {
                          final open = _open.contains(folder.path);
                          return _line(
                            depth: row.depth,
                            icon: open ? Icons.expand_more : Icons.chevron_right,
                            label: folder.name,
                            figure: formatCount(folder.lines),
                            bold: true,
                            onTap: () =>
                                setState(() => open ? _open.remove(folder.path) : _open.add(folder.path)),
                          );
                        }
                        return _line(
                          depth: row.depth,
                          icon: file!.generated ? Icons.auto_awesome_outlined : Icons.code,
                          label: searching ? file.path : file.name,
                          figure: formatCount(file.lines),
                          selected: file.path == _selected,
                          muted: file.generated,
                          mark: unused.contains(file.path)
                              ? 'Nothing imports this file'
                              : cyclic.contains(file.path)
                              ? 'Part of a circular import'
                              : null,
                          onTap: () => setState(() => _selected = file.path),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _line({
    required int depth,
    required IconData icon,
    required String label,
    required String figure,
    required VoidCallback onTap,
    bool bold = false,
    bool muted = false,
    bool selected = false,
    String? mark,
  }) {
    return Pressable(
      onTap: onTap,
      selected: selected,
      radius: AppRadius.sm,
      child: Container(
        padding: EdgeInsets.only(left: 4 + depth * 13.0, right: 8),
        decoration: BoxDecoration(
          color: selected ? Palette.accent.withValues(alpha: 0.14) : null,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Row(
          children: [
            Icon(icon, size: 14, color: bold ? Palette.textSecondary : Palette.textMuted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppText.body,
                  fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
                  color: muted ? Palette.textMuted : Palette.text,
                ),
              ),
            ),
            if (mark != null) ...[
              Tooltip(
                message: mark,
                child: const Icon(Icons.circle, size: 7, color: Palette.warning),
              ),
              const SizedBox(width: 8),
            ],
            Text(
              figure,
              style: const TextStyle(fontSize: AppText.caption, color: Palette.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown while no file is selected.
class _Overview extends StatelessWidget {
  const _Overview({required this.code, required this.onOpen});

  final CodeStructure code;
  final ValueChanged<String> onOpen;

  Widget _file(String path, {String figure = ''}) =>
      FigureRow(name: path, figure: figure, mono: true, onTap: () => onOpen(path));

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        Panel(
          title: 'Largest files',
          children: [
            for (final file in code.largest(10)) _file(file.path, figure: '${formatCount(file.lines)} lines'),
          ],
        ),
        const SizedBox(height: 10),
        Panel(
          title: 'Most imported',
          children: [
            for (final file in code.mostImported(10)) _file(file.path, figure: '${file.importedBy.length}×'),
          ],
        ),
        const SizedBox(height: 10),
        Panel(
          title: 'Circular imports',
          count: '${code.cycles.length}',
          children: [
            if (code.cycles.isEmpty) const _None('No files import each other.'),
            for (final group in code.cycles) _CycleGroup(files: group, onOpen: onOpen),
          ],
        ),
        const SizedBox(height: 10),
        Panel(
          title: 'Possibly unused',
          count: '${code.unused.length}',
          children: [
            if (code.unused.isEmpty)
              const _None('Every file in lib/ is imported somewhere.')
            else
              const _None(
                'Nothing imports these. Check before deleting: code generators and '
                'reflection can use a file without an import.',
              ),
            for (final path in code.unused) _file(path),
          ],
        ),
      ],
    );
  }
}

class _None extends StatelessWidget {
  const _None(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );
}

class _CycleGroup extends StatefulWidget {
  const _CycleGroup({required this.files, required this.onOpen});

  final List<String> files;
  final ValueChanged<String> onOpen;

  @override
  State<_CycleGroup> createState() => _CycleGroupState();
}

class _CycleGroupState extends State<_CycleGroup> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final first = widget.files.first.split('/').last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FigureRow(
          name: '${widget.files.length} files, including $first',
          trailing: Icon(_open ? Icons.expand_less : Icons.expand_more, size: 15, color: Palette.textMuted),
          onTap: () => setState(() => _open = !_open),
        ),
        if (_open)
          for (final path in widget.files)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: FigureRow(name: path, mono: true, onTap: () => widget.onOpen(path)),
            ),
      ],
    );
  }
}

class _FileDetail extends StatelessWidget {
  const _FileDetail({
    super.key,
    required this.code,
    required this.file,
    required this.onOpen,
    required this.onClose,
  });

  final CodeStructure code;
  final SourceFile file;
  final ValueChanged<String> onOpen;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final absolute = '${code.projectPath}/${file.path}';
    final cycle = code.cycles.where((c) => c.contains(file.path)).firstOrNull;
    List<Widget> links(List<String> paths, String none) => [
      if (paths.isEmpty) _None(none),
      for (final path in paths) FigureRow(name: path, mono: true, onTap: () => onOpen(path)),
    ];
    return ListView(
      children: [
        SectionCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      file.name,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Back to overview',
                    icon: const Icon(Icons.close, size: 16),
                    onPressed: onClose,
                  ),
                ],
              ),
              SelectableText(
                file.path,
                style: const TextStyle(fontSize: AppText.small, color: Palette.textMuted),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  StatusChip(label: '${formatCount(file.lines)} lines', color: Palette.textSecondary),
                  StatusChip(label: formatBytes(file.bytes), color: Palette.textSecondary),
                  if (file.hasMain) const StatusChip(label: 'Entry point', color: Palette.accent),
                  if (file.generated) const StatusChip(label: 'Generated', color: Palette.purple),
                  if (code.unused.contains(file.path))
                    const StatusChip(label: 'Possibly unused', color: Palette.warning),
                  if (cycle != null)
                    StatusChip(label: 'In a cycle of ${cycle.length}', color: Palette.warning),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      final error = await controller.openProjectInIde(file: absolute);
                      if (error != null) {
                        showNoticeOn(messenger, error, error: true);
                      }
                    },
                    icon: const Icon(Icons.open_in_new, size: 15),
                    label: Text('Open in ${controller.ideCommand}'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => controller.revealPath(absolute),
                    icon: const Icon(Icons.folder_open_outlined, size: 15),
                    label: const Text('Reveal'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Panel(
          title: 'Imports',
          count: '${file.imports.length}',
          children: links(file.imports, 'No other project file.'),
        ),
        const SizedBox(height: 10),
        Panel(
          title: 'Imported by',
          count: '${file.importedBy.length}',
          children: links(file.importedBy, 'Nothing imports this file.'),
        ),
        if (file.usedPackages.isNotEmpty) ...[
          const SizedBox(height: 10),
          Panel(
            title: 'Packages used',
            count: '${file.usedPackages.length}',
            children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final name in file.usedPackages.toList()..sort())
                    StatusChip(label: name, color: Palette.textSecondary),
                ],
              ),
            ],
          ),
        ],
      ],
    );
  }
}
