import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/analysis_controller.dart';
import '../../models/analysis/package_report.dart';
import '../../models/project_config.dart';
import '../../util/format.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/segment_bar.dart';
import 'analyze_widgets.dart';

enum _Filter { all, direct, dev, transitive, flagged, outdated }

/// The project's dependencies and how the code uses them.
class PackagesTab extends StatefulWidget {
  const PackagesTab({super.key, required this.project});

  final ProjectConfig project;

  @override
  State<PackagesTab> createState() => _PackagesTabState();
}

class _PackagesTabState extends State<PackagesTab> {
  _Filter _filter = _Filter.all;
  String _query = '';
  final Set<String> _open = {};

  bool _matches(PackageInfo package, _Filter filter) => switch (filter) {
        _Filter.all => true,
        _Filter.direct =>
          package.kind == PackageKind.direct || package.kind == PackageKind.overridden,
        _Filter.dev => package.kind == PackageKind.dev,
        _Filter.transitive => package.kind == PackageKind.transitive,
        _Filter.flagged => package.flagged,
        _Filter.outdated => package.outdated?.hasNewer ?? false,
      };

  @override
  Widget build(BuildContext context) {
    final analysis = AppScope.of(context).analysis;
    if (!analysis.isFor(widget.project) || analysis.packages.needsLoad) {
      WidgetsBinding.instance.addPostFrameCallback((_) => analysis.loadPackages(widget.project));
    }
    return LoadableView<PackageReport>(
      loadable: analysis.packages,
      loadingLabel: 'Reading packages…',
      onRetry: () => analysis.loadPackages(widget.project, force: true),
      builder: (report) => _content(analysis, report),
    );
  }

