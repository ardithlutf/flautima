import 'package:flutter/material.dart';

import '../theme.dart';

/// Caption above a form control. Prefer [LabeledField], which also names the
/// control for screen readers.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: AppText.small,
          fontWeight: FontWeight.w600,
          color: Palette.textSecondary,
        ),
      ),
    );
  }
}

/// One form control under its label, read out as a single element.
class LabeledField extends StatelessWidget {
  const LabeledField({super.key, required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [FieldLabel(label), child]),
    );
  }
}

/// Compact labelled switch row.
class ToggleRow extends StatelessWidget {
  const ToggleRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w600),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: const TextStyle(fontSize: AppText.small, color: Palette.textMuted),
                    ),
                ],
              ),
            ),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

/// Compact dropdown styled to match the dark input fields.
class AppDropdown<T> extends StatelessWidget {
  const AppDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    this.enabled = true,
  });

  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: Palette.bg,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: Palette.controlBorder),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          items: items,
          onChanged: enabled ? onChanged : null,
          dropdownColor: Palette.surfaceHigh,
          isDense: true,
          isExpanded: true,
          style: TextStyle(fontSize: AppText.body, color: enabled ? Palette.text : Palette.textMuted),
          icon: const Icon(Icons.expand_more, size: 18, color: Palette.textSecondary),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
      ),
    );
  }
}

/// Monospace text style for paths and identifiers.
const TextStyle monoText = TextStyle(fontFamily: Palette.monoFamily, fontSize: AppText.small);
