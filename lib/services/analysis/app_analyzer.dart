import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../../models/analysis/app_report.dart';
import 'android_manifest.dart';
import 'native_binary.dart';
import 'plist_reader.dart';
import 'signing_info.dart';
import 'store_rules.dart';
import 'zip_reader.dart';

/// Looks inside an APK, app bundle or IPA. Needs no Android SDK or Xcode.
class AppAnalyzer {
  static const int _largestKept = 30;
  static const int _elfPrefix = 64 * 1024;

  /// Flutter's debug builds ship these instead of compiled code.
  static const Set<String> _debugSnapshots = {
    'kernel_blob.bin',
    'isolate_snapshot_data',
    'vm_snapshot_data',
  };

  static AppKind? kindOf(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.apk')) return AppKind.apk;
    if (lower.endsWith('.aab')) return AppKind.aab;
    if (lower.endsWith('.ipa')) return AppKind.ipa;
    return null;
  }

  static Future<AppReport> analyze(String path) => Isolate.run(() => analyzeFile(path));

  static Future<AppReport> analyzeFile(String path, {DateTime? now}) async {
    final kind = kindOf(path);
    if (kind == null) throw const FormatException('Not an APK, AAB or IPA file');
    final stat = File(path).statSync();
    if (stat.type == FileSystemEntityType.notFound) {
      throw FileSystemException('The file no longer exists', path);
    }
    final zip = ZipReader.open(path);
    try {
      final report = AppReport(
        path: path,
        kind: kind,
        fileSize: stat.size,
        modified: stat.modified,
      );
      // One unreadable part must not hide the rest.
      Future<void> part(String what, Future<void> Function() read) async {
        try {
          await read();
        } catch (error) {
          final reason = error is FormatException ? error.message : '$error';
          report.notes.add('$what could not be read: $reason');
        }
      }

      final appRoot = kind == AppKind.ipa ? _appFolder(zip) : '';
      await part('Sizes', () async => _sizes(report, zip, appRoot));
      if (kind == AppKind.ipa) {
        await part('Info.plist', () => _iosInfo(report, zip, appRoot));
        await part('The provisioning profile', () => _iosSigning(report, zip, appRoot));
        report.privacyManifest = zip['${appRoot}PrivacyInfo.xcprivacy'] != null;
      } else {
        await part('The manifest', () async => _manifest(report, zip));
        report.flutterDebug = zip[kind == AppKind.apk
                ? 'assets/flutter_assets/kernel_blob.bin'
                : 'base/assets/flutter_assets/kernel_blob.bin'] !=
            null;
        await part('Native libraries', () async => _nativeLibs(report, zip));
        await part('DEX files', () async => _dex(report, zip));
        await part('The signing certificate', () => _androidSigning(report, zip));
        if (kind == AppKind.aab) {
          await part('BundleConfig.pb', () async => _bundleConfig(report, zip));
        }
      }
      report.findings = StoreRules.evaluate(report, now: now);
      return report;
    } finally {
      zip.close();
    }
  }

  static String _appFolder(ZipReader zip) {
    for (final entry in zip.entries) {
      final match = RegExp(r'^Payload/[^/]+\.app/').firstMatch(entry.name);
      if (match != null) return match.group(0)!;
    }
    throw const FormatException('No app inside Payload/');
  }

  /// The path as the device sees it, or null for what is never delivered.
  static String? _delivered(AppKind kind, String name, String appRoot) {
    switch (kind) {
      case AppKind.apk:
        return name;
      case AppKind.ipa:
        return name.startsWith(appRoot) ? name.substring(appRoot.length) : null;
      case AppKind.aab:
        if (name.startsWith('BUNDLE-METADATA/') ||
            name.startsWith('META-INF/') ||
            name == 'BundleConfig.pb') {
          return null;
        }
        // Drop the module (`base/`, a dynamic feature) and the `root/` folder.
        final slash = name.indexOf('/');
        final rest = slash < 0 ? name : name.substring(slash + 1);
        return rest.startsWith('root/') ? rest.substring(5) : rest;
    }
  }

