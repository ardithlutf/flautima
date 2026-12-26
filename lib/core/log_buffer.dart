import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/process_runner.dart';

/// The output of one run. Only the log view listens, so new lines do not
/// rebuild the rest of the app.
class LogBuffer extends ChangeNotifier {
  static const int maxLines = 4000;

  /// Lines arriving within this window are drawn together.
  static const Duration batch = Duration(milliseconds: 200);

  final List<LogLine> lines = [];

  /// Changes with every update, also when old lines are trimmed.
  int revision = 0;

  /// A stored log is still being read from disk.
  bool loading = false;

  Timer? _timer;

  void add(LogLine line) {
    if (lines.length > maxLines) lines.removeRange(0, 1000);
    lines.add(line);
    revision++;
    _timer ??= Timer(batch, flush);
  }

  /// Fills the buffer with a stored log.
  void load(Iterable<String> stored) {
    lines.addAll(stored.map(LogLine.new));
    loading = false;
    revision++;
    flush();
  }

  void flush() {
    cancel();
    notifyListeners();
  }

  /// Drops a pending update without delivering it.
  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
