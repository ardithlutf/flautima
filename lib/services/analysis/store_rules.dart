import '../../models/analysis/app_report.dart';
import '../../util/format.dart';

typedef _Add = void Function(
  Severity severity,
  String title,
  String detail, {
  String? link,
  StoreCheck? check,
});

/// Store requirements the analyzer checks. Stores change these: each rule
/// names its source, last read on 2026-12-26.
class StoreRules {
  /// Phones and tablets, since 31 August 2026. Wear OS and Automotive need
  /// 35, Android TV and XR 34.
  static const int minTargetSdk = 36;
  static const String targetSdkLink =
      'https://developer.android.com/google/play/requirements/target-sdk';

  /// Apps targeting API 35+ need 16 KB support on 64-bit devices.
  static const int pageSize = 16 * 1024;
  static const String pageSizeDeadline = '1 February 2027';
  static const String pageSizeLink = 'https://developer.android.com/guide/practices/page-sizes';

  static const int expiryWarningDays = 30;

  static const Map<String, String> _abiPairs = {
    'armeabi-v7a': 'arm64-v8a',
    'x86': 'x86_64',
  };

  /// Permissions Google Play only allows after a declaration.
  static const Map<String, String> _restricted = {
    'ACCESS_BACKGROUND_LOCATION': 'Location while the app is not in use',
    'MANAGE_EXTERNAL_STORAGE': 'All files access',
    'QUERY_ALL_PACKAGES': 'Sees every installed app',
    'REQUEST_INSTALL_PACKAGES': 'Installs other apps',
    'READ_MEDIA_IMAGES': 'Broad photo access',
    'READ_MEDIA_VIDEO': 'Broad video access',
    'READ_SMS': 'Reads text messages',
    'SEND_SMS': 'Sends text messages',
    'RECEIVE_SMS': 'Receives text messages',
    'RECEIVE_MMS': 'Receives MMS',
    'RECEIVE_WAP_PUSH': 'Receives WAP push',
    'READ_CALL_LOG': 'Reads the call log',
    'WRITE_CALL_LOG': 'Changes the call log',
    'PROCESS_OUTGOING_CALLS': 'Sees outgoing calls',
    'BIND_ACCESSIBILITY_SERVICE': 'Accessibility service',
    'USE_FULL_SCREEN_INTENT': 'Full-screen notifications',
  };

  /// Permissions that reach personal data or the user's attention.
  static const Map<String, String> _sensitive = {
    'CAMERA': 'Camera',
    'RECORD_AUDIO': 'Microphone',
    'ACCESS_FINE_LOCATION': 'Precise location',
    'ACCESS_COARSE_LOCATION': 'Approximate location',
    'ACCESS_MEDIA_LOCATION': 'Location stored in photos',
    'READ_CONTACTS': 'Reads contacts',
    'WRITE_CONTACTS': 'Changes contacts',
    'GET_ACCOUNTS': 'Accounts on the device',
    'READ_CALENDAR': 'Reads the calendar',
    'WRITE_CALENDAR': 'Changes the calendar',
    'CALL_PHONE': 'Places calls',
    'READ_PHONE_STATE': 'Phone state and identifiers',
    'READ_PHONE_NUMBERS': 'Phone numbers',
    'ANSWER_PHONE_CALLS': 'Answers calls',
    'BODY_SENSORS': 'Body sensors',
    'ACTIVITY_RECOGNITION': 'Physical activity',
    'READ_EXTERNAL_STORAGE': 'Reads shared storage',
    'WRITE_EXTERNAL_STORAGE': 'Writes shared storage',
    'READ_MEDIA_AUDIO': 'Audio files',
    'READ_MEDIA_VISUAL_USER_SELECTED': 'Selected photos and videos',
    'POST_NOTIFICATIONS': 'Notifications',
    'BLUETOOTH_SCAN': 'Finds nearby devices',
    'BLUETOOTH_CONNECT': 'Connects to paired devices',
    'BLUETOOTH_ADVERTISE': 'Visible to nearby devices',
    'NEARBY_WIFI_DEVICES': 'Nearby Wi-Fi devices',
    'SYSTEM_ALERT_WINDOW': 'Draws over other apps',
    'WRITE_SETTINGS': 'Changes system settings',
    'PACKAGE_USAGE_STATS': 'App usage history',
    'SCHEDULE_EXACT_ALARM': 'Exact alarms',
    'AD_ID': 'Advertising ID: declare it under Data safety',
  };

  static AppPermission describePermission(String name) {
    final short = name.substring(name.lastIndexOf('.') + 1);
    final system = name.startsWith('android.permission.') ||
        name == 'com.google.android.gms.permission.AD_ID';
    if (system && _restricted.containsKey(short)) {
      return AppPermission(name, note: _restricted[short], restricted: true, sensitive: true);
    }
    if (system && _sensitive.containsKey(short)) {
      return AppPermission(name, note: _sensitive[short], sensitive: true);
    }
    return AppPermission(name);
  }

