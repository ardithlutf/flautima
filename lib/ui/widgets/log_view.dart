import 'package:flutter/material.dart';

import '../../services/process_runner.dart';
import '../theme.dart';

/// Monospace, auto-scrolling terminal output with search filtering.
class LogView extends StatefulWidget {
  const LogView({
    super.key,
    required this.lines,
    this.search = '',
    this.autoScroll = true,
    this.emptyText = 'No output yet.',
  });

  final List<LogLine> lines;
  final String search;
  final bool autoScroll;
  final String emptyText;

  @override
  State<LogView> createState() => _LogViewState();
}

class _LogViewState extends State<LogView> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LogView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.autoScroll && widget.lines.length != oldWidget.lines.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToEnd());
    }
  }

  void _jumpToEnd() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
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
          style: const TextStyle(color: Palette.textMuted, fontSize: 12),
        ),
      );
    }

    return Scrollbar(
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
              fontSize: 11.5,
              height: 1.4,
              color: _colorFor(line),
            ),
          );
        },
      ),
    );
  }
}
