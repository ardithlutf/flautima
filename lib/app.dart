import 'package:flutter/material.dart';

import 'core/app_controller.dart';
import 'ui/app_shell.dart';
import 'ui/theme.dart';

/// Provides the [AppController] to the widget tree and rebuilds dependants
/// whenever it notifies.
class AppScope extends InheritedNotifier<AppController> {
  const AppScope({super.key, required AppController controller, required super.child})
      : super(notifier: controller);

  static AppController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope is missing above this widget');
    return scope!.notifier!;
  }

  static AppController read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope is missing above this widget');
    return scope!.notifier!;
  }
}

class FlautimaApp extends StatelessWidget {
  const FlautimaApp({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    // Above the Navigator, so dialogs (which are routes) can reach it too.
    return AppScope(
      controller: controller,
      child: MaterialApp(
        title: 'Flautima',
        debugShowCheckedModeBanner: false,
        theme: buildFlautimaTheme(),
        home: const AppShell(),
      ),
    );
  }
}
