import 'package:flutter/material.dart';

import '../../models/build_record.dart';
import '../theme.dart';

class StatusChip extends StatelessWidget {
  const StatusChip({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.tooltip,
  });

  final String label;
  final Color color;
  final IconData? icon;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.full),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: AppText.small,
              fontWeight: FontWeight.w600,
              color: color,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
    if (tooltip == null) return chip;
    return Tooltip(message: tooltip!, child: chip);
  }
}

Color runStatusColor(String status) => switch (status) {
      RunStatus.success => Palette.success,
      RunStatus.failed => Palette.danger,
      RunStatus.cancelled => Palette.warning,
      RunStatus.queued => Palette.textMuted,
      RunStatus.running => Palette.accent,
      _ => Palette.textSecondary,
    };

/// Tells statuses apart without relying on color.
IconData runStatusIcon(String status) => switch (status) {
      RunStatus.success => Icons.check_circle_outline,
      RunStatus.failed => Icons.error_outline,
      RunStatus.cancelled => Icons.block,
      RunStatus.queued => Icons.hourglass_empty,
      RunStatus.running => Icons.autorenew,
      _ => Icons.article_outlined,
    };

class RunStatusChip extends StatelessWidget {
  const RunStatusChip({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    switch (status) {
      case RunStatus.success:
        return const StatusChip(label: 'Success', color: Palette.success, icon: Icons.check_circle_outline);
      case RunStatus.failed:
        return const StatusChip(label: 'Failed', color: Palette.danger, icon: Icons.error_outline);
      case RunStatus.cancelled:
        return const StatusChip(label: 'Cancelled', color: Palette.warning, icon: Icons.block);
      case RunStatus.queued:
        return const StatusChip(label: 'Queued', color: Palette.textMuted, icon: Icons.hourglass_empty);
      case RunStatus.running:
        return const StatusChip(label: 'Running', color: Palette.accent, icon: Icons.autorenew);
      default:
        return StatusChip(label: status, color: Palette.textSecondary);
    }
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.color,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsets padding;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? Palette.surface,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: borderColor ?? Palette.border),
      ),
      child: child,
    );
  }
}

class EmptyHint extends StatelessWidget {
  const EmptyHint({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: Palette.textMuted),
            const SizedBox(height: 14),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

/// Human-readable error card shown alongside the raw terminal log (PRD §5).
class ErrorCard extends StatelessWidget {
  const ErrorCard({super.key, required this.headline, this.suggestion});

  final String headline;
  final String? suggestion;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Palette.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: Palette.danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline, color: Palette.danger, size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  style: const TextStyle(
                    color: Palette.danger,
                    fontWeight: FontWeight.w700,
                    fontSize: AppText.body,
                  ),
                ),
                if (suggestion != null && suggestion!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    suggestion!,
                    style: const TextStyle(color: Palette.text, fontSize: AppText.body, height: 1.4),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
