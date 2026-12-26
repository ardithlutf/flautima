import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Keyboard shortcuts that work wherever the focus is, while this page is on
/// top: an open dialog turns them off.
class KeyBindings extends StatefulWidget {
  const KeyBindings({super.key, required this.bindings, required this.child});

  final Map<SingleActivator, VoidCallback> bindings;
  final Widget child;

  @override
  State<KeyBindings> createState() => _KeyBindingsState();
}

class _KeyBindingsState extends State<KeyBindings> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handle);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handle);
    super.dispose();
  }

  bool _handle(KeyEvent event) {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    for (final entry in widget.bindings.entries) {
      if (entry.key.accepts(event, HardwareKeyboard.instance)) {
        entry.value();
        return true;
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    ModalRoute.of(context); // Also registers the lookup used by [_handle].
    return widget.child;
  }
}
