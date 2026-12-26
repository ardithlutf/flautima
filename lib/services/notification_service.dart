import 'dart:io';

/// Native macOS notifications via `osascript` (works from GUI and headless
/// launchd runs without requiring notification-center entitlements).
class NotificationService {
  static Future<void> notify(String title, String body, {String? subtitle}) async {
    final script = StringBuffer('display notification "${_escape(_clip(body))}"');
    script.write(' with title "${_escape(title)}"');
    if (subtitle != null && subtitle.isNotEmpty) {
      script.write(' subtitle "${_escape(subtitle)}"');
    }
    script.write(' sound name "Glass"');
    try {
      await Process.run('/usr/bin/osascript', ['-e', script.toString()]);
    } catch (_) {
      // Notifications are best-effort; never fail a build because of them.
    }
  }

  static String _clip(String value) {
    final singleLine = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    return singleLine.length <= 180 ? singleLine : '${singleLine.substring(0, 177)}...';
  }

  static String _escape(String value) {
    return value.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
  }
}