  Widget _content(AnalysisController analysis, PackageReport report) {
    final checked = report.packages.any((p) => p.outdated != null);
    final filter = !checked && _filter == _Filter.outdated ? _Filter.all : _filter;
    final query = _query.trim().toLowerCase();
    final shown = [
      for (final package in report.packages)
        if (_matches(package, filter) && package.name.toLowerCase().contains(query)) package,
    ];
    String label(String text, _Filter value) =>
        '$text ${report.packages.where((p) => _matches(p, value)).length}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 200,
                child: SearchField(
                  hint: 'Find a package',
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              SegmentBar<_Filter>(
                value: filter,
                onChanged: (value) => setState(() => _filter = value),
                options: [
                  SegmentOption(value: _Filter.all, label: label('All', _Filter.all)),
                  SegmentOption(value: _Filter.direct, label: label('Direct', _Filter.direct)),
                  SegmentOption(value: _Filter.dev, label: label('Dev', _Filter.dev)),
                  SegmentOption(
                    value: _Filter.transitive,
                    label: label('Transitive', _Filter.transitive),
                  ),
                  SegmentOption(value: _Filter.flagged, label: label('Flagged', _Filter.flagged)),
                  if (checked)
                    SegmentOption(
                      value: _Filter.outdated,
                      label: label('Outdated', _Filter.outdated),
                    ),
                ],
              ),
              FilledButton.icon(
                onPressed: analysis.checkingUpdates
                    ? null
                    : () => analysis.checkUpdates(widget.project),
                icon: analysis.checkingUpdates
                    ? const SizedBox.square(
                        dimension: 13,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cloud_sync_outlined, size: 15),
                label: Text(analysis.checkingUpdates ? 'Checking…' : 'Check for updates'),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              analysis.updatesCheckedAt == null
                  ? 'Checking runs “flutter pub outdated”, which sends your package names to pub.dev. '
                      'Everything else here is read from disk.'
                  : 'pub.dev checked ${relativeTime(analysis.updatesCheckedAt)}.',
              style: const TextStyle(fontSize: 11.5, color: Palette.textMuted),
            ),
          ),
          Expanded(
            child: CustomScrollView(
              slivers: [
                SliverList.list(children: _notices(analysis, report)),
                if (shown.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        'No package matches.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  )
                else
                  SliverList.builder(
                    itemCount: shown.length,
                    itemBuilder: (context, index) => _row(shown[index]),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 20)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _notices(AnalysisController analysis, PackageReport report) {
    final error = analysis.updatesError;
    return [
      if (error != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ErrorCard(headline: 'Could not check for updates', suggestion: error),
        ),
      if (report.undeclared.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Panel(
            title: 'Imported but not in pubspec.yaml',
            count: '${report.undeclared.length}',
            children: [
              for (final import in report.undeclared)
                FigureRow(
                  name: import.name,
                  detail: import.files.first,
                  figure: '${import.files.length} file${import.files.length == 1 ? '' : 's'}',
                ),
              Text(
                'It works only while another package brings it in. Add it under dependencies.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      for (final note in report.notes)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(note, style: const TextStyle(fontSize: 12, color: Palette.warning)),
        ),
    ];
  }

  Widget _row(PackageInfo package) {
    final open = _open.contains(package.name);
    final outdated = package.outdated;
    final newer = outdated?.hasNewer ?? false;
    final uses = package.files.length;
    return Padding(
      key: ValueKey(package.name),
      padding: const EdgeInsets.only(bottom: 6),
      child: SectionCard(
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(
                  () => open ? _open.remove(package.name) : _open.add(package.name),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              package.name,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                            Text(
                              [
                                package.version ?? package.constraint ?? '—',
                                if (newer) '→ ${outdated!.latest}',
                              ].join(' '),
                              style: TextStyle(
                                fontSize: 12,
                                color: newer ? Palette.warning : Palette.textSecondary,
                              ),
                            ),
                            if (package.kind != PackageKind.direct)
                              StatusChip(label: package.kind.name, color: Palette.textSecondary),
                            if (package.source != 'pub.dev' && package.source.isNotEmpty)
                              StatusChip(label: package.source, color: Palette.purple),
                            if (outdated?.discontinued ?? false)
                              const StatusChip(label: 'Discontinued', color: Palette.danger),
                            if (outdated?.retracted ?? false)
                              const StatusChip(label: 'Retracted', color: Palette.danger),
                            if (outdated?.advisory ?? false)
                              const StatusChip(label: 'Security advisory', color: Palette.danger),
                            if (package.unusedHint)
                              const StatusChip(
                                label: 'No imports found',
                                color: Palette.warning,
                                tooltip: 'A hint only: build tools, plugins and icon fonts '
                                    'work without an import.',
                              ),
                            if (package.devUsedInLib)
                              const StatusChip(
                                label: 'Dev dependency used in lib/',
                                color: Palette.warning,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        uses == 0 ? '' : '$uses file${uses == 1 ? '' : 's'}',
                        style: const TextStyle(fontSize: 11.5, color: Palette.textMuted),
                      ),
                      const SizedBox(width: 8),
                      Icon(
                        open ? Icons.expand_less : Icons.expand_more,
                        size: 16,
                        color: Palette.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (open)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                child: _details(package),
              ),
          ],
        ),
      ),
    );
  }

  Widget _details(PackageInfo package) {
    const shownFiles = 15;
    final outdated = package.outdated;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Fact('Constraint', package.constraint ?? 'none (transitive)'),
        Fact('Locked version', package.version ?? 'unknown'),
        Fact(
          'Source',
          [package.source.isEmpty ? 'unknown' : package.source, package.sourceDetail]
              .where((s) => s.isNotEmpty)
              .join(' · '),
        ),
        if (outdated != null) ...[
          Fact('Upgradable to', outdated.upgradable ?? '—'),
          Fact('Resolvable to', outdated.resolvable ?? '—'),
          Fact('Latest', outdated.latest ?? '—'),
        ],
        if (package.platforms.isNotEmpty) Fact('Plugin platforms', package.platforms.join(', ')),
        if (package.requiredBy.isNotEmpty) Fact('Required by', package.requiredBy.join(', ')),
        Fact(
          'Imported by',
          package.files.isEmpty
              ? 'no project file'
              : [
                  ...package.files.take(shownFiles),
                  if (package.files.length > shownFiles)
                    '+${package.files.length - shownFiles} more',
                ].join('\n'),
        ),
      ],
    );
  }
}
