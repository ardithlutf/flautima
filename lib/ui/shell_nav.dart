import 'package:flutter/widgets.dart';

enum ShellPage { dashboard, scheduler, history, analyze, settings }

enum SettingsSection { environments, credentials, general, uninstall }

/// Lets any page open another one.
class ShellNav extends InheritedWidget {
  const ShellNav({super.key, required this.open, required super.child});

  final void Function(ShellPage page, {SettingsSection? section}) open;

  static ShellNav? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ShellNav>();

  @override
  bool updateShouldNotify(ShellNav oldWidget) => false;
}

/// A request to scroll Settings to [section].
class SettingsTarget {
  SettingsTarget(this.section);

  final SettingsSection section;
}
