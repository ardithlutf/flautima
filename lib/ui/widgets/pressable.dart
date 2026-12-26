import 'package:flutter/material.dart';

import '../theme.dart';

/// A clickable area with hover, a keyboard focus ring and screen reader
/// semantics. Use it instead of a bare `InkWell`.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    required this.onTap,
    this.radius = AppRadius.md,
    this.color = Palette.none,
    this.selected,
    this.expanded,
    this.exclusive = false,
    this.label,
    this.tooltip,
  });

  final Widget child;
  final VoidCallback? onTap;
  final double radius;
  final Color color;

  /// For tabs, segments and list rows: whether this is the chosen one.
  final bool? selected;

  /// Whether selecting this deselects its neighbours, like a radio button.
  final bool exclusive;

  /// For disclosure rows: whether the content is showing.
  final bool? expanded;

  /// Spoken instead of the child's own text; needed when it is only an icon.
  final String? label;
  final String? tooltip;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(widget.radius);
    Widget content = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: _focused ? Border.all(color: Palette.focusRing, width: 2) : null,
      ),
      child: widget.child,
    );
    if (widget.label != null) content = ExcludeSemantics(child: content);
    content = Semantics(
      container: true,
      button: true,
      enabled: widget.onTap != null,
      selected: widget.selected,
      expanded: widget.expanded,
      inMutuallyExclusiveGroup: widget.exclusive ? true : null,
      label: widget.label,
      child: Material(
        color: widget.color,
        borderRadius: radius,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: radius,
          focusColor: Palette.none,
          onFocusChange: (focused) => setState(() => _focused = focused),
          child: content,
        ),
      ),
    );
    final tooltip = widget.tooltip;
    if (tooltip == null) return content;
    return Tooltip(message: tooltip, excludeFromSemantics: widget.label == tooltip, child: content);
  }
}

/// A compact icon-only button; [tooltip] is also its spoken name.
class IconAction extends StatelessWidget {
  const IconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.color = Palette.textSecondary,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      radius: AppRadius.sm,
      label: tooltip,
      tooltip: tooltip,
      child: Padding(
        padding: const EdgeInsets.all(AppSpace.sm),
        child: Icon(icon, size: 16, color: onTap == null ? Palette.textMuted : color),
      ),
    );
  }
}