  static List<Finding> evaluate(AppReport report, {DateTime? now}) {
    final today = now ?? DateTime.now();
    final findings = <Finding>[];
    void add(Severity severity, String title, String detail, {String? link, StoreCheck? check}) =>
        findings.add(Finding(severity, title, detail, link: link, check: check));

    void expiry(String what, DateTime? date, StoreCheck check) {
      if (date == null) return;
      final day = formatDateTime(date.toLocal()).split(' ').first;
      if (date.isBefore(today)) {
        add(Severity.error, '$what has expired', 'It expired on $day.', check: check);
      } else if (date.difference(today).inDays < expiryWarningDays) {
        add(Severity.warning, '$what expires soon', 'It expires on $day.', check: check);
      }
    }

    if (report.kind == AppKind.ipa) {
      _evaluateIos(report, add);
      expiry('The provisioning profile', report.profile?.expires, StoreCheck.profile);
      expiry('The signing certificate', report.certificate?.notAfter, StoreCheck.certificate);
    } else {
      _evaluateAndroid(report, add);
      expiry('The signing certificate', report.certificate?.notAfter, StoreCheck.certificate);
    }
    // Stable, so rules keep their order within a severity.
    return [
      for (final severity in Severity.values) ...findings.where((f) => f.severity == severity),
    ];
  }

  /// The checks that apply to [report], each with its worst problem: null
  /// when it passes. A check missing from the map could not be made.
  static Map<StoreCheck, Severity?> checklist(AppReport report) {
    final ios = report.kind == AppKind.ipa;
    final applies = <StoreCheck>[
      if (!ios && report.targetSdk != null) StoreCheck.targetSdk,
      if (!ios && report.nativeLibs.isNotEmpty) StoreCheck.sixtyFourBit,
      if (!ios &&
          report.nativeLibs.any((l) => l.loadAlignment != null && l.abi.contains('64')))
        StoreCheck.pageSize,
      if (ios ? report.profile != null : report.manifestRead) StoreCheck.releaseBuild,
      if (report.certificate != null) StoreCheck.certificate,
      if (ios && report.profile != null) StoreCheck.profile,
    ];
    Severity? worst(StoreCheck check) {
      final severities = report.findings
          .where((f) => f.check == check && f.severity != Severity.info)
          .map((f) => f.severity.index);
      return severities.isEmpty
          ? null
          : Severity.values[severities.reduce((a, b) => a < b ? a : b)];
    }

    return {for (final check in applies) check: worst(check)};
  }

  static void _evaluateAndroid(
    AppReport report,
    _Add add,
  ) {
    final target = report.targetSdk;
    if (target != null && target < minTargetSdk) {
      add(
        Severity.error,
        'Targets API $target; Google Play requires $minTargetSdk',
        'New apps and updates have needed API $minTargetSdk since 31 August 2026 '
            '(Wear OS and Automotive: 35; Android TV and XR: 34).',
        link: targetSdkLink, check: StoreCheck.targetSdk);
    }

    final abis = report.abis;
    for (final pair in _abiPairs.entries) {
      if (abis.contains(pair.key) && !abis.contains(pair.value)) {
        add(
          Severity.error,
          '${pair.key} code has no ${pair.value} version',
          'Google Play requires a 64-bit version of all native code.',
          link: 'https://developer.android.com/google/play/requirements/64-bit', check: StoreCheck.sixtyFourBit);
      }
    }

    _evaluatePageSize(report, add);

    if (report.debuggable || report.flutterDebug) {
      add(
        Severity.error,
        'This is a debuggable build',
        'Google Play rejects it, and anyone can attach a debugger. Build in release mode.', check: StoreCheck.releaseBuild);
    }
    if (report.certificate?.isDebug ?? false) {
      add(
        Severity.error,
        'Signed with the Android debug key',
        'Google Play rejects it. Set a release signingConfig in the app’s Gradle file.', check: StoreCheck.releaseBuild);
    }
    if (report.testOnly) {
      add(Severity.error, 'Marked testOnly', 'It can only be installed with adb install -t.', check: StoreCheck.releaseBuild);
    }
    if (report.certificate == null && !report.signed) {
      add(Severity.warning, 'No signature found', 'An unsigned build cannot be installed.');
    }
    if (report.cleartextTraffic ?? false) {
      add(
        Severity.warning,
        'Unencrypted traffic is allowed',
        'usesCleartextTraffic="true" lets the app talk plain HTTP to any server.',
      );
    }
    final restricted = report.permissions.where((p) => p.restricted).toList();
    if (restricted.isNotEmpty) {
      add(
        Severity.warning,
        '${restricted.length} restricted permission${restricted.length == 1 ? '' : 's'}',
        'Google Play asks for a declaration: ${_names(restricted.map((p) => _short(p.name)))}.',
        link: 'https://support.google.com/googleplay/android-developer/answer/9888170',
      );
    }
    final open = report.exported.where((c) => c.permission == null).toList();
    if (open.isNotEmpty) {
      add(
        Severity.warning,
        '${open.length} exported component${open.length == 1 ? '' : 's'} without a permission',
        'Any app on the device can start: ${_names(open.map((c) => _short(c.name)))}.',
      );
    }
    if (report.manifestRead && (report.allowBackup ?? true)) {
      add(
        Severity.info,
        'App data is included in device backups',
        'Set android:allowBackup="false" or backup rules if it holds secrets.',
      );
    }
    if (report.networkSecurityConfig) {
      add(
        Severity.info,
        'Has a custom network security config',
        'Check it: it can allow plain HTTP or extra certificate authorities.',
      );
    }
  }

