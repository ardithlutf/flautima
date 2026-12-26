import 'package:flutter/material.dart';

import '../theme.dart';

class SegmentOption<T> {
  const SegmentOption({required this.value, required this.label, this.icon});

  final T value;
  final String label;
  final IconData? icon;
}

/// Selected-pill prop rendered as a compact segmented control.
class SegmentBar<T> extends StatelessWidget {
  const SegmentBar({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final List<SegmentOption<T>> options;
  final T value;
  final ValueChanged<T> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Palette.bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final option in options)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1),
              child: Material(
                color: option.value == value ? Palette.accent.withValues(alpha: 0.16) : Colors.transparent,
                borderRadius: BorderRadius.circular(7),
                child: InkWell(
                  onTap: enabled ? () => onChanged(option.value) : null,
                  borderRadius: BorderRadius.circular(7),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (option.icon != null) ...[
                          Icon(
                            option.icon,
                            size: 14,
                            color: option.value == value ? Palette.accent : Palette.textSecondary,
                          ),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          option.label,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: option.value == value ? FontWeight.w700 : FontWeight.w500,
                            color: option.value == value ? Palette.accent : Palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
