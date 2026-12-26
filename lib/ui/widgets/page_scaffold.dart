import 'package:flutter/material.dart';

import '../theme.dart';

/// Title, one-line purpose and actions above a page's content.
class PageScaffold extends StatelessWidget {
  const PageScaffold({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.xl, AppSpace.xl, AppSpace.xl, AppSpace.md),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(title, style: Theme.of(context).textTheme.titleLarge),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: AppText.body, color: Palette.textSecondary, height: 1.45),
                      ),
                  ],
                ),
              ),
              for (final action in actions) ...[const SizedBox(width: AppSpace.sm), action],
            ],
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}
