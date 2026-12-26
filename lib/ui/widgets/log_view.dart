import 'package:flutter/material.dart';

import '../../services/process_runner.dart';
import '../theme.dart';

/// Monospace terminal output with search filtering. While [autoScroll] is on it
/// follows new lines, until the reader scrolls up.
class LogView extends StatefulWidget {
  const LogView({
    super.key,
    required this.lines,
    this.revision,
    this.search = '',
    this.autoScroll = true,
    this.emptyText = 'No output yet.',
  });

  final List<LogLine> lines;

  /// Changes whenever [lines] does; defaults to its length.
  final int? revision;
  final String search;
  final bool autoScroll;
  final String emptyText;

  @override
  State<LogView> createState() => _LogViewState();
}

class _LogViewState extends State<LogView> {
  /// This close to the end still counts as following.
  static const double _slack = 24;

  final ScrollController _scroll = ScrollController();
  double _lastOffset = 0;
  bool _follow = true;

  /// The list is often the same mutated object, so remember what was drawn.
  late int _revision;

  int get _currentRevision => widget.revision ?? widget.lines.length;

  @override
  void initState() {
    super.initState();
    _revision = _currentRevision;
    _scroll.addListener(_onScroll);
    if (widget.autoScroll) _scheduleJump();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LogView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final revision = _currentRevision;
    // oldWidget covers the last lines of a run that has just finished.
    final live = widget.autoScroll || oldWidget.autoScroll;
    if (revision != _revision && live && _follow) _scheduleJump();
    _revision = revision;
  }

  void _onScroll() {
    final position = _scroll.position;
    final atEnd = position.pixels >= position.maxScrollExtent - _slack;
    // Flautima only ever scrolls down, so moving up is the reader's doing.
    final follow = atEnd || (_follow && position.pixels >= _lastOffset);
    _lastOffset = position.pixels;
    if (follow != _follow) setState(() => _follow = follow);
  }

  /// Line heights vary, so the end is only an estimate until laid out.
  void _scheduleJump([int attempts = 4]) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || !_follow) return;
      final position = _scroll.position;
      if (position.pixels >= position.maxScrollExtent) return;
      _scroll.jumpTo(position.maxScrollExtent);
      if (attempts > 1) _scheduleJump(attempts - 1);
    });
  }

  void _jumpToLatest() {
    setState(() => _follow = true);
    _scheduleJump();
  }

  Color _colorFor(LogLine line) {
    final text = line.text;
    if (line.stream == 'stderr') return Palette.danger;
    if (text.contains('✗')) return Palette.danger;
    if (text.startsWith(r'$ ')) return Palette.accent;
    if (text.startsWith('▸') || text.startsWith('▶')) return Palette.purple;
    if (text.startsWith('✓')) return Palette.success;
    if (text.startsWith('⚠') || text.startsWith('⏹') || text.startsWith('⏱')) return Palette.warning;
    if (text.startsWith('↳')) return Palette.textMuted;
    if (text.startsWith('Flautima')) return Palette.accent;
    return Palette.text;
  }

  @override
  Widget build(BuildContext context) {
    final query = widget.search.trim().toLowerCase();
    final filtered = query.isEmpty
        ? widget.lines
        : widget.lines.where((line) => line.text.toLowerCase().contains(query)).toList();

    if (filtered.isEmpty) {
      return Center(
        child: Text(
          query.isEmpty ? widget.emptyText : 'No lines match "$query".',
          style: const TextStyle(color: Palette.textMuted, fontSize: AppText.small),
        ),
      );
    }

    return Stack(
      children: [
        Positioned.fill(
          child: Scrollbar(
            controller: _scroll,
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              itemCount: filtered.length,
              itemBuilder: (context, index) {
                final line = filtered[index];
                return SelectableText(
                  line.text.isEmpty ? ' ' : line.text,
                  style: TextStyle(
                    fontFamily: Palette.monoFamily,
                    fontSize: AppText.small,
                    height: 1.4,
                    color: _colorFor(line),
                  ),
                );
              },
            ),
          ),
        ),
        if (!_follow && widget.autoScroll)
          Positioned(
            right: 18,
            bottom: 10,
            child: FilledButton.icon(
              onPressed: _jumpToLatest,
              icon: const Icon(Icons.arrow_downward, size: 14),
              label: const Text('Jump to latest'),
            ),
          ),
      ],
    );
  }
}
