/// Shared display formatters.
String formatDuration(Duration duration) {
  if (duration.inHours > 0) {
    return '${duration.inHours}h ${duration.inMinutes.remainder(60)}m ${duration.inSeconds.remainder(60)}s';
  }
  if (duration.inMinutes > 0) {
    return '${duration.inMinutes}m ${duration.inSeconds.remainder(60)}s';
  }
  final seconds = duration.inMilliseconds / 1000;
  return '${seconds.toStringAsFixed(seconds < 10 ? 1 : 0)}s';
}

String relativeTime(DateTime? time, {DateTime? now}) {
  if (time == null) return 'never';
  final reference = now ?? DateTime.now();
  final diff = reference.difference(time);
  final future = diff.isNegative;
  final abs = future ? -diff : diff;
  String label;
  if (abs.inSeconds < 45) {
    label = 'just now';
  } else if (abs.inMinutes < 60) {
    label = '${abs.inMinutes}m';
  } else if (abs.inHours < 24) {
    label = '${abs.inHours}h';
  } else if (abs.inDays < 30) {
    label = '${abs.inDays}d';
  } else if (abs.inDays < 365) {
    label = '${(abs.inDays / 30).floor()}mo';
  } else {
    label = '${(abs.inDays / 365).floor()}y';
  }
  if (label == 'just now') return label;
  return future ? 'in $label' : '$label ago';
}

String formatDateTime(DateTime? time) {
  if (time == null) return '—';
  String p(int v) => v.toString().padLeft(2, '0');
  return '${time.year}-${p(time.month)}-${p(time.day)} ${p(time.hour)}:${p(time.minute)}';
}

String formatClock(DateTime time) {
  String p(int v) => v.toString().padLeft(2, '0');
  return '${p(time.hour)}:${p(time.minute)}:${p(time.second)}';
}

/// `1536` → `1.5 KB`. Uses 1024 steps, like Android's APK Analyzer.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB'];
  var value = bytes / 1024;
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(value < 100 ? 1 : 0)} ${units[unit]}';
}

/// `78167` → `78,167`.
String formatCount(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}
