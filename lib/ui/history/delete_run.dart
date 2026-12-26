import 'package:flutter/material.dart';

import '../../app.dart';
import '../widgets/dialogs.dart';
import '../widgets/notice.dart';

/// Confirms, then deletes one run and its log, with Undo.
Future<void> confirmDeleteRun(BuildContext context, {required String runId, required String title}) async {
  final controller = AppScope.read(context);
  final messenger = ScaffoldMessenger.of(context);
  final ok = await confirmAction(
    context,
    title: 'Delete this log?',
    message: '“$title” is removed from History and its log file is deleted. '
        'Built files are kept.',
    confirmLabel: 'Delete log',
    danger: true,
  );
  if (!ok) return;
  try {
    final undo = await controller.deleteRun(runId);
    if (undo == null) return;
    showNoticeOn(messenger, 'Log deleted.', onUndo: () async {
      try {
        await undo();
      } catch (error) {
        showNoticeOn(messenger, 'Could not restore the log: $error', error: true);
      }
    });
  } catch (error) {
    showNoticeOn(messenger, 'Could not delete the log: $error', error: true);
  }
}
