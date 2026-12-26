import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/app_controller.dart';
import '../models/app_state.dart';
import '../models/build_record.dart';
import '../models/firebase_release.dart';
import '../util/format.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/log_view.dart';

Color _statusColor(String status) => switch (status) {
      RunStatus.success => Palette.success,
      RunStatus.failed => Palette.danger,
      RunStatus.cancelled => Palette.warning,
      RunStatus.queued => Palette.textMuted,
      _ => Palette.accent,
    };

/// AUT-5: live log panel with one tab per run, search, copy, cancel and
/// artifacts. Drag its top edge to resize it.
class LogDrawer extends StatefulWidget {
  const LogDrawer({super.key});

  static const double defaultHeight = 290;
  static const double minHeight = 140;

  /// Room always left for the page above.
  static const double pageReserve = 160;

  static const Key resizeHandle = Key('log-resize-handle');
  static const double _handleHeight = 7;
  static const double _headerHeight = 42;

  @override
  State<LogDrawer> createState() => _LogDrawerState();
}

class _LogDrawerState extends State<LogDrawer> {
  final TextEditingController _search = TextEditingController();
  bool _expanded = true;
  String _query = '';

  /// Set while dragging; the saved height applies otherwise.
  double? _dragHeight;
  Timer? _clock;

  /// Scrolls the selected tab into view when the selection changes.
  final GlobalKey _selectedTab = GlobalKey();
  String? _shownRun;

  void _revealTab(String runId) {
    if (runId == _shownRun) return;
    _shownRun = runId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final tab = _selectedTab.currentContext;
      if (mounted && tab != null) Scrollable.ensureVisible(tab, alignment: 0.5);
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _search.dispose();
    super.dispose();
  }

  /// Ticks the elapsed times, only while something is queued or running.
  void _syncClock(bool pending) {
    if (pending) {
      _clock ??= Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    } else {
      _clock?.cancel();
      _clock = null;
    }
  }