  static final RegExp _androidLib = RegExp(r'^lib/([^/]+)/([^/]+\.so)$');

  static SizeCategory categorize(AppKind kind, String path, {String executable = ''}) {
    final name = path.substring(path.lastIndexOf('/') + 1);
    if (kind == AppKind.ipa) {
      if (path.startsWith('Frameworks/App.framework/')) {
        if (path == 'Frameworks/App.framework/App' || _debugSnapshots.contains(name)) {
          return SizeCategory.dartCode;
        }
        if (path.contains('/flutter_assets/')) return SizeCategory.assets;
        return SizeCategory.frameworks;
      }
      if (path.startsWith('Frameworks/Flutter.framework/')) return SizeCategory.engine;
      if (path.startsWith('Frameworks/')) {
        return path.endsWith('.dylib') ? SizeCategory.nativeLibs : SizeCategory.frameworks;
      }
      if (path == executable || path.endsWith('.dylib')) return SizeCategory.nativeLibs;
      if (path == 'Assets.car' ||
          path.contains('.lproj/') ||
          path.contains('.storyboardc/') ||
          const ['.nib', '.png', '.plist'].any(path.endsWith)) {
        return SizeCategory.resources;
      }
      return SizeCategory.other;
    }
    if (_androidLib.hasMatch(path)) {
      return name == 'libapp.so'
          ? SizeCategory.dartCode
          : name == 'libflutter.so'
              ? SizeCategory.engine
              : SizeCategory.nativeLibs;
    }
    if (path.startsWith('assets/flutter_assets/')) {
      return _debugSnapshots.contains(name) ? SizeCategory.dartCode : SizeCategory.assets;
    }
    if (path.endsWith('.dex')) return SizeCategory.dex;
    if (path.startsWith('res/') ||
        path.startsWith('manifest/') ||
        const {'resources.arsc', 'resources.pb', 'AndroidManifest.xml'}.contains(path)) {
      return SizeCategory.resources;
    }
    return SizeCategory.other;
  }

  static void _sizes(AppReport report, ZipReader zip, String appRoot) {
    final executable = appRoot.isEmpty
        ? ''
        : appRoot.substring('Payload/'.length, appRoot.length - '.app/'.length);
    final totals = <SizeCategory, (int, int)>{};
    final files = <SizedItem>[];
    final folders = <String, (int, int)>{};
    final frameworks = <String, (int, int)>{};
    final abiBytes = <String, int>{};
    var shared = 0;

    void grow(Map<Object, (int, int)> into, Object key, int compressed, int size) {
      final old = into[key] ?? (0, 0);
      into[key] = (old.$1 + compressed, old.$2 + size);
    }

    for (final entry in zip.entries) {
      final path = _delivered(report.kind, entry.name, appRoot);
      if (path == null) {
        report.undeliveredBytes += entry.compressedSize;
        continue;
      }
      final category = categorize(report.kind, path, executable: executable);
      grow(totals, category, entry.compressedSize, entry.size);
      files.add(SizedItem(
        entry.name,
        compressed: entry.compressedSize,
        size: entry.size,
        category: category,
      ));

      // Stores compress downloads, including what an APK keeps uncompressed.
      final download = report.kind == AppKind.apk && entry.stored && entry.size > _elfPrefix
          ? zip.deflatedSize(entry)
          : entry.compressedSize;
      final lib = _androidLib.firstMatch(path);
      if (lib != null && report.kind != AppKind.ipa) {
        abiBytes[lib.group(1)!] = (abiBytes[lib.group(1)!] ?? 0) + download;
      } else {
        shared += download;
      }

      final asset = path.indexOf('flutter_assets/');
      if (asset >= 0) {
        final relative = path.substring(asset + 'flutter_assets/'.length);
        final parts = relative.split('/');
        final folder = parts.length == 1
            ? '(root)'
            : parts.sublist(0, parts.length > 2 ? 2 : 1).join('/');
        grow(folders, folder, entry.compressedSize, entry.size);
        final item = SizedItem(relative, compressed: entry.compressedSize, size: entry.size);
        final lower = relative.toLowerCase();
        if (lower.endsWith('.ttf') || lower.endsWith('.otf')) {
          report.fonts.add(item);
        } else if (category == SizeCategory.assets) {
          report.assets.add(item);
        }
      }
      if (report.kind == AppKind.ipa && path.startsWith('Frameworks/')) {
        final parts = path.split('/');
        if (parts.length > 2) grow(frameworks, parts[1], entry.compressedSize, entry.size);
      }
    }

    List<SizedItem> ranked(Map<String, (int, int)> from) => [
          for (final e in from.entries) SizedItem(e.key, compressed: e.value.$1, size: e.value.$2),
        ]..sort((a, b) => b.compressed - a.compressed);
    int bySize(SizedItem a, SizedItem b) => b.compressed - a.compressed;

    report
      ..categories = {
        for (final category in SizeCategory.values)
          if (totals[category] != null)
            category: SizedItem(
              category.label,
              compressed: totals[category]!.$1,
              size: totals[category]!.$2,
              category: category,
            ),
      }
      ..largest = (files..sort(bySize)).take(_largestKept).toList()
      ..assetFolders = ranked(folders)
      ..frameworks = ranked(frameworks)
      ..assets = (report.assets..sort(bySize)).take(_largestKept).toList()
      ..fonts = (report.fonts..sort(bySize))
      ..downloadByAbi = abiBytes.isEmpty
          ? {'': shared}
          : {for (final abi in abiBytes.keys.toList()..sort()) abi: shared + abiBytes[abi]!};
  }

