import 'package:flutter/material.dart';

import '../../core/analysis_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/pressable.dart';

/// Shows [loadable]: progress, the error with a retry, or its data.
class LoadableView<T> extends StatelessWidget {
  const LoadableView({
    super.key,
    required this.loadable,
    required this.loadingLabel,
    required this.onRetry,
    required this.builder,
  });

  final Loadable<T> loadable;
  final String loadingLabel;
  final VoidCallback onRetry;
  final Widget Function(T data) builder;

  @override
  Widget build(BuildContext context) {
    final data = loadable.data;
    if (data != null) {
      return Column(
        children: [
          // Old results stay readable while they are read again.
          SizedBox(height: 2, child: loadable.loading ? const LinearProgressIndicator() : null),
          Expanded(child: builder(data)),
        ],
      );
    }
    final error = loadable.error;
    if (error != null) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ErrorCard(headline: 'Analysis failed', suggestion: error),
                const SizedBox(height: 14),
                OutlinedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh, size: 15),
                  label: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 14),
          Text(loadingLabel, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// A headline number with its caption; with [onTap] it is a filter.
class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.label, required this.value, this.color, this.tooltip, this.onTap, this.selected = false});

  final String label;
  final String value;
  final Color? color;
  final String? tooltip;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final tile = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: Palette.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: selected
              ? Palette.accent
              : onTap == null
                  ? Palette.border
                  : Palette.controlBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: TextStyle(fontSize: AppText.title, fontWeight: FontWeight.w700, color: color ?? Palette.text),
          ),
          Text(label, style: const TextStyle(fontSize: AppText.caption, color: Palette.textMuted)),
        ],
      ),
    );
    if (onTap != null) {
      return Pressable(
        onTap: onTap,
        radius: AppRadius.lg,
        selected: selected,
        tooltip: tooltip,
        child: tile,
      );
    }
    return tooltip == null ? tile : Tooltip(message: tooltip!, child: tile);
  }
}

/// A titled card; [count] sits beside the title.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.title, required this.children, this.count});

  final String title;
  final String? count;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Flexible(child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
              if (count != null) ...[
                const SizedBox(width: 8),
                Text(count!, style: const TextStyle(fontSize: AppText.small, color: Palette.textMuted)),
              ],
            ],
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }
}

/// `label   value`, with the value selectable.
class Fact extends StatelessWidget {
  const Fact(this.label, this.value, {super.key, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 150,
            child: Text(label, style: const TextStyle(fontSize: AppText.small, color: Palette.textMuted)),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(fontSize: AppText.body, color: color ?? Palette.text),
            ),
          ),
        ],
      ),
    );
  }
}

/// A name with a figure at the end of the line.
class FigureRow extends StatelessWidget {
  const FigureRow({
    super.key,
    required this.name,
    this.figure = '',
    this.detail,
    this.onTap,
    this.trailing,
    this.mono = false,
  });

  final String name;
  final String figure;
  final String? detail;
  final VoidCallback? onTap;
  final Widget? trailing;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: mono ? AppText.small : AppText.body,
                    fontFamily: mono ? Palette.monoFamily : null,
                    color: onTap == null ? Palette.text : Palette.accent,
                  ),
                ),
                if (detail != null)
                  Text(
                    detail!,
                    style: const TextStyle(fontSize: AppText.caption, color: Palette.textMuted),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
          if (figure.isNotEmpty) ...[
            const SizedBox(width: 12),
            Text(figure, style: const TextStyle(fontSize: AppText.small, color: Palette.textSecondary)),
          ],
        ],
      ),
    );
    // The full name, for the ones that were cut short.
    final named = Tooltip(message: name, child: row);
    return onTap == null
        ? named
        : Pressable(onTap: onTap, radius: AppRadius.sm, child: named);
  }
}

/// The compact search box used by the analysis views.
class SearchField extends StatelessWidget {
  const SearchField({super.key, required this.hint, required this.onChanged, this.controller});

  final String hint;
  final ValueChanged<String> onChanged;
  final TextEditingController? controller;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      style: const TextStyle(fontSize: AppText.body),
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: const Icon(Icons.search, size: 16, color: Palette.textMuted),
        prefixIconConstraints: const BoxConstraints(minWidth: 34, minHeight: 0),
      ),
    );
  }
}
