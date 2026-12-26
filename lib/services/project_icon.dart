import 'dart:convert';
import 'dart:io';

import '../core/app_paths.dart';

/// Finds the launcher icon among the project's own files. Read-only, and
/// synchronous because it only lists a few folders; callers keep the answer.
class ProjectIcon {
  /// The best raster icon for [flavor], or null when the project has none.
  ///
  /// A flavor's own icon wins over the shared one. iOS comes first: its icons
  /// are full squares, which look right with any corner radius.
  static File? find(String projectPath, {String flavor = ''}) {
    final wanted = flavor.trim();
    try {
      if (wanted.isNotEmpty) {
        final own = _appIconSet(projectPath, 'ios', wanted) ?? _android(projectPath, wanted);
        if (own != null) return own;
      }
      return _appIconSet(projectPath, 'ios', '') ??
          _android(projectPath, 'main') ??
          _appIconSet(projectPath, 'macos', '') ??
          _existing(projectPath, 'web/icons/Icon-512.png');
    } catch (_) {
      return null; // Unreadable project files.
    }
  }

  /// Whether a change to [path] can give a different icon.
  static bool affects(String path) =>
      path.startsWith('web/icons/') ||
      path.contains('.xcassets/AppIcon') ||
      path.startsWith('android/app/src/') &&
          (path.contains('/res/mipmap') ||
              path.contains('/res/drawable') ||
              path.endsWith('/AndroidManifest.xml'));

  static File? _existing(String projectPath, String relative) {
    final file = File(AppPaths.join(projectPath, relative));
    return file.existsSync() ? file : null;
  }

  /// The largest image of `AppIcon.appiconset`, or of `AppIcon-<flavor>`.
  static File? _appIconSet(String projectPath, String platform, String flavor) {
    final assets = Directory(AppPaths.join(projectPath, '$platform/Runner/Assets.xcassets'));
    if (!assets.existsSync()) return null;
    String plain(String name) => name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final wanted = plain('AppIcon$flavor.appiconset');
    for (final set in assets.listSync().whereType<Directory>()) {
      if (plain(set.path.split('/').last) != wanted) continue;
      return _largest(set);
    }
    return null;
  }

  static File? _largest(Directory set) {
    final contents = File('${set.path}/Contents.json');
    if (!contents.existsSync()) return null;
    final decoded = jsonDecode(contents.readAsStringSync());
    final images = decoded is Map ? decoded['images'] : null;
    if (images is! List) return null;

    File? best;
    var bestPixels = 0.0;
    for (final image in images.whereType<Map>()) {
      // Dark and tinted variants are not the everyday icon.
      if (image['appearances'] != null) continue;
      final name = image['filename'];
      if (name is! String) continue;
      final points = double.tryParse('${image['size']}'.split('x').first) ?? 0;
      final scale = double.tryParse('${image['scale']}'.replaceAll('x', '')) ?? 1;
      final file = File('${set.path}/$name');
      if (points * scale > bestPixels && file.existsSync()) {
        best = file;
        bestPixels = points * scale;
      }
    }
    return best;
  }

  /// The sharpest bitmap of the icon the manifest names, in one source set.
  /// Adaptive icons are XML, so the bitmaps beside them are used.
  static File? _android(String projectPath, String sourceSet) {
    final src = AppPaths.join(projectPath, 'android/app/src');
    if (!Directory('$src/$sourceSet/res').existsSync()) return null;

    var type = 'mipmap';
    var name = 'ic_launcher';
    for (final set in {sourceSet, 'main'}) {
      final manifest = File('$src/$set/AndroidManifest.xml');
      if (!manifest.existsSync()) continue;
      final match = RegExp(r'android:icon\s*=\s*"@(mipmap|drawable)/(\w+)"')
          .firstMatch(manifest.readAsStringSync());
      if (match == null) continue;
      type = match.group(1)!;
      name = match.group(2)!;
      break;
    }

    for (final density in const ['-xxxhdpi', '-xxhdpi', '-xhdpi', '-hdpi', '-mdpi', '']) {
      for (final extension in const ['png', 'webp']) {
        final file = File('$src/$sourceSet/res/$type$density/$name.$extension');
        if (file.existsSync()) return file;
      }
    }
    return null;
  }
}
