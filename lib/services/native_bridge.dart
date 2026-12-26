import 'dart:io';

import 'package:flutter/services.dart';

/// Thin Dart wrapper around the Swift `flautima/native` MethodChannel.
class NativeBridge {
  static const MethodChannel channel = MethodChannel('flautima/native');

  static bool get isMacOS => Platform.isMacOS;

  static Future<String?> pickDirectory({String? initialDirectory, String? message}) async {
    return _invoke<String>('pickDirectory', {
      'initialDirectory': ?initialDirectory,
      'message': ?message,
    });
  }

  static Future<String?> pickFile({String? initialDirectory, String? message}) async {
    return _invoke<String>('pickFile', {
      'initialDirectory': ?initialDirectory,
      'message': ?message,
    });
  }

  static Future<void> revealInFinder(String path) async {
    await _invoke<void>('revealInFinder', {'path': path});
  }

  static Future<void> openExternal(String path) async {
    await _invoke<void>('openExternal', {'path': path});
  }

  static Future<List<String>> launchArguments() async {
    final args = await _invoke<List<Object?>>('getLaunchArguments', const {});
    return args?.map((e) => e.toString()).toList() ?? const [];
  }

  /// Moves [path] (usually the running `.app` bundle) to the Trash.
  static Future<bool> trashPath(String path) async {
    if (!isMacOS) return false;
    try {
      final moved = await channel.invokeMethod<bool>('trashPath', {'path': path});
      if (moved != null) return moved;
    } on MissingPluginException {
      // Fall through to the osascript fallback.
    } on PlatformException {
      // Fall through to the osascript fallback.
    }
    try {
      final escaped = path.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
      final result = await Process.run(
        '/usr/bin/osascript',
        ['-e', 'tell application "Finder" to delete POSIX file "$escaped"'],
      );
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<T?> _invoke<T>(String method, Map<String, dynamic> args) async {
    if (!isMacOS) return null;
    try {
      return await channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