  Future<void> _copyLog(ActiveRun run) async {
    await Clipboard.setData(ClipboardData(text: run.lines.map((line) => line.text).join('\n')));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Log copied to clipboard'),
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: 2),
    ));
  }

  Widget _iconButton(IconData icon, String tooltip, Color color, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(padding: const EdgeInsets.all(7), child: Icon(icon, size: 17, color: color)),
      ),
    );
  }

  /// Short enough for several tabs to fit; the tooltip has the full title.
  String _tabLabel(ActiveRun run, {required bool showProject}) {
    if (run.fromHistory) return run.title;
    final kind = switch (run.kind) {
      RunKind.apk => 'APK',
      RunKind.androidUpload => 'Play',
      RunKind.iosUpload => 'TestFlight',
      RunKind.firebaseUpload =>
        run.variant == FirebaseRelease.ios ? 'Firebase iOS' : 'Firebase Android',
      RunKind.scheduledJob => 'Scheduled',
      _ => run.kind,
    };
    final state = run.isQueued
        ? 'queued'
        : run.isRunning || run.status == RunStatus.success
            ? formatDuration(run.duration)
            : run.status;
    return [
      if (showProject && run.projectName.isNotEmpty) run.projectName,
      kind,
      run.environmentLabel,
      state,
    ].join(' · ');
  }

  Widget _tab(AppController controller, ActiveRun run, {required bool showProject}) {
    final selected = identical(run, controller.activeRun);
    return Padding(
      key: selected ? _selectedTab : null,
      padding: const EdgeInsets.only(right: 4),
      child: Tooltip(
        message: '${run.title} — ${run.status}',
        waitDuration: const Duration(milliseconds: 500),
        child: InkWell(
          onTap: () => controller.selectRun(run),
          borderRadius: BorderRadius.circular(7),
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: selected ? Palette.surface : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: selected ? Palette.border : Colors.transparent),
            ),
            child: Row(children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: _statusColor(run.status), shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: Text(
                  _tabLabel(run, showProject: showProject),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? Palette.text : Palette.textSecondary,
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _header(AppController controller, ActiveRun run) {
    final tabs = [
      ...controller.runs,
      if (!controller.runs.contains(run)) run,
    ];
    final showProject = tabs.map((r) => r.projectName).where((n) => n.isNotEmpty).toSet().length > 1;
    return Container(
      height: LogDrawer._headerHeight,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      color: Palette.surfaceHigh,
      child: Row(children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final tab in tabs) _tab(controller, tab, showProject: showProject),
            ]),
          ),
        ),
        if (run.isPending)
          _iconButton(
              Icons.stop_circle_outlined,
              run.isQueued ? 'Remove from the queue' : 'Cancel running process (SIGTERM → SIGKILL)',
              Palette.danger,
              () => controller.cancelRun(run)),
        if (_expanded) ...[
          const SizedBox(width: 8),
          SizedBox(
            width: 160,
            child: TextField(
              controller: _search,
              onChanged: (value) => setState(() => _query = value),
              style: const TextStyle(fontSize: 12),
              decoration: const InputDecoration(
                hintText: 'Search log…',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 9, vertical: 8),
              ),
            ),
          ),
          const SizedBox(width: 4),
          _iconButton(Icons.copy_all_outlined, 'Copy log to clipboard', Palette.textSecondary,
              () => _copyLog(run)),
          if (run.logFile != null)
            _iconButton(Icons.folder_open_outlined, 'Reveal log file in Finder', Palette.textSecondary,
                () => controller.revealPath(run.logFile!.path)),
        ],
        _iconButton(
            _expanded ? Icons.expand_more : Icons.expand_less,
            _expanded ? 'Collapse log' : 'Expand log',
            Palette.textSecondary,
            () => setState(() => _expanded = !_expanded)),
        if (!controller.hasPendingRuns)
          _iconButton(Icons.close, 'Close log drawer', Palette.textSecondary, controller.closeLogDrawer),
      ]),
    );
  }

  Widget _details(AppController controller, ActiveRun run) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (run.errorHeadline != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
              child: ErrorCard(headline: run.errorHeadline!, suggestion: run.errorSuggestion),
            ),
          if (run.artifacts.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final artifact in run.artifacts)
                      ActionChip(
                        avatar: const Icon(Icons.inventory_2_outlined, size: 14, color: Palette.success),
                        label: Text(artifact.split('/').last, style: const TextStyle(fontSize: 11.5)),
                        backgroundColor: Palette.surfaceHigh,
                        side: const BorderSide(color: Palette.border),
                        onPressed: () => controller.revealPath(artifact),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _handle(AppController controller, double height, double maxHeight) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        key: LogDrawer.resizeHandle,
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (_) => setState(() => _dragHeight = height),
        onVerticalDragUpdate: (details) => setState(() {
          _dragHeight = ((_dragHeight ?? height) - details.delta.dy)
              .clamp(LogDrawer.minHeight, maxHeight);
        }),
        onVerticalDragEnd: (_) async {
          final dragged = _dragHeight;
          if (dragged == null) return;
          await controller.setSetting(SettingKeys.logPanelHeight, '${dragged.round()}');
          if (mounted) setState(() => _dragHeight = null);
        },
        onDoubleTap: () {
          setState(() => _dragHeight = null);
          controller.setSetting(SettingKeys.logPanelHeight, '${LogDrawer.defaultHeight.round()}');
        },
        child: Container(
          height: LogDrawer._handleHeight,
          color: Palette.surfaceHigh,
          alignment: Alignment.center,
          child: Container(
            width: 36,
            height: 3,
            decoration: BoxDecoration(
              color: Palette.textMuted.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final run = controller.activeRun;
    if (run == null || !controller.logDrawerOpen) {
      _syncClock(false);
      return const SizedBox.shrink();
    }
    _syncClock(controller.hasPendingRuns);
    _revealTab(run.id);

    final maxHeight = math.max(
        LogDrawer.minHeight, MediaQuery.sizeOf(context).height - LogDrawer.pageReserve);
    final saved = controller.state
        .settingInt(SettingKeys.logPanelHeight, fallback: LogDrawer.defaultHeight.round());
    // Clamped on every build, so a smaller window shrinks the panel.
    final height = (_dragHeight ?? saved.toDouble()).clamp(LogDrawer.minHeight, maxHeight);

    return Container(
      height: _expanded ? height : LogDrawer._headerHeight + 1,
      decoration: const BoxDecoration(
        color: Palette.surface,
        border: Border(top: BorderSide(color: Palette.border)),
      ),
      child: Column(children: [
        if (_expanded) _handle(controller, height, maxHeight),
        _header(controller, run),
        if (_expanded)
          Expanded(
            child: Column(children: [
              if (run.errorHeadline != null || run.artifacts.isNotEmpty)
                Flexible(child: _details(controller, run)),
              Expanded(
                child: ListenableBuilder(
                  listenable: run.log,
                  builder: (context, _) => run.log.loading
                      ? const Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : LogView(
                          key: ValueKey(run.id),
                          lines: run.lines,
                          revision: run.log.revision,
                          search: _query,
                          autoScroll: run.isPending,
                          emptyText: run.fromHistory
                              ? 'This log file is empty.'
                              : run.isQueued
                                  ? 'Waiting for a free build slot…'
                                  : 'Waiting for output…',
                        ),
                ),
              ),
            ]),
          ),
      ]),
    );
  }
}
