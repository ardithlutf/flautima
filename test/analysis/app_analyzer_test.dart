import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flautima/models/analysis/app_report.dart';
import 'package:flautima/services/analysis/app_analyzer.dart';
import 'package:flautima/services/analysis/store_rules.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

void main() {
  late Directory temp;
  final now = DateTime.utc(2026, 12, 26);

  setUp(() => temp = Directory.systemTemp.createTempSync('flautima_app_'));
  tearDown(() => temp.deleteSync(recursive: true));

  String write(String name, List<int> bytes) =>
      (File('${temp.path}/$name')..writeAsBytesSync(bytes)).path;

  Xml manifest({int target = 36, bool debuggable = false}) => Xml(
        'manifest',
        {'package': 'com.example.app', 'versionName': '2.1.0', 'versionCode': 12},
        [
          Xml('uses-sdk', {'minSdkVersion': 24, 'targetSdkVersion': target}),
          Xml('uses-permission', {'name': 'android.permission.CAMERA'}),
          Xml('uses-permission', {'name': 'android.permission.READ_SMS'}),
          Xml('uses-permission', {'name': 'android.permission.INTERNET'}),
          Xml('application', {
            if (debuggable) 'debuggable': true,
            'usesCleartextTraffic': true,
            'allowBackup': false,
          }, [
            Xml('activity', {'name': '.Main', 'exported': true}, [
              Xml('intent-filter', {}, [
                Xml('action', {'name': 'android.intent.action.MAIN'}),
              ]),
            ]),
            Xml('service', {'name': '.Open', 'exported': true}),
            Xml('receiver', {'name': '.Guarded', 'exported': true, 'permission': 'x.SEND'}),
            Xml('provider', {'name': '.Private', 'exported': false}),
          ]),
        ],
      );

  final goodLib = elf(const [Segment.load(0, 0x1000)]);
  final oldLib = elf(const [Segment.load(0, 0x1000, align: 0x1000)]);
  final asset = List.filled(5000, 3);

  test('reads an APK', () async {
    final signer = TestSigner(temp.path);
    final path = write(
      'app.apk',
      zipBytes(
        {
          'AndroidManifest.xml': binaryXml(manifest(target: 35)),
          'classes.dex': dex(methods: 100, fields: 5, classes: 2),
          'classes2.dex': dex(methods: 50),
          'lib/arm64-v8a/libapp.so': goodLib,
          'lib/arm64-v8a/libold.so': oldLib,
          'lib/armeabi-v7a/libapp.so': oldLib,
          'lib/x86/libonly32.so': oldLib,
          'assets/flutter_assets/assets/images/logo.png': asset,
          'assets/flutter_assets/fonts/Icons.otf': asset,
          'resources.arsc': asset,
        },
        stored: {'lib/arm64-v8a/libapp.so', 'lib/arm64-v8a/libold.so'},
        align: 16384,
        beforeDirectory: signingBlock(signer.certificate),
      ),
    );

    final report = await AppAnalyzer.analyzeFile(path, now: now);

    expect(report.notes, isEmpty);
    expect(report.kind, AppKind.apk);
    expect(report.appId, 'com.example.app');
    expect(report.versionName, '2.1.0');
    expect(report.versionCode, '12');
    expect(report.minSdk, 24);
    expect(report.targetSdk, 35);
    expect(report.certificate!.subject, 'C=US, O=Test, CN=Release');
    expect(report.certificate!.scheme, 'APK Signature Scheme v2');
    expect(report.methodRefs, 150);
    expect(report.dex.map((d) => d.name), ['classes.dex', 'classes2.dex']);
    expect(report.categories.keys, containsAll([
      SizeCategory.dartCode,
      SizeCategory.nativeLibs,
      SizeCategory.dex,
      SizeCategory.assets,
      SizeCategory.resources,
    ]));
    expect(report.downloadByAbi.keys, ['arm64-v8a', 'armeabi-v7a', 'x86']);
    expect(report.fonts.single.name, 'fonts/Icons.otf');
    expect(report.assets.single.name, 'assets/images/logo.png');
    expect(report.assetFolders.map((f) => f.name), containsAll(['assets/images', 'fonts']));

    final old = report.nativeLibs.singleWhere((l) => l.name == 'libold.so');
    expect(old.loadAlignment, 0x1000);
    expect(old.zipAligned, isTrue);

    expect(report.permissions.singleWhere((p) => p.name.endsWith('READ_SMS')).restricted, isTrue);
    expect(report.permissions.singleWhere((p) => p.name.endsWith('CAMERA')).sensitive, isTrue);
    expect(report.permissions.singleWhere((p) => p.name.endsWith('INTERNET')).sensitive, isFalse);
    // The launcher is left out; the guarded receiver is listed with its permission.
    expect(report.exported.map((c) => c.name), ['.Open', '.Guarded']);

    final titles = report.findings.map((f) => f.title).join('\n');
    expect(titles, contains('Targets API 35'));
    expect(titles, contains('x86 code has no x86_64 version'));
    expect(titles, contains('not 16 KB aligned'));
    expect(titles, contains('Unencrypted traffic'));
    expect(titles, contains('1 restricted permission'));
    expect(titles, contains('1 exported component without'));
    expect(titles, isNot(contains('debug')));
    expect(titles, isNot(contains('backups')));
    expect(report.findings.first.severity, Severity.error);
    expect(StoreRules.checklist(report), {
      StoreCheck.targetSdk: Severity.error,
      StoreCheck.sixtyFourBit: Severity.error,
      StoreCheck.pageSize: Severity.warning,
      StoreCheck.releaseBuild: null,
      StoreCheck.certificate: null,
    });
  });

  test('reads an app bundle, its page alignment and a debug key', () async {
    final signer = TestSigner(temp.path, subject: '/CN=Android Debug', days: 5);
    final path = write(
      'app.aab',
      zipBytes({
        'BundleConfig.pb': bundleConfig(1),
        'BUNDLE-METADATA/com.android.tools.build.debugsymbols/x.sym': asset,
        'META-INF/UPLOAD.RSA': signer.sign('x'),
        'base/manifest/AndroidManifest.xml': protoXml(manifest(debuggable: true)),
        'base/dex/classes.dex': dex(methods: 10),
        'base/lib/arm64-v8a/libapp.so': goodLib,
        'base/assets/flutter_assets/kernel_blob.bin': asset,
      }),
    );

    final report = await AppAnalyzer.analyzeFile(path, now: now);

    expect(report.notes, isEmpty);
    expect(report.appId, 'com.example.app');
    expect(report.bundlePageAlignment, 4096);
    expect(report.undeliveredBytes, greaterThan(0));
    expect(report.categories.keys, contains(SizeCategory.dartCode));
    expect(report.flutterDebug, isTrue);
    expect(report.certificate!.isDebug, isTrue);
    final titles = report.findings.map((f) => f.title).join('\n');
    expect(titles, contains('debuggable'));
    expect(titles, contains('debug key'));
    expect(titles, contains('4 KB zip alignment'));
  });

  test('reads an IPA', () async {
    final signer = TestSigner(temp.path);
    String plist(String body) => '<?xml version="1.0"?><plist version="1.0"><dict>$body</dict></plist>';
    final profile = plist('''
<key>Name</key><string>Ad Hoc profile</string>
<key>TeamName</key><string>Example</string>
<key>TeamIdentifier</key><array><string>ABC123</string></array>
<key>ExpirationDate</key><date>2027-01-05T00:00:00Z</date>
<key>ProvisionedDevices</key><array><string>a</string><string>b</string></array>
<key>Entitlements</key><dict><key>get-task-allow</key><false/><key>aps-environment</key><string>production</string></dict>
<key>DeveloperCertificates</key><array><data>${base64.encode(signer.certificate)}</data></array>
''');
    final path = write(
      'Runner.ipa',
      zipBytes({
        'Payload/Runner.app/Info.plist': utf8.encode(plist('''
<key>CFBundleIdentifier</key><string>com.example.ios</string>
<key>CFBundleShortVersionString</key><string>2.0</string>
<key>CFBundleVersion</key><string>9</string>
<key>MinimumOSVersion</key><string>13.0</string>
<key>DTSDKName</key><string>iphoneos26.0</string>
<key>NSCameraUsageDescription</key><string>Scan codes</string>
<key>NSPhotoLibraryUsageDescription</key><string></string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
<key>UIBackgroundModes</key><array><string>remote-notification</string></array>
''')),
        'Payload/Runner.app/embedded.mobileprovision': signer.sign(profile),
        'Payload/Runner.app/_CodeSignature/CodeResources': const [1],
        'Payload/Runner.app/Runner': asset,
        'Payload/Runner.app/Assets.car': asset,
        'Payload/Runner.app/Frameworks/App.framework/App': asset,
        'Payload/Runner.app/Frameworks/App.framework/flutter_assets/a.png': asset,
        'Payload/Runner.app/Frameworks/Flutter.framework/Flutter': asset,
        'Payload/Runner.app/Frameworks/Sentry.framework/Sentry': asset,
        'SwiftSupport/iphoneos/libswiftCore.dylib': asset,
      }),
    );

    final report = await AppAnalyzer.analyzeFile(path, now: now);

    expect(report.notes, isEmpty);
    expect(report.appId, 'com.example.ios');
    expect(report.minOsVersion, '13.0');
    expect(report.builtWithSdk, 'iphoneos26.0');
    expect(report.usageDescriptions.keys,
        ['NSCameraUsageDescription', 'NSPhotoLibraryUsageDescription']);
    expect(report.backgroundModes, ['remote-notification']);
    expect(report.profile!.type, ProfileType.adHoc);
    expect(report.profile!.deviceCount, 2);
    expect(report.profile!.teamId, 'ABC123');
    expect(report.profile!.entitlements['aps-environment'], 'production');
    expect(report.certificate!.scheme, 'Provisioning profile');
    expect(report.frameworks.map((f) => f.name),
        containsAll(['App.framework', 'Flutter.framework', 'Sentry.framework']));
    expect(report.categories.keys, containsAll([
      SizeCategory.dartCode,
      SizeCategory.engine,
      SizeCategory.nativeLibs,
      SizeCategory.assets,
      SizeCategory.resources,
      SizeCategory.frameworks,
    ]));
    expect(report.undeliveredBytes, greaterThan(0));
    expect(report.privacyManifest, isFalse);
    final titles = report.findings.map((f) => f.title).join('\n');
    expect(titles, contains('provisioning profile expires soon'));
    expect(titles, contains('Ad Hoc build'));
    expect(titles, contains('Empty permission purpose text'));
    expect(titles, contains('App Transport Security is off'));
    expect(titles, contains('No privacy manifest'));
    expect(StoreRules.checklist(report)[StoreCheck.profile], Severity.warning);
    expect(StoreRules.checklist(report)[StoreCheck.releaseBuild], isNull);
  });

  test('one unreadable part is noted, the rest is still reported', () async {
    final path = write(
      'broken.apk',
      zipBytes({
        'AndroidManifest.xml': Uint8List.fromList([3, 0, 8, 0, 1, 2]),
        'classes.dex': dex(methods: 3),
      }),
    );
    final report = await AppAnalyzer.analyzeFile(path, now: now);
    expect(report.notes.single, startsWith('The manifest could not be read'));
    expect(report.manifestRead, isFalse);
    expect(report.methodRefs, 3);
  });

  test('refuses what is not a build', () {
    expect(AppAnalyzer.analyzeFile(write('a.txt', [1])), throwsFormatException);
    expect(AppAnalyzer.analyzeFile(write('a.apk', [1, 2, 3])), throwsFormatException);
    expect(AppAnalyzer.analyzeFile('${temp.path}/gone.apk'), throwsA(isA<FileSystemException>()));
  });

  test('expired certificates are errors', () {
    final report = AppReport(path: 'a.apk', kind: AppKind.apk, fileSize: 1, modified: now)
      ..certificate = CertificateInfo(
        subject: 'CN=x',
        issuer: 'CN=x',
        sha256: '',
        notAfter: DateTime.utc(2026, 1, 1),
      );
    final findings = StoreRules.evaluate(report, now: now);
    expect(findings.single.severity, Severity.error);
    expect(findings.single.title, 'The signing certificate has expired');
  });
}
