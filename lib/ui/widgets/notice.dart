import 'package:flutter/material.dart';

import '../theme.dart';

/// A short message at the bottom of the window. Errors stay longer, and
/// [onUndo] adds an Undo button.
void showNotice(BuildContext context, String message, {bool error = false, VoidCallback? onUndo}) =>
    showNoticeOn(ScaffoldMessenger.of(context), message, error: error, onUndo: onUndo);

/// For callers that had to take the messenger before an `await`.
void showNoticeOn(
  ScaffoldMessengerState messenger,
  String message, {
  bool error = false,
  VoidCallback? onUndo,
}) {
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      duration: Duration(seconds: error || onUndo != null ? 8 : 3),
      persist: false,
      content: Row(children: [
        Icon(
          error ? Icons.error_outline : Icons.check_circle_outline,
          size: 16,
          color: error ? Palette.danger : Palette.success,
        ),
        const SizedBox(width: AppSpace.sm),
        Expanded(child: Text(message)),
      ]),
      action: onUndo == null ? null : SnackBarAction(label: 'Undo', onPressed: onUndo),
    ));
}