  static void _manifest(AppReport report, ZipReader zip) {
    final entry = zip[report.kind == AppKind.apk
        ? 'AndroidManifest.xml'
        : 'base/manifest/AndroidManifest.xml'];
    if (entry == null) throw const FormatException('It is missing from the file');
    applyAndroidManifest(report, parseManifest(zip.read(entry)));
  }

  static void _nativeLibs(AppReport report, ZipReader zip) {
    final seen = <String>{};
    for (final entry in zip.entries) {
      final path = _delivered(report.kind, entry.name, '');
      final match = path == null ? null : _androidLib.firstMatch(path);
      if (match == null || !seen.add(path!)) continue;
      ElfInfo? elf;
      bool? zipAligned;
      try {
        var bytes = zip.read(entry, limit: _elfPrefix);
        final needed = elfHeadersEnd(bytes);
        if (needed != null && needed > bytes.length) bytes = zip.read(entry);
        elf = parseElf(bytes);
        if (report.kind == AppKind.apk && entry.stored) {
          zipAligned = zip.dataOffset(entry) % StoreRules.pageSize == 0;
        }
      } on FormatException catch (error) {
        report.notes.add('${entry.name} could not be read: ${error.message}');
      }
      report.nativeLibs.add(NativeLibrary(
        abi: match.group(1)!,
        name: match.group(2)!,
        size: entry.size,
        compressed: entry.compressedSize,
        stored: entry.stored,
        loadAlignment: elf?.loadAlignment,
        relroAligned: elf?.relroAligned,
        zipAligned: zipAligned,
      ));
    }
    report.nativeLibs.sort((a, b) =>
        a.abi != b.abi ? a.abi.compareTo(b.abi) : b.size - a.size);
  }

  static void _dex(AppReport report, ZipReader zip) {
    final pattern = report.kind == AppKind.apk
        ? RegExp(r'^classes\d*\.dex$')
        : RegExp(r'^[^/]+/dex/classes\d*\.dex$');
    for (final entry in zip.entries) {
      if (!pattern.hasMatch(entry.name)) continue;
      final header = parseDexHeader(zip.read(entry, limit: 112));
      report.dex.add(DexFile(
        name: entry.name,
        size: entry.size,
        methodRefs: header?.methods ?? 0,
        fieldRefs: header?.fields ?? 0,
        classes: header?.classes ?? 0,
      ));
    }
    report.dex.sort((a, b) => a.name.compareTo(b.name));
  }

