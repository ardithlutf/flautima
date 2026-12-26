import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/analysis/app_report.dart';
import '../../services/analysis/store_rules.dart';
import '../../util/format.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/segment_bar.dart';
import 'analyze_widgets.dart';

enum _Section { overview, size, security, signing, native }

/// Everything read from one build.
class AppReportView extends StatefulWidget {
  const AppReportView({super.key, required this.report});

  final AppReport report;

  @override
  State<AppReportView> createState() => _AppReportViewState();
}

class _AppReportViewState extends State<AppReportView> {
  _Section _section = _Section.overview;

  AppReport get report => widget.report;

  bool get _ios => report.kind == AppKind.ipa;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    report.appId ?? report.path.split('/').last,
                    maxLines: 1,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    [
                      if (report.versionName != null)
                        '${report.versionName}+${report.versionCode ?? '?'}',
                      report.kind.name.toUpperCase(),
                      formatBytes(report.fileSize),
                      'built ${relativeTime(report.modified)}',
                    ].join(' · '),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: AppText.small, color: Palette.textSecondary),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Reveal in Finder',
              icon: const Icon(Icons.folder_open_outlined, size: 18),
              onPressed: () => controller.revealPath(report.path),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentBar<_Section>(
            value: _section,
            onChanged: (value) => setState(() => _section = value),
            options: const [
              SegmentOption(value: _Section.overview, label: 'Overview'),
              SegmentOption(value: _Section.size, label: 'Size'),
              SegmentOption(value: _Section.security, label: 'Permissions'),
              SegmentOption(value: _Section.signing, label: 'Signing & store'),
              SegmentOption(value: _Section.native, label: 'Native & assets'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ListView(
            // Each section starts at its own top.
            key: ValueKey('${report.path}-${_section.name}'),
            children: _spaced(switch (_section) {
              _Section.overview => _overview(),
              _Section.size => _size(),
              _Section.security => _security(),
              _Section.signing => _signing(),
              _Section.native => _native(),
            }),
          ),
        ),
      ],
    );
  }

  List<Widget> _spaced(List<Widget> panels) => [
        for (final panel in panels) Padding(padding: const EdgeInsets.only(bottom: 10), child: panel),
      ];

  Widget _muted(String text) =>
      Text(text, style: const TextStyle(fontSize: AppText.small, color: Palette.textSecondary, height: 1.4));

  // ----------------------------------------------------------------- overview

  List<Widget> _overview() {
    final downloads = report.downloadByAbi;
    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          StatTile(label: 'File size', value: formatBytes(report.fileSize)),
          for (final entry in downloads.entries)
            StatTile(
              label: entry.key.isEmpty ? 'Download (estimate)' : 'Download · ${entry.key}',
              value: formatBytes(entry.value),
              tooltip: _ios
                  ? 'Estimate before App Thinning, which usually makes it smaller'
                  : report.kind == AppKind.aab
                      ? 'Upper estimate: Play also splits by screen density and language'
                      : 'Estimate of what Play would send this device type',
            ),
          if (_ios) ...[
            StatTile(label: 'Minimum iOS', value: report.minOsVersion ?? '—'),
            StatTile(label: 'Built with', value: report.builtWithSdk ?? '—'),
          ] else ...[
            StatTile(label: 'Minimum SDK', value: '${report.minSdk ?? '—'}'),
            StatTile(label: 'Target SDK', value: '${report.targetSdk ?? '—'}'),
            StatTile(label: 'Compile SDK', value: '${report.compileSdk ?? '—'}'),
          ],
        ],
      ),
      Panel(
        title: 'Findings',
        count: '${report.findings.length}',
        children: [
          if (report.findings.isEmpty) _muted('Nothing to report.'),
          for (final finding in report.findings) _finding(finding),
        ],
      ),
      if (report.notes.isNotEmpty)
        Panel(
          title: 'Could not be analyzed',
          children: [for (final note in report.notes) _muted(note)],
        ),
    ];
  }

  static (IconData, Color) _look(Severity severity) => switch (severity) {
        Severity.error => (Icons.error_outline, Palette.danger),
        Severity.warning => (Icons.warning_amber_rounded, Palette.warning),
        Severity.info => (Icons.info_outline, Palette.accent),
      };

  Widget _finding(Finding finding) {
    final (icon, color) = _look(finding.severity);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color, semanticLabel: finding.severity.name),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  finding.title,
                  style: const TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w600),
                ),
                _muted(finding.detail),
                if (finding.link != null)
                  SelectableText(
                    finding.link!,
                    style: const TextStyle(fontSize: AppText.caption, color: Palette.textMuted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------- size

  List<Widget> _size() {
    final categories = report.categories.values.toList()
      ..sort((a, b) => b.compressed - a.compressed);
    final total = categories.fold(0, (sum, c) => sum + c.compressed);
    final biggest = categories.isEmpty ? 0 : categories.first.compressed;
    Widget items(String title, List<SizedItem> list, {bool mono = true}) => Panel(
          title: title,
          count: '${list.length}',
          children: [
            for (final item in list)
              FigureRow(
                name: item.name,
                mono: mono,
                detail: item.size == item.compressed ? null : '${formatBytes(item.size)} unpacked',
                figure: formatBytes(item.compressed),
              ),
          ],
        );
    return [
      Panel(
        title: 'Where the space goes',
        count: formatBytes(total),
        children: [
          for (final category in categories)
            _SizeBar(item: category, total: total, biggest: biggest),
          const SizedBox(height: 6),
          _muted([
            'Sizes are what each part takes in the file.',
            if (report.undeliveredBytes > 0)
              'Another ${formatBytes(report.undeliveredBytes)} is build metadata and signatures '
                  'that devices never download.',
          ].join(' ')),
        ],
      ),
      items('Largest files', report.largest),
      if (report.assetFolders.isNotEmpty) items('Asset folders', report.assetFolders),
    ];
  }

  // ----------------------------------------------------------------- security

  List<Widget> _security() => _ios ? _iosSecurity() : _androidSecurity();

  List<Widget> _androidSecurity() {
    if (!report.manifestRead) return [_muted('The manifest could not be read.')];
    final permissions = [...report.permissions]..sort((a, b) {
        int rank(AppPermission p) => p.restricted ? 0 : (p.sensitive ? 1 : 2);
        return rank(a) != rank(b) ? rank(a) - rank(b) : a.name.compareTo(b.name);
      });
    String yesNo(bool? value, String absent) => value == null ? absent : (value ? 'yes' : 'no');
    return [
      Panel(
        title: 'Permissions',
        count: '${permissions.length}',
        children: [
          if (permissions.isEmpty) _muted('The app asks for none.'),
          for (final permission in permissions)
            FigureRow(
              name: permission.name,
              mono: true,
              detail: permission.note,
              trailing: permission.restricted
                  ? const StatusChip(label: 'Restricted', color: Palette.danger)
                  : permission.sensitive
                      ? const StatusChip(label: 'Sensitive', color: Palette.warning)
                      : null,
            ),
        ],
      ),
      Panel(
        title: 'Security settings',
        children: [
          Fact('Debuggable', report.debuggable ? 'yes' : 'no',
              color: report.debuggable ? Palette.danger : null),
          Fact('Cleartext traffic',
              yesNo(report.cleartextTraffic, 'not set (blocked from API 28)'),
              color: report.cleartextTraffic == true ? Palette.warning : null),
          Fact('Backup', yesNo(report.allowBackup, 'not set (allowed)')),
          Fact('Network config', report.networkSecurityConfig ? 'custom' : 'default'),
        ],
      ),
      Panel(
        title: 'Exported components',
        count: '${report.exported.length}',
        children: [
          if (report.exported.isEmpty)
            _muted('Only the launcher can be started by other apps.'),
          for (final component in report.exported)
            FigureRow(
              name: component.name,
              mono: true,
              detail: component.permission == null
                  ? '${component.type} · no permission required'
                  : '${component.type} · needs ${component.permission}',
              trailing: component.permission == null
                  ? const StatusChip(label: 'Open', color: Palette.warning)
                  : null,
            ),
        ],
      ),
    ];
  }

  List<Widget> _iosSecurity() {
    if (!report.manifestRead) return [_muted('Info.plist could not be read.')];
    return [
      Panel(
        title: 'Permission purpose texts',
        count: '${report.usageDescriptions.length}',
        children: [
          if (report.usageDescriptions.isEmpty) _muted('The app declares none.'),
          for (final entry in report.usageDescriptions.entries)
            Fact(
              entry.key.replaceFirst('NS', '').replaceFirst('UsageDescription', ''),
              entry.value.trim().isEmpty ? '(empty)' : entry.value,
              color: entry.value.trim().isEmpty ? Palette.danger : null,
            ),
        ],
      ),
      Panel(
        title: 'Transport security and background',
        children: [
          Fact('Arbitrary loads', report.atsArbitraryLoads ? 'allowed' : 'blocked',
              color: report.atsArbitraryLoads ? Palette.warning : null),
          Fact('Exception domains',
              report.atsExceptions.isEmpty ? 'none' : report.atsExceptions.join(', ')),
          Fact('Background modes',
              report.backgroundModes.isEmpty ? 'none' : report.backgroundModes.join(', ')),
          Fact('Privacy manifest', report.privacyManifest == true ? 'included' : 'not found'),
        ],
      ),
    ];
  }

  // ------------------------------------------------------------------ signing

  List<Widget> _signing() {
    final certificate = report.certificate;
    final profile = report.profile;
    final checks = StoreRules.checklist(report);
    String date(DateTime? value) =>
        value == null ? '—' : formatDateTime(value.toLocal()).split(' ').first;
    return [
      Panel(
        title: 'Store readiness',
        children: [
          for (final check in checks.entries) _check(check.key, check.value),
          if (checks.isEmpty) _muted('Nothing could be checked.'),
          const SizedBox(height: 4),
          _muted('These are common rejection reasons, not the whole review.'),
        ],
      ),
      Panel(
        title: 'Certificate',
        children: [
          if (certificate == null)
            _muted(report.signed ? 'Signed, but the certificate was not read.' : 'None found.')
          else ...[
            Fact('Subject', certificate.subject),
            Fact('Issuer', certificate.issuer),
            Fact('Valid', '${date(certificate.notBefore)} to ${date(certificate.notAfter)}'),
            Fact('SHA-256', certificate.sha256),
            Fact('Read from', certificate.scheme),
            const SizedBox(height: 4),
            _muted('Read from the file. The signature itself is not verified.'),
          ],
        ],
      ),
      if (profile != null)
        Panel(
          title: 'Provisioning profile',
          children: [
            Fact('Name', profile.name),
            Fact('Type', profile.type.label),
            Fact('Team', '${profile.teamName} (${profile.teamId})'),
            Fact('Expires', date(profile.expires)),
            if (profile.deviceCount > 0) Fact('Devices', '${profile.deviceCount}'),
            for (final entry in profile.entitlements.entries) Fact(entry.key, entry.value),
          ],
        ),
    ];
  }

  Widget _check(StoreCheck check, Severity? problem) {
    final (icon, color, word) = switch (problem) {
      Severity.error => (Icons.cancel_outlined, Palette.danger, 'Fails'),
      Severity.warning => (Icons.warning_amber_rounded, Palette.warning, 'Warning'),
      _ => (Icons.check_circle_outline, Palette.success, 'Passes'),
    };
    final details = report.findings
        .where((f) => f.check == check && f.severity != Severity.info)
        .map((f) => f.title)
        .join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(check.label, style: const TextStyle(fontSize: AppText.body)),
                if (details.isNotEmpty) _muted(details),
              ],
            ),
          ),
          Text(word, style: TextStyle(fontSize: AppText.small, fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }

  // ----------------------------------------------------------- native & assets

  List<Widget> _native() {
    final aot = _ios
        ? [
            for (final item in report.largest)
              if (item.name.endsWith('/Frameworks/App.framework/App'))
                ('arm64', item.size),
          ]
        : [
            for (final lib in report.nativeLibs)
              if (lib.name == 'libapp.so') (lib.abi, lib.size),
          ];
    return [
      if (aot.isNotEmpty)
        Panel(
          title: 'Compiled Dart (AOT)',
          children: [
            for (final (abi, size) in aot) FigureRow(name: abi, figure: formatBytes(size)),
          ],
        ),
      if (report.flutterDebug)
        Panel(
          title: 'Compiled Dart (AOT)',
          children: [_muted('A debug build carries the Dart kernel instead of compiled code.')],
        ),
      if (report.nativeLibs.isNotEmpty)
        Panel(
          title: 'Native libraries',
          count: '${report.nativeLibs.length}',
          children: [
            for (final lib in report.nativeLibs)
              FigureRow(
                name: '${lib.abi}/${lib.name}',
                mono: true,
                figure: formatBytes(lib.size),
                trailing: _pageChip(lib),
              ),
          ],
        ),
      if (report.dex.isNotEmpty)
        Panel(
          title: 'DEX files',
          count: '${formatCount(report.methodRefs)} method references',
          children: [
            for (final file in report.dex)
              FigureRow(
                name: file.name,
                mono: true,
                detail: '${formatCount(file.methodRefs)} methods · '
                    '${formatCount(file.fieldRefs)} fields · ${formatCount(file.classes)} classes',
                figure: formatBytes(file.size),
              ),
          ],
        ),
      if (report.frameworks.isNotEmpty)
        Panel(
          title: 'Embedded frameworks',
          count: '${report.frameworks.length}',
          children: [
            for (final item in report.frameworks)
              FigureRow(name: item.name, figure: formatBytes(item.size)),
          ],
        ),
      Panel(
        title: 'Fonts',
        count: '${report.fonts.length}',
        children: [
          if (report.fonts.isEmpty) _muted('No bundled fonts.'),
          for (final font in report.fonts)
            FigureRow(name: font.name, mono: true, figure: formatBytes(font.size)),
        ],
      ),
      Panel(
        title: 'Largest assets',
        count: '${report.assets.length}',
        children: [
          if (report.assets.isEmpty) _muted('No Flutter assets.'),
          for (final asset in report.assets)
            FigureRow(name: asset.name, mono: true, figure: formatBytes(asset.size)),
        ],
      ),
    ];
  }

  /// 16 KB readiness matters only for 64-bit code.
  Widget? _pageChip(NativeLibrary lib) {
    if (lib.abi != 'arm64-v8a' && lib.abi != 'x86_64') return null;
    final alignment = lib.loadAlignment;
    if (alignment == null) return const StatusChip(label: 'Unread', color: Palette.textSecondary);
    final problem = alignment < StoreRules.pageSize
        ? '${alignment ~/ 1024} KB aligned'
        : lib.zipAligned == false
            ? 'Zip unaligned'
            : lib.relroAligned == false
                ? 'RELRO unaligned'
                : null;
    return problem == null
        ? const StatusChip(label: '16 KB ok', color: Palette.success)
        : StatusChip(label: problem, color: Palette.warning);
  }
}

/// One ranked bar: its length is relative to the biggest part, so small parts
/// stay comparable; the share of the whole is written beside it.
class _SizeBar extends StatelessWidget {
  const _SizeBar({required this.item, required this.total, required this.biggest});

  final SizedItem item;
  final int total;
  final int biggest;

  @override
  Widget build(BuildContext context) {
    final share = total == 0 ? 0.0 : item.compressed / total;
    return Tooltip(
      message: '${item.name}: ${formatBytes(item.compressed)} in the file, '
          '${formatBytes(item.size)} unpacked, ${(share * 100).toStringAsFixed(1)}%',
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 120,
              child: Text(
                item.name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: AppText.small),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: biggest == 0 ? 0 : (item.compressed / biggest).clamp(0.004, 1.0),
                  child: Container(
                    height: 10,
                    decoration: const BoxDecoration(
                      color: Palette.accent,
                      borderRadius: BorderRadius.horizontal(right: Radius.circular(AppRadius.xs)),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 118,
              child: Text(
                '${formatBytes(item.compressed)} · ${(share * 100).round()}%',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: AppText.small, color: Palette.textSecondary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