  static void _evaluatePageSize(
    AppReport report,
    _Add add,
  ) {
    final libs = report.nativeLibs.where((l) => l.abi == 'arm64-v8a' || l.abi == 'x86_64').toList();
    if (libs.isEmpty) return;
    const why = 'Google Play blocks updates without 16 KB support from $pageSizeDeadline.';
    String label(NativeLibrary lib) => '${lib.abi}/${lib.name}';

    final load = libs.where((l) => l.loadAlignment != null && l.loadAlignment! < pageSize);
    final zip = libs.where((l) => l.zipAligned == false);
    final relro = libs.where((l) => l.relroAligned == false);
    if (load.isNotEmpty) {
      add(
        Severity.warning,
        '${load.length} native librar${load.length == 1 ? 'y is' : 'ies are'} not 16 KB aligned',
        '$why Rebuild or update: ${_names(load.map(label))}.',
        link: pageSizeLink, check: StoreCheck.pageSize);
    }
    if (zip.isNotEmpty) {
      add(
        Severity.warning,
        'Native libraries are not on 16 KB zip boundaries',
        '$why Use Android Gradle Plugin 8.5.1 or newer. Affected: ${_names(zip.map(label))}.',
        link: pageSizeLink, check: StoreCheck.pageSize);
    }
    final bundle = report.bundlePageAlignment;
    if (bundle != null && bundle < pageSize) {
      add(
        Severity.warning,
        'The bundle asks for ${bundle ~/ 1024} KB zip alignment',
        '$why Use Android Gradle Plugin 8.5.1 or newer.',
        link: pageSizeLink, check: StoreCheck.pageSize);
    }
    if (relro.isNotEmpty) {
      add(
        Severity.warning,
        'RELRO segment not 16 KB aligned in ${relro.length} librar${relro.length == 1 ? 'y' : 'ies'}',
        'These can crash on 16 KB devices. Build with NDK r28 or newer: ${_names(relro.map(label))}.',
        link: pageSizeLink, check: StoreCheck.pageSize);
    }
    final unread = libs.where((l) => l.loadAlignment == null).length;
    if (load.isEmpty && zip.isEmpty && relro.isEmpty && unread == 0 && (bundle ?? pageSize) >= pageSize) {
      add(Severity.info, 'Native libraries are ready for 16 KB pages', '${libs.length} checked.');
    }
  }

  static void _evaluateIos(
    AppReport report,
    _Add add,
  ) {
    if (report.debuggable || report.flutterDebug) {
      add(
        Severity.error,
        'This is a development build',
        'It is debuggable, so App Store Connect will not accept it. Export for distribution.', check: StoreCheck.releaseBuild);
    }
    switch (report.profile?.type) {
      case ProfileType.adHoc:
        add(
          Severity.info,
          'Ad Hoc build',
          'It installs only on the ${report.profile!.deviceCount} registered devices.',
        );
      case ProfileType.enterprise:
        add(Severity.info, 'Enterprise build', 'It cannot be submitted to the App Store.');
      case ProfileType.appStore:
      case ProfileType.development:
      case null:
        break;
    }
    if (report.profile == null && !report.signed) {
      add(Severity.warning, 'No signature found', 'An unsigned build cannot be installed.');
    }
    final empty = report.usageDescriptions.entries.where((e) => e.value.trim().isEmpty);
    if (empty.isNotEmpty) {
      add(
        Severity.warning,
        'Empty permission purpose text',
        'App Review rejects it: ${_names(empty.map((e) => e.key))}.',
      );
    }
    if (report.atsArbitraryLoads) {
      add(
        Severity.warning,
        'App Transport Security is off',
        'NSAllowsArbitraryLoads permits plain HTTP, and App Review asks why.',
      );
    }
    if (report.privacyManifest == false) {
      add(
        Severity.info,
        'No privacy manifest in the app',
        'Apple requires one if the app’s own code uses “required reason” APIs.',
        link: 'https://developer.apple.com/documentation/bundleresources/privacy-manifest-files',
      );
    }
  }

  static String _short(String name) => name.substring(name.lastIndexOf('.') + 1);

  static String _names(Iterable<String> names) {
    final list = names.toList();
    return list.length <= 5 ? list.join(', ') : '${list.take(5).join(', ')} +${list.length - 5} more';
  }
}