  static Future<void> _androidSigning(AppReport report, ZipReader zip) async {
    if (report.kind == AppKind.apk) {
      final block = SigningInfo.fromSigningBlock(zip);
      if (block != null) {
        report.signed = true;
        report.certificate = await SigningInfo.readCertificate(block.certificate, block.scheme);
        return;
      }
    }
    final pattern = RegExp(r'^META-INF/[^/]+\.(RSA|EC|DSA)$');
    for (final entry in zip.entries) {
      if (!pattern.hasMatch(entry.name)) continue;
      report.signed = true;
      report.certificate = await SigningInfo.readPkcs7(
        zip.read(entry),
        report.kind == AppKind.aab ? 'Upload key (JAR signature)' : 'JAR signature (v1)',
      );
      return;
    }
  }

  /// `BundleConfig { optimizations = 2 { uncompress_native_libraries = 2
  /// { enabled = 1, alignment = 2 } } }`
  static void _bundleConfig(AppReport report, ZipReader zip) {
    final entry = zip['BundleConfig.pb'];
    if (entry == null) return;
    Uint8List? message(Uint8List from, int number) => readProto(from)
        .where((f) => f.number == number)
        .map((f) => f.asBytes)
        .firstOrNull;

    final optimizations = message(zip.read(entry), 2);
    final libraries = optimizations == null ? null : message(optimizations, 2);
    if (libraries == null) return;
    final values = {for (final f in readProto(libraries)) f.number: f.asInt};
    if (values[1] != 1) return; // Compressed libraries need no zip alignment.
    report.bundlePageAlignment = switch (values[2]) {
      2 => 16 * 1024,
      3 => 64 * 1024,
      _ => 4 * 1024,
    };
  }

  static Future<void> _iosInfo(AppReport report, ZipReader zip, String appRoot) async {
    final entry = zip['${appRoot}Info.plist'];
    if (entry == null) throw const FormatException('It is missing from the app');
    final info = await readPlist(zip.read(entry));
    String? text(String key) => info[key]?.toString();
    final transport = info['NSAppTransportSecurity'];
    final domains = transport is Map ? transport['NSExceptionDomains'] : null;
    report
      ..manifestRead = true
      ..appId = text('CFBundleIdentifier')
      ..appName = text('CFBundleDisplayName') ?? text('CFBundleName')
      ..versionName = text('CFBundleShortVersionString')
      ..versionCode = text('CFBundleVersion')
      ..minOsVersion = text('MinimumOSVersion')
      ..builtWithSdk = text('DTSDKName')
      ..usageDescriptions = {
        for (final key in info.keys.toList()..sort())
          if (key.endsWith('UsageDescription')) key: '${info[key]}',
      }
      ..atsArbitraryLoads = transport is Map && transport['NSAllowsArbitraryLoads'] == true
      ..atsExceptions = domains is Map ? (domains.keys.map((k) => '$k').toList()..sort()) : []
      ..backgroundModes = [
        for (final mode in (info['UIBackgroundModes'] as List? ?? const [])) '$mode',
      ]
      ..flutterDebug =
          zip['${appRoot}Frameworks/App.framework/flutter_assets/kernel_blob.bin'] != null;
  }

  static Future<void> _iosSigning(AppReport report, ZipReader zip, String appRoot) async {
    report.signed = zip['${appRoot}_CodeSignature/CodeResources'] != null;
    final entry = zip['${appRoot}embedded.mobileprovision'];
    if (entry == null) return;
    final read = await SigningInfo.readProfile(zip.read(entry));
    report
      ..profile = read.profile
      ..debuggable = read.profile.type == ProfileType.development;
    // With several certificates there is no telling which one signed the app.
    if (read.certificates.length == 1) {
      report.certificate = await SigningInfo.readCertificate(
        base64.decode(read.certificates.single),
        'Provisioning profile',
      );
    }
  }
}
